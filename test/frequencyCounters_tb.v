`timescale  1 us / 1 us
module test;

`define assert_eq(L, R) begin \
    $display("%s 0x%x === 0x%x", L===R ? "ok" : "not ok", L, R); \
    if(L!==R) $stop; \
end

reg sysClk = 0;
always #50 sysClk <= ~sysClk; // 100KHz

reg [3:0] monClks = 4'b1100; // start with different phases

always #40  monClks[0] <= ~monClks[0]; // 125 KHz
always #80  monClks[1] <= ~monClks[1]; // 62.5 KHz
always #40  monClks[2] <= ~monClks[2]; // 125 KHz
always #80  monClks[3] <= ~monClks[3]; // 62.5 KHz

reg ppsRun = 0;
reg pps = 0;
always #500000 pps <= ppsRun ^ pps;

reg sysStrobeCSR = 0;
reg [31:0] sysControl;
frequencyCounters #(
    .SYS_FREQ(10000),
    .MAX_MON_FREQ(50000),
    .CHANNEL_COUNT(5)
) dut (
    .sysClk(sysClk),
    .sysStrobeCSR(sysStrobeCSR),
    .sysControl(sysControl),
    .sysStatus(),
    .sysCurFreq(),
    .acqDone_a(pps),
    .monClks({monClks,sysClk})
);

`ifdef __ICARUS__
initial begin
    #1100000000
    $display("Timeout!");
    $stop;
end
`endif

initial begin
`ifdef __ICARUS__
    string vcd;
    if($value$plusargs("vcd=%s", vcd)) begin
        $display("Dump to %s", vcd);
        $dumpfile(vcd);
        $dumpvars(0,test);
    end
`endif

    writeControl(32'hff);
    `assert_eq(dut.sysStatus, {1'b1, 31'd4}) // PPS invalid, 5-1 channels

    writeControl(32'h0);
    `assert_eq(dut.sysCurFreq, {1'b1, 31'd0}) // count invalid, and zero

    $display("First cycle");
    while(dut.sysCurFreq[31])
        @(posedge sysClk);

    assert_freq(0, 0, 31'd10000);
    assert_freq(1, 0, 31'd12500);
    assert_freq(2, 0, 31'd6250);
    assert_freq(3, 0, 31'd12500);
    assert_freq(4, 0, 31'd6250);

    $display("check for spoiled count");
    assert_freq(0, 1, 31'd0); // voided...

    $display("Second cycle");
    writeControl(32'h0);
    while(dut.sysCurFreq[31])
        @(posedge sysClk);

    assert_freq(0, 0, 31'd10000);
    assert_freq(1, 0, 31'd12500);
    assert_freq(2, 0, 31'd6250);
    assert_freq(3, 0, 31'd12500);
    assert_freq(4, 0, 31'd6250);
    ppsRun <= 1;

    $display("Third cycle");
    writeControl(32'h0);
    while(dut.sysCurFreq[31])
        @(posedge sysClk);

    assert_freq(0, 0, 31'd10000);
    assert_freq(1, 0, 31'd12500);
    assert_freq(2, 0, 31'd6250);
    assert_freq(3, 0, 31'd12500);
    assert_freq(4, 0, 31'd6250);

    `assert_eq(dut.sysStatus, {1'b0, 31'd4}) // PPS invalid, ch 4

`ifdef __ICARUS__
    #10
    $finish();
`endif
end

task assert_freq;
    input [7:0] ch;
    input invalid;
    input [31:0] freq;
begin
    writeControl({24'h0, ch});
    @(posedge sysClk);
    $display(" freq[%d] = %d", ch, dut.sysCurFreq[31:0]);
    `assert_eq(dut.sysCurFreq, {invalid, freq[30:0]})
    writeControl({24'h800000, ch});
    writeControl({24'h0, ch});
end
endtask

task writeControl;
    input [31:0] value;
begin
    $display("CSR <= 0x%08x", value);
    @(negedge sysClk);
    sysStrobeCSR <= 1;
    sysControl <= value;
    @(negedge sysClk);
    sysStrobeCSR <= 0;
    sysControl <= 32'hx;
    $display("CSR => 0x%08x", dut.sysStatus);
end
endtask

endmodule
