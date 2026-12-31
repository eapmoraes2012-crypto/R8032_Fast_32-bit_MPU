`timescale 1ns/1ps
// REV16: SD card service on the full SoC: real monitor, SD service (sdfs/SDFS.BIN loaded at physical 3E4000h by backdoor), SPI master and
// the SD card model (sd_model.v) backed by a FAT32 or exFAT image (+sdimg=). MSX side: ops 40h..51h (as R8032.COM sends them);
// native side: sdt/natsd.asm run by EXEC (mode 04) through the native API (0010h). +hello: the image has HELLO.TXT (FAT32 image of mk_sdt.sh).
module tb_soc_sd;
    reg clk = 0, rst = 1; always #5 clk = ~clk;
    wire io_oe, iox_we, iox_re; wire [7:0] io_rd, iox_a, iox_wd;
    wire nat, csel, z80, rom, mbusy, cv, dbg_sig, init_done, fifo_irq, fifo_rst, fbi, fbd, i_fault, d_fault; wire [2:0] ic, dc; wire [31:0] dbg_pc; wire [7:0] dbg_f, fm_rd, sb_rd;
    wire s_cke, s_cs_n, s_ras_n, s_cas_n, s_we_n, s_dq_oe; wire [3:0] s_dqm; wire [1:0] s_ba; wire [10:0] s_a; wire [31:0] s_dq_o, mdq;
    reg fm_we = 0, fm_re = 0; reg [1:0] fm_a = 0; reg [7:0] fm_wd = 0;
    reg sb_we = 0, sb_re = 0; reg [13:0] sb_a = 0; reg [7:0] sb_wd = 0;
    reg [31:0] dq_in; always @* dq_in = mdq;
    r8032_soc #(.INIT_CYC(2000), .BOOT_WORDS(4096), .INIT_IMG(1)) dut(.clk(clk), .rst(rst), .irq(1'b0),
        .io_we(1'b0), .io_re(1'b0), .io_a(8'd0), .io_wd(8'd0), .io_rd(io_rd), .io_oe(io_oe), .io_x_we(iox_we), .io_x_re(iox_re), .io_x_a(iox_a), .io_x_wd(iox_wd), .io_x_rd(8'h00), .port_c(8'd0),
        .sb_we(sb_we), .sb_re(sb_re), .sb_a(sb_a), .sb_wd(sb_wd), .sb_rd(sb_rd), .fm_we(fm_we), .fm_re(fm_re), .fm_a(fm_a), .fm_wd(fm_wd), .fm_rd(fm_rd), .fifo_irq(fifo_irq), .fifo_rst(fifo_rst),
        .native32(nat), .clk_sel(csel), .is_z80(z80), .is_rom(rom), .mode_busy(mbusy), .dbg_pc(dbg_pc), .dbg_f(dbg_f), .dbg_sig(dbg_sig), .gov_cv(cv),
        .fl_busy_i(fbi), .fl_busy_d(fbd), .mmu_en(), .mmu_user(),
        .i_fault(i_fault), .d_fault(d_fault), .i_cause(ic), .d_cause(dc),
        .init_done(init_done), .s_cke(s_cke), .s_cs_n(s_cs_n), .s_ras_n(s_ras_n), .s_cas_n(s_cas_n), .s_we_n(s_we_n), .s_dqm(s_dqm), .s_ba(s_ba), .s_a(s_a),
        .s_dq_o(s_dq_o), .s_dq_oe(s_dq_oe), .s_dq_i(dq_in),
        .sd_clk(sd_clk), .sd_cs_n(sd_cs_n), .sd_mosi(sd_mosi), .sd_miso(sd_miso));
    wire sd_clk, sd_cs_n, sd_mosi, sd_miso;
    sd_model card(.sck(sd_clk), .cs_n(sd_cs_n), .mosi(sd_mosi), .miso(sd_miso));
    defparam dut.u_xbuf.INIT_PFX = "../fw/monitor_l";
    sdram_model mdl(.clk(clk), .cke(s_cke), .cs_n(s_cs_n), .ras_n(s_ras_n), .cas_n(s_cas_n), .we_n(s_we_n), .dqm(s_dqm), .ba(s_ba), .a(s_a), .dq_i(s_dq_o), .dq_oe(s_dq_oe), .dq_o(mdq));
    integer errs = 0, k, n, psz;
    task chk(input [255:0] nome, input [63:0] got, input [63:0] exp);
        if (got !== exp) begin errs = errs + 1; $display("ERROR %0s: got %h expected %h", nome, got, exp); end
    endtask
    // ---- MSX side ----
    task fmw(input [1:0] a, input [7:0] d); begin @(posedge clk); #1 fm_a = a; fm_wd = d; fm_we = 1; @(posedge clk); #1 fm_we = 0; end endtask
    task fmr(input [1:0] a, output [7:0] d); begin @(posedge clk); #1 fm_a = a; fm_re = 1; #1 d = fm_rd; @(posedge clk); #1 fm_re = 0; end endtask
    task sbw(input [13:0] a, input [7:0] d); begin @(posedge clk); #1 sb_a = a; sb_wd = d; sb_we = 1; @(posedge clk); #1 sb_we = 0; end endtask
    task sbr(input [13:0] a, output [7:0] d); begin @(posedge clk); #1 sb_a = a; @(posedge clk); #1 sb_re = 1; #1 d = sb_rd; @(posedge clk); #1 sb_re = 0; end endtask
    reg [7:0] msg [0:2047]; reg [7:0] rsp [0:2047]; integer rlen; reg [7:0] t8;
    task send(input integer len); integer i; begin
        for (i = 0; i < len; i = i + 1) fmw(2'd0, msg[i]);
        fmw(2'd2, len[7:0]); fmw(2'd3, len[15:8]);
        fmw(2'd1, 8'h01);                       // INICIAR
    end endtask
    task waitdone(input integer maxclk); integer c, i; reg [7:0] s, lo, hi; begin
        s = 0; c = 0;
        while (!s[3] && c < maxclk) begin fmr(2'd1, s); c = c + 1; repeat (20) @(posedge clk); end
        if (!s[3]) begin errs = errs + 1; $display("ERROR: timeout waiting for DONE"); rlen = 0; end
        else begin
            fmr(2'd2, lo); fmr(2'd3, hi); rlen = {hi, lo};
            for (i = 0; i < rlen; i = i + 1) fmr(2'd0, rsp[i]);
            fmw(2'd1, 8'h80);                   // clears DONE
        end
    end endtask
    function [15:0] crcb(input [15:0] c, input [7:0] b); integer j; reg [15:0] x; begin
        x = c ^ {b, 8'h00};
        for (j = 0; j < 8; j = j + 1) x = x[15] ? ((x << 1) ^ 16'h1021) : (x << 1);
        crcb = x;
    end endfunction
    function [7:0] pat(input integer i); pat = (i * 7 + 3) & 255; endfunction
    function [7:0] pat2(input integer i); pat2 = (i * 13 + 5) & 255; endfunction
    reg [15:0] c; reg [7:0] b;
    function [7:0] sdb(input integer a); reg [31:0] w; begin w = mdl.mem[a >> 2]; sdb = w >> (8 * (a & 3)); end endfunction
    task req(input [7:0] op, input [7:0] seq); begin msg[0] = op; msg[1] = seq; end endtask
    task put32(input integer o, input [31:0] v); begin msg[o] = v[7:0]; msg[o+1] = v[15:8]; msg[o+2] = v[23:16]; msg[o+3] = v[31:24]; end endtask

    reg [31:0] img [0:16383]; reg [31:0] natp [0:255];
    reg [8*64-1:0] s1, s2;
    integer pl;
    // payload: string s (NUL-terminated) at msg[10 + pl]
    task addstr(input [8*64-1:0] s); integer j; reg started; begin
        started = 0;
        for (j = 63; j >= 0; j = j - 1) if (s[8*j +: 8] != 0 || started) begin started = 1; msg[10 + pl] = s[8*j +: 8]; pl = pl + 1; end
        msg[10 + pl] = 0; pl = pl + 1;
    end endtask
    task sdop(input [7:0] op, input [7:0] h, input [7:0] mode, input [15:0] len, input [31:0] pos, input integer maxw); begin
        msg[0] = op; msg[1] = op + 8'h30; msg[2] = h; msg[3] = mode; msg[4] = len[7:0]; msg[5] = len[15:8]; put32(6, pos);
        send(10 + pl); waitdone(maxw); pl = 0;
        if (rlen < 3 || rsp[0] !== (op | 8'h80)) begin errs = errs + 1; $display("ERROR: op %h reply len %0d op %h", op, rlen, rsp[0]); end
    end endtask
    function [31:0] r32(input integer o); r32 = {rsp[o+3], rsp[o+2], rsp[o+1], rsp[o]}; endfunction
    reg [7:0] fh, dh; integer nent;
    initial begin
        pl = 0;
        repeat (4) @(posedge clk); rst = 0;
        wait (init_done);
        wait (!dut.boot_busy);
        repeat (3000) @(posedge clk);
        // 1. service absent: HELLO without bit 3, SD op -> ST 06
        req(8'h01, 8'h06); msg[2] = 8'h01; send(3); waitdone(4000);
        chk("HELLO features (no service)", rsp[13] & 8'h08, 0);
        sdop(8'h40, 0, 0, 0, 0, 4000); chk("SD op without service: ST", rsp[2], 8'h06);
        // 2. load the service (backdoor) at 3E4000h and the native test program at 8000h
        $readmemh("sdt/sdfs.hex", img); for (k = 0; k < 16384; k = k + 1) if (img[k] !== 32'hx) mdl.mem[(32'h3E4000 >> 2) + k] = img[k];
        $readmemh("sdt/natsd.hex", natp); for (k = 0; k < 256; k = k + 1) if (natp[k] !== 32'hx) mdl.mem[(32'h8000 >> 2) + k] = natp[k];
        // the D cache holds the line 3E4000h read by the first probe: rewrite its 16 bytes by POKE (as a real load by POKE / WIN_PUT does)
        req(8'h12, 8'h08); put32(2, 32'h003E_4000); for (k = 0; k < 16; k = k + 1) msg[6 + k] = img[k >> 2] >> (8 * (k & 3)); send(22); waitdone(60000);
        chk("POKE header st", rsp[2], 0);
        req(8'h01, 8'h07); msg[2] = 8'h01; send(3); waitdone(4000);
        chk("HELLO features (service)", rsp[13] & 8'h08, 8'h08);
        $display("service detection ok (t=%0t)", $time);
        // 3. MOUNT
        sdop(8'h40, 0, 0, 0, 0, 400000); chk("MOUNT st", rsp[2], 0); chk("MOUNT FRESULT", rsp[3], 0);
        $display("MOUNT ok (t=%0t)", $time);
        // 4. GETFREE
        sdop(8'h4D, 0, 0, 0, 0, 400000); chk("GETFREE FRESULT", rsp[3], 0);
        $display("GETFREE: %0d free clusters of %0d sectors", r32(5), r32(9));
        // 5. HELLO.TXT
        if ($test$plusargs("hello")) begin
            s1 = "/HELLO.TXT"; addstr(s1); sdop(8'h41, 0, 8'h01, 0, 0, 400000); chk("OPEN HELLO FRESULT", rsp[3], 0); fh = rsp[4];
            sdop(8'h43, fh, 0, 1024, 0, 400000); chk("READ HELLO FRESULT", rsp[3], 0); chk("READ HELLO bytes", r32(5), 24); chk("READ HELLO len", rlen, 13 + 24);
            chk("HELLO.TXT 'H'", rsp[13], 8'h48); chk("HELLO.TXT 'S'", rsp[13 + 15], 8'h53);
            sdop(8'h42, fh, 0, 0, 0, 400000); chk("CLOSE HELLO", rsp[3], 0);
            $display("HELLO.TXT read ok");
        end
        // 6. MKDIR /R8032 DIR, create "/R8032 DIR/Long name.dat", WRITE 1024 + 500, CLOSE
        s1 = "/R8032 DIR"; addstr(s1); sdop(8'h4A, 0, 0, 0, 0, 400000); chk("MKDIR FRESULT", rsp[3], 0);
        s1 = "/R8032 DIR/Long name.dat"; addstr(s1); sdop(8'h41, 0, 8'h0A, 0, 0, 400000); chk("OPEN create FRESULT", rsp[3], 0); fh = rsp[4];
        for (k = 0; k < 1024; k = k + 1) msg[10 + k] = pat(k); pl = 1024;
        sdop(8'h44, fh, 0, 1024, 0, 800000); chk("WRITE 1 FRESULT", rsp[3], 0); chk("WRITE 1 bytes", r32(5), 1024);
        for (k = 0; k < 500; k = k + 1) msg[10 + k] = pat(1024 + k); pl = 500;
        sdop(8'h44, fh, 0, 500, 0, 800000); chk("WRITE 2 FRESULT", rsp[3], 0); chk("WRITE 2 bytes", r32(5), 500);
        sdop(8'h42, fh, 0, 0, 0, 800000); chk("CLOSE FRESULT", rsp[3], 0);
        $display("MKDIR + create + WRITE 1524 bytes ok (t=%0t)", $time);
        // 7. re-open, SIZE, LSEEK 1000, READ 1024 -> 524 bytes from 1000
        s1 = "/R8032 DIR/Long name.dat"; addstr(s1); sdop(8'h41, 0, 8'h01, 0, 0, 400000); chk("OPEN read FRESULT", rsp[3], 0); fh = rsp[4];
        sdop(8'h4E, fh, 0, 0, 0, 400000); chk("SIZE", r32(5), 1524);
        sdop(8'h45, fh, 0, 0, 1000, 400000); chk("LSEEK FRESULT", rsp[3], 0);
        sdop(8'h43, fh, 0, 1024, 0, 800000); chk("READ FRESULT", rsp[3], 0); chk("READ bytes", r32(5), 524);
        n = 0; for (k = 0; k < 524; k = k + 1) if (rsp[13 + k] !== pat(1000 + k)) n = n + 1;
        chk("READ data (wrong bytes)", n, 0);
        sdop(8'h42, fh, 0, 0, 0, 400000);
        $display("re-read ok");
        // 8. native API: EXEC natsd at 8000h (mode 04)
        req(8'h20, 8'h21); for (k = 2; k < 19; k = k + 1) msg[k] = 0; msg[3] = 8'h80; msg[10] = 8'h04; send(19); waitdone(60000);
        chk("EXEC st", rsp[2], 0);
        waitdone(2000000);
        chk("EVT op", rsp[0], 8'hF0); chk("native test exit code (600D = ok, else step)", {rsp[4], rsp[3]}, 16'h600D);
        $display("native API ok (t=%0t)", $time);
        // 9. RENAME, STAT, directory listing of /, UNLINK
        s1 = "/R8032 DIR/Long name.dat"; s2 = "/R8032 DIR/renamed.dat"; addstr(s1); addstr(s2); sdop(8'h4B, 0, 0, 0, 0, 400000); chk("RENAME FRESULT", rsp[3], 0);
        s1 = "/R8032 DIR/renamed.dat"; addstr(s1); sdop(8'h4C, 0, 0, 0, 0, 400000); chk("STAT FRESULT", rsp[3], 0); chk("STAT size", r32(13), 1524);
        chk("STAT name 'r'", rsp[13 + 13], 8'h72);
        s1 = "/"; addstr(s1); sdop(8'h46, 0, 0, 0, 0, 400000); chk("OPENDIR FRESULT", rsp[3], 0); dh = rsp[4];
        nent = 0;
        for (k = 0; k < 10 && rlen > 13 || k == 0; k = k + 1) begin
            sdop(8'h47, dh, 0, 0, 0, 400000); chk("READDIR FRESULT", rsp[3], 0);
            if (rlen > 13) begin nent = nent + 1; $write("  dir: attr %h size %0d  ", rsp[13 + 12], r32(13)); for (n = 13 + 13; n < rlen && rsp[n] != 0; n = n + 1) $write("%c", rsp[n]); $write("\n"); end
        end
        chk("entries in / (HELLO.TXT?, R8032 DIR, NATIVE.BIN)", nent, $test$plusargs("hello") ? 3 : 2);
        sdop(8'h48, dh, 0, 0, 0, 400000); chk("CLOSEDIR", rsp[3], 0);
        s1 = "/R8032 DIR/renamed.dat"; addstr(s1); sdop(8'h49, 0, 0, 0, 0, 400000); chk("UNLINK FRESULT", rsp[3], 0);
        s1 = "/R8032 DIR/renamed.dat"; addstr(s1); sdop(8'h4C, 0, 0, 0, 0, 400000); chk("STAT after UNLINK: FR_NO_FILE", rsp[3], 4);
        // keep a file in the image for the host check
        s1 = "/R8032 DIR/kept.txt"; addstr(s1); sdop(8'h41, 0, 8'h0A, 0, 0, 400000); fh = rsp[4];
        for (k = 0; k < 100; k = k + 1) msg[10 + k] = pat2(k); pl = 100;
        sdop(8'h44, fh, 0, 100, 0, 400000); sdop(8'h42, fh, 0, 0, 0, 400000); chk("kept.txt CLOSE", rsp[3], 0);
        sdop(8'h51, 0, 0, 0, 0, 400000); chk("UNMOUNT", rsp[3], 0);
        $display("rename/stat/dir/unlink ok; SD sectors read %0d written %0d (t=%0t)", card.stat_rd, card.stat_wr, $time);
        if (errs == 0) $display("RESULT: SD OK"); else $display("RESULT: %0d ERRORS", errs);
        $finish;
    end
    initial begin #2000000000; $display("RESULT: TIMEOUT GLOBAL (pc=%h)", dbg_pc); $finish; end
endmodule
