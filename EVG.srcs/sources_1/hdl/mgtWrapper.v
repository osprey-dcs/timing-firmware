/*
 * MIT License
 *
 * Copyright (c) 2026 Osprey DCS
 *
 * Permission is hereby granted, free of charge, to any person obtaining a copy
 * of this software and associated documentation files (the "Software"), to deal
 * in the Software without restriction, including without limitation the rights
 * to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
 * copies of the Software, and to permit persons to whom the Software is
 * furnished to do so, subject to the following conditions:
 *
 * The above copyright notice and this permission notice shall be included in
 * all copies or substantial portions of the Software.
 *
 * THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
 * IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
 * FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
 * AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
 * LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
 * OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
 * SOFTWARE.
 */

/*
 * Wrap wizard-generated Multi-Gigabit Transceivers
 * As application-agnostic as possible
 */
`default_nettype none
`timescale 1ns / 1ps
module mgtWrapper #(
    parameter MGT_COUNT        = 8,
    parameter MGT_DATA_WIDTH   = 16,
    parameter COMMA_ALIGN_BYTE = 1,
    parameter SYSCLK_RATE      = 100000000,
    parameter DEBUG            = "false",
    parameter MGT_CTYPE_WIDTH  = (MGT_DATA_WIDTH+7)/8
    ) (
    input  wire        sysClk,
    input  wire        sysCsrStrobe,
    input  wire        sysDapStrobe,
    input  wire [31:0] sysGPIO_OUT,
    output wire [31:0] sysStatus,
    output wire [31:0] sysDap,

    input  wire                 gtRefClk,
    input  wire [MGT_COUNT-1:0] rxP,
    input  wire [MGT_COUNT-1:0] rxN,
    output wire [MGT_COUNT-1:0] txP,
    output wire [MGT_COUNT-1:0] txN,

    output wire                   [MGT_COUNT-1:0] mgtRxClks,
    output wire                   [MGT_COUNT-1:0] mgtRxLinkUp,
    output wire  [(MGT_COUNT*MGT_DATA_WIDTH)-1:0] mgtRxChars,
    output wire [(MGT_COUNT*MGT_CTYPE_WIDTH)-1:0] mgtRxCharIsK,

    output wire                                   mgtTxClk,
    input  wire  [(MGT_COUNT*MGT_DATA_WIDTH)-1:0] mgtTxChars,
    input  wire [(MGT_COUNT*MGT_CTYPE_WIDTH)-1:0] mgtTxCharIsK);

/* 0 - gt*_tx_fsm_reset_done_out
 * 1 - gt*_rx_fsm_reset_done_out
 * 2 - gt*_rxresetdone_out       (async)
 * 3 - gt*_txresetdone_out       (async)
 * 4 - gt*_cplllock_out          (async)
 * 5 - gt*_cpllfbclklost_out
 * 6 - sysTxPowerdown
 * 7 - sysRxPowerdown
 */
localparam MGT_STATUS_WIDTH = 8;
localparam MGT_SEL_WIDTH = (MGT_COUNT < 2) ? 1 : $clog2(MGT_COUNT);

localparam RESET_APPLY_COUNTER_LOAD = SYSCLK_RATE / 10000;
localparam RESET_APPLY_COUNTER_WIDTH = $clog2(RESET_APPLY_COUNTER_LOAD+1) + 1;

/*
 * Dynamic reconfiguration port
 */
localparam DRP_ADDR_WIDTH = 9;
localparam DRP_DATA_WIDTH = 16;
wire [MGT_SEL_WIDTH-1:0] sysMGTsel = sysGPIO_OUT[27+:MGT_SEL_WIDTH];
reg [MGT_SEL_WIDTH-1:0] mgtSel;
wire [MGT_STATUS_WIDTH-1:0] mgtStatus[0:MGT_COUNT-1];
reg  [MGT_STATUS_WIDTH-1:0] mgtStatusMux;

reg      [MGT_COUNT-1:0] drpEN = 0, drpWE = 0;
reg [DRP_ADDR_WIDTH-1:0] drpADDR;
reg [DRP_DATA_WIDTH-1:0] drpDI;
wire[DRP_DATA_WIDTH-1:0] drpDO [0:MGT_COUNT-1];
reg [DRP_DATA_WIDTH-1:0] drpDOmux = 0;
wire     [MGT_COUNT-1:0] drpRDY;
wire drpRDYmux = drpRDY[mgtSel];
reg busy = 0;

// digital monitor
wire [7:0] mgtDmon_a [0:MGT_COUNT-1]; // multi-bit with no sync :(
reg [7:0] mgtDmon [0:MGT_COUNT-1];
reg [7:0] mgtDmonMux = 0;
if(1) begin : dmon
    // as per UG476 (v1.12.1) "Capture the Digital Monitor Output"
    // dmon output bits "change slowly in comparison to the RXUSRCLK2."
    genvar m;
    for(m=0; m<MGT_COUNT; m=m+1) begin : dmonM
        (*ASYNC_REG="TRUE"*)
        reg [7:0] a, b;
        always @(posedge sysClk) begin
            {a, b} <= {b, mgtDmon_a[m]};
            if(a==b)
                mgtDmon[m] <= a;
        end
    end
end

/*
 * Per-lane controls
 * By default power down all but first receiver.
 */
(*MARK_DEBUG=DEBUG*) reg [MGT_COUNT-1:0] sysRxReset = 0;
(*MARK_DEBUG=DEBUG*) reg [MGT_COUNT-1:0] sysRxPowerdown = ~0 << 1;
(*MARK_DEBUG=DEBUG*) reg [MGT_COUNT-1:0] sysTxPowerdown = ~0;
(*MARK_DEBUG=DEBUG*) reg [MGT_COUNT-1:0] sysRxSlideToggle = 0;
(*MARK_DEBUG=DEBUG*) reg [MGT_COUNT-1:0] pmareset = 0;

wire [MGT_COUNT-1:0] pllLocked_a = {
    mgtStatus[0][4], mgtStatus[1][4], mgtStatus[2][4], mgtStatus[3][4],
    mgtStatus[4][4], mgtStatus[5][4], mgtStatus[6][4], mgtStatus[7][4]
};
(*ASYNC_REG="TRUE"*)
reg [MGT_COUNT-1:0] pllLocked = 0;
wire refClkFault;
reg refClkLost = 1'b1;

/*
 * Soft reset (common to all lanes)
 */
reg [RESET_APPLY_COUNTER_WIDTH-1:0]rxSoftResetCounter=-RESET_APPLY_COUNTER_LOAD,
                                   txSoftResetCounter=-RESET_APPLY_COUNTER_LOAD;
wire rxSoftReset = rxSoftResetCounter[RESET_APPLY_COUNTER_WIDTH-1];
wire txSoftReset = txSoftResetCounter[RESET_APPLY_COUNTER_WIDTH-1];

/*
 * Loopback control
 */
reg [2:0] loopback [0:MGT_COUNT-1];

always @(posedge sysClk) begin
    /*
     * Readback mux
     */
    mgtStatusMux <= mgtStatus[mgtSel];
    mgtDmonMux <= mgtDmon[mgtSel];
    if(!busy && (sysDapStrobe ||sysCsrStrobe))
        mgtSel <= sysMGTsel;

    /*
     * Dynamic Reconfiguration
     */
    if (busy) begin
        drpEN <= 0;
        drpWE <= 0;
        if (drpRDYmux) begin
            busy <= 0;
            drpDOmux <= drpDO[mgtSel];
        end
    end
    else if (sysDapStrobe) begin
        drpDI   <= sysGPIO_OUT[             0+:DRP_DATA_WIDTH];
        drpADDR <= sysGPIO_OUT[DRP_DATA_WIDTH+:DRP_ADDR_WIDTH];
        drpWE[sysMGTsel] <= sysGPIO_OUT[30];
        drpEN[sysMGTsel] <= 1;
        busy <= 1;
    end

    pllLocked <= pllLocked_a;
    if (sysCsrStrobe && sysGPIO_OUT[29])
        refClkLost <= 1'b0; // Clear latch... unless still unlocked
    if (refClkFault)
        refClkLost <= 1'b1;

    /*
     * Soft reset
     */
    if (sysCsrStrobe && sysGPIO_OUT[20]) begin
        rxSoftResetCounter <= -RESET_APPLY_COUNTER_LOAD;
    end
    else if (rxSoftReset) begin
        rxSoftResetCounter <= rxSoftResetCounter + 1;
    end
    if (sysCsrStrobe && sysGPIO_OUT[21]) begin
        txSoftResetCounter <= -RESET_APPLY_COUNTER_LOAD;
    end
    else if (txSoftReset) begin
        txSoftResetCounter <= txSoftResetCounter + 1;
    end

    /*
     * Miscellaneous commands
     */
    if (sysCsrStrobe && sysGPIO_OUT[22]) begin
        sysRxReset <= sysGPIO_OUT[MGT_COUNT-1:0];
    end
    if (sysCsrStrobe && sysGPIO_OUT[23]) begin
        sysRxPowerdown <= sysGPIO_OUT[MGT_COUNT-1:0];
    end
    if (sysCsrStrobe && sysGPIO_OUT[24]) begin
        sysTxPowerdown <= sysGPIO_OUT[MGT_COUNT-1:0];
    end
    if (sysCsrStrobe && sysGPIO_OUT[25]) begin
        sysRxSlideToggle <= sysRxSlideToggle ^ sysGPIO_OUT[MGT_COUNT-1:0];
    end
    if (sysCsrStrobe && sysGPIO_OUT[26]) begin
        loopback[sysMGTsel] <= sysGPIO_OUT[2:0];
    end
end

///////////////////////////////////////////////////////////////////////////////
// Single transmitter clock for all lanes
wire mgtTxClkUnbuf;
BUFG txoutclk_bufg(.I(mgtTxClkUnbuf), .O(mgtTxClk));

///////////////////////////////////////////////////////////////////////////////
// Per-lane code

wire       [MGT_COUNT-1:0] mgtRxClksUnbuf;
wire  [MGT_DATA_WIDTH-1:0] mgtRxData [0:MGT_COUNT-1];
wire [MGT_CTYPE_WIDTH-1:0] mgtRxDataK [0:MGT_COUNT-1];
wire [MGT_CTYPE_WIDTH-1:0] mgtRxNotInTable [0:MGT_COUNT-1];
reg        [MGT_COUNT-1:0] mgtRxSlide = 0;
wire  [MGT_DATA_WIDTH-1:0] mgtTxData [0:MGT_COUNT-1];
wire [MGT_CTYPE_WIDTH-1:0] mgtTxDataIsK [0:MGT_COUNT-1];

