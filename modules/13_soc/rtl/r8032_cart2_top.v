// r8032_cart2_top.v - (REV12q) MSX CARTRIDGE top for the R8032 cartridge board (Tang Nano 20K soldered on a standard cartridge PCB):
// the same as r8032_cart_top (V9968_Cartridge board) plus the MSX MEMORY WINDOW: A8-A15 and /SLTSL reach the FPGA, and the 16 KB exchange
// buffer answers at 8000h-BFFFh of the cartridge's slot (layer 2 of the protocol, r8032_slot_win), with no wait. The I/O ports 0Bh-0Dh
// (layer 1) are unchanged. The level converters' OE is tied to GND on the board (no oe_n pin); the observation pins are gone.
// Pins (tangnano20k_cart2.cst): the V9968 signals on the same pins; A8-A13 = 51-56, A14 = 25, A15 = 26, /SLTSL = 20, activity LED = 79.
// Port EDh of the R8032 reads 57h ('W'): the monitor reports the window in HELLO (features b0) and serves WPUT/WGET by CPU copies.
// Not pin-compatible with the V9968 board (pin 20 is that board's converter OE): one bitstream per board.
`ifdef R8032_CLK57
`define R8032_CART_CPT 16
`elsif R8032_CLK43
`define R8032_CART_CPT 12
`elsif R8032_CLK28
`define R8032_CART_CPT 8
`else
`define R8032_CART_CPT 10
`endif   // REV12k: 35.7955 MHz (CPT 10, 14.31818 x 5/2) by default (with the mini-FPU the design misses 43 MHz); R8032_CLK43 = 42.9545 (CPT 12,
         // REV12g default, meant with R8032_NO_FPU), R8032_CLK28 = 28.6364 (CPT 8), R8032_CLK57 = 57.2727 (CPT 16)
// REV5 (28/11/2026): at 57.27 MHz (CPT 16) the SDRAM phase is 5, the center of the widest good window measured on the Tang Nano 20K with
//   r8032_sdtest (57.375 MHz): good 2-7 and A-D, bad 8-9 and E-1. CPT 12 keeps phase 12 (self-test passed on the board at 43.2 MHz).
// SDRAM clock phase (REV53b): the good window is about T-7.0 ns .. T-2.7 ns of lag (T = clock period), fitted to the board measurements
// (57.375 MHz: phases 10..13 good; 43.2 MHz: 12 good; 27 MHz: 12 corrupts every read). 16 steps of T/16: 57/43 MHz -> 12, 27/28.64 MHz -> 14.
module r8032_cart2_top #(parameter SRC = (`R8032_CART_CPT == 10) ? 7 : 3, parameter [3:0] SDR_PSDA = (`R8032_CART_CPT == 8) ? 4'd14 : (`R8032_CART_CPT == 16) ? 4'd5 : (`R8032_CART_CPT == 10) ? 4'd13 : 4'd12, parameter BOOT = 1, parameter CPT = `R8032_CART_CPT)(   // SDR_PSDA: see above
    input  wire        clk27,                 // Tang Nano 27 MHz crystal (pin 4), not used with SRC = 3
    input  wire        clk14m,                // board 14.31818 MHz oscillator (pin 80)
    input  wire        btn_rst,               // KEY1 button (pin 88): pressed = 1
    // slot MSX
    input  wire        slot_reset_n, slot_iorq_n, slot_rd_n, slot_wr_n,
    input  wire [7:0]  slot_a,
    input  wire [7:0]  slot_ah,               // A8-A15
    input  wire        slot_sltsl_n,          // /SLTSL of the cartridge's slot
    inout  wire [7:0]  slot_d,
    output wire        slot_data_dir, slot_wait, slot_intr,
    output wire        led_act,               // activity LED (1 = lit): MSX accesses to the R8032 (ports or window), stretched to ~60 ms
    // embedded SDRAM
    output wire        O_sdram_clk, O_sdram_cke, O_sdram_cs_n, O_sdram_ras_n, O_sdram_cas_n, O_sdram_wen_n,
    output wire [3:0]  O_sdram_dqm,
    output wire [10:0] O_sdram_addr,
    output wire [1:0]  O_sdram_ba,
    inout  wire [31:0] IO_sdram_dq,
    // REV16: TF card slot of the Tang Nano 20K (SPI mode): CLK 83, CMD/MOSI 82, DAT0/MISO 84, DAT3/CS 81
    output wire        sd_clk, sd_cmd, sd_dat3, input wire sd_dat0
);
    wire clk_in = (SRC == 0) ? clk27 : clk14m;
    wire clk, clk_sd, locked, rst_pll;
    r8032_clkgen #(.SRC(SRC), .SDR_PSDA(SDR_PSDA), .MUL14(CPT / 4)) u_clk(.clk_in(clk_in), .rst_in(1'b0), .clk(clk), .clk_sdram(clk_sd), .locked(locked), .rst(rst_pll));

    // resets: button, slot /RESET (2 FF), stretched FIFO pulse
    reg [1:0] bs = 2'b00, rs = 2'b00; reg [4:0] rst_str = 5'd0; wire fifo_rst;
    always @(posedge clk) begin
        bs <= {bs[0], btn_rst}; rs <= {rs[0], ~slot_reset_n};
        if (fifo_rst) rst_str <= 5'd16; else if (rst_str != 5'd0) rst_str <= rst_str - 5'd1;
    end
    wire rst = rst_pll | bs[1] | rs[1] | (rst_str != 5'd0);

    // interface do slot
    wire [7:0] d_o; wire d_oe, fm_we, fm_re; wire [1:0] fm_a; wire [7:0] fm_wd, fm_rd; wire fifo_irq;
    wire [7:0] w_o; wire w_oe, sb_we, sb_re, w_act; wire [13:0] sb_a; wire [7:0] sb_wd, sb_rd;   // REV12q: memory window
    r8032_slot_if u_slot(.clk(clk), .rst(rst), .slot_iorq_n(slot_iorq_n), .slot_rd_n(slot_rd_n), .slot_wr_n(slot_wr_n), .slot_a(slot_a),
        .slot_d_i(slot_d), .slot_d_o(d_o), .slot_d_oe(d_oe), .slot_data_dir(), .slot_wait(slot_wait), .slot_int(slot_intr),
        .fm_we(fm_we), .fm_re(fm_re), .fm_a(fm_a), .fm_wd(fm_wd), .fm_rd(fm_rd), .irq(fifo_irq));
    r8032_slot_win u_win(.clk(clk), .rst(rst), .slot_sltsl_n(slot_sltsl_n), .slot_rd_n(slot_rd_n), .slot_wr_n(slot_wr_n), .slot_a({slot_ah, slot_a}),
        .slot_d_i(slot_d), .slot_d_o(w_o), .slot_d_oe(w_oe), .sb_we(sb_we), .sb_re(sb_re), .sb_a(sb_a), .sb_wd(sb_wd), .sb_rd(sb_rd), .act(w_act));
    assign slot_d = d_oe ? d_o : w_oe ? w_o : 8'bz;
    assign slot_data_dir = d_oe | w_oe;       // converter direction (and /BUSDIR on the board): the cartridge drives the bus

    wire io_oe, iox_we, iox_re, nat, cs, z8, ro, mb, dbg_s, gcv, fbi, fbd, mmu_en, mmu_user, i_fault, d_fault, init_done;
    wire [7:0] io_rd, iox_a, iox_wd, dbg_f; wire [31:0] dbg_pc; wire [2:0] ic, dc;
    wire s_cke, s_cs_n, s_ras_n, s_cas_n, s_we_n, s_dq_oe; wire [3:0] s_dqm; wire [1:0] s_ba; wire [10:0] s_a; wire [31:0] s_dq_o;
    r8032_soc #(.BOOT_WORDS(BOOT ? 4096 : 0), .INIT_IMG(BOOT), .CPT(CPT), .REF_INT(25 * CPT), .WIN_ID(8'h57)) u_soc(.clk(clk), .rst(rst), .irq(1'b0),   // REF_INT: 400 (57.27 MHz) / 300 (42.95 MHz) = 6.98 us
        .io_we(1'b0), .io_re(1'b0), .io_a(8'd0), .io_wd(8'd0), .io_rd(io_rd), .io_oe(io_oe),
        .io_x_we(iox_we), .io_x_re(iox_re), .io_x_a(iox_a), .io_x_wd(iox_wd), .io_x_rd(8'd0), .port_c(8'd0),
        .fm_we(fm_we), .fm_re(fm_re), .fm_a(fm_a), .fm_wd(fm_wd), .fm_rd(fm_rd),
        .sb_we(sb_we), .sb_re(sb_re), .sb_a(sb_a), .sb_wd(sb_wd), .sb_rd(sb_rd),
        .fifo_irq(fifo_irq), .fifo_rst(fifo_rst), .native32(nat), .clk_sel(cs), .is_z80(z8), .is_rom(ro), .mode_busy(mb),
        .dbg_pc(dbg_pc), .dbg_f(dbg_f), .dbg_sig(dbg_s), .gov_cv(gcv), .fl_busy_i(fbi), .fl_busy_d(fbd),
        .mmu_en(mmu_en), .mmu_user(mmu_user), .i_fault(i_fault), .d_fault(d_fault), .i_cause(ic), .d_cause(dc),
        .init_done(init_done), .s_cke(s_cke), .s_cs_n(s_cs_n), .s_ras_n(s_ras_n), .s_cas_n(s_cas_n), .s_we_n(s_we_n),
        .s_dqm(s_dqm), .s_ba(s_ba), .s_a(s_a), .s_dq_o(s_dq_o), .s_dq_oe(s_dq_oe), .s_dq_i(IO_sdram_dq), .sd_clk(sd_clk), .sd_cs_n(sd_dat3), .sd_mosi(sd_cmd), .sd_miso(sd_dat0));
    assign O_sdram_clk = clk_sd;
    assign O_sdram_cke = s_cke;   assign O_sdram_cs_n = s_cs_n;  assign O_sdram_ras_n = s_ras_n;
    assign O_sdram_cas_n = s_cas_n; assign O_sdram_wen_n = s_we_n;
    assign O_sdram_dqm = s_dqm;   assign O_sdram_addr = s_a;     assign O_sdram_ba = s_ba;
    assign IO_sdram_dq = s_dq_oe ? s_dq_o : 32'bz;

    // activity LED: any MSX access to the R8032 (port cycle or window cycle) lights it for 2^21 clocks (~59 ms at 35.8 MHz)
    reg [20:0] led_cnt = 21'd0;
    always @(posedge clk) if (fm_we || fm_re || w_act) led_cnt <= {21{1'b1}}; else if (led_cnt != 21'd0) led_cnt <= led_cnt - 21'd1;
    assign led_act = (led_cnt != 21'd0);
endmodule
