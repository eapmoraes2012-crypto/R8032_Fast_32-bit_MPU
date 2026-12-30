`timescale 1ns/1ps
// tb_wait.v - clocks per instruction in NATIVE mode, full SoC (real uop/main ROMs), program in SDRAM through MMU (bypass) + caches + arbiters.
// +k=<kind> selects the loop body (see below); prints clocks/instruction and where the clocks go (fetch starvation, decode phases, holds).
module tb_wait;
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
    integer MIX = 8, j, loop0, errs = 0, k, n_ow = 0, n_ir = 0; reg [31:0] ppc = 0; integer it=0, it0, cyc=0, c0; always @(posedge clk) begin cyc <= cyc + 1; ppc <= dbg_pc; if (dbg_pc == loop0 && ppc != loop0) it <= it + 1; end
    reg [15:0] retpc = 0; reg [7:0] lw_a = 0, lw_d = 0; reg [31:0] pm [0:1023];
    always @(posedge clk) begin if (iox_we) begin n_ow <= n_ow + 1; lw_a <= iox_a; lw_d <= iox_wd; end if (iox_re) n_ir <= n_ir + 1; end
    function [7:0] pb(input [23:0] pa); reg [31:0] q; begin q = mdl.mem[pa>>2]; pb = q >> (8*(pa&3)); end endfunction
    task wio(input [7:0] ad, input [7:0] d); begin @(posedge clk); #1 io_a = ad; io_wd = d; io_we = 1; @(posedge clk); #1 io_we = 0; end endtask
    task chk(input [255:0] nome, input [63:0] got, input [63:0] exp);
        if (got !== exp) begin errs = errs + 1; $display("ERROR %0s: got %h expected %h", nome, got, exp); end
    endtask
    reg [7:0] by [0:511]; reg [31:0] w; integer p;
    task emit(input [7:0] x); begin by[p] = x; p = p + 1; end endtask
    task ldrr(input [2:0] rr, input [15:0] v); begin emit(8'hED); emit(8'h22); emit(8'h06); emit((rr == 3'd7) ? 8'h00 : (rr == 3'd0) ? 8'h10 : (rr == 3'd2) ? 8'h20 : 8'h30); emit(v[7:0]); emit(v[15:8]); end endtask   // REV15: LDW rr,nn (old code BC 0, DE 2, HL 4, AX 7)
    task mtcr(input [4:0] n); begin emit(8'hED); emit(8'h25); emit(8'h60 | n); end endtask
    task mfcr(input [4:0] n); begin emit(8'hED); emit(8'h25); emit(8'h40 | n); end endtask
    function [31:0] rf(input integer n); rf = dut.u_sys.u_cpu.u_core.u_rf1.mem_a[n]; endfunction
    always @(posedge clk) begin if (i_fault) nfi <= nfi + 1; if (d_fault) nfd <= nfd + 1; end
    wire [31:0] r43 = dut.u_sys.u_cpu.u_core.u_rf1.mem_a[43], r44 = dut.u_sys.u_cpu.u_core.u_rf1.mem_a[44], r45 = dut.u_sys.u_cpu.u_core.u_rf1.mem_a[45];

    // stall accounting (core front-end)
    integer c_starve = 0, c_dec = 0, c_hold = 0, c_issue = 0, c_ireq = 0, c_dreq = 0, nfetch = 0;
    wire cv_dv = dut.u_sys.u_cpu.u_core.dv, cv_wq = dut.u_sys.u_cpu.u_core.wq_v, cv_hold = dut.u_sys.u_cpu.u_core.hold, cv_issue = dut.u_sys.u_cpu.u_core.issue;
    wire [5:0] cv_q = dut.u_sys.u_cpu.u_core.qcnt;
    reg meas = 0;
    wire c_i_req_w = dut.c_i_req, c_i_ack_w = dut.c_i_ack;
    always @(posedge clk) if (meas) begin
        if (!cv_dv && !cv_wq && cv_q < 13) c_starve <= c_starve + 1;
        if (cv_dv && !cv_issue && !cv_hold) c_dec <= c_dec + 1;
        if (cv_hold) c_hold <= c_hold + 1;
        if (cv_issue) c_issue <= c_issue + 1;
        if (c_i_req_w) c_ireq <= c_ireq + 1;
        if (c_i_req_w && c_i_ack_w) nfetch <= nfetch + 1;
    end
    integer kind = 0, NI = 0, sub = 0, ncons = 0, nc0 = 0; always @(posedge clk) if (dut.u_sys.u_cpu.u_core.consume) ncons <= ncons + 1;
    integer jra = -1, npass = 0; always @(posedge clk) if (meas && dut.u_sys.u_cpu.u_core.consume && dut.u_sys.u_cpu.u_core.dpc[15:0] == loop0[15:0]) npass <= npass + 1;   // REV14: loop passes (block kinds)
    task body1; begin
        case (kind)
        0: begin emit(8'h00); NI = NI + 1; end                                   // NOP
        1: begin emit(8'h78); NI = NI + 1; end                                   // LD A,B
        2: begin emit(8'hED); emit(8'h20); emit(8'h11); emit(8'h33); NI = NI + 1; end         // ADDL HL,BC (REV13: ADDL HL,HL,BC)
        3: begin emit(8'hED); emit(8'h22); emit(8'h01); emit(8'h32); NI = NI + 1; end         // LDL HL,(DE)
        4: begin emit(8'hED); emit(8'h22); emit(8'h07); emit(8'h10); emit(8'h11); emit(8'h22); emit(8'h33); emit(8'h44); NI = NI + 1; end // LDL BC,imm32
        5: begin emit(8'hED); emit(8'h22); emit(8'h03); emit(8'h13); NI = NI + 1; end         // LDL (BC),HL (store: 11 aaa sss)
        6: begin emit(8'hC5); emit(8'hD1); NI = NI + 2; end                      // PUSH BC ; POP DE
        7: begin emit(8'h09); NI = NI + 1; end                                   // ADD HL,BC
        8: begin emit(8'hED); emit(8'h23); emit(8'h29); emit(8'h00); emit(8'h00); emit(8'h00); emit(8'h00); NI = NI + 2; end   // CALLL sub (patched) + RETL in sub
        9: begin emit(8'hCD); emit(8'h00); emit(8'h00); NI = NI + 2; end         // CALL sub (patched) + RET in sub
        10: begin emit(8'hED); emit(8'h20); emit(8'h11); emit(8'h32); NI = NI + 1; end       // ADDL HL,DE,BC
        11: begin emit(8'hED); emit(8'h20); emit(8'hF1); emit(8'h32); NI = NI + 1; end       // MULL HL,DE,BC
        12: begin emit(8'hED); emit(8'h22); emit(8'h41); emit(8'h13); NI = NI + 1; end       // LDL HL,(IX+BC)
        13: begin emit(8'hED); emit(8'h22); emit(8'h44); emit(8'h17); NI = NI + 1; end       // LD A,(IX+BC)
        14: begin emit(8'hED); emit(8'h22); emit(8'h29); emit(8'h03); emit(8'h00); emit(8'h02); NI = NI + 1; end   // LDL HL,(PC+200h)
        15: begin emit(8'hED); emit(8'h22); emit(8'h2E); emit(8'h03); emit(8'h00); emit(8'h02); NI = NI + 1; end   // LEAL HL,(PC+200h)
        16: begin emit(8'hED); emit(8'h22); emit(8'h22); emit(8'h30); emit(8'h10); emit(8'h00); NI = NI + 1; end   // LDL HL,(IX+10h) (for comparison)
        17: begin emit(8'hED); emit(8'h22); emit(8'h43); emit(8'h13); NI = NI + 1; end       // LDL (IX+BC),HL
        18: begin emit(8'hED); emit(8'h22); emit(8'h0D); emit(8'h32); NI = NI + 1; end       // REV14: LDZW HL,(DE)
        19: begin emit(8'hED); emit(8'h23); emit(8'h0F); emit(8'h30); NI = NI + 1; end       // RDCYC HL
        20: begin emit(8'hED); emit(8'h21); emit(8'h01); emit(8'h32); emit(8'h34); emit(8'h12); NI = NI + 1; end   // ADDL HL,DE,1234h
        21: begin emit(8'hED); emit(8'h21); emit(8'h40); emit(8'h32); NI = NI + 1; end       // CMOVL NZ,HL,DE
        22: begin emit(8'hED); emit(8'h20); emit(8'h71); emit(8'h32); NI = NI + 1; end       // MACL HL,DE,BC
        23: begin emit(8'hED); emit(8'h22); emit(8'h0C); emit(8'h32); NI = NI + 1; end       // LDZB HL,(DE)
        24: begin emit(8'hED); emit(8'h22); emit(8'h64); emit(8'h13); NI = NI + 1; end       // LDL HL,(IX+BC*4)
        25: begin emit(8'hED); emit(8'h22); emit(8'h7A); emit(8'hED); emit(8'h22); emit(8'h9A); NI = NI + 2; end   // PUSHM BC,IY ; POPM BC,IY
        26, 27: begin emit(8'h21); emit(8'h00); emit(kind == 26 ? 8'h04 : 8'h04); if (kind == 27) by[p-2] = 8'h01; emit(8'h11); emit(8'h00); emit(8'h08); emit(8'h01); emit(8'h00); emit(8'h01);
                emit(8'hED); emit(8'hB0); NI = NI + 4; end                      // LD HL,0400h/0500h ; LD DE,0800h ; LD BC,256 ; LDIR (26: word mode, 27: HL odd -> byte mode)
        28: begin emit(8'h21); emit(8'h00); emit(8'h04); emit(8'h11); emit(8'h00); emit(8'h08); emit(8'h01); emit(8'h40); emit(8'h00);
                emit(8'hED); emit(8'h22); emit(8'h13); NI = NI + 4; end         // LDIRL, 64 words
        29: begin emit(8'hED); emit(8'h22); emit(8'h10); emit(8'h32); NI = NI + 1; end       // XADDL HL,(DE)
        endcase
    end endtask
    initial begin
        if (!$value$plusargs("k=%d", kind)) kind = 2;
        for (k = 0; k < 512; k = k + 1) by[k] = 8'h00; p = 0;
        ldrr(7, 16'h00A5); emit(8'hD3); emit(8'h3D); ldrr(7, 16'h0001); emit(8'hD3); emit(8'h3E);   // NATIVE mode
        for (k = 0; k < 16; k = k + 1) emit(8'h00);
        emit(8'h31); emit(8'h00); emit(8'h30);        // LD SP,3000h
        ldrr(2, 16'h0100); ldrr(0, 16'h0110);         // DE = 0100h, BC = 0110h (data addresses)
        while (p % 8) emit(8'h00);
        loop0 = p; NI = 0;
        for (j = 0; j < ((kind >= 26 && kind <= 28) ? 1 : (kind == 4 || kind == 14 || kind == 15 || kind == 16 || kind == 25) ? 8 : 16); j = j + 1) body1;
        jra = p; emit(8'h18); emit(8'h00); by[p-1] = loop0 - p; NI = NI + 1;   // JR loop0
        sub = p;
        if (kind == 8) begin emit(8'hED); emit(8'h23); emit(8'h2C); end else begin emit(8'hC9); end   // RETL / RET
        for (k = loop0; k < sub - 2; k = k + 1) begin
            if (kind == 8 && by[k] == 8'hED && by[k+1] == 8'h23 && by[k+2] == 8'h29) begin by[k+3] = sub[7:0]; by[k+4] = sub[15:8]; end
            if (kind == 9 && by[k] == 8'hCD) begin by[k+1] = sub[7:0]; by[k+2] = sub[15:8]; end
        end
        for (k = 0; k < 128; k = k + 1) mdl.mem[k] = {by[4*k+3], by[4*k+2], by[4*k+1], by[4*k]};   // R8032: program bytes -> 32-bit SDRAM words
        repeat (4) @(posedge clk); rst = 0;
        wait (init_done);
        repeat (20000) @(posedge clk); it0 = it; c0 = cyc; nc0 = ncons; meas = 1; repeat (40000) @(posedge clk); meas = 0; it = it - it0; cyc = cyc - c0;
        // OPT: iterations from the instructions completed (consume) - counting the PC at loop0 misses passes when branches are predicted
        it = (ncons - nc0) / NI;
        $display("kind=%0d native=%b  instr/iter=%0d  iter=%0d  cycles=%0d  CPI=%0.2f", kind, nat, NI, it, cyc, 1.0*cyc/(it*NI));
        if (kind >= 26 && kind <= 28) $display("  regs: BC=%h DE=%h HL=%h", rf(1), rf(2), rf(3));
        if (kind >= 26 && kind <= 28) $display("  block: %0d passes, %0.1f clocks per pass (256 bytes + 4 instructions), %0.2f clocks/byte", npass, 1.0*cyc/npass, 1.0*cyc/npass/256.0);
        $display("  per instr: starve(fetch)=%0.2f decode=%0.2f hold=%0.2f issue=%0.2f | fetches/instr=%0.2f clocks/fetch=%0.2f",
                 1.0*c_starve/(it*NI), 1.0*c_dec/(it*NI), 1.0*c_hold/(it*NI), 1.0*c_issue/(it*NI), 1.0*nfetch/(it*NI), 1.0*c_ireq/(nfetch>0?nfetch:1));
        if (kind == 4) begin $display("  pc=%h loop0=%h qcnt=%0d dv=%b bs=%0d BC=%h", dbg_pc, loop0, cv_q, cv_dv, dut.u_sys.u_cpu.u_core.bs, rf(1)); end
        $finish;
    end
endmodule