genvar i;
generate
for (i = 0 ; i < MGT_COUNT ; i = i + 1) begin : perLane
/*
 * Split out transmit values
 */
assign    mgtTxData[i] = mgtTxChars[MGT_DATA_WIDTH*i+:MGT_DATA_WIDTH];
assign mgtTxDataIsK[i] = mgtTxCharIsK[MGT_CTYPE_WIDTH*i+:MGT_CTYPE_WIDTH];


assign mgtStatus[i][6] = sysTxPowerdown[i];
assign mgtStatus[i][7] = sysRxPowerdown[i];

/*
 * Buffer recovered clock
 */
BUFG rxclk_bufg(.I(mgtRxClksUnbuf[i]), .O(mgtRxClks[i]));

/*
 * Check link validity
 */
mgtLinkStatus #(
    .MGT_DATA_WIDTH(MGT_DATA_WIDTH),
    .MGT_CTYPE_WIDTH(MGT_CTYPE_WIDTH),
    .COMMA_ALIGN_BYTE(COMMA_ALIGN_BYTE),
    .DEBUG(DEBUG))
  mgtLinkStatus_i (
    .clk(mgtRxClks[i]),
    .reset(sysRxPowerdown[i] || refClkLost),
    .mgtData(mgtRxData[i]),
    .mgtDataIsK(mgtRxDataK[i]),
    .mgtRxNotInTable(mgtRxNotInTable[i]),
    .rxChars(mgtRxChars[(i*MGT_DATA_WIDTH)+:MGT_DATA_WIDTH]),
    .rxCharIsK(mgtRxCharIsK[i*MGT_CTYPE_WIDTH+:MGT_CTYPE_WIDTH]),
    .rxLinkUp(mgtRxLinkUp[i]));

/*
 * Generate RXSLIDE requests
 * Useful for forceing a realignment sequence during testing
 */
(*ASYNC_REG="true"*) reg rxSlideToggle_m = 0;
reg rxSlideToggle = 0, rxSlideToggle_d = 0;
always @(posedge mgtRxClks[i]) begin
    rxSlideToggle_m <= sysRxSlideToggle[i];
    rxSlideToggle   <= rxSlideToggle_m;
    rxSlideToggle_d <= rxSlideToggle;
    mgtRxSlide[i] <= rxSlideToggle ^ rxSlideToggle_d;
end

/*
 * We can't use automatic alignment for the receivers since that results in
 * up to one receiver clock uncertainty in the timing of the received data.
 * RXSLIDE can't be used since that again results in the uncertainty.
 * The solution is simple, but crude.  Keep resetting the receiver until
 * it happens to start up with the correct bit alignment.
 */
reg [RESET_APPLY_COUNTER_WIDTH-1:0]rxResetApplyCounter=RESET_APPLY_COUNTER_LOAD;
(*MARK_DEBUG=DEBUG*)
wire rxResetApplyDone = rxResetApplyCounter[RESET_APPLY_COUNTER_WIDTH-1];

localparam RESET_AWAIT_COUNTER_LOAD = SYSCLK_RATE / 50;
localparam RESET_AWAIT_COUNTER_WIDTH = $clog2(RESET_AWAIT_COUNTER_LOAD+1) + 1;
reg [RESET_AWAIT_COUNTER_WIDTH-1:0]rxResetAwaitCounter=RESET_AWAIT_COUNTER_LOAD;
(*MARK_DEBUG=DEBUG*)
wire rxResetAwaitDone = rxResetAwaitCounter[RESET_AWAIT_COUNTER_WIDTH-1];

localparam RESET_DITHER_WIDTH = 4;
reg [RESET_DITHER_WIDTH-1:0] rxDitherCounter = 0;

wire [RESET_APPLY_COUNTER_WIDTH-RESET_DITHER_WIDTH-1:0] rxApplyLoadHi =
                                 RESET_APPLY_COUNTER_LOAD >> RESET_DITHER_WIDTH;
wire [RESET_APPLY_COUNTER_WIDTH-1:0] rxApplyLoad = {rxApplyLoadHi,
                                                               rxDitherCounter};
(*ASYNC_REG="true"*) reg rxResetLinkUp_m = 0;
(*MARK_DEBUG=DEBUG*) reg rxResetLinkUp = 0;

localparam RX_RESET_S_APPLY_RESET     = 2'd0,
           RX_RESET_S_AWAIT_ALIGNMENT = 2'd1,
           RX_RESET_S_ALIGNED         = 2'd2;
(*MARK_DEBUG=DEBUG*) reg [1:0] rxResetState = RX_RESET_S_APPLY_RESET;

always @(posedge sysClk) begin
    rxResetLinkUp_m <= mgtRxLinkUp[i];
    rxResetLinkUp   <= rxResetLinkUp_m;
    if(refClkLost) begin
        // hold idle while global reset in progress
        rxResetState <= RX_RESET_S_APPLY_RESET;
        pmareset[i] <= 0;
    end else
    case (rxResetState)
    RX_RESET_S_APPLY_RESET: begin
        pmareset[i] <= 1;
        rxResetAwaitCounter <= RESET_AWAIT_COUNTER_LOAD;
        rxResetApplyCounter <= rxResetApplyCounter - 1;
        if (rxResetApplyDone) begin
            rxDitherCounter <= rxDitherCounter + 1;
            rxResetState <= RX_RESET_S_AWAIT_ALIGNMENT;
        end
    end
    RX_RESET_S_AWAIT_ALIGNMENT: begin
        pmareset[i] <= 0;
        rxResetApplyCounter <= rxApplyLoad;
        rxResetAwaitCounter <= rxResetAwaitCounter - 1;
        if (rxResetAwaitDone) begin
            if (rxResetLinkUp) begin
                rxResetState <= RX_RESET_S_ALIGNED;
            end
            else begin
                rxResetState <= RX_RESET_S_APPLY_RESET;
            end
        end
    end
    RX_RESET_S_ALIGNED: begin
        if (!rxResetLinkUp) begin
            rxResetState <= RX_RESET_S_APPLY_RESET;
        end
    end
    default: rxResetState <= RX_RESET_S_ALIGNED;
    endcase
end

end /* Generate 'for' loop */
endgenerate

/*
 * Instantiate the MGT common blocks.
 * Common block code (mgt_common.v) copied from example design.
 * Instantiation based on example design mgt_support.v.
 *
 * NOTE: included even though unused with CPLL on advise of
 *       https://adaptivesupport.amd.com/s/article/43339
 *       to ensure GTXE2_COMMON is configured correctly
 */
