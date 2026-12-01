/*
 * MIT License
 *
 * Copyright (c) 2023 Osprey DCS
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
 * Multi-input frequency counter
 */
module frequencyCounters #(
    parameter SYS_FREQ      = 100000000,
    parameter MAX_MON_FREQ  = 500000000,
    parameter CHANNEL_COUNT = 2
)(
    input  wire        sysClk,
    input  wire        sysStrobeCSR,
    input  wire [31:0] sysControl,
    output wire [31:0] sysStatus,
    output wire [31:0] sysCurFreq,

    // external end of period marker.  aka. pulse-per-second
    input wire acqDone_a,
    input wire [CHANNEL_COUNT-1:0] monClks
);

(*ASYNC_REG="true"*)
reg [3:0] acqDone_m = 0;
wire sysAcqDoneExt = acqDone_m[3:2]==2'b01;

always @(posedge sysClk)
    acqDone_m <= {acqDone_m[2:0], acqDone_a};

// sanity check ext. PPS against sysClk
localparam ACQWD_TIMEOUT = SYS_FREQ/100*105; // period + 5%
reg [$clog2(ACQWD_TIMEOUT)-1:0] acqWd = 0;
wire acqWdExpire = acqWd==0;

always @(posedge sysClk) begin
    if(!acqWdExpire)
        acqWd <= acqWd - 1;
    if(sysAcqDoneExt)
        acqWd <= ACQWD_TIMEOUT-1;
end

// fallback to internal marker
reg [$clog2(SYS_FREQ)-1:0] acqSelf = SYS_FREQ-1;
wire acqAcqDoneInt = acqSelf==0;

always @(posedge sysClk) begin
    acqSelf <= acqSelf-1;
    if(sysAcqDoneExt || acqAcqDoneInt)
        acqSelf <= SYS_FREQ-1;
end

wire acqDone = acqWdExpire ? acqAcqDoneInt : sysAcqDoneExt;

localparam FREQ_W = $clog2(MAX_MON_FREQ);

reg [CHANNEL_COUNT-1:0] sysBlank = 0;
wire [CHANNEL_COUNT-1:0] sysInValid;
wire [FREQ_W-1:0] sysFreq [0:CHANNEL_COUNT-1];

generate
genvar i;
for(i=0; i<CHANNEL_COUNT; i=i+1) begin : perMon
    freqMon #(
        .MAX_MON_FREQ(MAX_MON_FREQ)
    ) fm (
        .sysClk(sysClk),
        .sysBlank(sysBlank[i]),
        .sysAcqDone(acqDone),
        .sysInValid(sysInValid[i]),
        .sysFreq(sysFreq[i]),
        .monClk(monClks[i])
    );
end
endgenerate

// system bus
localparam CH_WIDTH = $clog2(CHANNEL_COUNT);
reg  [CH_WIDTH-1:0] chanSel = 0;
wire [CH_WIDTH-1:0] chanSelNextReq = sysControl[0+:CH_WIDTH];
wire [CH_WIDTH-1:0] chanSelLast = CHANNEL_COUNT-1;
// allow write of 0xff then read back to discover channel count
wire [CH_WIDTH-1:0] chanSelNext = chanSelNextReq > chanSelLast ? chanSelLast : chanSelNextReq;

assign sysStatus = {
    acqWdExpire,
    {32-1-CH_WIDTH{1'b0}},
    chanSel
};
assign sysCurFreq = {
    sysInValid[chanSel],
    {32-1-FREQ_W{1'b0}},
    sysFreq[chanSel]
};

always @(posedge sysClk) begin
    if(sysStrobeCSR) begin
        chanSel <= chanSelNext;
        sysBlank[chanSelNext] <= sysControl[31];
    end
end

endmodule

// monitor a single clock
module freqMon #(
    parameter MAX_MON_FREQ = 500000000
) (
    input wire                            sysClk,
    input wire                            sysBlank,
    input wire                            sysAcqDone,
    output reg                            sysInValid = 1,
    output reg [$clog2(MAX_MON_FREQ)-1:0] sysFreq = 0,
    input wire                            monClk
);

localparam WFREQ = $clog2(MAX_MON_FREQ);
// max. number of monClk ticks countable per sysClk tick
localparam NSAMP = 16;
localparam WSAMP = $clog2(NSAMP);

reg blank = 1;
reg [WFREQ-1:0] accum = 0;
wire [WFREQ-1:0] accumPrev = sysAcqDone ? 0 : accum;

// Minimal Gray counter updating at measured clock rate
// sample across to sysClk domain and accumulate differences
reg [WSAMP-1:0] monCount_g = 0;
(*ASYNC_REG="true"*)
reg [WSAMP-1:0] sysCount_g [0:1];
reg [WSAMP-1:0] sysCountPrev = 0;
wire [WSAMP-1:0] sysCountCur;
wire [WFREQ-1:0] sysCountDiff = {
    {WFREQ-WSAMP{1'b0}},
    sysCountCur - sysCountPrev
};

initial begin
    sysCount_g[0] <= 0;
    sysCount_g[1] <= 0;
end

gray2bin #(.N(WSAMP)) sys_g2b (.G(sysCount_g[1]),.B(sysCountCur));

always @(posedge sysClk)
begin
    sysCount_g[0] <= monCount_g;
    sysCount_g[1] <= sysCount_g[0];

    sysCountPrev <= sysCountCur;
    accum <= accumPrev + sysCountDiff;

    if(sysAcqDone) begin
        sysFreq <= accum;
        sysInValid <= blank;
        blank <= 0;
    end

    if(sysBlank) begin
        // mark previous and current accumulations as invalid (eg. input known to have changed)
        sysInValid <= 1;
        blank <= 1;
        sysFreq <= 0;
    end
end

wire [WSAMP-1:0] monCount_b;
wire [WSAMP-1:0] monCount_b1 = monCount_b + 1;

gray2bin #(.N(WSAMP)) mon_g2b (.G(monCount_g),.B(monCount_b));

always @(posedge monClk)
begin
    // G <= B2G(G2B(G)+1)
    monCount_g <= monCount_b1 ^ {1'b0, monCount_b1[WSAMP-1:1]};
end

endmodule

// variable width gray code to binary
module gray2bin #(
    parameter N = 32
)(
    input wire [N-1:0] G,
    output wire [N-1:0] B
);

assign B[N-1] = G[N-1];

genvar i;
generate
for(i=0; i < N-1; i = i + 1) begin : grayBit
    assign B[i] = G[i] ^ B[i+1];
end
endgenerate

endmodule
