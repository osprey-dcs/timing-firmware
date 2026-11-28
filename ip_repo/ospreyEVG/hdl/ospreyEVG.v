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
 * Wrapper around tinyEVG event generator
 *
 * From Axi-Lite example without additional cycle of read latency
 *        (RVALID && RREADY) is the read strobe.
 *
 * Based on the excellent tutorials by Dan Gisselquist.
 *                              https://zipcpu.com/blog/2020/03/08/easyaxil.html
 *
 * Nets with names beginning with 's_' or 'sys'
 * are in the system (AXI) clock domain.
 */

`default_nettype none
`timescale  1 ns / 1 ns

module ospreyEVG_v1_0 #(
    ////////////////////// Application-specific Parameters ///////////////////
    parameter EVGCLK_FREQUENCY   = 125000000,
    parameter TIMER_COUNT        = 2,
    parameter SEQRAM_ADDR_WIDTH  = 11,
    parameter SEQRAM_BANK_COUNT  = 2,
    parameter RX_COUNT           = 1,
    parameter INPUT_COUNT        = 16,
    parameter DBUF_COUNT         = 1,
    parameter DBUF_CAPACITY      = 2048,
    parameter DEBUG_DBUF         = "false",
    parameter DEBUG              = "false",
    ////////////////////// AXI-Lite Boilerplate Parameters ///////////////////
    parameter C_S_AXI_FREQ_HZ    = 100000000,
    parameter C_S_AXI_ADDR_WIDTH = 16,
    parameter C_S_AXI_DATA_WIDTH = 32
    ) (
    ////////////////////// Application-specific Ports ///////////////////
    input  wire                     evgClk,
    input  wire                     ppsMarker_a,
    input  wire   [INPUT_COUNT-1:0] hwInputs_a,
    output wire              [15:0] evgTxChars,
    output wire               [1:0] evgTxCharIsK,
    input  wire                     sampleClk,
    input  wire                     sampleClkX4,
    input  wire      [RX_COUNT-1:0] evgRxClks,
    input  wire [(RX_COUNT*16)-1:0] evgRxChars,
    input  wire  [(RX_COUNT*2)-1:0] evgRxCharIsK,

    ////////////////////// AXI-Lite Boilerplate Ports ///////////////////
    input  wire                          s_axi_aclk,
    input  wire                          s_axi_aresetn,

    input  wire                          s_axi_arvalid,
    output reg                           s_axi_arready = 1,
    input  wire                    [2:0] s_axi_arprot,
    input  wire [C_S_AXI_ADDR_WIDTH-1:0] s_axi_araddr,
    output wire [C_S_AXI_DATA_WIDTH-1:0] s_axi_rdata,
    output reg                           s_axi_rvalid = 0,
    input  wire                          s_axi_rready,
    output wire                    [1:0] s_axi_rresp,

    input  wire                          s_axi_awvalid,
    output wire                          s_axi_awready,
    input  wire                    [2:0] s_axi_awprot,
    input  wire [C_S_AXI_ADDR_WIDTH-1:0] s_axi_awaddr,
    input  wire                          s_axi_wvalid,
    output reg                           s_axi_wready = 0,
    input  wire                    [3:0] s_axi_wstrb,
    input  wire [C_S_AXI_DATA_WIDTH-1:0] s_axi_wdata,
    output reg                           s_axi_bvalid = 0,
    input  wire                          s_axi_bready,
    output wire                    [1:0] s_axi_bresp);

/*
 * Static outputs -- success always
 */
assign s_axi_rresp = 2'b00;
assign s_axi_bresp = 2'b00;

/*
 * Read side
 */
always @(posedge s_axi_aclk)
begin
    if (!s_axi_aresetn) begin
        s_axi_arready <= 1;
        s_axi_rvalid <= 0;
    end
    else if (s_axi_arvalid && s_axi_arready) begin
        s_axi_rvalid <= 1;
        s_axi_arready <= 0;
    end
    else if (s_axi_rready) begin
        s_axi_rvalid <= 0;
        s_axi_arready <= 1;
    end
end

/*
 * AXI write operation state machine
 * Up to 3 EVG clocks are required to pick up values from system clock domain.
 * Fast AXI masters might start a new transaction within this time, so we
 * can't simply latch s_axi_wdata and use the standard, simple, AXI write
 * transaction code.  Instead we add wait states to ensure that the EVG clock
 * code has picked up s_axi_wdata before allowing the transaction to proceed.
 */

// Scale values to avoid 32-bit overflow with high clock speeds.
// Simulate the $ceil() function missing on some Verilogs.
localparam WRITE_WAIT_STATE_COUNT = ((((3 * (C_S_AXI_FREQ_HZ/1000)) +
                   (EVGCLK_FREQUENCY/1000) - 1)) / (EVGCLK_FREQUENCY/1000)) - 2;
localparam WRITE_WAIT_STATE_COUNTER_LOAD = WRITE_WAIT_STATE_COUNT - 1;
localparam WRITE_WAIT_STATE_COUNTER_WIDTH = ((WRITE_WAIT_STATE_COUNTER_LOAD<0) ?
                               1 : $clog2(WRITE_WAIT_STATE_COUNTER_LOAD+1)) + 1;