wire gt0_qplloutclk_in;
wire gt0_qplloutrefclk_in;
MGT_common # (
    .WRAPPER_SIM_GTRESET_SPEEDUP("TRUE"),
    .SIM_QPLLREFCLK_SEL(3'b001))
  common0_i (
    .QPLLREFCLKSEL_IN(3'b001),
    .GTREFCLK0_IN(gtRefClk),
    .GTREFCLK1_IN(1'b0),
    .QPLLLOCK_OUT(),
    .QPLLLOCKDETCLK_IN(sysClk),
    .QPLLOUTCLK_OUT(gt0_qplloutclk_in),
    .QPLLOUTREFCLK_OUT(gt0_qplloutrefclk_in),
    .QPLLREFCLKLOST_OUT(),
    .QPLLRESET_IN(1'b0));
wire gt1_qplloutclk_in;
wire gt1_qplloutrefclk_in;
MGT_common # (
    .WRAPPER_SIM_GTRESET_SPEEDUP("TRUE"),
    .SIM_QPLLREFCLK_SEL(3'b001))
  common1_i (
    .QPLLREFCLKSEL_IN(3'b001),
    .GTREFCLK0_IN(gtRefClk),
    .GTREFCLK1_IN(1'b0),
    .QPLLLOCK_OUT(),
    .QPLLLOCKDETCLK_IN(sysClk),
    .QPLLOUTCLK_OUT(gt1_qplloutclk_in),
    .QPLLOUTREFCLK_OUT(gt1_qplloutrefclk_in),
    .QPLLREFCLKLOST_OUT(),
    .QPLLRESET_IN(1'b0));

// equivalent CPLLs for first quad
wire gt0_qplllock_in = mgtStatus[6][4] && mgtStatus[4][4] && mgtStatus[5][4] && mgtStatus[7][4];
wire gt0_qpllrefclklost_in = mgtStatus[6][5] || mgtStatus[4][5] || mgtStatus[5][5] || mgtStatus[7][5];
// equivalent CPLLs for second quad
wire gt1_qplllock_in = mgtStatus[2][4] && mgtStatus[0][4] && mgtStatus[1][4] && mgtStatus[3][4];
wire gt1_qpllrefclklost_in = mgtStatus[2][5] || mgtStatus[0][5] || mgtStatus[1][5] || mgtStatus[3][5];
// if any PLL not locked, or any reference (really FB) clock lost
assign refClkFault = ~(&pllLocked) || gt0_qpllrefclklost_in || gt1_qpllrefclklost_in;

/*
 * Status register
 */
assign sysStatus = {
    2'b0, refClkLost, 1'b0,
    gt1_qplllock_in, gt1_qpllrefclklost_in,
    gt0_qplllock_in, gt0_qpllrefclklost_in,
    mgtStatusMux,
    8'h0,
    mgtDmonMux
};
assign sysDap = {
    busy,
    15'h0,
    drpDOmux
};

/*
 * Instantiate all the transceivers
 */
mgt mgt_i (
    .sysclk_in(sysClk),                          // input wire sysclk_in
    .soft_reset_tx_in(txSoftReset),              // input wire soft_reset_tx_in
    .soft_reset_rx_in(rxSoftReset),              // input wire soft_reset_rx_in
    .dont_reset_on_data_error_in(1'b1),          // input wire dont_reset_on_data_error_in
    .gt0_tx_fsm_reset_done_out(mgtStatus[6][0]), // output wire gt0_tx_fsm_reset_done_out
    .gt0_rx_fsm_reset_done_out(mgtStatus[6][1]), // output wire gt0_rx_fsm_reset_done_out
    .gt0_data_valid_in(1'b1),                    // input wire gt0_data_valid_in
    .gt1_tx_fsm_reset_done_out(mgtStatus[4][0]), // output wire gt1_tx_fsm_reset_done_out
    .gt1_rx_fsm_reset_done_out(mgtStatus[4][1]), // output wire gt1_rx_fsm_reset_done_out
    .gt1_data_valid_in(1'b1),                    // input wire gt1_data_valid_in
    .gt2_tx_fsm_reset_done_out(mgtStatus[5][0]), // output wire gt2_tx_fsm_reset_done_out
    .gt2_rx_fsm_reset_done_out(mgtStatus[5][1]), // output wire gt2_rx_fsm_reset_done_out
    .gt2_data_valid_in(1'b1),                    // input wire gt2_data_valid_in
    .gt3_tx_fsm_reset_done_out(mgtStatus[7][0]), // output wire gt3_tx_fsm_reset_done_out
    .gt3_rx_fsm_reset_done_out(mgtStatus[7][1]), // output wire gt3_rx_fsm_reset_done_out
    .gt3_data_valid_in(1'b1),                    // input wire gt3_data_valid_in
    .gt4_tx_fsm_reset_done_out(mgtStatus[2][0]), // output wire gt4_tx_fsm_reset_done_out
    .gt4_rx_fsm_reset_done_out(mgtStatus[2][1]), // output wire gt4_rx_fsm_reset_done_out
    .gt4_data_valid_in(1'b1),                    // input wire gt4_data_valid_in
    .gt5_tx_fsm_reset_done_out(mgtStatus[0][0]), // output wire gt5_tx_fsm_reset_done_out
    .gt5_rx_fsm_reset_done_out(mgtStatus[0][1]), // output wire gt5_rx_fsm_reset_done_out
    .gt5_data_valid_in(1'b1),                    // input wire gt5_data_valid_in
    .gt6_tx_fsm_reset_done_out(mgtStatus[1][0]), // output wire gt6_tx_fsm_reset_done_out
    .gt6_rx_fsm_reset_done_out(mgtStatus[1][1]), // output wire gt6_rx_fsm_reset_done_out
    .gt6_data_valid_in(1'b1),                    // input wire gt6_data_valid_in
    .gt7_tx_fsm_reset_done_out(mgtStatus[3][0]), // output wire gt7_tx_fsm_reset_done_out
    .gt7_rx_fsm_reset_done_out(mgtStatus[3][1]), // output wire gt7_rx_fsm_reset_done_out
    .gt7_data_valid_in(1'b1),                    // input wire gt7_data_valid_in

    //_________________________________________________________________________
    //GT0  (X0Y0) -- QSFP2 fibers 3:10
    //____________________________CHANNEL PORTS________________________________
    //-------------------------- Channel - DRP Ports  --------------------------
    .gt0_drpaddr_in                 (drpADDR),   // input wire [8:0] gt0_drpaddr_in
    .gt0_drpclk_in                  (sysClk),    // input wire gt0_drpclk_in
    .gt0_drpdi_in                   (drpDI),     // input wire [15:0] gt0_drpdi_in
    .gt0_drpdo_out                  (drpDO[6]),  // output wire [15:0] gt0_drpdo_out
    .gt0_drpen_in                   (drpEN[6]),  // input wire gt0_drpen_in
    .gt0_drprdy_out                 (drpRDY[6]), // output wire gt0_drprdy_out
    .gt0_drpwe_in                   (drpWE[6]),  // input wire gt0_drpwe_in
    //------------------------- Digital Monitor Ports --------------------------
    .gt0_dmonitorout_out            (mgtDmon_a[6]), // output wire [7:0] gt0_dmonitorout_out
    //----------------------------- Loopback Ports -----------------------------
    .gt0_loopback_in                (loopback[6]), // input wire [2:0] gt0_loopback_in
    //---------------------------- Power-Down Ports ----------------------------
    .gt0_rxpd_in                    ({2{sysRxPowerdown[6]}}), // input wire [1:0] gt0_rxpd_in
    .gt0_txpd_in                    ({2{sysTxPowerdown[6]}}), // input wire [1:0] gt0_txpd_in
    //------------------- RX Initialization and Reset Ports --------------------
    .gt0_eyescanreset_in            (1'b0), // input wire gt0_eyescanreset_in
    .gt0_rxuserrdy_in               (1'b1), // input wire gt0_rxuserrdy_in
    //------------------------ RX Margin Analysis Ports ------------------------
    .gt0_eyescandataerror_out       (),     // output wire gt0_eyescandataerror_out
    .gt0_eyescantrigger_in          (1'b0), // input wire gt0_eyescantrigger_in
    //---------------- Receive Ports - FPGA RX Interface Ports -----------------
    .gt0_rxusrclk_in                (mgtRxClks[6]), // input wire gt0_rxusrclk_in
    .gt0_rxusrclk2_in               (mgtRxClks[6]), // input wire gt0_rxusrclk2_in
    //---------------- Receive Ports - FPGA RX interface Ports -----------------
    .gt0_rxdata_out                 (mgtRxData[6]), // output wire [15:0] gt0_rxdata_out
    //---------------- Receive Ports - RX 8B/10B Decoder Ports -----------------
    .gt0_rxdisperr_out              (), // output wire [1:0] gt0_rxdisperr_out
    .gt0_rxnotintable_out           (mgtRxNotInTable[6]), // output wire [1:0] gt0_rxnotintable_out
    //------------------------- Receive Ports - RX AFE -------------------------
    .gt0_gtxrxp_in                  (rxP[6]), // input wire gt0_gtxrxp_in
    //---------------------- Receive Ports - RX AFE Ports ----------------------
    .gt0_gtxrxn_in                  (rxN[6]), // input wire gt0_gtxrxn_in
    //----------------- Receive Ports - RX Buffer Bypass Ports -----------------
    .gt0_rxphmonitor_out            (), // output wire [4:0] gt0_rxphmonitor_out
    .gt0_rxphslipmonitor_out        (), // output wire [4:0] gt0_rxphslipmonitor_out
    //------------------- Receive Ports - RX Equalizer Ports -------------------
    .gt0_rxdfelpmreset_in           (1'b0),  // input wire gt0_rxdfelpmreset_in
    .gt0_rxmonitorout_out           (),      // output wire [6:0] gt0_rxmonitorout_out
    .gt0_rxmonitorsel_in            (2'b01), // input wire [1:0] gt0_rxmonitorsel_in
    //------------- Receive Ports - RX Fabric Output Control Ports -------------
    .gt0_rxoutclk_out               (mgtRxClksUnbuf[6]), // output wire gt0_rxoutclk_out
    .gt0_rxoutclkfabric_out         (),             // output wire gt0_rxoutclkfabric_out
    //----------- Receive Ports - RX Initialization and Reset Ports ------------
    .gt0_gtrxreset_in               (sysRxReset[6]),  // input wire gt0_gtrxreset_in
    .gt0_rxpmareset_in              (pmareset[6]), // input wire gt0_rxpmareset_in
    //-------------------- Receive Ports - RX gearbox ports --------------------
    .gt0_rxslide_in                 (mgtRxSlide[6]), // input wire gt0_rxslide_in
    //----------------- Receive Ports - RX8B/10B Decoder Ports -----------------
    .gt0_rxcharisk_out              (mgtRxDataK[6]), // output wire [1:0] gt0_rxcharisk_out
    //------------ Receive Ports -RX Initialization and Reset Ports ------------
    .gt0_rxresetdone_out            (mgtStatus[6][2]), // output wire gt0_rxresetdone_out
    //------------------- TX Initialization and Reset Ports --------------------
    .gt0_gttxreset_in               (1'b0), // input wire gt0_gttxreset_in
    .gt0_txuserrdy_in               (1'b1), // input wire gt0_txuserrdy_in
    //---------------- Transmit Ports - FPGA TX Interface Ports ----------------
    .gt0_txusrclk_in                (mgtTxClk), // input wire gt0_txusrclk_in
    .gt0_txusrclk2_in               (mgtTxClk), // input wire gt0_txusrclk2_in
    //---------------- Transmit Ports - TX Data Path interface -----------------
    .gt0_txdata_in                  (mgtTxData[6]), // input wire [15:0] gt0_txdata_in
    //-------------- Transmit Ports - TX Driver and OOB signaling --------------
    .gt0_gtxtxn_out                 (txN[6]), // output wire gt0_gtxtxn_out
    .gt0_gtxtxp_out                 (txP[6]), // output wire gt0_gtxtxp_out
    //--------- Transmit Ports - TX Fabric Clock Output Control Ports ----------
    .gt0_txoutclk_out               (mgtTxClkUnbuf), // output wire gt0_txoutclk_out
    .gt0_txoutclkfabric_out         (), // output wire gt0_txoutclkfabric_out
    .gt0_txoutclkpcs_out            (), // output wire gt0_txoutclkpcs_out
    //------------------- Transmit Ports - TX Gearbox Ports --------------------
    .gt0_txcharisk_in               (mgtTxDataIsK[6]), // input wire [1:0] gt0_txcharisk_in
    //----------- Transmit Ports - TX Initialization and Reset Ports -----------
    .gt0_txresetdone_out            (mgtStatus[6][3]), // output wire gt0_txresetdone_out

    //GT1  (X0Y1) -- QSFP2 fibers 1:12
    //____________________________CHANNEL PORTS________________________________
    //-------------------------- Channel - DRP Ports  --------------------------
    .gt1_drpaddr_in                 (drpADDR),   // input wire [8:0] gt1_drpaddr_in
    .gt1_drpclk_in                  (sysClk),    // input wire gt1_drpclk_in
    .gt1_drpdi_in                   (drpDI),     // input wire [15:0] gt1_drpdi_in
    .gt1_drpdo_out                  (drpDO[4]),  // output wire [15:0] gt1_drpdo_out
    .gt1_drpen_in                   (drpEN[4]),  // input wire gt1_drpen_in
    .gt1_drprdy_out                 (drpRDY[4]), // output wire gt1_drprdy_out
    .gt1_drpwe_in                   (drpWE[4]),  // input wire gt1_drpwe_in
    //------------------------- Digital Monitor Ports --------------------------
    .gt1_dmonitorout_out            (mgtDmon_a[4]), // output wire [7:0] gt1_dmonitorout_out
    //----------------------------- Loopback Ports -----------------------------
    .gt1_loopback_in                (loopback[4]), // input wire [2:0] gt1_loopback_in
    //---------------------------- Power-Down Ports ----------------------------
    .gt1_rxpd_in                    ({2{sysRxPowerdown[4]}}), // input wire [1:0] gt1_rxpd_in
    .gt1_txpd_in                    ({2{sysTxPowerdown[4]}}), // input wire [1:0] gt1_txpd_in
    //------------------- RX Initialization and Reset Ports --------------------
    .gt1_eyescanreset_in            (1'b0), // input wire gt1_eyescanreset_in
    .gt1_rxuserrdy_in               (1'b1), // input wire gt1_rxuserrdy_in
    //------------------------ RX Margin Analysis Ports ------------------------
    .gt1_eyescandataerror_out       (),     // output wire gt1_eyescandataerror_out
    .gt1_eyescantrigger_in          (1'b0), // input wire gt1_eyescantrigger_in
    //---------------- Receive Ports - FPGA RX Interface Ports -----------------
    .gt1_rxusrclk_in                (mgtRxClks[4]), // input wire gt1_rxusrclk_in
    .gt1_rxusrclk2_in               (mgtRxClks[4]), // input wire gt1_rxusrclk2_in
    //---------------- Receive Ports - FPGA RX interface Ports -----------------
    .gt1_rxdata_out                 (mgtRxData[4]), // output wire [15:0] gt1_rxdata_out
    //---------------- Receive Ports - RX 8B/10B Decoder Ports -----------------
    .gt1_rxdisperr_out              (), // output wire [1:0] gt1_rxdisperr_out
    .gt1_rxnotintable_out           (mgtRxNotInTable[4]), // output wire [1:0] gt1_rxnotintable_out
    //------------------------- Receive Ports - RX AFE -------------------------
    .gt1_gtxrxp_in                  (rxP[4]), // input wire gt1_gtxrxp_in
    //---------------------- Receive Ports - RX AFE Ports ----------------------
    .gt1_gtxrxn_in                  (rxN[4]), // input wire gt1_gtxrxn_in
    //----------------- Receive Ports - RX Buffer Bypass Ports -----------------
    .gt1_rxphmonitor_out            (), // output wire [4:0] gt1_rxphmonitor_out
    .gt1_rxphslipmonitor_out        (), // output wire [4:0] gt1_rxphslipmonitor_out
    //------------------- Receive Ports - RX Equalizer Ports -------------------
    .gt1_rxdfelpmreset_in           (1'b0),  // input wire gt1_rxdfelpmreset_in
    .gt1_rxmonitorout_out           (),      // output wire [6:0] gt1_rxmonitorout_out
    .gt1_rxmonitorsel_in            (2'b01), // input wire [1:0] gt1_rxmonitorsel_in
    //------------- Receive Ports - RX Fabric Output Control Ports -------------
    .gt1_rxoutclk_out               (mgtRxClksUnbuf[4]), // output wire gt1_rxoutclk_out
    .gt1_rxoutclkfabric_out         (),             // output wire gt1_rxoutclkfabric_out
    //----------- Receive Ports - RX Initialization and Reset Ports ------------
    .gt1_gtrxreset_in               (sysRxReset[4]),  // input wire gt1_gtrxreset_in
    .gt1_rxpmareset_in              (pmareset[4]), // input wire gt1_rxpmareset_in
    //-------------------- Receive Ports - RX gearbox ports --------------------
    .gt1_rxslide_in                 (mgtRxSlide[4]), // input wire gt1_rxslide_in
    //----------------- Receive Ports - RX8B/10B Decoder Ports -----------------
    .gt1_rxcharisk_out              (mgtRxDataK[4]), // output wire [1:0] gt1_rxcharisk_out
    //------------ Receive Ports -RX Initialization and Reset Ports ------------
    .gt1_rxresetdone_out            (mgtStatus[4][2]), // output wire gt1_rxresetdone_out
    //------------------- TX Initialization and Reset Ports --------------------
    .gt1_gttxreset_in               (1'b0), // input wire gt1_gttxreset_in
    .gt1_txuserrdy_in               (1'b1), // input wire gt1_txuserrdy_in
    //---------------- Transmit Ports - FPGA TX Interface Ports ----------------
    .gt1_txusrclk_in                (mgtTxClk), // input wire gt1_txusrclk_in
    .gt1_txusrclk2_in               (mgtTxClk), // input wire gt1_txusrclk2_in
    //---------------- Transmit Ports - TX Data Path interface -----------------
    .gt1_txdata_in                  (mgtTxData[4]), // input wire [15:0] gt1_txdata_in
    //-------------- Transmit Ports - TX Driver and OOB signaling --------------
    .gt1_gtxtxn_out                 (txN[4]), // output wire gt1_gtxtxn_out
    .gt1_gtxtxp_out                 (txP[4]), // output wire gt1_gtxtxp_out
    //--------- Transmit Ports - TX Fabric Clock Output Control Ports ----------
    .gt1_txoutclk_out               (), // output wire gt1_txoutclk_out
    .gt1_txoutclkfabric_out         (), // output wire gt1_txoutclkfabric_out
    .gt1_txoutclkpcs_out            (), // output wire gt1_txoutclkpcs_out
    //------------------- Transmit Ports - TX Gearbox Ports --------------------
    .gt1_txcharisk_in               (mgtTxDataIsK[4]), // input wire [1:0] gt1_txcharisk_in
    //----------- Transmit Ports - TX Initialization and Reset Ports -----------
    .gt1_txresetdone_out            (mgtStatus[4][3]), // output wire gt1_txresetdone_out

    //GT2  (X0Y2) -- QSFP2 fibers 2:11
    //____________________________CHANNEL PORTS________________________________
    //-------------------------- Channel - DRP Ports  --------------------------
    .gt2_drpaddr_in                 (drpADDR),   // input wire [8:0] gt2_drpaddr_in
    .gt2_drpclk_in                  (sysClk),    // input wire gt2_drpclk_in
    .gt2_drpdi_in                   (drpDI),     // input wire [15:0] gt2_drpdi_in
    .gt2_drpdo_out                  (drpDO[5]),  // output wire [15:0] gt2_drpdo_out
    .gt2_drpen_in                   (drpEN[5]),  // input wire gt2_drpen_in
    .gt2_drprdy_out                 (drpRDY[5]), // output wire gt2_drprdy_out
    .gt2_drpwe_in                   (drpWE[5]),  // input wire gt2_drpwe_in
    //------------------------- Digital Monitor Ports --------------------------
    .gt2_dmonitorout_out            (mgtDmon_a[5]), // output wire [7:0] gt2_dmonitorout_out
    //----------------------------- Loopback Ports -----------------------------
    .gt2_loopback_in                (loopback[5]), // input wire [2:0] gt2_loopback_in
    //---------------------------- Power-Down Ports ----------------------------
    .gt2_rxpd_in                    ({2{sysRxPowerdown[5]}}), // input wire [1:0] gt2_rxpd_in
    .gt2_txpd_in                    ({2{sysTxPowerdown[5]}}), // input wire [1:0] gt2_txpd_in
    //------------------- RX Initialization and Reset Ports --------------------
    .gt2_eyescanreset_in            (1'b0), // input wire gt2_eyescanreset_in
    .gt2_rxuserrdy_in               (1'b1), // input wire gt2_rxuserrdy_in
    //------------------------ RX Margin Analysis Ports ------------------------
    .gt2_eyescandataerror_out       (),     // output wire gt2_eyescandataerror_out
    .gt2_eyescantrigger_in          (1'b0), // input wire gt2_eyescantrigger_in
    //---------------- Receive Ports - FPGA RX Interface Ports -----------------
    .gt2_rxusrclk_in                (mgtRxClks[5]), // input wire gt2_rxusrclk_in
    .gt2_rxusrclk2_in               (mgtRxClks[5]), // input wire gt2_rxusrclk2_in
    //---------------- Receive Ports - FPGA RX interface Ports -----------------
    .gt2_rxdata_out                 (mgtRxData[5]), // output wire [15:0] gt2_rxdata_out
    //---------------- Receive Ports - RX 8B/10B Decoder Ports -----------------
    .gt2_rxdisperr_out              (), // output wire [1:0] gt2_rxdisperr_out
    .gt2_rxnotintable_out           (mgtRxNotInTable[5]), // output wire [1:0] gt2_rxnotintable_out
    //------------------------- Receive Ports - RX AFE -------------------------
    .gt2_gtxrxp_in                  (rxP[5]), // input wire gt2_gtxrxp_in
    //---------------------- Receive Ports - RX AFE Ports ----------------------
    .gt2_gtxrxn_in                  (rxN[5]), // input wire gt2_gtxrxn_in
    //----------------- Receive Ports - RX Buffer Bypass Ports -----------------
    .gt2_rxphmonitor_out            (), // output wire [4:0] gt2_rxphmonitor_out
    .gt2_rxphslipmonitor_out        (), // output wire [4:0] gt2_rxphslipmonitor_out
    //------------------- Receive Ports - RX Equalizer Ports -------------------
    .gt2_rxdfelpmreset_in           (1'b0),  // input wire gt2_rxdfelpmreset_in
    .gt2_rxmonitorout_out           (),      // output wire [6:0] gt2_rxmonitorout_out
    .gt2_rxmonitorsel_in            (2'b01), // input wire [1:0] gt2_rxmonitorsel_in
    //------------- Receive Ports - RX Fabric Output Control Ports -------------
    .gt2_rxoutclk_out               (mgtRxClksUnbuf[5]), // output wire gt2_rxoutclk_out
    .gt2_rxoutclkfabric_out         (),             // output wire gt2_rxoutclkfabric_out
    //----------- Receive Ports - RX Initialization and Reset Ports ------------
    .gt2_gtrxreset_in               (sysRxReset[5]),  // input wire gt2_gtrxreset_in
    .gt2_rxpmareset_in              (pmareset[5]), // input wire gt2_rxpmareset_in
    //-------------------- Receive Ports - RX gearbox ports --------------------
    .gt2_rxslide_in                 (mgtRxSlide[5]), // input wire gt2_rxslide_in
    //----------------- Receive Ports - RX8B/10B Decoder Ports -----------------
    .gt2_rxcharisk_out              (mgtRxDataK[5]), // output wire [1:0] gt2_rxcharisk_out
    //------------ Receive Ports -RX Initialization and Reset Ports ------------
    .gt2_rxresetdone_out            (mgtStatus[5][2]), // output wire gt2_rxresetdone_out
    //------------------- TX Initialization and Reset Ports --------------------
    .gt2_gttxreset_in               (1'b0), // input wire gt2_gttxreset_in
    .gt2_txuserrdy_in               (1'b1), // input wire gt2_txuserrdy_in
    //---------------- Transmit Ports - FPGA TX Interface Ports ----------------
    .gt2_txusrclk_in                (mgtTxClk), // input wire gt2_txusrclk_in
    .gt2_txusrclk2_in               (mgtTxClk), // input wire gt2_txusrclk2_in
    //---------------- Transmit Ports - TX Data Path interface -----------------
    .gt2_txdata_in                  (mgtTxData[5]), // input wire [15:0] gt2_txdata_in
    //-------------- Transmit Ports - TX Driver and OOB signaling --------------
    .gt2_gtxtxn_out                 (txN[5]), // output wire gt2_gtxtxn_out
    .gt2_gtxtxp_out                 (txP[5]), // output wire gt2_gtxtxp_out
    //--------- Transmit Ports - TX Fabric Clock Output Control Ports ----------
    .gt2_txoutclk_out               (), // output wire gt2_txoutclk_out
    .gt2_txoutclkfabric_out         (), // output wire gt2_txoutclkfabric_out
    .gt2_txoutclkpcs_out            (), // output wire gt2_txoutclkpcs_out
    //------------------- Transmit Ports - TX Gearbox Ports --------------------
    .gt2_txcharisk_in               (mgtTxDataIsK[5]), // input wire [1:0] gt2_txcharisk_in
    //----------- Transmit Ports - TX Initialization and Reset Ports -----------
    .gt2_txresetdone_out            (mgtStatus[5][3]), // output wire gt2_txresetdone_out

    //GT3  (X0Y3) -- QSFP2 fibers 4:9
    //____________________________CHANNEL PORTS________________________________
    //-------------------------- Channel - DRP Ports  --------------------------
    .gt3_drpaddr_in                 (drpADDR),   // input wire [8:0] gt3_drpaddr_in
    .gt3_drpclk_in                  (sysClk),    // input wire gt3_drpclk_in
    .gt3_drpdi_in                   (drpDI),     // input wire [15:0] gt3_drpdi_in
    .gt3_drpdo_out                  (drpDO[7]),  // output wire [15:0] gt3_drpdo_out
    .gt3_drpen_in                   (drpEN[7]),  // input wire gt3_drpen_in
    .gt3_drprdy_out                 (drpRDY[7]), // output wire gt3_drprdy_out
    .gt3_drpwe_in                   (drpWE[7]),  // input wire gt3_drpwe_in
    //------------------------- Digital Monitor Ports --------------------------
    .gt3_dmonitorout_out            (mgtDmon_a[7]), // output wire [7:0] gt3_dmonitorout_out
    //----------------------------- Loopback Ports -----------------------------
    .gt3_loopback_in                (loopback[7]), // input wire [2:0] gt3_loopback_in
    //---------------------------- Power-Down Ports ----------------------------
    .gt3_rxpd_in                    ({2{sysRxPowerdown[7]}}), // input wire [1:0] gt3_rxpd_in
    .gt3_txpd_in                    ({2{sysTxPowerdown[7]}}), // input wire [1:0] gt3_txpd_in
    //------------------- RX Initialization and Reset Ports --------------------
    .gt3_eyescanreset_in            (1'b0), // input wire gt3_eyescanreset_in
    .gt3_rxuserrdy_in               (1'b1), // input wire gt3_rxuserrdy_in
    //------------------------ RX Margin Analysis Ports ------------------------
    .gt3_eyescandataerror_out       (),     // output wire gt3_eyescandataerror_out
    .gt3_eyescantrigger_in          (1'b0), // input wire gt3_eyescantrigger_in
    //---------------- Receive Ports - FPGA RX Interface Ports -----------------
    .gt3_rxusrclk_in                (mgtRxClks[7]), // input wire gt3_rxusrclk_in
    .gt3_rxusrclk2_in               (mgtRxClks[7]), // input wire gt3_rxusrclk2_in
    //---------------- Receive Ports - FPGA RX interface Ports -----------------
    .gt3_rxdata_out                 (mgtRxData[7]), // output wire [15:0] gt3_rxdata_out
    //---------------- Receive Ports - RX 8B/10B Decoder Ports -----------------
    .gt3_rxdisperr_out              (), // output wire [1:0] gt3_rxdisperr_out
    .gt3_rxnotintable_out           (mgtRxNotInTable[7]), // output wire [1:0] gt3_rxnotintable_out
    //------------------------- Receive Ports - RX AFE -------------------------
    .gt3_gtxrxp_in                  (rxP[7]), // input wire gt3_gtxrxp_in
    //---------------------- Receive Ports - RX AFE Ports ----------------------
    .gt3_gtxrxn_in                  (rxN[7]), // input wire gt3_gtxrxn_in
    //----------------- Receive Ports - RX Buffer Bypass Ports -----------------
    .gt3_rxphmonitor_out            (), // output wire [4:0] gt3_rxphmonitor_out
    .gt3_rxphslipmonitor_out        (), // output wire [4:0] gt3_rxphslipmonitor_out
    //------------------- Receive Ports - RX Equalizer Ports -------------------
    .gt3_rxdfelpmreset_in           (1'b0),  // input wire gt3_rxdfelpmreset_in
    .gt3_rxmonitorout_out           (),      // output wire [6:0] gt3_rxmonitorout_out
    .gt3_rxmonitorsel_in            (2'b01), // input wire [1:0] gt3_rxmonitorsel_in
    //------------- Receive Ports - RX Fabric Output Control Ports -------------
    .gt3_rxoutclk_out               (mgtRxClksUnbuf[7]), // output wire gt3_rxoutclk_out
    .gt3_rxoutclkfabric_out         (),             // output wire gt3_rxoutclkfabric_out
    //----------- Receive Ports - RX Initialization and Reset Ports ------------
    .gt3_gtrxreset_in               (sysRxReset[7]),  // input wire gt3_gtrxreset_in
    .gt3_rxpmareset_in              (pmareset[7]), // input wire gt3_rxpmareset_in
    //-------------------- Receive Ports - RX gearbox ports --------------------
    .gt3_rxslide_in                 (mgtRxSlide[7]), // input wire gt3_rxslide_in
    //----------------- Receive Ports - RX8B/10B Decoder Ports -----------------
    .gt3_rxcharisk_out              (mgtRxDataK[7]), // output wire [1:0] gt3_rxcharisk_out
    //------------ Receive Ports -RX Initialization and Reset Ports ------------
    .gt3_rxresetdone_out            (mgtStatus[7][2]), // output wire gt3_rxresetdone_out
    //------------------- TX Initialization and Reset Ports --------------------
    .gt3_gttxreset_in               (1'b0), // input wire gt3_gttxreset_in
    .gt3_txuserrdy_in               (1'b1), // input wire gt3_txuserrdy_in
    //---------------- Transmit Ports - FPGA TX Interface Ports ----------------
    .gt3_txusrclk_in                (mgtTxClk), // input wire gt3_txusrclk_in
    .gt3_txusrclk2_in               (mgtTxClk), // input wire gt3_txusrclk2_in
    //---------------- Transmit Ports - TX Data Path interface -----------------
    .gt3_txdata_in                  (mgtTxData[7]), // input wire [15:0] gt3_txdata_in
    //-------------- Transmit Ports - TX Driver and OOB signaling --------------
    .gt3_gtxtxn_out                 (txN[7]), // output wire gt3_gtxtxn_out
    .gt3_gtxtxp_out                 (txP[7]), // output wire gt3_gtxtxp_out
    //--------- Transmit Ports - TX Fabric Clock Output Control Ports ----------
    .gt3_txoutclk_out               (), // output wire gt3_txoutclk_out
    .gt3_txoutclkfabric_out         (), // output wire gt3_txoutclkfabric_out
    .gt3_txoutclkpcs_out            (), // output wire gt3_txoutclkpcs_out
    //------------------- Transmit Ports - TX Gearbox Ports --------------------
    .gt3_txcharisk_in               (mgtTxDataIsK[7]), // input wire [1:0] gt3_txcharisk_in
    //----------- Transmit Ports - TX Initialization and Reset Ports -----------
    .gt3_txresetdone_out            (mgtStatus[7][3]), // output wire gt3_txresetdone_out

    //GT4  (X0Y4) -- QSFP1 fibers 3:10
    //____________________________CHANNEL PORTS________________________________
    //-------------------------- Channel - DRP Ports  --------------------------
    .gt4_drpaddr_in                 (drpADDR),   // input wire [8:0] gt4_drpaddr_in
    .gt4_drpclk_in                  (sysClk),    // input wire gt4_drpclk_in
    .gt4_drpdi_in                   (drpDI),     // input wire [15:0] gt4_drpdi_in
    .gt4_drpdo_out                  (drpDO[2]),  // output wire [15:0] gt4_drpdo_out
    .gt4_drpen_in                   (drpEN[2]),  // input wire gt4_drpen_in
    .gt4_drprdy_out                 (drpRDY[2]), // output wire gt4_drprdy_out
    .gt4_drpwe_in                   (drpWE[2]),  // input wire gt4_drpwe_in
    //------------------------- Digital Monitor Ports --------------------------
    .gt4_dmonitorout_out            (mgtDmon_a[2]), // output wire [7:0] gt4_dmonitorout_out
    //----------------------------- Loopback Ports -----------------------------
    .gt4_loopback_in                (loopback[2]), // input wire [2:0] gt4_loopback_in
    //---------------------------- Power-Down Ports ----------------------------
    .gt4_rxpd_in                    ({2{sysRxPowerdown[2]}}), // input wire [1:0] gt4_rxpd_in
    .gt4_txpd_in                    ({2{sysTxPowerdown[2]}}), // input wire [1:0] gt4_txpd_in
    //------------------- RX Initialization and Reset Ports --------------------
    .gt4_eyescanreset_in            (1'b0), // input wire gt4_eyescanreset_in
    .gt4_rxuserrdy_in               (1'b1), // input wire gt4_rxuserrdy_in
    //------------------------ RX Margin Analysis Ports ------------------------
    .gt4_eyescandataerror_out       (),     // output wire gt4_eyescandataerror_out
    .gt4_eyescantrigger_in          (1'b0), // input wire gt4_eyescantrigger_in
    //---------------- Receive Ports - FPGA RX Interface Ports -----------------
    .gt4_rxusrclk_in                (mgtRxClks[2]), // input wire gt4_rxusrclk_in
    .gt4_rxusrclk2_in               (mgtRxClks[2]), // input wire gt4_rxusrclk2_in
    //---------------- Receive Ports - FPGA RX interface Ports -----------------
    .gt4_rxdata_out                 (mgtRxData[2]), // output wire [15:0] gt4_rxdata_out
    //---------------- Receive Ports - RX 8B/10B Decoder Ports -----------------
    .gt4_rxdisperr_out              (), // output wire [1:0] gt4_rxdisperr_out
    .gt4_rxnotintable_out           (mgtRxNotInTable[2]), // output wire [1:0] gt4_rxnotintable_out
    //------------------------- Receive Ports - RX AFE -------------------------
    .gt4_gtxrxp_in                  (rxP[2]), // input wire gt4_gtxrxp_in
    //---------------------- Receive Ports - RX AFE Ports ----------------------
    .gt4_gtxrxn_in                  (rxN[2]), // input wire gt4_gtxrxn_in
    //----------------- Receive Ports - RX Buffer Bypass Ports -----------------
    .gt4_rxphmonitor_out            (), // output wire [4:0] gt4_rxphmonitor_out
    .gt4_rxphslipmonitor_out        (), // output wire [4:0] gt4_rxphslipmonitor_out
    //------------------- Receive Ports - RX Equalizer Ports -------------------
    .gt4_rxdfelpmreset_in           (1'b0),  // input wire gt4_rxdfelpmreset_in
    .gt4_rxmonitorout_out           (),      // output wire [6:0] gt4_rxmonitorout_out
    .gt4_rxmonitorsel_in            (2'b01), // input wire [1:0] gt4_rxmonitorsel_in
    //------------- Receive Ports - RX Fabric Output Control Ports -------------
    .gt4_rxoutclk_out               (mgtRxClksUnbuf[2]), // output wire gt4_rxoutclk_out
    .gt4_rxoutclkfabric_out         (),             // output wire gt4_rxoutclkfabric_out
    //----------- Receive Ports - RX Initialization and Reset Ports ------------
    .gt4_gtrxreset_in               (sysRxReset[2]),  // input wire gt4_gtrxreset_in
    .gt4_rxpmareset_in              (pmareset[2]), // input wire gt4_rxpmareset_in
    //-------------------- Receive Ports - RX gearbox ports --------------------
    .gt4_rxslide_in                 (mgtRxSlide[2]), // input wire gt4_rxslide_in
    //----------------- Receive Ports - RX8B/10B Decoder Ports -----------------
    .gt4_rxcharisk_out              (mgtRxDataK[2]), // output wire [1:0] gt4_rxcharisk_out
    //------------ Receive Ports -RX Initialization and Reset Ports ------------
    .gt4_rxresetdone_out            (mgtStatus[2][2]), // output wire gt4_rxresetdone_out
    //------------------- TX Initialization and Reset Ports --------------------
    .gt4_gttxreset_in               (1'b0), // input wire gt4_gttxreset_in
    .gt4_txuserrdy_in               (1'b1), // input wire gt4_txuserrdy_in
    //---------------- Transmit Ports - FPGA TX Interface Ports ----------------
    .gt4_txusrclk_in                (mgtTxClk), // input wire gt4_txusrclk_in
    .gt4_txusrclk2_in               (mgtTxClk), // input wire gt4_txusrclk2_in
    //---------------- Transmit Ports - TX Data Path interface -----------------
    .gt4_txdata_in                  (mgtTxData[2]), // input wire [15:0] gt4_txdata_in
    //-------------- Transmit Ports - TX Driver and OOB signaling --------------
    .gt4_gtxtxn_out                 (txN[2]), // output wire gt4_gtxtxn_out
    .gt4_gtxtxp_out                 (txP[2]), // output wire gt4_gtxtxp_out
    //--------- Transmit Ports - TX Fabric Clock Output Control Ports ----------
    .gt4_txoutclk_out               (), // output wire gt4_txoutclk_out
    .gt4_txoutclkfabric_out         (), // output wire gt4_txoutclkfabric_out
    .gt4_txoutclkpcs_out            (), // output wire gt4_txoutclkpcs_out
    //------------------- Transmit Ports - TX Gearbox Ports --------------------
    .gt4_txcharisk_in               (mgtTxDataIsK[2]), // input wire [1:0] gt4_txcharisk_in
    //----------- Transmit Ports - TX Initialization and Reset Ports -----------
    .gt4_txresetdone_out            (mgtStatus[2][3]), // output wire gt4_txresetdone_out

    //GT5  (X0Y5) -- QSFP1 fibers 1:12
    //____________________________CHANNEL PORTS________________________________
    //-------------------------- Channel - DRP Ports  --------------------------
    .gt5_drpaddr_in                 (drpADDR),   // input wire [8:0] gt5_drpaddr_in
    .gt5_drpclk_in                  (sysClk),    // input wire gt5_drpclk_in
    .gt5_drpdi_in                   (drpDI),     // input wire [15:0] gt5_drpdi_in
    .gt5_drpdo_out                  (drpDO[0]),  // output wire [15:0] gt5_drpdo_out
    .gt5_drpen_in                   (drpEN[0]),  // input wire gt5_drpen_in
    .gt5_drprdy_out                 (drpRDY[0]), // output wire gt5_drprdy_out
    .gt5_drpwe_in                   (drpWE[0]),  // input wire gt5_drpwe_in
    //------------------------- Digital Monitor Ports --------------------------
    .gt5_dmonitorout_out            (mgtDmon_a[0]), // output wire [7:0] gt5_dmonitorout_out
    //----------------------------- Loopback Ports -----------------------------
    .gt5_loopback_in                (loopback[0]), // input wire [2:0] gt5_loopback_in
    //---------------------------- Power-Down Ports ----------------------------
    .gt5_rxpd_in                    ({2{sysRxPowerdown[0]}}), // input wire [1:0] gt5_rxpd_in
    .gt5_txpd_in                    ({2{sysTxPowerdown[0]}}), // input wire [1:0] gt5_txpd_in
    //------------------- RX Initialization and Reset Ports --------------------
    .gt5_eyescanreset_in            (1'b0), // input wire gt5_eyescanreset_in
    .gt5_rxuserrdy_in               (1'b1), // input wire gt5_rxuserrdy_in
    //------------------------ RX Margin Analysis Ports ------------------------
    .gt5_eyescandataerror_out       (),     // output wire gt5_eyescandataerror_out
    .gt5_eyescantrigger_in          (1'b0), // input wire gt5_eyescantrigger_in
    //---------------- Receive Ports - FPGA RX Interface Ports -----------------
    .gt5_rxusrclk_in                (mgtRxClks[0]), // input wire gt5_rxusrclk_in
    .gt5_rxusrclk2_in               (mgtRxClks[0]), // input wire gt5_rxusrclk2_in

    //---------------- Receive Ports - FPGA RX interface Ports -----------------
    .gt5_rxdata_out                 (mgtRxData[0]), // output wire [15:0] gt5_rxdata_out
    //---------------- Receive Ports - RX 8B/10B Decoder Ports -----------------
    .gt5_rxdisperr_out              (), // output wire [1:0] gt5_rxdisperr_out
    .gt5_rxnotintable_out           (mgtRxNotInTable[0]), // output wire [1:0] gt5_rxnotintable_out
    //------------------------- Receive Ports - RX AFE -------------------------
    .gt5_gtxrxp_in                  (rxP[0]), // input wire gt5_gtxrxp_in
    //---------------------- Receive Ports - RX AFE Ports ----------------------
    .gt5_gtxrxn_in                  (rxN[0]), // input wire gt5_gtxrxn_in
    //----------------- Receive Ports - RX Buffer Bypass Ports -----------------
    .gt5_rxphmonitor_out            (), // output wire [4:0] gt5_rxphmonitor_out
    .gt5_rxphslipmonitor_out        (), // output wire [4:0] gt5_rxphslipmonitor_out
    //------------------- Receive Ports - RX Equalizer Ports -------------------
    .gt5_rxdfelpmreset_in           (1'b0),  // input wire gt5_rxdfelpmreset_in
    .gt5_rxmonitorout_out           (),      // output wire [6:0] gt5_rxmonitorout_out
    .gt5_rxmonitorsel_in            (2'b01), // input wire [1:0] gt5_rxmonitorsel_in
    //------------- Receive Ports - RX Fabric Output Control Ports -------------
    .gt5_rxoutclk_out               (mgtRxClksUnbuf[0]), // output wire gt5_rxoutclk_out
    .gt5_rxoutclkfabric_out         (),             // output wire gt5_rxoutclkfabric_out
    //----------- Receive Ports - RX Initialization and Reset Ports ------------
    .gt5_gtrxreset_in               (sysRxReset[0]),  // input wire gt5_gtrxreset_in
    .gt5_rxpmareset_in              (pmareset[0]), // input wire gt5_rxpmareset_in
    //-------------------- Receive Ports - RX gearbox ports --------------------
    .gt5_rxslide_in                 (mgtRxSlide[0]), // input wire gt5_rxslide_in
    //----------------- Receive Ports - RX8B/10B Decoder Ports -----------------
    .gt5_rxcharisk_out              (mgtRxDataK[0]), // output wire [1:0] gt5_rxcharisk_out
    //------------ Receive Ports -RX Initialization and Reset Ports ------------
    .gt5_rxresetdone_out            (mgtStatus[0][2]), // output wire gt5_rxresetdone_out
    //------------------- TX Initialization and Reset Ports --------------------
    .gt5_gttxreset_in               (1'b0), // input wire gt5_gttxreset_in
    .gt5_txuserrdy_in               (1'b1), // input wire gt5_txuserrdy_in
    //---------------- Transmit Ports - FPGA TX Interface Ports ----------------
    .gt5_txusrclk_in                (mgtTxClk), // input wire gt5_txusrclk_in
    .gt5_txusrclk2_in               (mgtTxClk), // input wire gt5_txusrclk2_in
    //---------------- Transmit Ports - TX Data Path interface -----------------
    .gt5_txdata_in                  (mgtTxData[0]), // input wire [15:0] gt5_txdata_in
    //-------------- Transmit Ports - TX Driver and OOB signaling --------------
    .gt5_gtxtxn_out                 (txN[0]), // output wire gt5_gtxtxn_out
    .gt5_gtxtxp_out                 (txP[0]), // output wire gt5_gtxtxp_out
    //--------- Transmit Ports - TX Fabric Clock Output Control Ports ----------
    .gt5_txoutclk_out               (), // output wire gt5_txoutclk_out
    .gt5_txoutclkfabric_out         (), // output wire gt5_txoutclkfabric_out
    .gt5_txoutclkpcs_out            (), // output wire gt5_txoutclkpcs_out
    //------------------- Transmit Ports - TX Gearbox Ports --------------------
    .gt5_txcharisk_in               (mgtTxDataIsK[0]), // input wire [1:0] gt5_txcharisk_in
    //----------- Transmit Ports - TX Initialization and Reset Ports -----------
    .gt5_txresetdone_out            (mgtStatus[0][3]), // output wire gt5_txresetdone_out

    //GT6  (X0Y6) -- QSFP1 fibers 2:11
    //____________________________CHANNEL PORTS________________________________
    //-------------------------- Channel - DRP Ports  --------------------------
    .gt6_drpaddr_in                 (drpADDR),   // input wire [8:0] gt6_drpaddr_in
    .gt6_drpclk_in                  (sysClk),    // input wire gt6_drpclk_in
    .gt6_drpdi_in                   (drpDI),     // input wire [15:0] gt6_drpdi_in
    .gt6_drpdo_out                  (drpDO[1]),  // output wire [15:0] gt6_drpdo_out
    .gt6_drpen_in                   (drpEN[1]),  // input wire gt6_drpen_in
    .gt6_drprdy_out                 (drpRDY[1]), // output wire gt6_drprdy_out
    .gt6_drpwe_in                   (drpWE[1]),  // input wire gt6_drpwe_in
    //------------------------- Digital Monitor Ports --------------------------
    .gt6_dmonitorout_out            (mgtDmon_a[1]), // output wire [7:0] gt6_dmonitorout_out
    //----------------------------- Loopback Ports -----------------------------
    .gt6_loopback_in                (loopback[1]), // input wire [2:0] gt6_loopback_in
    //---------------------------- Power-Down Ports ----------------------------
    .gt6_rxpd_in                    ({2{sysRxPowerdown[1]}}), // input wire [1:0] gt6_rxpd_in
    .gt6_txpd_in                    ({2{sysTxPowerdown[1]}}), // input wire [1:0] gt6_txpd_in
    //------------------- RX Initialization and Reset Ports --------------------
    .gt6_eyescanreset_in            (1'b0), // input wire gt6_eyescanreset_in
    .gt6_rxuserrdy_in               (1'b1), // input wire gt6_rxuserrdy_in
    //------------------------ RX Margin Analysis Ports ------------------------
    .gt6_eyescandataerror_out       (),     // output wire gt6_eyescandataerror_out
    .gt6_eyescantrigger_in          (1'b0), // input wire gt6_eyescantrigger_in
    //---------------- Receive Ports - FPGA RX Interface Ports -----------------
    .gt6_rxusrclk_in                (mgtRxClks[1]), // input wire gt6_rxusrclk_in
    .gt6_rxusrclk2_in               (mgtRxClks[1]), // input wire gt6_rxusrclk2_in
    //---------------- Receive Ports - FPGA RX interface Ports -----------------
    .gt6_rxdata_out                 (mgtRxData[1]), // output wire [15:0] gt6_rxdata_out
    //---------------- Receive Ports - RX 8B/10B Decoder Ports -----------------
    .gt6_rxdisperr_out              (), // output wire [1:0] gt6_rxdisperr_out
    .gt6_rxnotintable_out           (mgtRxNotInTable[1]), // output wire [1:0] gt6_rxnotintable_out
    //------------------------- Receive Ports - RX AFE -------------------------
    .gt6_gtxrxp_in                  (rxP[1]), // input wire gt6_gtxrxp_in
    //---------------------- Receive Ports - RX AFE Ports ----------------------
    .gt6_gtxrxn_in                  (rxN[1]), // input wire gt6_gtxrxn_in
    //----------------- Receive Ports - RX Buffer Bypass Ports -----------------
    .gt6_rxphmonitor_out            (), // output wire [4:0] gt6_rxphmonitor_out
    .gt6_rxphslipmonitor_out        (), // output wire [4:0] gt6_rxphslipmonitor_out
    //------------------- Receive Ports - RX Equalizer Ports -------------------
    .gt6_rxdfelpmreset_in           (1'b0),  // input wire gt6_rxdfelpmreset_in
    .gt6_rxmonitorout_out           (),      // output wire [6:0] gt6_rxmonitorout_out
    .gt6_rxmonitorsel_in            (2'b01), // input wire [1:0] gt6_rxmonitorsel_in
    //------------- Receive Ports - RX Fabric Output Control Ports -------------
    .gt6_rxoutclk_out               (mgtRxClksUnbuf[1]), // output wire gt6_rxoutclk_out
    .gt6_rxoutclkfabric_out         (),             // output wire gt6_rxoutclkfabric_out
    //----------- Receive Ports - RX Initialization and Reset Ports ------------
    .gt6_gtrxreset_in               (sysRxReset[1]),  // input wire gt6_gtrxreset_in
    .gt6_rxpmareset_in              (pmareset[1]), // input wire gt6_rxpmareset_in
    //-------------------- Receive Ports - RX gearbox ports --------------------
    .gt6_rxslide_in                 (mgtRxSlide[1]), // input wire gt6_rxslide_in
    //----------------- Receive Ports - RX8B/10B Decoder Ports -----------------
    .gt6_rxcharisk_out              (mgtRxDataK[1]), // output wire [1:0] gt6_rxcharisk_out
    //------------ Receive Ports -RX Initialization and Reset Ports ------------
    .gt6_rxresetdone_out            (mgtStatus[1][2]), // output wire gt6_rxresetdone_out
    //------------------- TX Initialization and Reset Ports --------------------
    .gt6_gttxreset_in               (1'b0), // input wire gt6_gttxreset_in
    .gt6_txuserrdy_in               (1'b1), // input wire gt6_txuserrdy_in
    //---------------- Transmit Ports - FPGA TX Interface Ports ----------------
    .gt6_txusrclk_in                (mgtTxClk), // input wire gt6_txusrclk_in
    .gt6_txusrclk2_in               (mgtTxClk), // input wire gt6_txusrclk2_in
    //---------------- Transmit Ports - TX Data Path interface -----------------
    .gt6_txdata_in                  (mgtTxData[1]), // input wire [15:0] gt6_txdata_in
    //-------------- Transmit Ports - TX Driver and OOB signaling --------------
    .gt6_gtxtxn_out                 (txN[1]), // output wire gt6_gtxtxn_out
    .gt6_gtxtxp_out                 (txP[1]), // output wire gt6_gtxtxp_out
    //--------- Transmit Ports - TX Fabric Clock Output Control Ports ----------
    .gt6_txoutclk_out               (), // output wire gt6_txoutclk_out
    .gt6_txoutclkfabric_out         (), // output wire gt6_txoutclkfabric_out
    .gt6_txoutclkpcs_out            (), // output wire gt6_txoutclkpcs_out
    //------------------- Transmit Ports - TX Gearbox Ports --------------------
    .gt6_txcharisk_in               (mgtTxDataIsK[1]), // input wire [1:0] gt6_txcharisk_in
    //----------- Transmit Ports - TX Initialization and Reset Ports -----------
    .gt6_txresetdone_out            (mgtStatus[1][3]), // output wire gt6_txresetdone_out

    //GT7  (X0Y7) -- QSFP1 fibers 4:9
    //____________________________CHANNEL PORTS________________________________
    //-------------------------- Channel - DRP Ports  --------------------------
    .gt7_drpaddr_in                 (drpADDR),   // input wire [8:0] gt7_drpaddr_in
    .gt7_drpclk_in                  (sysClk),    // input wire gt7_drpclk_in
    .gt7_drpdi_in                   (drpDI),     // input wire [15:0] gt7_drpdi_in
    .gt7_drpdo_out                  (drpDO[3]),  // output wire [15:0] gt7_drpdo_out
    .gt7_drpen_in                   (drpEN[3]),  // input wire gt7_drpen_in
    .gt7_drprdy_out                 (drpRDY[3]), // output wire gt7_drprdy_out
    .gt7_drpwe_in                   (drpWE[3]),  // input wire gt7_drpwe_in
    //------------------------- Digital Monitor Ports --------------------------
    .gt7_dmonitorout_out            (mgtDmon_a[3]), // output wire [7:0] gt7_dmonitorout_out
    //----------------------------- Loopback Ports -----------------------------
    .gt7_loopback_in                (loopback[3]), // input wire [2:0] gt7_loopback_in
    //---------------------------- Power-Down Ports ----------------------------
    .gt7_rxpd_in                    ({2{sysRxPowerdown[3]}}), // input wire [1:0] gt7_rxpd_in
    .gt7_txpd_in                    ({2{sysTxPowerdown[3]}}), // input wire [1:0] gt7_txpd_in
    //------------------- RX Initialization and Reset Ports --------------------
    .gt7_eyescanreset_in            (1'b0), // input wire gt7_eyescanreset_in
    .gt7_rxuserrdy_in               (1'b1), // input wire gt7_rxuserrdy_in
    //------------------------ RX Margin Analysis Ports ------------------------
    .gt7_eyescandataerror_out       (),     // output wire gt7_eyescandataerror_out
    .gt7_eyescantrigger_in          (1'b0), // input wire gt7_eyescantrigger_in
    //---------------- Receive Ports - FPGA RX Interface Ports -----------------
    .gt7_rxusrclk_in                (mgtRxClks[3]), // input wire gt7_rxusrclk_in
    .gt7_rxusrclk2_in               (mgtRxClks[3]), // input wire gt7_rxusrclk2_in
    //---------------- Receive Ports - FPGA RX interface Ports -----------------
    .gt7_rxdata_out                 (mgtRxData[3]), // output wire [15:0] gt7_rxdata_out
    //---------------- Receive Ports - RX 8B/10B Decoder Ports -----------------
    .gt7_rxdisperr_out              (), // output wire [1:0] gt7_rxdisperr_out
    .gt7_rxnotintable_out           (mgtRxNotInTable[3]), // output wire [1:0] gt7_rxnotintable_out
    //------------------------- Receive Ports - RX AFE -------------------------
    .gt7_gtxrxp_in                  (rxP[3]), // input wire gt7_gtxrxp_in
    //---------------------- Receive Ports - RX AFE Ports ----------------------
    .gt7_gtxrxn_in                  (rxN[3]), // input wire gt7_gtxrxn_in
    //----------------- Receive Ports - RX Buffer Bypass Ports -----------------
    .gt7_rxphmonitor_out            (), // output wire [4:0] gt7_rxphmonitor_out
    .gt7_rxphslipmonitor_out        (), // output wire [4:0] gt7_rxphslipmonitor_out
    //------------------- Receive Ports - RX Equalizer Ports -------------------
    .gt7_rxdfelpmreset_in           (1'b0),  // input wire gt7_rxdfelpmreset_in
    .gt7_rxmonitorout_out           (),      // output wire [6:0] gt7_rxmonitorout_out
    .gt7_rxmonitorsel_in            (2'b01), // input wire [1:0] gt7_rxmonitorsel_in
    //------------- Receive Ports - RX Fabric Output Control Ports -------------
    .gt7_rxoutclk_out               (mgtRxClksUnbuf[3]), // output wire gt7_rxoutclk_out
    .gt7_rxoutclkfabric_out         (),             // output wire gt7_rxoutclkfabric_out
    //----------- Receive Ports - RX Initialization and Reset Ports ------------
    .gt7_gtrxreset_in               (sysRxReset[3]),  // input wire gt7_gtrxreset_in
    .gt7_rxpmareset_in              (pmareset[3]), // input wire gt7_rxpmareset_in
    //-------------------- Receive Ports - RX gearbox ports --------------------
    .gt7_rxslide_in                 (mgtRxSlide[3]), // input wire gt7_rxslide_in
    //----------------- Receive Ports - RX8B/10B Decoder Ports -----------------
    .gt7_rxcharisk_out              (mgtRxDataK[3]), // output wire [1:0] gt7_rxcharisk_out
    //------------ Receive Ports -RX Initialization and Reset Ports ------------
    .gt7_rxresetdone_out            (mgtStatus[3][2]), // output wire gt7_rxresetdone_out
    //------------------- TX Initialization and Reset Ports --------------------
    .gt7_gttxreset_in               (1'b0), // input wire gt7_gttxreset_in
    .gt7_txuserrdy_in               (1'b1), // input wire gt7_txuserrdy_in
    //---------------- Transmit Ports - FPGA TX Interface Ports ----------------
    .gt7_txusrclk_in                (mgtTxClk), // input wire gt7_txusrclk_in
    .gt7_txusrclk2_in               (mgtTxClk), // input wire gt7_txusrclk2_in
    //---------------- Transmit Ports - TX Data Path interface -----------------
    .gt7_txdata_in                  (mgtTxData[3]), // input wire [15:0] gt7_txdata_in
    //-------------- Transmit Ports - TX Driver and OOB signaling --------------
    .gt7_gtxtxn_out                 (txN[3]), // output wire gt7_gtxtxn_out
    .gt7_gtxtxp_out                 (txP[3]), // output wire gt7_gtxtxp_out
    //--------- Transmit Ports - TX Fabric Clock Output Control Ports ----------
    .gt7_txoutclk_out               (), // output wire gt7_txoutclk_out
    .gt7_txoutclkfabric_out         (), // output wire gt7_txoutclkfabric_out
    .gt7_txoutclkpcs_out            (), // output wire gt7_txoutclkpcs_out
    //------------------- Transmit Ports - TX Gearbox Ports --------------------
    .gt7_txcharisk_in               (mgtTxDataIsK[3]), // input wire [1:0] gt7_txcharisk_in
    //----------- Transmit Ports - TX Initialization and Reset Ports -----------
    .gt7_txresetdone_out            (mgtStatus[3][3]), // output wire gt7_txresetdone_out

    //____________________________COMMON PORTS________________________________
    .gt0_qplloutclk_in(gt0_qplloutclk_in),         // input wire gt0_qplloutclk_in
    .gt0_qplloutrefclk_in(gt0_qplloutrefclk_in),   // input wire gt0_qplloutrefclk_in
    .gt1_qplloutclk_in(gt1_qplloutclk_in),         // input wire gt1_qplloutclk_in
    .gt1_qplloutrefclk_in(gt1_qplloutrefclk_in),   // input wire gt1_qplloutrefclk_in

    .gt0_gtrefclk0_in(gtRefClk),
    .gt1_gtrefclk0_in(gtRefClk),
    .gt2_gtrefclk0_in(gtRefClk),
    .gt3_gtrefclk0_in(gtRefClk),
    .gt4_gtrefclk0_in(gtRefClk),
    .gt5_gtrefclk0_in(gtRefClk),
    .gt6_gtrefclk0_in(gtRefClk),
    .gt7_gtrefclk0_in(gtRefClk),

    .gt0_gtrefclk1_in(1'b0),
    .gt1_gtrefclk1_in(1'b0),
    .gt2_gtrefclk1_in(1'b0),
    .gt3_gtrefclk1_in(1'b0),
    .gt4_gtrefclk1_in(1'b0),
    .gt5_gtrefclk1_in(1'b0),
    .gt6_gtrefclk1_in(1'b0),
    .gt7_gtrefclk1_in(1'b0),

    .gt0_cplllock_out(mgtStatus[6][4]),
    .gt0_cpllreset_in(1'b0),
    .gt0_cplllockdetclk_in(sysClk),
    .gt0_cpllfbclklost_out(mgtStatus[6][5]),

    .gt1_cplllock_out(mgtStatus[4][4]),
    .gt1_cpllreset_in(1'b0),
    .gt1_cplllockdetclk_in(sysClk),
    .gt1_cpllfbclklost_out(mgtStatus[4][5]),

    .gt2_cplllock_out(mgtStatus[5][4]),
    .gt2_cpllreset_in(1'b0),
    .gt2_cplllockdetclk_in(sysClk),
    .gt2_cpllfbclklost_out(mgtStatus[5][5]),

    .gt3_cplllock_out(mgtStatus[7][4]),
    .gt3_cpllreset_in(1'b0),
    .gt3_cplllockdetclk_in(sysClk),
    .gt3_cpllfbclklost_out(mgtStatus[7][5]),

    .gt4_cplllock_out(mgtStatus[2][4]),
    .gt4_cpllreset_in(1'b0),
    .gt4_cplllockdetclk_in(sysClk),
    .gt4_cpllfbclklost_out(mgtStatus[2][5]),

    .gt5_cplllock_out(mgtStatus[0][4]),
    .gt5_cpllreset_in(1'b0),
    .gt5_cplllockdetclk_in(sysClk),
    .gt5_cpllfbclklost_out(mgtStatus[0][5]),

    .gt6_cplllock_out(mgtStatus[1][4]),
    .gt6_cpllreset_in(1'b0),
    .gt6_cplllockdetclk_in(sysClk),
    .gt6_cpllfbclklost_out(mgtStatus[1][5]),

    .gt7_cplllock_out(mgtStatus[3][4]),
    .gt7_cpllreset_in(1'b0),
    .gt7_cplllockdetclk_in(sysClk),
    .gt7_cpllfbclklost_out(mgtStatus[3][5])
);

endmodule

/*
 * Require a number of valid commas to declare link 'up'.
 */
module mgtLinkStatus #(
    parameter MGT_DATA_WIDTH   = -1,
    parameter MGT_CTYPE_WIDTH  = -1,
    parameter COMMA_ALIGN_BYTE = -1,
    parameter DEBUG            = "false"
    ) (
    input  wire                                            clk,
    input  wire                                            reset,
    (*MARK_DEBUG=DEBUG*) input  wire  [MGT_DATA_WIDTH-1:0] mgtData,
    (*MARK_DEBUG=DEBUG*) input  wire [MGT_CTYPE_WIDTH-1:0] mgtDataIsK,
    (*MARK_DEBUG=DEBUG*) input  wire [MGT_CTYPE_WIDTH-1:0] mgtRxNotInTable,
    (*MARK_DEBUG=DEBUG*) output reg   [MGT_DATA_WIDTH-1:0] rxChars,
    (*MARK_DEBUG=DEBUG*) output reg  [MGT_CTYPE_WIDTH-1:0] rxCharIsK,
    (*MARK_DEBUG=DEBUG*) output wire                       rxLinkUp);

if ((COMMA_ALIGN_BYTE < 0) || (COMMA_ALIGN_BYTE >= MGT_DATA_WIDTH)) begin
   Invalid_COMMA_ALIGN_BYTE();
end

localparam COMMAS_REQUIRED = 20;
localparam COMMA_COUNTER_LOAD = COMMAS_REQUIRED - 1;
localparam COMMA_COUNTER_WIDTH = $clog2(COMMAS_REQUIRED + 1) + 1;
(*MARK_DEBUG=DEBUG*) reg [COMMA_COUNTER_WIDTH-1:0] commasNeeded =
                                                             COMMA_COUNTER_LOAD;
assign rxLinkUp = commasNeeded[COMMA_COUNTER_WIDTH-1];

localparam EVCODE_K28_5 = 8'hBC;

always @(posedge clk or posedge reset) begin
    if (reset) begin
        commasNeeded <= COMMA_COUNTER_LOAD;
        rxChars <= 0;
        rxCharIsK <= 0;
    end
    else begin
        if (rxLinkUp && (mgtRxNotInTable == 0)) begin
            rxChars <= mgtData;
            rxCharIsK <= mgtDataIsK;
        end
        else begin
            rxChars <= 0;
            rxCharIsK <= 0;
        end
        if (mgtRxNotInTable != 0) begin
            commasNeeded <= COMMA_COUNTER_LOAD;
        end
        else if (!rxLinkUp) begin
            if (mgtDataIsK[COMMA_ALIGN_BYTE]
             && (mgtData[COMMA_ALIGN_BYTE*8+:8] == EVCODE_K28_5)) begin
                commasNeeded <= commasNeeded - 1;
            end
        end
    end
end
endmodule
`default_nettype wire
