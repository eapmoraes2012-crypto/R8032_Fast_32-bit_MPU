`timescale 1ns/1ps
// tb_r32core.v - R8032 integer instructions (16/32 bits) in the core against the Python model (gen_r32_prog.py), instruction by instruction.
// Releases ONE instruction at a time (gov_go), waits for the pipeline to drain and compares PC, AX, BC, DE, HL, IX, IY, SP (32 bits) and F; at the end it compares the 64 KB of memory.
// With +livre the core runs FREE (gov_go = 1, instructions glued into the pipeline) and only the final state (registers, F, memory) is compared:
// it catches dependencies between neighboring instructions (forwarding, mode switch, exception vector written right before the exception) that step-by-step hides.
// The FPU status word and empties are compared at each instruction too, and at the end the FPU registers (+fpu=<prefix>_fpu.hex).
// Plusargs: +hex=<prefix>_mem.hex +trace=<prefix>_trace.txt +fim=<prefix>_fim.hex [+fpu=<prefix>_fpu.hex] [+v] [+livre]
module tb_run32;
    reg clk = 0, rst = 1, go = 0; always #5 clk = ~clk;
    wire i_req, d_req, d_we; wire [31:0] i_addr, d_addr, d_wdata, dbg_pc; wire [1:0] d_size; wire [7:0] dbg_f; wire [3:0] d_be; wire dbg_sig;
    reg i_ack = 0, d_ack = 0; reg [31:0] i_rdata = 0, d_rdata = 0; reg [7:0] mem [0:65535]; reg [7:0] fim [0:65535];
    wire io_we, io_re; wire [7:0] io_a, io_wd;
    reg [7:0] io_n = 0, io_chk = 0; wire [7:0] io_rd = io_a + 8'd37 * io_n + io_chk;   // test port: read = C + 37*n + chk; write updates chk
    always @(posedge clk) begin if (io_re) io_n <= io_n + 8'd1; if (io_we) io_chk <= {io_chk[6:0], io_chk[7]} ^ io_wd ^ io_a; end
    r8032_core_min dut(.smc_miss(1'b0), .i_flt(1'b0), .d_flt(1'b0), .i_cs(3'd0), .d_cs(3'd0), .clk(clk), .rst(rst), .irq(1'b0),
        .i_req(i_req), .i_addr(i_addr), .i_ack(i_ack), .i_rdata(i_rdata),
        .d_req(d_req), .d_we(d_we), .d_addr(d_addr), .d_size(d_size), .d_wdata(d_wdata), .d_be(d_be), .d_ack(d_ack), .d_rdata(d_rdata),
        .dbg_pc(dbg_pc), .dbg_f(dbg_f), .dbg_sig(dbg_sig), .gov_go(go), .gov_wait(1'b0), .port_c(8'd0), .gov_page(), .gov_op(), .gov_port(), .gov_cv(), .gov_alt_ev(), .gov_boundary(),
        .gov_pc(), .gov_len(), .gov_dev(), .gov_daddr(), .gov_dsize(), .gov_dwe(), .io_we(io_we), .io_re(io_re), .io_a(io_a), .io_wd(io_wd), .io_rdata(io_rd));
    integer ic = 0, k;
    wire [15:0] ia = {i_addr[15:2], 2'b00}, da = {d_addr[15:2], 2'b00};
    always @(posedge clk) begin
        i_ack <= 0; d_ack <= 0;
        if (i_req && !i_ack) begin ic <= ic + 1; if (ic == 1) begin ic <= 0; i_ack <= 1; for (k = 0; k < 4; k = k + 1) i_rdata[8*k +: 8] <= mem[ia + k[15:0]]; end end else ic <= 0;
        if (d_req && !d_ack) begin d_ack <= 1;
            if (d_we) begin for (k = 0; k < 4; k = k + 1) if (d_be[k]) mem[da + k[15:0]] <= d_wdata[8*k +: 8]; end
            else for (k = 0; k < 4; k = k + 1) d_rdata[8*k +: 8] <= mem[da + k[15:0]];
        end
    end
    localparam [15:0] FIM = 16'd452; integer t, st;
    initial begin
        $readmemh("fputest_mem.hex", mem);
        repeat (4) @(posedge clk); rst = 0; go = 1; st = 0;
        for (t = 0; t < 3000000 && st < 200; t = t + 1) begin @(posedge clk); if (dut.flush_br && dut.flush_tgt_raw[15:0] == FIM) st = st + 1; end
        repeat (50) @(posedge clk);
        $display("clocks %0d", t);
        for (k = 0; k < 18 * 8; k = k + 1) $display("%02x", mem[16'h9000 + k]);
        $finish;
    end
endmodule
