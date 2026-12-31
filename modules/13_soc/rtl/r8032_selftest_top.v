// r8032_selftest_top.v - SELF-TEST for the bare Tang Nano 20K (no MSX needed): clkgen (27 MHz crystal -> 43.2 MHz = 3.6 MHz x 12, CPT 12;
//   R8032_ST57: 57.375 MHz = 3.586 MHz x 16, CPT 16)
// + SoC + embedded SDRAM + r8032_st_io (UART to the PC through the board's USB serial, LEDs, buttons, clock counter).
// The firmware (modules/13_soc/fw/selftest.asm, boot image selftest_l0..3.hex) runs the self-tests and prints one line per test on the UART
// (pin 69 -> BL616 -> USB serial, 115200 8N1): the 32-bit ID, ALU/MUL/DIV checks, an SDRAM test of 7 MB, the six benchmark programs in native
// mode (results checked, clocks counted), code fetched from a MegaRAM bank, and the sieve in Z80 and R800 mode (governed timing). Then
// "RESULT: ALL OK" or the number of failures; KEY2 (pin 87) runs the tests again, KEY1 (pin 88) restarts everything (SDRAM init + boot).
// LEDs (pins 15..20, active low): 0 PLL locked, 1 SDRAM init + boot done, 2 tests running, 3 all tests OK, 4 a test failed, 5 heartbeat.
// Pins: pnr/tangnano20k_selftest.cst. The SDRAM clock phase 12 is the one measured on the board at 43.2 MHz (confirmed by the self-test on 28/11/2026);
// -DR8032_ST_PSDA=<n> builds another phase (see r8032_sdtest_top for the phase sweep).
`ifndef R8032_ST_PSDA
`ifdef R8032_ST57
`define R8032_ST_PSDA 5    // 57.375 MHz: center of the good window 2-7 measured with r8032_sdtest (REV5)
`elsif R8032_ST27
`define R8032_ST_PSDA 14   // 27 MHz (CPT 8), REV8-REV10 default
`elsif R8032_ST43
`define R8032_ST_PSDA 12   // 43.2 MHz: passed on the board (REV3, REV5, REV12f, REV12g without the FPU)
`else
`define R8032_ST_PSDA 13   // REV12k default: 36 MHz (CPT 10), passed on the board (REV11)
`endif
`endif
module r8032_selftest_top #(parameter [3:0] SDR_PSDA = `R8032_ST_PSDA)(
    input  wire        clk27,        // board crystal (pin 4)
    input  wire        btn_s1,       // KEY1 (pin 88): a change of level restarts everything
    input  wire        btn_s2,       // KEY2 (pin 87): read by the firmware (a change of level = run the tests again)
    output wire        uart_tx,      // pin 69 -> BL616 -> USB serial on the PC
    input  wire        uart_rx,      // pin 70 (not used)
    output wire [5:0]  led,          // pins 15..20, active low
    // embedded SDRAM (fixed GW2AR names: the placer places them)
    output wire        O_sdram_clk, O_sdram_cke, O_sdram_cs_n, O_sdram_ras_n, O_sdram_cas_n, O_sdram_wen_n,
    output wire [3:0]  O_sdram_dqm,
    output wire [10:0] O_sdram_addr,
    output wire [1:0]  O_sdram_ba,
    inout  wire [31:0] IO_sdram_dq,
    // REV16: TF card slot of the Tang Nano 20K (SPI mode): CLK 83, CMD/MOSI 82, DAT0/MISO 84, DAT3/CS 81
    output wire        sd_clk, sd_cmd, sd_dat3, input wire sd_dat0
);
    wire clk, clk_sd, locked, rst_pll;
    // 36 MHz (27 MHz x 4/3, CPT 10) by default (REV12k); -DR8032_ST43 = 43.2 MHz (CPT 12); -DR8032_ST57 builds the 57.375 MHz self-test (27 MHz x 17/8, CPT 16)
`ifdef R8032_ST57
    localparam ST_SRC = 0, ST_CPT = 16, ST_BAUD = 498, ST_F57 = 1;   // 57.375 MHz / 115200 = 498.05
`elsif R8032_ST27
    localparam ST_SRC = 5, ST_CPT = 8, ST_BAUD = 234, ST_F57 = 2;    // 27 MHz (CPT 8), the REV8-REV10 default
`elsif R8032_ST43
    localparam ST_SRC = 4, ST_CPT = 12, ST_BAUD = 375, ST_F57 = 0;    // 43.2 MHz (27 MHz x 8/5, CPT 12): REV12g (no FPU) 14/14 on the board
`else
    localparam ST_SRC = 6, ST_CPT = 10, ST_BAUD = 312, ST_F57 = 3;   // REV12k default: 36 MHz (27 MHz x 4/3, CPT 10: 3.6 MHz x 10); 36 MHz / 115200 = 312.5
