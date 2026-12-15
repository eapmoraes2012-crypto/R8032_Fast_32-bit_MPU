`timescale 1ns/1ps
// tb_bench.v - Z80 benchmark programs (bench/bench.asm) in NATIVE mode on the full SoC: clocks from START (80h) to DONE (40h) and RESULT check.
// +b=<n> selects bench/b<n>.hex, +exp=<hex> the expected RESULT (16 bits). b21-b26: the same six benchmarks written with R8032 instructions
// (bench/bench32_<n>.asm; b22 and b25 need +hex2=bench/b2.hex / b5.hex +at2=800: their input bytes, as the Z80 versions read them).
module tb_bench;
    wire mmu_en_w, mmu_user_w; integer sc = 1; integer nfi = 0, nfd = 0; reg clk = 0, rst = 1; always #5 clk = ~clk;
    reg io_we = 0, io_re = 0; reg [7:0] io_a = 0, io_wd = 0; wire [7:0] io_rd; wire io_oe, iox_we, iox_re; wire [7:0] iox_a, iox_wd;
    wire nat, csel, z80, rom, mbusy, cv, dbg_sig, init_done, fifo_irq, fifo_rst, fbi, fbd, i_fault, d_fault; wire [2:0] ic, dc; wire [31:0] dbg_pc; wire [7:0] dbg_f, fm_rd;
    wire s_cke, s_cs_n, s_ras_n, s_cas_n, s_we_n, s_dq_oe; wire [3:0] s_dqm; wire [1:0] s_ba; wire [10:0] s_a; wire [31:0] s_dq_o, mdq;
    reg [31:0] dq_in; always @* dq_in = mdq;
    r8032_soc #(.INIT_CYC(2000)) dut(.clk(clk), .rst(rst), .irq(1'b1),
        .io_we(io_we), .io_re(io_re), .io_a(io_a), .io_wd(io_wd), .io_rd(io_rd), .io_oe(io_oe), .io_x_we(iox_we), .io_x_re(iox_re), .io_x_a(iox_a), .io_x_wd(iox_wd), .io_x_rd(8'h5A), .port_c(8'd0),
        .sb_we(1'b0), .sb_re(1'b0), .sb_a(14'd0), .sb_wd(8'd0), .sb_rd(), .fm_we(1'b0), .fm_re(1'b0), .fm_a(2'd0), .fm_wd(8'd0), .fm_rd(fm_rd), .fifo_irq(fifo_irq), .fifo_rst(fifo_rst),
        .native32(nat), .clk_sel(csel), .is_z80(z80), .is_rom(rom), .mode_busy(mbusy), .dbg_pc(dbg_pc), .dbg_f(dbg_f), .dbg_sig(dbg_sig), .gov_cv(cv),
        .fl_busy_i(fbi), .fl_busy_d(fbd), .mmu_en(mmu_en_w), .mmu_user(mmu_user_w),
        .i_fault(i_fault), .d_fault(d_fault), .i_cause(ic), .d_cause(dc),
        .init_done(init_done), .s_cke(s_cke), .s_cs_n(s_cs_n), .s_ras_n(s_ras_n), .s_cas_n(s_cas_n), .s_we_n(s_we_n), .s_dqm(s_dqm), .s_ba(s_ba), .s_a(s_a),
        .s_dq_o(s_dq_o), .s_dq_oe(s_dq_oe), .s_dq_i(dq_in));
    sdram_model mdl(.clk(clk), .cke(s_cke), .cs_n(s_cs_n), .ras_n(s_ras_n), .cas_n(s_cas_n), .we_n(s_we_n), .dqm(s_dqm), .ba(s_ba), .a(s_a), .dq_i(s_dq_o), .dq_oe(s_dq_oe), .dq_o(mdq));
    integer nwi = 0, nwd = 0; always @(posedge clk) begin if (dut.u_mem.iw_accept) nwi <= nwi + 1; if (dut.u_mem.dw_accept) nwd <= nwd + 1; end
    reg [31:0] img [0:16383]; integer k, k2, bn, nw, expv, cyc = 0, c0 = -1, c1 = -1; reg [1023:0] fn;
    always @(posedge clk) begin cyc <= cyc + 1; if (cyc % 50000 == 0 && $test$plusargs("trace")) $display("cyc %0d pc %h", cyc, dbg_pc); if (dbg_pc == 32'h80 && c0 < 0) begin c0 <= cyc; $display("mark_start @%0d", cyc); end if (dbg_pc == 32'h40 && c0 >= 0 && c1 < 0) c1 <= cyc; end
    // profile: clocks with B empty (front end), B waiting (issue rules), memory hold, issue; branch redirects (mispredictions) in X2
    integer p_fe = 0, p_wt = 0, p_hd = 0, p_is = 0, p_fl = 0;
    wire cc_dv = dut.u_sys.u_cpu.u_core.dv, cc_hd = dut.u_sys.u_cpu.u_core.hold, cc_is = dut.u_sys.u_cpu.u_core.issue, cc_fl = dut.u_sys.u_cpu.u_core.br_fl;
    always @(posedge clk) if (c0 >= 0 && c1 < 0) begin
        if (cc_hd) p_hd <= p_hd + 1; else if (cc_is) p_is <= p_is + 1; else if (cc_dv) p_wt <= p_wt + 1; else p_fe <= p_fe + 1;
        if (cc_fl) p_fl <= p_fl + 1;
    end
    integer n_iss = 0; always @(posedge clk) if (c0 >= 0 && c1 < 0 && dut.u_sys.u_cpu.u_core.consume) n_iss <= n_iss + 1;
    initial begin
        if (!$value$plusargs("b=%d", bn)) bn = 1;
        if (!$value$plusargs("exp=%h", expv)) expv = -1;
        if (!$value$plusargs("words=%d", nw)) nw = 256;                     // image size (Dhrystone: dhry/d*.hex, +hex=)
        if (!$value$plusargs("hex=%s", fn)) $sformat(fn, "bench/b%0d.hex", bn);
        $readmemh(fn, img);
        for (k = 0; k < nw; k = k + 1) mdl.mem[k] = img[k];
        // optional second image (+hex2=<file> +at2=<word index>), e.g. code placed in a MegaRAM bank
        if ($value$plusargs("hex2=%s", fn) && $value$plusargs("at2=%h", k2)) begin for (k = 0; k < 256; k = k + 1) img[k] = 32'd0; $readmemh(fn, img); for (k = 0; k < 256; k = k + 1) mdl.mem[k2 + k] = img[k]; end
        repeat (4) @(posedge clk); rst = 0;
        wait (init_done);
        fork begin wait (c1 >= 0); end begin repeat (20000000) @(posedge clk); end join_any
        repeat (300) @(posedge clk);
        if (c1 < 0) $display("bench %0d: TIMEOUT pc=%h", bn, dbg_pc);
        else $display("bench %0d: clocks=%0d instructions=%0d CPI=%0.2f RESULT=%h %0s", bn, c1 - c0, n_iss, 1.0*(c1-c0)/n_iss, mdl.mem[20][15:0],
                      (expv < 0) ? "" : (mdl.mem[20][15:0] == expv[15:0]) ? "OK" : "WRONG");
        if (c1 >= 0) $display("   profile %%: front-end %0.1f  issue-wait %0.1f  mem-hold %0.1f  issue %0.1f | redirects %0d (%0.1f per 100 instr)",
                      100.0*p_fe/(c1-c0), 100.0*p_wt/(c1-c0), 100.0*p_hd/(c1-c0), 100.0*p_is/(c1-c0), p_fl, 100.0*p_fl/n_iss);
        if (!$value$plusargs("nd=%d", k2)) k2 = 64; for (k = 0; k < k2; k = k + 1) $display("D %0d %h", k, mdl.mem[(32'hB000 >> 2) + k]);
        $finish;
    end
endmodule