reg [WRITE_WAIT_STATE_COUNTER_WIDTH-1:0] writeWaitStateCounter;
wire writeWaitStateCounterDone =
                        writeWaitStateCounter[WRITE_WAIT_STATE_COUNTER_WIDTH-1];
reg writeTransactionActive = 0;

assign s_axi_awready = s_axi_wready;
wire sysWriteStrobe = s_axi_awvalid && s_axi_wvalid && !writeTransactionActive;

always @(posedge s_axi_aclk)
begin
    if (!s_axi_aresetn) begin
        s_axi_wready <= 0;
        s_axi_bvalid <= 0;
    end
    else if (writeTransactionActive) begin
        if (s_axi_bvalid) begin
            if (s_axi_bready) begin
                s_axi_bvalid <= 0;
                writeTransactionActive <= 0;
            end
        end
        else if (s_axi_wready) begin
            s_axi_wready <= 0;
            s_axi_bvalid <= 1;
        end
        else if (writeWaitStateCounterDone) begin
            s_axi_wready <= 1;
        end
        else begin
            writeWaitStateCounter <= writeWaitStateCounter - 1;
        end
    end
    else begin
        writeWaitStateCounter <= WRITE_WAIT_STATE_COUNTER_LOAD;
        if (s_axi_awvalid && s_axi_wvalid) begin
            writeTransactionActive <= 1;
        end
    end
end
//////////////////////// End of AXI-Lite Boilerplate ////////////////////////

//////////////////////////////////////////////////////////////////////////////
localparam DBUS_BITS     = 8;
localparam DBUS_WIDTH = $clog2(DBUS_BITS);
localparam INPUTSEL_WIDTH = $clog2(INPUT_COUNT+1);

localparam EVGCLK_FREQUENCY_MAX = 150000000;

/*
 * Sanity checks
 */
if ((TIMER_COUNT < 2) || (TIMER_COUNT > 8)) begin
    error_TIMER_COUNT_OUT_OF_RANGE();
end
if ((INPUT_COUNT < 2) || (INPUT_COUNT > 16)) begin
    error_INPUT_COUNT_OUT_OF_RANGE();
end
if ((SEQRAM_BANK_COUNT < 2) || (SEQRAM_BANK_COUNT > 8)) begin
    error_SEQRAM_BANK_COUNT_OUT_OF_RANGE();
end
if ((SEQRAM_ADDR_WIDTH < 8) || (SEQRAM_ADDR_WIDTH > 12)) begin
    error_SEQRAM_ADDR_WIDTH_OUT_OF_RANGE();
end
if (EVGCLK_FREQUENCY > EVGCLK_FREQUENCY_MAX) begin
    error_EVGCLK_FREQUENCY_OUT_OF_RANGE();
end
// see DBUF_OFFSET in ospreyEVG.c
if (C_S_AXI_ADDR_WIDTH != 16) begin
    error_AXI_S_ADDR_WIDTH();
end
if (C_S_AXI_ADDR_WIDTH <= (2 * $clog2(DBUF_COUNT) * $clog2(DBUF_CAPACITY))) begin
    error_AXI_S_ADDR_WIDTH();
end

/*
 * One for table-driven event (highest-priority), one for each
 * timer-driven event, two for each hardware trigger (rising/falling),
 * one for software-driven event (lowest-priority).
 */
localparam EVCHAIN_LENGTH = 1 + TIMER_COUNT + (2 * INPUT_COUNT) + 1;
genvar i, j;

//
// AXI component (system clock domain)
//

// Parse addresses
localparam REGSEL_WIDTH = 6;
wire [REGSEL_WIDTH-1:0] s_wRegIndex = s_axi_awaddr[2+:REGSEL_WIDTH];
wire [REGSEL_WIDTH-1:0] s_rRegIndex = s_axi_araddr[2+:REGSEL_WIDTH];
localparam [REGSEL_WIDTH-1:0]
    REG_IDX_CSR               = 4'd0,
    REG_IDX_CONFIG            = 4'd1,
    REG_IDX_DBUF              = 4'd2,
    REG_IDX_SECONDS           = 4'd3,
    REG_IDX_HEARTBEAT_DIVISOR = 4'd4,
    REG_IDX_HW_TRIGGER_CONFIG = 4'd5,
    REG_IDX_SW_EVENT          = 4'd6,
    REG_IDX_SEQ_ADDR_CODE     = 4'd7,
    REG_IDX_SEQ_GAP           = 4'd8,
    REG_IDX_SEQ_COUNT         = 4'd9,
    REG_IDX_DBUS_MAP          = 4'd10,
    REG_IDX_TIMER_CSR         = 4'd11,
    REG_IDX_LATENCY_CSR       = 4'd12,
    REG_IDX_HW_TRIGGER_COUNT  = 4'd13,
    REG_IDX_PPS_MONITOR       = 4'd14,
    REG_IDX_TIMER_EVENT_BASE  = 6'b010000,
    REG_IDX_TIMER_EVENT_MASK  = 6'b010zzz,
    REG_IDX_TIMER_DIV_BASE    = 6'b011000,
    REG_IDX_TIMER_DIV_MASK    = 6'b011zzz,
    REG_IDX_TIMER_COUNT_BASE  = 6'b100000,
    REG_IDX_TIMER_COUNT_MASK  = 6'b100zzz;

reg sysSetSecondsToggle = 0;
reg [31:0] sysPosixSeconds;

