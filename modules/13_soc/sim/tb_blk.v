`timescale 1ns/1ps
// tb_blk.v - native-mode clocks of LDIR / CPIR (and LDI / CPI), full SoC, code and data from SDRAM through the caches.
// Each case: setup HL/DE/BC/A, OUT (40h),A ; block instruction ; OUT (41h),A. Clocks = time between the two OUTs - baseline (empty).
// Each case runs twice in a row: the first pass is cold (data not in the D-cache), the second warm.
module tb_blk;
    wire mmu_en_w, mmu_user_w; reg clk = 0, rst = 1; always #5 clk = ~clk;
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
    integer cyc = 0; always @(posedge clk) cyc <= cyc + 1;
    integer nlog = 0; integer tlog [0:255]; reg pwe = 0;
    always @(posedge clk) begin pwe <= iox_we; if (iox_we && !pwe) begin tlog[nlog] <= cyc; nlog <= nlog + 1; end end
    reg [7:0] by [0:4095]; integer p, k, ncase = 0, c, j;
    integer cop [0:63], cn [0:63], cmatch [0:63], covr [0:63];
    task emit(input [7:0] x); begin by[p] = x; p = p + 1; end endtask
    task ldrr(input [2:0] rr, input [15:0] v); begin emit(8'hED); emit(8'h22); emit(8'h06); emit((rr == 3'd7) ? 8'h00 : (rr == 3'd0) ? 8'h10 : (rr == 3'd2) ? 8'h20 : 8'h30); emit(v[7:0]); emit(v[15:8]); end endtask   // REV15: LDW rr,nn = ED 22 06 r0 nn nn (rr: old code BC 0, DE 2, HL 4, AX 7)
    // op: 0 = empty, 1 = LDIR, 2 = CPIR, 3 = LDI, 4 = CPI, 5 = LDDR, 6 = CPDR
    task kase(input integer op, input integer n, input integer over); integer r; begin
        cop[ncase] = op; cn[ncase] = n; covr[ncase] = over; ncase = ncase + 1;
        for (j = 0; j < 2; j = j + 1) begin
            if (op >= 5) begin emit(8'h21); emit(8'hFF); emit(8'h1F); emit(8'h11); emit(8'hFF); emit(8'h2F); end   // HL = 1FFFh, DE = 2FFFh
            else begin emit(8'h21); emit(8'h00); emit(8'h10); emit(8'h11); emit((over == 1) ? 8'h01 : 8'h00); emit((over == 1) ? 8'h10 : 8'h20); end   // HL = 1000h, DE = 2000h (or 1001h)
            emit(8'h01); emit(n[7:0]); emit(n[15:8]);        // LD BC,n
            emit(8'h3E); emit(8'hAA);                        // LD A,AAh (CPIR: matched at 1000h+match)
            emit(8'hD3); emit(8'h40);                        // OUT (40h),A
            for (r = 0; r < ((op == 3 || op == 4 || op == 7 || op == 8) ? over : 1); r = r + 1)
            case (op)
            1: begin emit(8'hED); emit(8'hB0); end 2: begin emit(8'hED); emit(8'hB1); end
            3: begin emit(8'hED); emit(8'hA0); end 4: begin emit(8'hED); emit(8'hA1); end
            5: begin emit(8'hED); emit(8'hB8); end 6: begin emit(8'hED); emit(8'hB9); end
            7: begin emit(8'hED); emit(8'hA8); end 8: begin emit(8'hED); emit(8'hA9); end
            endcase
            emit(8'hD3); emit(8'h41);                        // OUT (41h),A
        end
    end endtask
    integer base_w, base_c, t0, t1, i;
    initial begin
        for (k = 0; k < 4096; k = k + 1) by[k] = 8'h00; p = 0;
        ldrr(7, 16'h00A5); emit(8'hD3); emit(8'h3D); ldrr(7, 16'h0001); emit(8'hD3); emit(8'h3E);   // NATIVE mode
        for (k = 0; k < 16; k = k + 1) emit(8'h00);
        emit(8'h31); emit(8'h00); emit(8'h30);        // LD SP,3000h
        kase(0, 1, 0);
        kase(1, 256, 0); kase(1, 1024, 0); kase(5, 256, 0); kase(5, 1024, 0);
        kase(2, 256, 0); kase(2, 1024, 0); kase(6, 256, 0); kase(6, 1024, 0);
        kase(3, 2000, 64); kase(7, 2000, 64); kase(4, 2000, 64); kase(8, 2000, 64);    // 64 LDI / LDD / CPI / CPD in a row
        kase(3, 2000, 128); kase(7, 2000, 128); kase(4, 2000, 128); kase(8, 2000, 128);
        emit(8'h18); emit(8'hFE);                       // JR $
        for (k = 0; k < 1024; k = k + 1) mdl.mem[k] = {by[4*k+3], by[4*k+2], by[4*k+1], by[4*k]};
        for (k = 1024; k < 4096; k = k + 1) mdl.mem[k] = 32'h03020100 + 32'h04040404 * (k & 31);  // data 1000h-3FFFh, never AAh
        repeat (4) @(posedge clk); rst = 0;
        wait (init_done);
        wait (nlog == 2 * 2 * ncase + 0 || cyc > 3000000);
        if (nlog != 4 * ncase) $display("TIMEOUT nlog=%0d", nlog);
        base_c = tlog[1] - tlog[0]; base_w = tlog[3] - tlog[2];
        $display("baseline (OUT ; OUT): cold %0d, warm %0d clocks", base_c, base_w);
        for (c = 1; c < ncase; c = c + 1) begin
            t0 = tlog[4*c+1] - tlog[4*c] - base_c; t1 = tlog[4*c+3] - tlog[4*c+2] - base_w;
            $display("case op=%0d n=%0d over=%0d : cold %0d  warm %0d  warm/iter %0.2f", cop[c], cn[c], covr[c], t0, t1, 1.0 * t1 / cn[c]);
        end
        $finish;
    end
endmodule
