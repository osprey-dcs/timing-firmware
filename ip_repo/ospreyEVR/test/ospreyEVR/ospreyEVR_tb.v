`timescale  1 ns / 100 ps
module test;

`include "../axi_testing.vh"

`define assert_eq(L, R) \
    $display("%s 0x%x === 0x%x", L===R ? "ok" : "not ok", L, R); \
    if(L!==R) $stop

always #5 ACLK <= ~ACLK; // 100MHz

reg evrClk = 0;
always #8 evrClk <= ~evrClk; // 125 MHz

reg [1:0] evrLinkPhase = 0;

reg evrLinkUp = 0;
reg [8:0] curEvt = 0, nextDBuf = 0;
reg [7:0] curDBus = 0;
wire [8:0] curBus = !evrLinkPhase[0] && nextDBuf!==9'hxxx ? nextDBuf : {1'b0, curDBus};
wire [15:0] evrRxChars = {curEvt[7:0], curBus[7:0]};
wire [1:0] evrRxCharIsK = {curEvt[8], curBus[8]};
reg  [8:0] nextCode;

reg [23:0] hwInputs = 0;
wire [23:0] hwOutputs;
reg [31:0] hwOutputsHist [0:7];

genvar pin, t;
for(pin=0; pin<8; pin=pin+1) begin : history
    for(t=1; t<32; t=t+1)
        always @(posedge evrClk or negedge evrClk)
            hwOutputsHist[pin][t] <= hwOutputsHist[pin][t-1];

    always @(posedge evrClk or negedge evrClk)
        hwOutputsHist[pin][0] <= hwOutputs[pin];
end
wire [31:0] hwOutputsHist3 = hwOutputsHist[3];

wire [23:0] evrActionStrobes;

ospreyEVR_v1_0 #(
    .C_S_AXI_ADDR_WIDTH(16),
    .DISTRIBUTED_BUFFER_ADDR_WIDTH(11),
    .HARDWARE_OUTPUT_COUNT(24),
    .SERDES_FACTOR(2),
    .ACTIVE_LOW_MASK(24'h0),
    .ACTION_STROBES_WIDTH(24)
) dut(
    .evrClk(evrClk),
    .evrBitClk(1'bx), // unused with SERDES_FACTOR=2
    .evrLinkUp(evrLinkUp),
    .evrRxChars(evrRxChars),
    .evrRxCharIsK(evrRxCharIsK),
    .evrHardwareOutputs(hwOutputs),
    .hwDriverIn_a(hwInputs),
    .evrPPSstrobe(),
    .evrPPSmarker(),
    .evrActionStrobes(evrActionStrobes),
    .evrDistributedBus(),
    .evrTimestampValid(),
    .evrTimestamp(),
    .sysTimestamp(),
    .s_axi_aclk(ACLK),
    .s_axi_aresetn(ARESETn),
    .s_axi_arvalid(ARVALID),
    .s_axi_arready(ARREADY),
    .s_axi_arprot(3'b000),
    .s_axi_araddr(ARADDR),
    .s_axi_rdata(RDATA),
    .s_axi_rvalid(RVALID),
    .s_axi_rready(RREADY),
    .s_axi_rresp(RRESP),
    .s_axi_awvalid(AWVALID),
    .s_axi_awready(AWREADY),
    .s_axi_awprot(3'b000),
    .s_axi_awaddr(AWADDR),
    .s_axi_wvalid(WVALID),
    .s_axi_wready(WREADY),
    .s_axi_wstrb(4'b0000),
    .s_axi_wdata(WDATA),
    .s_axi_bvalid(BVALID),
    .s_axi_bready(BREADY),
    .s_axi_bresp(BRESP)
);

`ifdef __ICARUS__
initial begin
    #10000
    $display("Timeout!");
    $stop;
end
`endif

integer currentCase = 0;
initial begin
`ifdef __ICARUS__
    string vcd;
    if($value$plusargs("vcd=%s", vcd)) begin
        $display("# Dump to %s", vcd);
        $dumpfile(vcd);
        $dumpvars(0,test);
    end