reg sysSetHeartbeatDivisorToggle = 0;

if ((TIMER_COUNT < 2) || (TIMER_COUNT > 8)) begin
    Invalid_TIMER_COUNT();
end
reg sysTimerControlToggle = 0;
reg [TIMER_COUNT-1:0] sysTimerCodeToggle = 0, sysTimerInitValToggle = 0;
localparam TIMERSEL_WIDTH = $clog2(TIMER_COUNT);
wire [TIMERSEL_WIDTH-1:0] timerSelW = s_axi_awaddr[2+:TIMERSEL_WIDTH];
wire [TIMERSEL_WIDTH-1:0] timerSelR = s_axi_araddr[2+:TIMERSEL_WIDTH];
wire [(2*TIMER_COUNT)-1:0] timerStatus;
wire [31:0] timerInitial [0:TIMER_COUNT-1];

reg [(2*INPUT_COUNT)-1:0] sysHwUpdateToggle = 0;
localparam HWSEL_WIDTH = $clog2(2*INPUT_COUNT);
wire [HWSEL_WIDTH-1:0] hwSel = s_axi_wdata[8+:HWSEL_WIDTH];
reg  [HWSEL_WIDTH-1:0] hwSel_l = 0;
(*ASYNC_REG="true"*) // crosses from evgClk to s_axi_aclk
wire [7:0] hwTrigCount [0:INPUT_COUNT-1];

reg sysSwTriggerToggle = 0;
reg sysDbusMapUpdateToggle = 0;
reg [DBUS_WIDTH-1:0] dbusMapReadMux = 0;
reg [INPUTSEL_WIDTH-1:0] dbusMap [0:DBUS_BITS-1];
for(i=0 ; i < DBUS_BITS ; i = i + 1) begin : dbusMapInit
initial
    dbusMap[i] = 0;
end

// Distributed Buffer
integer wSel;
localparam DBUF_TINY_EVG_ADDR_WIDTH = $clog2(DBUF_CAPACITY);
localparam DBUF_ADDR_WIDTH = $clog2(DBUF_COUNT) + DBUF_TINY_EVG_ADDR_WIDTH - 2;
(*RAM_STYLE="BLOCK"*) reg [31:0] dbufRam [0:(1<<DBUF_ADDR_WIDTH)-1];
reg [31:0] dbufRamQ;
wire dbufWriteSel = s_axi_awaddr[C_S_AXI_ADDR_WIDTH-1];
wire [DBUF_ADDR_WIDTH-1:0] dbufAddr = s_axi_awvalid ?
                                         s_axi_awaddr[2+:DBUF_ADDR_WIDTH] :
                                     (s_axi_arvalid ?
                                         s_axi_araddr[2+:DBUF_ADDR_WIDTH] : 0);
wire dbufReadSel = s_axi_araddr[C_S_AXI_ADDR_WIDTH-1];
localparam DBUF_BANK_SEL_WIDTH = (DBUF_COUNT < 2) ? 1 : $clog2(DBUF_COUNT);
wire [DBUF_BANK_SEL_WIDTH-1:0] dbufBank = s_axi_wdata[16+:DBUF_BANK_SEL_WIDTH];
reg [DBUF_TINY_EVG_ADDR_WIDTH-1:0] dbufLastAddresses [0:DBUF_COUNT-1];
reg [DBUF_COUNT-1:0] dbufSendToggles=0, dbufDoneToggles=0, evgDoneToggles=0;
(*ASYNC_REG="true"*) reg [DBUF_COUNT-1:0] dbufDoneToggles_m;

reg [31:0] sysReadData;
reg readDbuf = 0;  
assign s_axi_rdata = readDbuf ? dbufRamQ : sysReadData;

/*
 * Forward references to some EVG clock values.
 * No need for fancy clock-crossing logic since the
 * processor knows that races are possible.
 */
(*MARK_DEBUG=DEBUG*) reg evgSecondsValid = 0;
(*MARK_DEBUG=DEBUG*) reg evgPPStoggle = 0;
(*MARK_DEBUG=DEBUG*) reg [31:0] evgPosixSeconds = 0;
wire [27:0] seqStatus;
wire [31:0] seqAddrCodeRbk, seqGapRbk, latencyStatus;
wire [31:0] seqBankTrigCount;
reg  [(TIMER_COUNT*8)-1:0] timerEventCodes = 0;
wire  [7:0] timerEventCounter [0:TIMER_COUNT-1];

// Configuration
wire [3:0] seqAddrWidth  = SEQRAM_ADDR_WIDTH;
wire [3:0] bankCount     = SEQRAM_BANK_COUNT;
wire [3:0] timerCount    = TIMER_COUNT;
wire [7:0] triggerCount  = INPUT_COUNT;
wire [3:0] rxCount       = RX_COUNT;
wire [3:0] dbufCount     = DBUF_COUNT;
wire [3:0] dbufAddrWidth = DBUF_ADDR_WIDTH;
wire [31:0] sysConfig = { dbufAddrWidth,
                          dbufCount,
                          rxCount,
                          seqAddrWidth,
                          bankCount,
                          timerCount,
                          triggerCount };
// Status
wire [31:0] sysStatus = { seqStatus,
                          1'b0, evgPPStoggle, evgSecondsValid, 1'b1 };