`endif
    r8032_clkgen #(.SRC(ST_SRC), .SDR_PSDA(SDR_PSDA)) u_clk(.clk_in(clk27), .rst_in(1'b0), .clk(clk), .clk_sdram(clk_sd), .locked(locked), .rst(rst_pll));
    // KEY1: a change of its level (press or release) restarts the SoC, whatever the active level of the button
    reg [2:0] bs = 3'b000; reg [4:0] bst = 5'd0;
    always @(posedge clk) begin bs <= {bs[1:0], btn_s1}; if (bs[2] != bs[1]) bst <= 5'd16; else if (bst != 5'd0) bst <= bst - 5'd1; end
    wire s_cke, s_cs_n, s_ras_n, s_cas_n, s_we_n, s_dq_oe; wire [3:0] s_dqm; wire [1:0] s_ba; wire [10:0] s_a; wire [31:0] s_dq_o;
    wire init_done; wire [2:0] fw_led;
    r8032_selftest #(.BAUD_DIV(ST_BAUD), .CPT(ST_CPT), .F57(ST_F57)) u_st(.clk(clk), .rst(rst_pll | (bst != 5'd0)), .key2(btn_s2), .uart_tx(uart_tx), .init_done(init_done), .fw_led(fw_led),
        .s_cke(s_cke), .s_cs_n(s_cs_n), .s_ras_n(s_ras_n), .s_cas_n(s_cas_n), .s_we_n(s_we_n), .s_dqm(s_dqm), .s_ba(s_ba), .s_a(s_a),
        .s_dq_o(s_dq_o), .s_dq_oe(s_dq_oe), .s_dq_i(IO_sdram_dq),
        .sd_clk(sd_clk), .sd_cmd(sd_cmd), .sd_dat3(sd_dat3), .sd_dat0(sd_dat0));
    assign O_sdram_clk = clk_sd;
    assign O_sdram_cke = s_cke;   assign O_sdram_cs_n = s_cs_n;  assign O_sdram_ras_n = s_ras_n;
    assign O_sdram_cas_n = s_cas_n; assign O_sdram_wen_n = s_we_n;
    assign O_sdram_dqm = s_dqm;   assign O_sdram_addr = s_a;     assign O_sdram_ba = s_ba;
    assign IO_sdram_dq = s_dq_oe ? s_dq_o : 32'bz;
    reg [24:0] hb = 25'd0; always @(posedge clk) hb <= hb + 25'd1;
    assign led = ~{hb[24], fw_led[2], fw_led[1], fw_led[0], init_done, locked};
endmodule

// r8032_selftest: SoC + self-test I/O (no clock generator: the simulation, tb_selftest.v, instantiates this module directly).
module r8032_selftest #(parameter BAUD_DIV = 375, parameter CPT = 12, parameter INIT_CYC = 20000, parameter SIM = 0, parameter INIT_PFX = "selftest_l", parameter F57 = 0)(
    input  wire        clk, rst, key2,
    output wire        uart_tx, output wire init_done, output wire [2:0] fw_led,
    output wire        s_cke, s_cs_n, s_ras_n, s_cas_n, s_we_n, output wire [3:0] s_dqm, output wire [1:0] s_ba, output wire [10:0] s_a,
    output wire [31:0] s_dq_o, output wire s_dq_oe, input wire [31:0] s_dq_i,
    output wire        sd_clk, sd_cmd, sd_dat3, input wire sd_dat0          // REV16: TF card (SPI)
);
    wire io_oe, iox_we, iox_re, nat, cs, z8, ro, mb, dbg_s, gcv, fifo_irq, fifo_rst, fbi, fbd, mmu_en, mmu_user, i_fault, d_fault;
    wire [7:0] io_rd, iox_a, iox_wd, iox_rd, fm_rd, sb_rd, dbg_f; wire [31:0] dbg_pc; wire [2:0] ic, dc;
    r8032_soc #(.BOOT_WORDS(4096), .INIT_IMG(1), .INIT_PFX(INIT_PFX), .XB(0), .CPT(CPT), .REF_INT(25 * CPT), .INIT_CYC(INIT_CYC)) u_soc(.clk(clk), .rst(rst), .irq(1'b0),
        .io_we(1'b0), .io_re(1'b0), .io_a(8'd0), .io_wd(8'd0), .io_rd(io_rd), .io_oe(io_oe),
        .io_x_we(iox_we), .io_x_re(iox_re), .io_x_a(iox_a), .io_x_wd(iox_wd), .io_x_rd(iox_rd), .port_c(8'd0),
        .fm_we(1'b0), .fm_re(1'b0), .fm_a(2'd0), .fm_wd(8'd0), .fm_rd(fm_rd),
        .sb_we(1'b0), .sb_re(1'b0), .sb_a(14'd0), .sb_wd(8'd0), .sb_rd(sb_rd),
        .fifo_irq(fifo_irq), .fifo_rst(fifo_rst), .native32(nat), .clk_sel(cs), .is_z80(z8), .is_rom(ro), .mode_busy(mb),
        .dbg_pc(dbg_pc), .dbg_f(dbg_f), .dbg_sig(dbg_s), .gov_cv(gcv), .fl_busy_i(fbi), .fl_busy_d(fbd),
        .mmu_en(mmu_en), .mmu_user(mmu_user), .i_fault(i_fault), .d_fault(d_fault), .i_cause(ic), .d_cause(dc),
        .init_done(init_done), .s_cke(s_cke), .s_cs_n(s_cs_n), .s_ras_n(s_ras_n), .s_cas_n(s_cas_n), .s_we_n(s_we_n),
        .s_dqm(s_dqm), .s_ba(s_ba), .s_a(s_a), .s_dq_o(s_dq_o), .s_dq_oe(s_dq_oe), .s_dq_i(s_dq_i), .sd_clk(sd_clk), .sd_cs_n(sd_dat3), .sd_mosi(sd_cmd), .sd_miso(sd_dat0));
    r8032_st_io #(.BAUD_DIV(BAUD_DIV), .SIM(SIM), .F57(F57)) u_io(.clk(clk), .rst(rst), .we(iox_we), .re(iox_re), .a(iox_a), .wd(iox_wd), .rd(iox_rd),
        .key2(key2), .uart_tx(uart_tx), .fw_led(fw_led));
endmodule

// r8032_st_io: I/O ports of the self-test (external I/O bus of the SoC, ports not decoded inside it)
//   20h W  UART TX: queues one byte (16-byte FIFO; a write with the FIFO full is lost: poll 21h bit 0)
//   21h R  status: bit 0 TX FIFO full, bit 1 TX idle (FIFO empty and the last byte sent), bit 2 KEY2 level (synchronized), bit 6 57.375 MHz build, bit 7 SIM (1 = simulation)
//   22h W  LEDs of the firmware: bit 0 running, bit 1 all OK, bit 2 failure
//   24h R  clock counter (32 bits, counts every clock from reset): four reads return bytes 0..3; the first read of a sequence latches the counter
//       W  restarts the byte sequence (the next read latches)
module r8032_st_io #(parameter BAUD_DIV = 375, parameter SIM = 0, parameter F57 = 0)(
    input  wire clk, rst, we, re, input wire [7:0] a, wd, output reg [7:0] rd, input wire key2, output wire uart_tx, output reg [2:0] fw_led
);
    reg [31:0] cnt, lat; reg [1:0] bp;
    reg [7:0] fifo [0:15]; reg [3:0] wp, rp; reg [4:0] fn;
    reg [9:0] tsh; reg [3:0] tbit; reg [15:0] tdiv; reg tbusy;
    reg [2:0] ks;
    wire full = (fn == 5'd16), idle = (fn == 5'd0) && !tbusy;
    always @(*) begin
        case (a)
            8'h21: rd = {SIM ? 1'b1 : 1'b0, F57 == 1, F57 == 2, F57 == 3, 1'd0, ks[2], idle, full};   // b6 57.375 MHz, b5 27 MHz (CPT 8), b4 36 MHz (CPT 10), else 43.2 MHz
            8'h24: rd = (bp == 2'd0) ? cnt[7:0] : (bp == 2'd1) ? lat[15:8] : (bp == 2'd2) ? lat[23:16] : lat[31:24];
            default: rd = 8'hFF;
        endcase
    end
    always @(posedge clk) begin
        ks <= {ks[1:0], key2};
        if (rst) begin
            cnt <= 32'd0; bp <= 2'd0; wp <= 4'd0; rp <= 4'd0; fn <= 5'd0; tsh <= 10'h3FF; tbit <= 4'd0; tdiv <= 16'd0; tbusy <= 1'b0; fw_led <= 3'd0;
        end else begin
            cnt <= cnt + 32'd1;
            if (re && a == 8'h24) begin if (bp == 2'd0) lat <= cnt; bp <= bp + 2'd1; end
            if (we && a == 8'h24) bp <= 2'd0;
            if (we && a == 8'h22) fw_led <= wd[2:0];
            // FIFO + transmitter
            if (!tbusy && fn != 5'd0) begin
                tsh <= {1'b1, fifo[rp], 1'b0}; rp <= rp + 4'd1; tbit <= 4'd0; tdiv <= 16'd0; tbusy <= 1'b1;
                if (!(we && a == 8'h20)) fn <= fn - 5'd1;
            end else begin
                if (tbusy) begin
                    if (tdiv == BAUD_DIV - 1) begin tdiv <= 16'd0; tsh <= {1'b1, tsh[9:1]}; if (tbit == 4'd9) tbusy <= 1'b0; else tbit <= tbit + 4'd1; end
                    else tdiv <= tdiv + 16'd1;
                end
                if (we && a == 8'h20 && !full) fn <= fn + 5'd1;
            end
            if (we && a == 8'h20 && !full) begin fifo[wp] <= wd; wp <= wp + 4'd1; end
        end
    end
    assign uart_tx = tsh[0];
endmodule