`endif

    $display("Reset");
    @(posedge ACLK);
    ARESETn <= 0;
    @(posedge ACLK);
    ARESETn <= 1;

    start_case("After reset");
    axi.read(4 * dut.REG_INDEX_CSR, {
        14'h0, // unused
        4'd11, // DISTRIBUTED_BUFFER_ADDR_WIDTH
        1'b0, // ACTIVE_LOW_OUTPUTS
        4'd2, // SERDES_FACTOR
        5'd24, // HARDWARE_OUTPUT_COUNT
        4'h0 // status bits
    });

    start_case("Remap outputs");
    // phys | logical (zero indicies)
    //    2 | 4
    //    4 | 3
    //    3 | 2
    axi.write(4 * dut.REG_INDEX_RAVEL,    {16'd2, 16'd4});
    axi.write(4 * dut.REG_INDEX_RAVEL,    {16'd4, 16'd3});
    axi.write(4 * dut.REG_INDEX_RAVEL,    {16'd3, 16'd2});

    start_case("Static 1/0 2nd output");
    `assert_eq(hwOutputs, 8'h00);
    $display("# select second output");
    axi.write(4 * dut.REG_INDEX_TRIGGER_SELECT, 32'd1);
    axi.write(4 * dut.REG_INDEX_TRIGGER_CONTROL, {
        13'hx,
        dut.outputDriver[0].ospreyEVRoutputDriver_i.SRCSEL_ZERO,
        6'hx, 2'b00, // falling edge
        6'hx, 2'b11 // rising edge
    });
    `assert_eq(hwOutputs, 8'h00);
    axi.write(4 * dut.REG_INDEX_TRIGGER_CONTROL, {
        13'hx,
        dut.outputDriver[0].ospreyEVRoutputDriver_i.SRCSEL_ONE,
        6'hx, 2'b00, // falling edge
        6'hx, 2'b11 // rising edge
    });
    repeat(4) @(posedge evrClk); // latency...
    `assert_eq(hwOutputs, 8'h02);

    start_case("Pulse 3rd output");
    axi.write(4 * dut.REG_INDEX_TRIGGER_SELECT, 32'd2);
    axi.write(4 * dut.REG_INDEX_TRIGGER_CONTROL, {
        13'hx,
        dut.outputDriver[0].ospreyEVRoutputDriver_i.SRCSEL_PULSE,
        6'hx, 2'b00, // falling edge
        6'hx, 2'b00 // rising edge
    });
    axi.write(4 * dut.REG_INDEX_TRIGGER_DELAY, 32'd0); // delay zero (establish latency)
    axi.write(4 * dut.REG_INDEX_TRIGGER_WIDTH, 32'd3);
    axi.write(4 * dut.REG_INDEX_ACTION_RAM, {14'hx, 2'b10, 8'd2, 8'd15}); // event 15 triggers 3rd action
    axi.read (4 * dut.REG_INDEX_ACTION_RAM, 32'h00000004);
    @(negedge evrClk);
    evrLinkUp <= 1;
    nextCode <= 9'd15;
    hwOutputsHist[3] <= 16'hx;
    while(!evrActionStrobes[2]) // exclude latency related to event decode/lookup
        @(posedge evrClk);
    $display("# action bit 3 delay 0");
    repeat(10) @(posedge evrClk); // measure delay relative to strobe, look back 12 ticks
    $display("X 32'b%b", hwOutputsHist[3]);
    `assert_eq(hwOutputsHist[3], 32'b00000000000000000111111000000000);

    axi.write(4 * dut.REG_INDEX_TRIGGER_DELAY, 32'd2); // delay 2
    axi.write(4 * dut.REG_INDEX_TRIGGER_WIDTH, 32'd3);
    @(negedge evrClk);
    nextCode <= 9'd15;
    hwOutputsHist[3] <= 16'hx;
    while(!evrActionStrobes[2])
        @(posedge evrClk);
    $display("# action bit 3 delay 2");
    repeat(10) @(posedge evrClk);
    $display("X 32'b%b", hwOutputsHist[3]);
    `assert_eq(hwOutputsHist[3], 32'b00000000000000000000011111100000);

    $display("# action bit 3 delay 1.5");
    axi.write(4 * dut.REG_INDEX_TRIGGER_CONTROL, {
        13'hx,
        dut.outputDriver[0].ospreyEVRoutputDriver_i.SRCSEL_PULSE,
        6'hx, 2'b01, // falling edge
        6'hx, 2'b10 // rising edge
    });
    axi.write(4 * dut.REG_INDEX_TRIGGER_WIDTH, 32'd2);
    @(negedge evrClk);
    nextCode <= 9'd15;
    hwOutputsHist[3] <= 16'hx;
    while(!evrActionStrobes[2])
        @(posedge evrClk);
    $display("# action bit 3 delay 1.5");
    repeat(10) @(posedge evrClk);
    $display("X 32'b%b", hwOutputsHist[3]);
    `assert_eq(hwOutputsHist[3], 32'b00000000000000000000111111000000);

    start_case("Clear action");
    axi.write(4 * dut.REG_INDEX_ACTION_RAM, {14'hx, 2'b00, 8'd3, 8'd15}); // event 15 read 4th action
    axi.read (4 * dut.REG_INDEX_ACTION_RAM, 32'h00000004);
    axi.write(4 * dut.REG_INDEX_ACTION_RAM, {14'hx, 2'b01, 8'd2, 8'd15}); // event 15 triggers 3rd action
    axi.read (4 * dut.REG_INDEX_ACTION_RAM, 32'h00000000);

    start_case("Clock passthrough");
    axi.write(4 * dut.REG_INDEX_TRIGGER_CONTROL, {
        13'hx,
        dut.outputDriver[0].ospreyEVRoutputDriver_i.SRCSEL_CLOCK,
        8'hx, // falling edge
        8'hx // rising edge
    });
    repeat(32) @(posedge evrClk);
    $display("X 32'b%b", hwOutputsHist[3]);
    `assert_eq(hwOutputsHist[3], 32'b01010101010101010101010101010101);

    start_case("ClkDivider /2");
    axi.write(4 * dut.REG_INDEX_TRIGGER_CONTROL, {
        13'hx,
        dut.outputDriver[0].ospreyEVRoutputDriver_i.SRCSEL_CLKDIV,
        8'hx, // falling edge
        8'hx // rising edge
    });
    axi.write(4 * dut.REG_INDEX_CLKDIV, {16'd0, 16'd0});
    repeat(32) @(posedge evrClk);
    $display("X 32'b%b", hwOutputsHist[3]);
    `assert_eq(hwOutputsHist[3], 32'b01100110011001100110011001100110);

    start_case("ClkDivider /5");
    @(posedge evrClk);
    axi.write(4 * dut.REG_INDEX_CLKDIV, {16'd1, 16'd2}); // low 2 ticks, high 3 ticks
    repeat(32) @(posedge evrClk);
    $display("X 32'b%b", hwOutputsHist[3]);
    `assert_eq(hwOutputsHist[3], 32'b11111000011111100001111110000111);

    start_case("FIFO");
    axi.write(4 * dut.REG_INDEX_ACTION_RAM, {14'hx, 2'b10, 8'd25, 8'd125}); // event 125 read FIFO action
    axi.read (4 * dut.REG_INDEX_ACTION_RAM, 32'h02000000);
    axi.read (4 * dut.REG_INDEX_FIFO_EVENT, 32'h000000xx);
    @(negedge evrClk);
    nextCode <= 9'd125;
    while(!dut.evrRawActions[25])
        @(posedge evrClk);
    // TODO: simulate xpm_fifo_async
    `assert_eq(dut.evrFifoWriteData[71-:8], 8'd125);

    start_case("DBUF");
    axi.read(4 * dut.REG_INDEX_DBUF_CSR, 32'h0);

    $display("# send 0xdeadbeef");
    @(negedge evrClk);
    while(curEvt!=9'h1bc) // K28.5
        @(negedge evrClk);
    // wait 0 or 2 ticks
    //@(negedge evrClk);
    send_dbuf(9'h11c); // K28.0
    send_dbuf(9'h001);
    send_dbuf(9'h002);
    send_dbuf(9'h003);
    send_dbuf(9'h004);
    send_dbuf(9'h005);
    send_dbuf(9'h006);
    send_dbuf(9'h13c); // K28.1
    send_dbuf(9'h0ff); // checksum
    send_dbuf(9'h0ea); // ..

    @(posedge evrClk);
    axi.read(4 * dut.REG_INDEX_DBUF_CSR, {16'h8, 16'd6});

    axi.read(16'h8000, 32'h04030201); // LSBF
    axi.read(16'h8004, 32'hxxxx0605);

    start_case("End");
`ifdef __ICARUS__
    #10
    $finish();
`endif
end

task start_case;
    input string label;
begin
    currentCase = currentCase + 1;
    $display("### CASE %d %s", currentCase, label);
end
endtask

task send_dbuf;
    input [8:0] val;
begin
    $display("# DBUF <- 0x%03x", val);
    nextDBuf <= val;
    repeat(2) @(negedge evrClk);
    nextDBuf <= 9'hxxx;
end
endtask

always @(negedge evrClk) begin
    evrLinkPhase <= evrLinkPhase + 1;

    if(nextCode!=0) begin
        $display("# Send 0x%02x", nextCode);
        curEvt <= {1'b0, nextCode};
        nextCode <= 9'hxxx;
    end else if(evrLinkPhase==0) begin
        curEvt <= 9'h1bc; // K28.5
    end else begin
        curEvt <= 0;
    end
end

endmodule