// monitor PPS
localparam PPS_MON_WIDTH = $clog2(EVGCLK_FREQUENCY_MAX);
wire [PPS_MON_WIDTH-1:0] evgCountAtPPS;

always @(posedge s_axi_aclk)
begin
    if (!s_axi_aresetn) begin
    end
    else begin
        if (s_axi_arvalid) begin
            dbufRamQ <= dbufRam[dbufAddr];
        end
        dbufDoneToggles_m <= evgDoneToggles;
        dbufDoneToggles   <= dbufDoneToggles_m;

        /*
         * Control (write) operations
         */
        if (sysWriteStrobe) begin
            if (dbufWriteSel) begin
                for (wSel = 0 ; wSel < 4 ; wSel = wSel + 1) begin : dbufWrites
                    if (s_axi_wstrb[wSel]) begin
                        dbufRam[dbufAddr][wSel*8+:8] <= s_axi_wdata[wSel*8+:8];
                    end
                end
            end
            else begin
            casez (s_wRegIndex)
            REG_IDX_TIMER_DIV_MASK: begin
                sysTimerInitValToggle[timerSelW] <=
                                            !sysTimerInitValToggle[timerSelW];
            end
            REG_IDX_TIMER_EVENT_MASK: begin
                sysTimerCodeToggle[timerSelW]<=!sysTimerCodeToggle[timerSelW];
            end
            REG_IDX_DBUF: begin
                dbufLastAddresses[dbufBank] <=
                                       s_axi_wdata[0+:DBUF_TINY_EVG_ADDR_WIDTH];
                dbufSendToggles[dbufBank] <= !dbufSendToggles[dbufBank];
            end
            REG_IDX_SECONDS: begin
                sysPosixSeconds <= s_axi_wdata;
                sysSetSecondsToggle <= !sysSetSecondsToggle;
            end
            REG_IDX_HEARTBEAT_DIVISOR: begin
                sysSetHeartbeatDivisorToggle <= !sysSetHeartbeatDivisorToggle;
            end
            REG_IDX_HW_TRIGGER_CONFIG: begin
                sysHwUpdateToggle[hwSel] <= !sysHwUpdateToggle[hwSel];
                hwSel_l <= hwSel;
            end
            REG_IDX_SW_EVENT: begin
                sysSwTriggerToggle <= !sysSwTriggerToggle;
            end
            REG_IDX_TIMER_CSR: begin
                sysTimerControlToggle <= !sysTimerControlToggle;
            end
            REG_IDX_HW_TRIGGER_COUNT: begin
                hwSel_l <= hwSel;
            end
            REG_IDX_DBUS_MAP: begin
                sysDbusMapUpdateToggle <= !sysDbusMapUpdateToggle;
            end
            default: ;
            endcase
            end
        end

        /*
         * Readback operations
         */
        if (s_axi_arvalid && s_axi_arready) begin
            readDbuf <= dbufReadSel;
            casez (s_rRegIndex)
            REG_IDX_TIMER_DIV_MASK: begin
                sysReadData <= timerInitial[timerSelR];
            end
            REG_IDX_TIMER_EVENT_MASK: begin
                sysReadData <= {{24{1'b0}}, timerEventCodes[timerSelR*8+:8]};
            end
            REG_IDX_TIMER_COUNT_MASK: begin
                sysReadData <= {24'h0, timerEventCounter[timerSelR]};
            end
            REG_IDX_CSR:            sysReadData <= sysStatus;
            REG_IDX_CONFIG:         sysReadData <= sysConfig;
            REG_IDX_DBUF:           sysReadData <= { {32-DBUF_COUNT{1'b0}},
                                            dbufSendToggles ^ dbufDoneToggles };
            REG_IDX_SECONDS:        sysReadData <= evgPosixSeconds;
            REG_IDX_SEQ_ADDR_CODE:  sysReadData <= seqAddrCodeRbk;
            REG_IDX_SEQ_GAP:        sysReadData <= seqGapRbk;
            REG_IDX_SEQ_COUNT:      sysReadData <= seqBankTrigCount;
            REG_IDX_LATENCY_CSR:    sysReadData <= latencyStatus;
            REG_IDX_HW_TRIGGER_CONFIG: sysReadData <= {
                {24-HWSEL_WIDTH{1'b0}},
                hwSel_l,
                hwEventCodes[hwSel_l*8+:8]
            };
            REG_IDX_TIMER_CSR: sysReadData <=
                                      {{32-(2*TIMER_COUNT){1'b0}}, timerStatus};
            REG_IDX_HW_TRIGGER_COUNT: sysReadData <= {
                {32-8-HWSEL_WIDTH{1'b0}},
                hwSel_l,
                hwTrigCount[hwSel_l[HWSEL_WIDTH-1:1]]
            };
            REG_IDX_DBUS_MAP:       sysReadData <= {
                5'h00,
                dbusMapReadMux,
                {24-INPUTSEL_WIDTH{1'b0}}, dbusMap[dbusMapReadMux]
            };
            REG_IDX_PPS_MONITOR: sysReadData <= {
                {32-PPS_MON_WIDTH{1'b0}},
                evgCountAtPPS
            };
            default:                sysReadData <= 0;
            endcase
        end
    end
end

/*
 * Measure round-trip latency
 */
ospreyEVGlatencyCheck #(
    .RX_COUNT(RX_COUNT),
    .EVENT_CODE_BYTE(1),
    .MGT_DATA_WIDTH(16),
    .DEBUG(DEBUG))
  ospreyEVGlatencyCheck_i (
    .sysClk(s_axi_aclk),
    .sysCsrStrobe(sysWriteStrobe && (s_wRegIndex == REG_IDX_LATENCY_CSR)),
    .sysGPIO_OUT(s_axi_wdata),
    .sysStatus(latencyStatus),
    .sampleClk(sampleClk),
    .sampleClkX4(sampleClkX4),
    .mgtRxClks(evgRxClks),
    .mgtRxChars(evgRxChars),
    .mgtRxCharIsK(evgRxCharIsK),
    .mgtTxClk(evgClk),
    .mgtTxChars(evgTxChars),
    .mgtTxCharIsK(evgTxCharIsK));

//////////////////////////////////////////////////////////////////////////////
//
// Event generator (MGT transmitter) clock domain
// The write wait-state code ensures that s_axi_wdata is stable when used.
//

/*
 * Synchronize and map hardware inputs
 */
(*ASYNC_REG="true"*) reg dbusMapUpdateToggle_m = 0, dbusMapUpdateToggle = 0;
reg dbusMapUpdateToggle_d;
(*ASYNC_REG="true"*) reg [INPUT_COUNT-1:0] hwInputs_m = 0, hwInputs = 0;
always @(posedge evgClk) begin
    hwInputs_m <= hwInputs_a;
    hwInputs   <= hwInputs_m;

    dbusMapUpdateToggle_m <= sysDbusMapUpdateToggle;
    dbusMapUpdateToggle   <= dbusMapUpdateToggle_m;
    dbusMapUpdateToggle_d <= dbusMapUpdateToggle;
    if (dbusMapUpdateToggle != dbusMapUpdateToggle_d) begin
        dbusMapReadMux <= s_axi_wdata[24+:DBUS_WIDTH];
        if(s_axi_wdata[31])
            dbusMap[s_axi_wdata[24+:DBUS_WIDTH]] <= s_axi_wdata[0+:INPUTSEL_WIDTH];
    end
end
wire [INPUT_COUNT:0] evgHwIn = {hwInputs, 1'b0};

/*
 * PPS handling
 */
(*ASYNC_REG="true"*) reg evgPPSmarker_m = 0, evgPPSmarker = 0;
(*MARK_DEBUG=DEBUG*) reg evgPPSmarker_d = 0;
wire evgPPSrising = (evgPPSmarker && !evgPPSmarker_d);

always @(posedge evgClk) begin
    evgPPSmarker_m <= ppsMarker_a;
    evgPPSmarker   <= evgPPSmarker_m;
    evgPPSmarker_d <= evgPPSmarker;
    if (evgPPSrising) begin
        evgPPStoggle <= !evgPPStoggle;
    end
end

asyncounter #(
    .N(PPS_MON_WIDTH)
) asyncounter_pps (
    .tick_clk(evgClk),
    .tick(1'b1),
    .reset(evgPPSrising),
    .latch(evgPPSrising),
    .samp_clk(s_axi_aclk),
    .count(evgCountAtPPS)
);

/*
 * Time-of-day updates in evgClk domain
 */
(*ASYNC_REG="true"*) reg evgSetSecondsToggle_m = 0, evgSetSecondsToggle = 0;
(*MARK_DEBUG=DEBUG*) reg evgSetSecondsToggle_d = 0;
always @(posedge evgClk) begin
    evgSetSecondsToggle_m <= sysSetSecondsToggle;
    evgSetSecondsToggle   <= evgSetSecondsToggle_m;
    evgSetSecondsToggle_d <= evgSetSecondsToggle;
    if (evgSetSecondsToggle != evgSetSecondsToggle_d) begin
        evgSecondsValid <= 1;
    end
end

/*
 * Heartbeat generation
 */
(*ASYNC_REG="true"*) reg evgSetHeartbeatDivisorToggle_m = 0, evgSetHeartbeatDivisorToggle = 0;
reg evgSetHeartbeatDivisorToggle_d = 0;
reg evgHeartbeatEnable;
reg [31:0] evgHeartbeatLoad = 0;
reg [32:0] evgHeartbeatCounter = 0;
(*MARK_DEBUG=DEBUG*) wire evgHeartbeatRequest = evgHeartbeatCounter[32];
always @(posedge evgClk) begin
    evgSetHeartbeatDivisorToggle_m <= sysSetHeartbeatDivisorToggle;
    evgSetHeartbeatDivisorToggle   <= evgSetHeartbeatDivisorToggle_m;
    evgSetHeartbeatDivisorToggle_d <= evgSetHeartbeatDivisorToggle;
    if (evgSetHeartbeatDivisorToggle != evgSetHeartbeatDivisorToggle_d) begin
        evgHeartbeatLoad <= s_axi_wdata - 2;
        if (s_axi_wdata < 1024) begin
            evgHeartbeatEnable <= 0;
        end
        else begin
            evgHeartbeatEnable <= 1;
        end
    end
    if (evgHeartbeatEnable) begin
        if (evgHeartbeatRequest) begin
            evgHeartbeatCounter <= { 1'b0, evgHeartbeatLoad };
        end
        else begin
            evgHeartbeatCounter <= evgHeartbeatCounter - 1;
        end
    end
    else begin
        evgHeartbeatCounter <= 0;
    end
end

/*
 * Table-driven events
 */
wire                        sequencerEventStrobe;
wire                  [7:0] sequencerEventCode;
wire [INPUT_COUNT-1:0] evgHwTriggerRising, evgHwTriggerFalling;
ospreyEVGsequencer #(
    .HW_TRIGGER_COUNT(INPUT_COUNT),
    .TIMER_COUNT(TIMER_COUNT),
    .SEQ_ADDR_WIDTH(SEQRAM_ADDR_WIDTH),
    .BANK_COUNT(SEQRAM_BANK_COUNT),
    .DPRAM_TYPE("block"),
    .GAP_WIDTH(32),
    .DB_WIDTH(32),
    .EVCODE_WIDTH(8),
    .DEBUG(DEBUG))
  ospreyEVGsequencer_i (
    .sysClk(s_axi_aclk),
    .sysCsrStrobe(sysWriteStrobe && (s_wRegIndex==REG_IDX_CSR)),
    .sysAddressCodeStrobe(sysWriteStrobe&&(s_wRegIndex==REG_IDX_SEQ_ADDR_CODE)),
    .sysGapStrobe(sysWriteStrobe && (s_wRegIndex==REG_IDX_SEQ_GAP)),
    .sysGPIO_OUT(s_axi_wdata),
    .sysStatus(seqStatus),
    .sysAddressCodeRbk(seqAddrCodeRbk),
    .sysGapRbk(seqGapRbk),
    .sysBankCount(seqBankTrigCount),
    .evgClk(evgClk),
    .evgTimerTrigger(timerTriggerStrobes),
    .evgHwTriggerRising(evgHwTriggerRising),
    .evgHwTriggerFalling(evgHwTriggerFalling),
    .evgCodeTDATA(sequencerEventCode),
    .evgCodeTVALID(sequencerEventStrobe));

/*
 * Timer-initated events
 */
localparam TIMER_CMD_NOP    = 2'b00;
localparam TIMER_CMD_STOP   = 2'b01;
localparam TIMER_CMD_RESUME = 2'b10;
localparam TIMER_CMD_START  = 2'b11;
(*ASYNC_REG="true"*) reg timerControlToggle_m = 0, timerControlToggle = 0;
(*MARK_DEBUG=DEBUG*) reg timerControlToggle_d = 0;
always @(posedge evgClk) begin
    timerControlToggle_m <= sysTimerControlToggle;
    timerControlToggle   <= timerControlToggle_m;
    timerControlToggle_d <= timerControlToggle;
end
wire  [TIMER_COUNT-1:0] timerTriggerEnables;
wire [TIMER_COUNT-1:0] timerTriggerStrobes;
generate
for (i = 0 ; i < TIMER_COUNT ; i = i + 1) begin : timerRequester
    (*MARK_DEBUG=DEBUG*) wire[1:0] timerCmd = s_axi_wdata[i*2+:2];
    (*ASYNC_REG="true"*) reg timerCodeToggle_m = 0, timerCodeToggle = 0;
    (*MARK_DEBUG=DEBUG*) reg timerCodeToggle_d;
    (*ASYNC_REG="true"*) reg timerInitValToggle_m = 0, timerInitValToggle = 0;
    (*MARK_DEBUG=DEBUG*) reg timerInitValToggle_d;
    reg [31:0] timerInitVal = ~0;
    assign timerInitial[i]= timerInitVal;
    reg running = 0;
    (*MARK_DEBUG=DEBUG*) reg [32:0] timer = 0;
    wire timerDone = timer[32];

    asyncounter #(
        .N(8)
    ) timerCountN (
        .tick_clk(evgClk),
        .tick(timerDone),
        .latch(1'b1),
        .reset(1'b0),
        .samp_clk(s_axi_aclk),
        .count(timerEventCounter[i])
    );

    always @(posedge evgClk) begin
        timerCodeToggle_m <= sysTimerCodeToggle[i];
        timerCodeToggle   <= timerCodeToggle_m;
        timerCodeToggle_d <= timerCodeToggle;
        if (timerCodeToggle != timerCodeToggle_d) begin
            timerEventCodes[i*8+:8] <= s_axi_wdata[7:0];
        end
        timerInitValToggle_m <= sysTimerInitValToggle[i];
        timerInitValToggle   <= timerInitValToggle_m;
        timerInitValToggle_d <= timerInitValToggle;
        if (timerInitValToggle != timerInitValToggle_d) begin
            timerInitVal <= s_axi_wdata;
            if (!running) begin
                // Set timer so an initial 'resume' behaves expectedly.
                timer <= {1'b0, s_axi_wdata};
            end
        end
        if ((timerControlToggle != timerControlToggle_d)
         && (timerCmd != TIMER_CMD_NOP)) begin
            case (timerCmd)
            TIMER_CMD_STOP: begin
                running <= 0;
                if (timerDone) begin
                    timer <= {1'b0, timerInitVal};
                end
            end
            TIMER_CMD_RESUME: begin
                running <= 1;
            end
            TIMER_CMD_START: begin
                running <= 1;
                timer <= {1'b0, timerInitVal};
            end
            endcase
        end
        else if (running) begin
            if (timerDone) begin
                timer <= {1'b0, timerInitVal};
            end
            else begin
                timer <= timer - 1;
            end
        end
    end
    assign timerTriggerStrobes[i] = timerDone;
    assign timerTriggerEnables[i] = running && timerEventCodes[i*8+:8]!=0;
    assign timerStatus[i*2+:2] = {timerTriggerEnables[i], running};
end
endgenerate

/*
 * Hardware-initated events
 */
(*MARK_DEBUG=DEBUG*) reg [(2*INPUT_COUNT)-1:0] hwTriggerEnables = 0;
(*MARK_DEBUG=DEBUG*) reg [(2*INPUT_COUNT)-1:0] hwTriggerStrobes = 0;
(*MARK_DEBUG=DEBUG*) reg [(2*INPUT_COUNT*8)-1:0] hwEventCodes = 0;
generate
for (i = 0 ; i < INPUT_COUNT ; i = i + 1) begin : hwRequester
    wire hwTrigger = hwInputs[i];
    reg hwTrigger_d = 0;
    always @(posedge evgClk) begin
        hwTrigger_d <= hwTrigger;
        hwTriggerStrobes[(i*2)+0] <= hwTrigger && !hwTrigger_d; // rising
        hwTriggerStrobes[(i*2)+1] <= !hwTrigger && hwTrigger_d; // falling
    end
    assign evgHwTriggerRising[i] = hwTriggerStrobes[(i*2)+0];
    assign evgHwTriggerFalling[i] = hwTriggerStrobes[(i*2)+1];
    asyncounter #(
        .N(8)
    ) hwTrigCountN (
        .tick_clk(evgClk),
        .tick(evgHwTriggerRising[i]),
        .latch(1'b1),
        .reset(1'b0),
        .samp_clk(s_axi_aclk),
        .count(hwTrigCount[i])
    );
    for (j = 0 ; j < 2 ; j = j + 1) begin : hwEdge
        (*ASYNC_REG="true"*) reg hwUpdateToggle_m = 0, hwUpdateToggle = 0;
        reg hwUpdateToggle_d;
        always @(posedge evgClk) begin
            hwUpdateToggle_m <= sysHwUpdateToggle[(i*2)+j];
            hwUpdateToggle   <= hwUpdateToggle_m;
            hwUpdateToggle_d <= hwUpdateToggle;
            if (hwUpdateToggle != hwUpdateToggle_d) begin
                hwTriggerEnables[(i*2)+j] <= (s_axi_wdata[7:0] != 0);
                hwEventCodes[((i*2)+j)*8+:8] <= s_axi_wdata[7:0];
            end
        end
    end
end
endgenerate

/*
 * Software-initiated events
 */
(*ASYNC_REG="true"*) reg swTriggerToggle_m = 0, swTriggerToggle = 0;
reg swTriggerToggle_d = 0;
reg swTriggerStrobe = 0;
reg [7:0] swEventCode = 8'b0;
always @(posedge evgClk) begin
    swTriggerToggle_m <= sysSwTriggerToggle;
    swTriggerToggle   <= swTriggerToggle_m;
    swTriggerToggle_d <= swTriggerToggle;
    swTriggerStrobe <= 0;
    if ((swTriggerToggle != swTriggerToggle_d) && (s_axi_wdata[7:0] != 0)) begin
        swEventCode <= s_axi_wdata[7:0];
        swTriggerStrobe <= 1;
    end
end

/*
 * Priority-encoded chain of event requesters.
 * Table-driven and software-driven event sources are always enabled.
 */
wire [EVCHAIN_LENGTH-1:0]  enables = { 1'b1,
                                       hwTriggerEnables,
                                       timerTriggerEnables,
                                       1'b1 };
wire [EVCHAIN_LENGTH-1:0] triggers = { swTriggerStrobe,
                                       hwTriggerStrobes,
                                       timerTriggerStrobes,
                                       sequencerEventStrobe };
wire [(EVCHAIN_LENGTH*8)-1:0] evCodes = { swEventCode,
                                          hwEventCodes,
                                          timerEventCodes,
                                          sequencerEventCode };
wire           [EVCHAIN_LENGTH:0] pendingChain;
wire [((EVCHAIN_LENGTH+1)*8)-1:0] eventChain;

// Head of chains
assign pendingChain[0] = 0;
assign eventChain[0+:8] = 0;

// Extract value to be sent to transmitter
(*MARK_DEBUG=DEBUG*) wire eventRequest = pendingChain[EVCHAIN_LENGTH];
(*MARK_DEBUG=DEBUG*) wire [7:0] eventCode = eventChain[EVCHAIN_LENGTH*8+:8];

/*
 * Instantiate the event requesters
 * The first ospreyEVGeventSource instantiated (corresponding to the
 * least-signficant entries in the 'enables', 'trigger' and 'evCodes
 * nets) has the highest priority.
 */
generate
for (i = 0 ; i < EVCHAIN_LENGTH ; i = i + 1) begin : eventRequester
  ospreyEVGeventSource ospreyEVGeventSource_i (
    .clk(evgClk),
    .enable(enables[i]),
    .triggerStrobe(triggers[i]),
    .code(evCodes[i*8+:8]),
    .evPendingIn(pendingChain[i]),
    .evCodeIn(eventChain[i*8+:8]),
    .evPendingOut(pendingChain[i+1]),
    .evCodeOut(eventChain[(i+1)*8+:8]));
end
endgenerate

/*
 * Distributed bus
 */
generate
reg [7:0] evgDistributedBus = 0;
for (i = 0 ; i < DBUS_BITS ; i = i + 1) begin : dBus
  always @(posedge evgClk) begin
    evgDistributedBus[i] <= evgHwIn[dbusMap[i]];
  end
end
endgenerate

/*
 * Distributed buffer
 */
(*MARK_DEBUG=DEBUG_DBUF*) reg evgDbufBegin = 0;
(*MARK_DEBUG=DEBUG_DBUF*) wire evgDbufBusy;
reg evgDbufBusy_d = 0;
(*ASYNC_REG="true"*) reg [DBUF_COUNT-1:0] evgSendToggles_m = 0;
reg [DBUF_COUNT-1:0] evgSendToggles = 0;
wire [DBUF_COUNT-1:0] evgPending = evgSendToggles ^ evgDoneToggles;
reg [DBUF_COUNT-1:0] evgDbufActiveBit;
(*MARK_DEBUG=DEBUG_DBUF*) reg [DBUF_TINY_EVG_ADDR_WIDTH-1:0] evgDbufLastAddress;
(*MARK_DEBUG=DEBUG_DBUF*) wire [DBUF_TINY_EVG_ADDR_WIDTH-1:0] evgDbufAddress;
reg [31:0] evgRamQ;
wire[1:0] evgDbufByteSel = evgDbufAddress[1:0];
wire [7:0] evgDbufData = evgRamQ[evgDbufByteSel*8+:8];

/* Parameterized priority encoder */
(*MARK_DEBUG=DEBUG_DBUF*) reg [DBUF_BANK_SEL_WIDTH-1:0] evgDbufBankSel = 0;
(*MARK_DEBUG=DEBUG_DBUF*) reg                           evgDbufBankReq = 0;
integer dbi;
always @(*) begin
    evgDbufBankSel = 0;
    evgDbufBankReq = 0;
    for (dbi = DBUF_COUNT - 1 ; dbi >= 0 ; dbi = dbi - 1) begin
        if (evgPending[dbi]) begin
            evgDbufBankSel = dbi;
            evgDbufBankReq = 1'b1;
        end
    end
end

always @(posedge evgClk) begin
    evgSendToggles_m <= dbufSendToggles;
    evgSendToggles   <= evgSendToggles_m;
    evgDbufBusy_d <= evgDbufBusy;
    evgRamQ <= dbufRam[evgDbufAddress[2+:DBUF_ADDR_WIDTH]];
    if (evgDbufBusy) begin
        evgDbufBegin <= 0;
    end
    else if (evgDbufBusy_d) begin
        evgDoneToggles <= evgDoneToggles ^ evgDbufActiveBit;
    end
    else begin
        if (evgDbufBankReq) begin
            evgDbufLastAddress <= dbufLastAddresses[evgDbufBankSel];
            evgDbufActiveBit = 1 << evgDbufBankSel;
            evgDbufBegin <= 1;
        end
    end
end

/*
 * Instantiate the tiny event generator that does the real work
 */
localparam DISTRIBUTED_BUFFER_ADDRESS_WIDTH = 10;
tinyEVG #(
    .DISTRIBUTED_BUFFER_ADDRESS_WIDTH(DBUF_TINY_EVG_ADDR_WIDTH),
    .DEBUG_DBUF(DEBUG_DBUF),
    .DEBUG(DEBUG))
  tinyEVG_i (
    .evgTxClk(evgClk),
    .evgTxWord(evgTxChars),
    .evgTxIsK(evgTxCharIsK),
    .eventCode(eventCode),
    .eventStrobe(eventRequest),
    .heartbeatRequest(evgHeartbeatRequest),
    .ppsStrobe(evgPPSrising),
    .secondsStrobe(evgSetSecondsToggle != evgSetSecondsToggle_d),
    .seconds(sysPosixSeconds),
    .distributedBus(evgDistributedBus),
    .dbufStart(evgDbufBegin),
    .dbufBusy(evgDbufBusy),
    .dbufLastAddress(evgDbufLastAddress),
    .dbufAddress(evgDbufAddress),
    .dbufData(evgDbufData));

endmodule

/*
 * Single event source.
 * These are linked together in one big priority-encoded list.
 */
module ospreyEVGeventSource (
    input  wire          clk,
    // inputs from this stage
    input  wire          enable,
    input  wire          triggerStrobe,
    input  wire    [7:0] code,
    // inputs from previous stage
    input  wire          evPendingIn,
    input  wire    [7:0] evCodeIn,
    // outputs to next stage
    output wire          evPendingOut,
    output wire    [7:0] evCodeOut);

reg       myRequest = 0;
reg [7:0] myEvent;

assign evPendingOut = evPendingIn || myRequest;
assign evCodeOut = evPendingIn ? evCodeIn : myEvent;

always @(posedge clk) begin
    if (enable) begin
        if (triggerStrobe) begin
            myRequest <= 1;
            myEvent <= code;
`ifdef __ICARUS__
            if(!(code>0)) begin
                $display("Fatal: queued event 0x%02x", code);
                $stop;
            end
`endif
        end
        else if (!evPendingIn) begin
            myRequest <= 0;
        end
    end
    else begin
        myRequest <= 0;
    end
end
endmodule

`default_nettype wire
