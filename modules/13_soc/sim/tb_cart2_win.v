`timescale 1ns/1ps
// (REV12q) R8032 cartridge board top (r8032_cart2_top) with an "MSX" that makes Z80 memory cycles on the 8000h-BFFFh window (/SLTSL, A0-A15)
// and I/O cycles on ports 0Bh-0Dh, against the real monitor: HELLO reports the window; the MSX fills the window, WPUT copies it to the SDRAM
// (CPU copy through physical 800000h) and returns its CRC; WGET copies another SDRAM area into the window and the MSX reads it back.
// Also: a window read while the R8032 owns the buffer returns FFh; cycles outside page 2 or without /SLTSL leave the bus floating.
module tb_cart2_win;
    reg x14 = 0; always #(1000.0/(2*14.31818)) x14 = ~x14;
    reg iorq_n = 1, rd_n = 1, wr_n = 1, sltsl_n = 1, reset_n = 0; reg [15:0] a = 16'hFFFF; reg [7:0] dv = 0; reg dv_oe = 0;
    wire [7:0] slot_d; assign slot_d = dv_oe ? dv : 8'bz;
    wire dir, wt, intr, led;
    wire O_clk, O_cke, O_cs, O_ras, O_cas, O_we; wire [3:0] O_dqm; wire [10:0] O_a; wire [1:0] O_ba; wire [31:0] dq, mdq;
    r8032_cart2_top #(.BOOT(1)) dut(.clk27(1'b0), .clk14m(x14), .btn_rst(1'b0), .slot_reset_n(reset_n), .slot_iorq_n(iorq_n), .slot_rd_n(rd_n), .slot_wr_n(wr_n),
        .slot_a(a[7:0]), .slot_ah(a[15:8]), .slot_sltsl_n(sltsl_n), .slot_d(slot_d), .slot_data_dir(dir), .slot_wait(wt), .slot_intr(intr), .led_act(led),
        .O_sdram_clk(O_clk), .O_sdram_cke(O_cke), .O_sdram_cs_n(O_cs), .O_sdram_ras_n(O_ras), .O_sdram_cas_n(O_cas), .O_sdram_wen_n(O_we), .O_sdram_dqm(O_dqm),
        .O_sdram_addr(O_a), .O_sdram_ba(O_ba), .IO_sdram_dq(dq));
    defparam dut.u_soc.u_xbuf.INIT_PFX = "../fw/monitor_l";
    defparam dut.u_soc.INIT_CYC = 2000;
    defparam dut.u_soc.BOOT_WORDS = 1024;
    assign dq = dut.s_dq_oe ? 32'bz : mdq;
    sdram_model mdl(.clk(dut.clk), .cke(O_cke), .cs_n(O_cs), .ras_n(O_ras), .cas_n(O_cas), .we_n(O_we), .dqm(O_dqm), .ba(O_ba), .a(O_a), .dq_i(dq), .dq_oe(dut.s_dq_oe), .dq_o(mdq));
    integer errs = 0, k, n; reg [7:0] v; reg [15:0] crc;
    task chk(input [255:0] nome, input [63:0] got, input [63:0] exp);
        if (got !== exp) begin errs = errs + 1; $display("ERROR %0s: got %h expected %h", nome, got, exp); end
    endtask
    // Z80 I/O cycles (T = 279 ns), as tb_cart_mon
    task zout(input [7:0] port, input [7:0] d); begin
        a = {8'h00, port}; #40 iorq_n = 0; dv_oe = 1; dv = d ^ 8'h05; #100 wr_n = 0; #60 dv = d; #500 wr_n = 1; #20 iorq_n = 1; #30 dv_oe = 0; #150;
    end endtask
    task zin(input [7:0] port, output [7:0] d); begin
        a = {8'h00, port}; #40 iorq_n = 0; #100 rd_n = 0; #660 d = slot_d; #10 rd_n = 1; #20 iorq_n = 1; #150;
    end endtask
    // Z80 memory cycles in the slot: /SLTSL with the address (T1), /RD at T1 + T/2, data sampled at the T3 falling edge (~1.5 T after /RD:
    // no M1 wait counted, the worst case); write: data valid before /WR, /WR ~1 T long (the data "rises" right after /WR, as in zout)
    task zmw(input [15:0] ad, input [7:0] d); begin
        a = ad; #50 sltsl_n = 0; dv_oe = 1; dv = d ^ 8'h21; #90 wr_n = 0; #40 dv = d; #240 wr_n = 1; #20 sltsl_n = 1; #30 dv_oe = 0; #100;
    end endtask
    task zmr(input [15:0] ad, output [7:0] d); begin
        a = ad; #50 sltsl_n = 0; #90 rd_n = 0; #400 d = slot_d; #10 rd_n = 1; #20 sltsl_n = 1; #100;
    end endtask
    reg [7:0] msg [0:63]; reg [7:0] rsp [0:63]; integer rlen;
    task send(input integer len); integer i; begin
        for (i = 0; i < len; i = i + 1) zout(8'h0C, msg[i]);
        zout(8'h0D, len[7:0]); zout(8'h0D, 8'h00);
        zout(8'h0B, 8'h01);
    end endtask
    task waitdone(input integer maxpoll); integer c, i; reg [7:0] s, lo, hi; begin
        s = 0; c = 0;
        while (!s[3] && c < maxpoll) begin zin(8'h0B, s); c = c + 1; #2000; end
        if (!s[3]) begin errs = errs + 1; $display("ERROR: timeout waiting for DONE (STATUS=%h)", s); rlen = 0; end
        else begin
            zin(8'h0D, lo); zin(8'h0D, hi); rlen = {hi, lo};
            for (i = 0; i < rlen; i = i + 1) zin(8'h0C, rsp[i]);
            zout(8'h0B, 8'h80);
        end
    end endtask
    function [15:0] crcb(input [15:0] c, input [7:0] b); integer i; reg [15:0] x; begin
        x = c ^ {b, 8'h00}; for (i = 0; i < 8; i = i + 1) x = x[15] ? ((x << 1) ^ 16'h1021) : (x << 1); crcb = x; end endfunction
    function [7:0] pat(input integer i); pat = (i * 37 + 11) ^ (i >> 3); endfunction
    localparam NB = 256;
    initial begin
        #200 reset_n = 1;
        wait (dut.u_soc.init_done); wait (!dut.u_soc.boot_busy); #200000;
        zin(8'h0B, v); chk("initial STATUS: space + WINDOW", v & 8'hE3, 8'h22);
        // 1. HELLO: features b0 (window) = 1 -> 07h
        msg[0] = 8'h01; msg[1] = 8'h06; msg[2] = 8'h01; send(3); waitdone(2000);
        chk("HELLO len", rlen, 14); chk("HELLO features", rsp[13], 8'h07);
        $display("HELLO ok: features %h", rsp[13]);
        // 2. the MSX fills the window (it owns it after reset) and reads two bytes back
        for (k = 0; k < NB; k = k + 1) zmw(16'h8000 + k, pat(k));
        zmw(16'hBFFF, 8'h5A);
        zmr(16'h8003, v); chk("window read back 8003h", v, pat(3));
        zmr(16'hBFFF, v); chk("window read back BFFFh", v, 8'h5A);
        // cycles that are not the window: page 1 with /SLTSL, and page 2 without /SLTSL: the cartridge does not drive the bus
        a = 16'h4000; #50 sltsl_n = 0; #90 rd_n = 0; #400 chk("page 1: bus floating", slot_d, 8'hzz); #10 rd_n = 1; #20 sltsl_n = 1; #100;
        a = 16'h8000; #140 rd_n = 0; #400 chk("no /SLTSL: bus floating", slot_d, 8'hzz); #10 rd_n = 1; #120;
        // 3. WPUT: window[0..NB) -> SDRAM 5000h; the reply carries the CRC of the copied bytes
        msg[0] = 8'h10; msg[1] = 8'h07; msg[2] = 8'h00; msg[3] = 8'h50; msg[4] = 8'h00; msg[5] = 8'h00; msg[6] = NB[7:0]; msg[7] = NB[15:8];
        send(8); waitdone(4000);
        crc = 16'hFFFF; for (k = 0; k < NB; k = k + 1) crc = crcb(crc, pat(k));
        chk("WPUT st", rsp[2], 8'h00); chk("WPUT CRC", {rsp[4], rsp[3]}, crc);
        n = 0; for (k = 0; k < NB; k = k + 1) if (mdl.mem[(32'h5000 + k) >> 2][8 * (k & 3) +: 8] !== pat(k)) n = n + 1;
        chk("WPUT: SDRAM bytes different from the window", n, 0);
        zin(8'h0B, v); chk("after DONE the window is the MSX's again", v[5], 1'b1);
        $display("WPUT ok (CRC %h)", crc);
        // 4. WGET: SDRAM 6000h (written here by the testbench) -> window; the MSX reads it
        for (k = 0; k < NB; k = k + 4) mdl.mem[(32'h6000 + k) >> 2] = {pat(k + 1003), pat(k + 1002), pat(k + 1001), pat(k + 1000)};
        msg[0] = 8'h11; msg[1] = 8'h08; msg[2] = 8'h00; msg[3] = 8'h60; msg[4] = 8'h00; msg[5] = 8'h00; msg[6] = NB[7:0]; msg[7] = NB[15:8];
        send(8); waitdone(4000);
        chk("WGET st", rsp[2], 8'h00);
        n = 0; for (k = 0; k < NB; k = k + 1) begin zmr(16'h8000 + k, v); if (v !== pat(k + 1000)) n = n + 1; end
        chk("WGET: window bytes different from the SDRAM", n, 0);
        $display("WGET ok");
        // 5. while the R8032 owns the buffer (START given, no DONE yet: an incomplete message is never answered) MSX reads give FFh
        zout(8'h0D, 8'h01); zout(8'h0D, 8'h00); zout(8'h0C, 8'h00); zout(8'h0B, 8'h01);   // 1-byte message -> ST 02 after the read
        zmr(16'h8000, v);
        if (v !== 8'hFF && v !== pat(1000)) begin errs = errs + 1; $display("ERROR window during the R8032's ownership: %h", v); end
        waitdone(2000);
        chk("LED lit after the accesses", led, 1'b1);
        chk("WAIT stays released", wt, 1'b0);
        $display("errors=%0d", errs); if (errs == 0) $display("RESULT: CARTRIDGE BOARD WINDOW OK"); else $display("RESULT: %0d ERRORS", errs);
        $finish;
    end
    initial begin #1500000000; $display("RESULT: GLOBAL TIMEOUT"); $finish; end
endmodule
