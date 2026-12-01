// MIT License
//
// Copyright (c) 2026 Osprey DCS
//
// Permission is hereby granted, free of charge, to any person obtaining a copy
// of this software and associated documentation files (the "Software"), to deal
// in the Software without restriction, including without limitation the rights
// to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
// copies of the Software, and to permit persons to whom the Software is
// furnished to do so, subject to the following conditions:
//
// The above copyright notice and this permission notice shall be included in all
// copies or substantial portions of the Software.
//
// THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
// IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
// FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
// AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
// LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
// OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
// SOFTWARE.

// Single output trigger
// Nets with names starting with 'sys' are in the system clock domain

`default_nettype none
module ospreyEVRoutputDriver #(
    parameter DATA_WIDTH              = 32,
    parameter SERDES_FACTOR           = 8,
    parameter ACTIVE_LOW_OUTPUTS      = 0,
    parameter DEBUG                   = "false"
    ) (
    input  wire                  sysControlUpdateToggle,
    input  wire                  sysDelayCountUpdateToggle,
    input  wire                  sysWidthCountUpdateToggle,
    input  wire                  sysClkDividerUpdateToggle,
    input  wire [DATA_WIDTH-1:0] sysControlUpdateData,
    input  wire [DATA_WIDTH-1:0] sysDelayCountUpdateData,
    input  wire [DATA_WIDTH-1:0] sysWidthCountUpdateData,
    input  wire [DATA_WIDTH-1:0] sysClkDividerUpdateData,

    input  wire evrClk,
    input  wire evrBitClk,
    input  wire evrResetSERDES,
    input  wire evrLinkUp,
    input  wire evrActionIn,
    input  wire evrDbusIn,
    input  wire evrSetIn,
    input  wire evrResetIn,
    input  wire extIn_a,
    output wire evrPin);

///////////////////////////////////////////////////////////////////////////////
// Clock crossing
(*MARK_DEBUG=DEBUG*) wire [DATA_WIDTH-1:0] evrControl;
wire [DATA_WIDTH-1:0] evrDelayCount;
wire [DATA_WIDTH-1:0] evrWidthCount;
wire [DATA_WIDTH-1:0] evrClkDividerExpire;
wire                  evrClkDividerExpireUpdate;
ospreyEVRoutputDriverClockCrossing #(.DATA_WIDTH(DATA_WIDTH))
  evrControl_i (
    .evrClk(evrClk),
    .sysUpdateToggle_a(sysControlUpdateToggle),
    .sysData(sysControlUpdateData),
    .evrData(evrControl));
ospreyEVRoutputDriverClockCrossing #(.DATA_WIDTH(DATA_WIDTH))
  evrDelay_i (
    .evrClk(evrClk),
    .sysUpdateToggle_a(sysDelayCountUpdateToggle),
    .sysData(sysDelayCountUpdateData),
    .evrData(evrDelayCount));
ospreyEVRoutputDriverClockCrossing #(.DATA_WIDTH(DATA_WIDTH))
  evrWidth_i (
    .evrClk(evrClk),
    .sysUpdateToggle_a(sysWidthCountUpdateToggle),
    .sysData(sysWidthCountUpdateData),
    .evrData(evrWidthCount));
    ospreyEVRoutputDriverClockCrossing #(.DATA_WIDTH(DATA_WIDTH))
  evrClkDivider_i (
    .evrClk(evrClk),
    .sysUpdateToggle_a(sysClkDividerUpdateToggle),
    .sysData(sysClkDividerUpdateData),
    .evrUpdateToggle(evrClkDividerExpireUpdate),
    .evrData(evrClkDividerExpire));

///////////////////////////////////////////////////////////////////////////////
localparam SRCSEL_WIDTH = 3;
localparam SRCSEL_ZERO     = 3'd0,
           SRCSEL_PULSE    = 3'd1,
           SRCSEL_LATCH    = 3'd2,
           SRCSEL_DBUS     = 3'd3,
           SRCSEL_EXTERNAL = 3'd4,
           SRCSEL_CLKDIV = 3'd5,
           SRCSEL_CLOCK    = 3'd6,
           SRCSEL_ONE      = 3'd7;

/*
 * Settings
 */
wire [SERDES_FACTOR-1:0] firstWord = evrControl[0+:SERDES_FACTOR];
wire [SERDES_FACTOR-1:0] lastWord  = evrControl[8+:SERDES_FACTOR];
wire [SRCSEL_WIDTH-1:0] srcSel     = evrControl[16+:SRCSEL_WIDTH];
(*MARK_DEBUG=DEBUG*) reg [DATA_WIDTH:0] delayCounter = 0;
(*MARK_DEBUG=DEBUG*) wire delayCounterDone = delayCounter[DATA_WIDTH];
(*MARK_DEBUG=DEBUG*) reg [DATA_WIDTH:0] widthCounter = 0;
(*MARK_DEBUG=DEBUG*) wire widthCounterDone = widthCounter[DATA_WIDTH];

wire [15:0] evrClkDividerExpireH = evrClkDividerExpire[0+:16],
            evrClkDividerExpireL = evrClkDividerExpire[16+:16];
reg clkdivOut = 0;
reg [15:0] clkdivCounter = 0;

wire clkdivReset = evrClkDividerExpireUpdate || evrActionIn;
always @(posedge evrClk) begin
    clkdivCounter <= clkdivCounter - 1;
    if(clkdivCounter==0 || clkdivReset) begin
        clkdivCounter <= clkdivOut ? evrClkDividerExpireL : evrClkDividerExpireH;
        clkdivOut <= clkdivReset ? 1'b1 : !clkdivOut;
    end
end

/*
 * Additional sources
 */
(*MARK_DEBUG=DEBUG*) reg evrLatch = 0;
(*ASYNC_REG="true"*) reg evrExtIn_m = 0, evrExtIn = 0;
reg [SERDES_FACTOR-1:0] idleSrc = 0;

always @* begin
    case (srcSel)
    SRCSEL_DBUS:     idleSrc = {SERDES_FACTOR{evrDbusIn}};
    SRCSEL_LATCH:    idleSrc = {SERDES_FACTOR{evrLatch}};
    SRCSEL_EXTERNAL: idleSrc = {SERDES_FACTOR{evrExtIn}};
    SRCSEL_ONE:      idleSrc = {SERDES_FACTOR{1'b1}};
    SRCSEL_CLOCK: begin // reference clock pass-through
      if(SERDES_FACTOR==1)
        idleSrc = 1'b0; // nothing useful to do...
      else
        idleSrc = {
          {SERDES_FACTOR-1{1'b0}},
          {SERDES_FACTOR-1{1'b1}}
        };
    end
    SRCSEL_CLKDIV: begin
      idleSrc = {SERDES_FACTOR{clkdivOut}};
    end
    default:         idleSrc = {SERDES_FACTOR{1'b0}};
    endcase
end

/*
 * Value to output serializer
 */
(*MARK_DEBUG=DEBUG*) reg [SERDES_FACTOR-1:0] serdesWord = 0;

/*
 * Output driver state machine
 */
localparam [1:0] S_IDLE  = 2'd0,
                 S_ARMED = 2'd1,
                 S_DELAY = 2'd2,
                 S_WIDTH = 2'd3;
(*MARK_DEBUG=DEBUG*) reg [1:0] state = S_IDLE;

always @(posedge evrClk) begin
    evrExtIn_m <= extIn_a;
    evrExtIn   <= evrExtIn_m;

    if (evrResetIn) begin
        evrLatch <= 0;
    end
    else if (evrSetIn) begin
        evrLatch <= 1;
    end

    case (state)
    S_IDLE: begin
        delayCounter <= {1'b0, evrDelayCount} - 1;
        widthCounter <= {1'b0, evrWidthCount} - 1;
        if (srcSel == SRCSEL_PULSE) begin
            serdesWord <= 0;
            state <= S_ARMED;
        end
        else begin
            serdesWord <= {SERDES_FACTOR{idleSrc}};
        end
    end
    S_ARMED: begin
        if (srcSel == SRCSEL_PULSE) begin
            if (evrActionIn && evrLinkUp) begin
                delayCounter <= delayCounter - 1;
                if (delayCounterDone) begin
                    serdesWord <= firstWord;
                    state <= S_WIDTH;
                end
                else begin
                    serdesWord <= 0;
                    state <= S_DELAY;
                end
            end
            else begin
                serdesWord <= 0;
                delayCounter <= {1'b0, evrDelayCount} - 1;
                widthCounter <= {1'b0, evrWidthCount} - 1;
            end
        end
        else begin
            serdesWord <= 0;
            state <= S_IDLE;
        end
    end
    S_DELAY: begin
        delayCounter <= delayCounter - 1;
        if (delayCounterDone) begin
            serdesWord <= firstWord;
            state <= S_WIDTH;
        end
    end
    S_WIDTH: begin
        widthCounter <= widthCounter - 1;
        if (widthCounterDone) begin
            serdesWord <= lastWord;
            state <= S_IDLE;
        end
        else begin
            serdesWord <= ~0;
        end
    end
    default: state <= S_IDLE;
    endcase
end

generate
if (SERDES_FACTOR == 1 || SERDES_FACTOR == 2) begin
  ODDR #(
    .DDR_CLK_EDGE("SAME_EDGE"),
    .INIT(ACTIVE_LOW_OUTPUTS),
    .SRTYPE("SYNC")
  ) pin (
    .C(evrClk),
    .CE(1'b1),
    .D1(serdesWord[0] ^ ACTIVE_LOW_OUTPUTS),
    .D2(serdesWord[SERDES_FACTOR-1] ^ ACTIVE_LOW_OUTPUTS),
    .S(1'b0),
    .R(1'b0),
    .Q(evrPin)
  );
end
else begin
  /////////////////////////////////////////////////////////////////////////////
  // Output serializer to get finer delay/width control
  // Based on wizard-generated example
  if(ACTIVE_LOW_OUTPUTS) begin
    // With active-low outputs the OSERDES produces a short active glitch on startup.
    invalid_SERDES_FACTOR_with_ACTIVE_LOW_OUTPUTS();
  end
  wire [7:0] serdesPad = {{8-SERDES_FACTOR{1'b0}}, serdesWord};

  // No need for the above ISERDES hack when outputs are active-high since
  // there's no startup glitch in this case.
  OSERDESE2 #(
    .DATA_RATE_OQ   ("DDR"),
    .DATA_RATE_TQ   ("SDR"),
    .DATA_WIDTH     (SERDES_FACTOR),
    .TRISTATE_WIDTH (1),
    .INIT_OQ(ACTIVE_LOW_OUTPUTS),
    .SRVAL_OQ(ACTIVE_LOW_OUTPUTS),
    .SERDES_MODE    ("MASTER"))
  evrDriverSERDES (
    .D1             (serdesPad[0]),
    .D2             (serdesPad[1]),
    .D3             (serdesPad[2]),
    .D4             (serdesPad[3]),
    .D5             (serdesPad[4]),
    .D6             (serdesPad[5]),
    .D7             (serdesPad[6]),
    .D8             (serdesPad[7]),
    .T1             (1'b0),
    .T2             (1'b0),
    .T3             (1'b0),
    .T4             (1'b0),
    .SHIFTIN1       (1'b0),
    .SHIFTIN2       (1'b0),
    .SHIFTOUT1      (),
    .SHIFTOUT2      (),
    .OCE            (1'b1),
    .CLK            (evrBitClk),
    .CLKDIV         (evrClk),
    .OQ             (evrPin),
    .TQ             (),
    .OFB            (),
    .TFB            (),
    .TBYTEIN        (1'b0),
    .TBYTEOUT       (),
    .TCE            (1'b0),
    .RST            (evrResetSERDES));
  end
endgenerate

endmodule

///////////////////////////////////////////////////////////////////////////////
// Clock-crossing
module ospreyEVRoutputDriverClockCrossing #(parameter DATA_WIDTH = -1) (
    input  wire                   evrClk,
    input  wire                   sysUpdateToggle_a,
    input  wire [ DATA_WIDTH-1:0] sysData,
    output wire                   evrUpdateToggle,
    output reg  [ DATA_WIDTH-1:0] evrData = 0);
(*ASYNC_REG="true"*)
reg [2:0] evrUpdateToggle_m = 0;
assign evrUpdateToggle = evrUpdateToggle_m[2] != evrUpdateToggle_m[1];
always @(posedge evrClk) begin
    evrUpdateToggle_m = {evrUpdateToggle_m[1:0], sysUpdateToggle_a};
    if (evrUpdateToggle) begin
        evrData <= sysData;
    end
end
endmodule
`default_nettype wire
