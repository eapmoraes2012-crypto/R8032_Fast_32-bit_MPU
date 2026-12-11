`timescale 1ns/1ps
// tb_bench.v - Z80 benchmark programs (bench/bench.asm) in NATIVE mode on the full SoC: clocks from START (80h) to DONE (40h) and RESULT check.
// +b=<n> selects bench/b<n>.hex, +exp=<hex> the expected RESULT (16 bits).
module tb_soc_r32;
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

    reg [7:0] mem8 [0:65535]; reg [7:0] fim [0:65535]; reg [31:0] e [0:7]; reg [31:0] t[0:7]; reg [7:0] e_f; reg [15:0] e_sw, e_emp;
    integer fd, rc, k, n = 0, errs = 0, tmo, merr = 0; reg [1023:0] fhex, ftrace, ffim;
    wire [31:0] cnpc = dut.u_sys.u_cpu.u_core.npc;
    integer ns = 0, nsh = 0; always @(posedge clk) begin if (dut.u_mem.s_fast) ns <= ns + 1; end
    initial begin
        if (!$value$plusargs("hex=%s", fhex) || !$value$plusargs("trace=%s", ftrace) || !$value$plusargs("fim=%s", ffim)) begin $display("missing args"); $finish; end
        $readmemh(fhex, mem8); $readmemh(ffim, fim);
        for (k = 0; k < 16384; k = k + 1) mdl.mem[k] = {mem8[4*k+3], mem8[4*k+2], mem8[4*k+1], mem8[4*k]};
        fd = $fopen(ftrace, "r"); rc = 11;
        while (rc == 11) begin rc = $fscanf(fd, "%h %h %h %h %h %h %h %h %h %h %h", t[0], t[1], t[2], t[3], t[4], t[5], t[6], t[7], e_f, e_sw, e_emp);
            if (rc == 11) begin n = n + 1; for (k = 0; k < 8; k = k + 1) e[k] = t[k]; end end
        repeat (4) @(posedge clk); rst = 0;
        wait (init_done); tmo = 0;
        while (!(dut.u_sys.u_cpu.u_core.flush_br && dut.u_sys.u_cpu.u_core.flush_tgt_raw == e[0])) begin @(posedge clk); tmo = tmo + 1; if (tmo > 20000000) begin $display("ERROR: did not reach the end pc=%h", cnpc); errs = errs + 1; tmo = -1; disable chk; end end
        repeat (400) @(posedge clk);
        begin : chk
        for (k = 1; k < 8; k = k + 1) ;
        if (dut.u_sys.u_cpu.u_core.u_rf1.mem_a[0] !== e[1]) begin errs = errs + 1; $display("DIVERG AX core %h model %h", dut.u_sys.u_cpu.u_core.u_rf1.mem_a[0], e[1]); end
        if (dut.u_sys.u_cpu.u_core.u_rf1.mem_a[1] !== e[2]) begin errs = errs + 1; $display("DIVERG BC"); end
        if (dut.u_sys.u_cpu.u_core.u_rf1.mem_a[2] !== e[3]) begin errs = errs + 1; $display("DIVERG DE"); end
        if (dut.u_sys.u_cpu.u_core.u_rf1.mem_a[3] !== e[4]) begin errs = errs + 1; $display("DIVERG HL"); end
        if (dut.u_sys.u_cpu.u_core.u_rf1.mem_a[9] !== e[5]) begin errs = errs + 1; $display("DIVERG IX"); end
        if (dut.u_sys.u_cpu.u_core.u_rf1.mem_a[10] !== e[6]) begin errs = errs + 1; $display("DIVERG IY"); end
        if (dut.u_sys.u_cpu.u_core.u_rf1.mem_a[11] !== e[7]) begin errs = errs + 1; $display("DIVERG SP"); end
        for (k = 0; k < 65536; k = k + 1) if (mdl.mem[k/4][8*(k%4) +: 8] !== fim[k]) begin merr = merr + 1; if (merr <= 5) $display("MEMORY differs at %h: soc %h model %h", k[15:0], mdl.mem[k/4][8*(k%4) +: 8], fim[k]); end
        end
        begin : cks integer q; reg [31:0] ck; ck = 0; for (q = 0; q < (1<<21); q = q + 1) ck = {ck[30:0], ck[31]} ^ mdl.mem[q];
          $display("CKSUM mem=%h ax=%h bc=%h de=%h hl=%h ix=%h iy=%h sp=%h f=%h", ck, dut.u_sys.u_cpu.u_core.u_rf1.mem_a[0], dut.u_sys.u_cpu.u_core.u_rf1.mem_a[1], dut.u_sys.u_cpu.u_core.u_rf1.mem_a[2], dut.u_sys.u_cpu.u_core.u_rf1.mem_a[3], dut.u_sys.u_cpu.u_core.u_rf1.mem_a[9], dut.u_sys.u_cpu.u_core.u_rf1.mem_a[10], dut.u_sys.u_cpu.u_core.u_rf1.mem_a[11], dut.u_sys.u_cpu.u_core.fl); end
        $display("FBUFDUMP %h %h %h %h %h", mdl.mem[16'h9000/4+1], mdl.mem[16'h9000/4], mdl.mem[16'h9010/4+1], mdl.mem[16'h9010/4], mdl.mem[16'h9040/4]);
        $display("F20 %h %h F30 %h %h", mdl.mem[16'h9020/4+1], mdl.mem[16'h9020/4], mdl.mem[16'h9030/4+1], mdl.mem[16'h9030/4]);
        $display("SOC R32: %0d instr, %0d errs, %0d mem bytes differ, spec acks %0d, viol %0d -> %0s", n, errs, merr, ns, mdl.viol, (errs == 0 && merr == 0 && mdl.viol == 0) ? "OK" : "FAIL");
        $finish;
    end
endmodule
