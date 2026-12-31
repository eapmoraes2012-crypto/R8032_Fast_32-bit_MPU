// r8032_soc.v - integration (R8032: 32-bit internal bus): MSX system (core+mode+governor+msx_mem+FIFOs) + MMU (I and D TLB, Sv32) + 4 KB I cache + 4 KB D cache + arbiters + SDRAM controller.
// Instruction path : core i_req/i_paddr -> MMU-I (v_req) -> I cache -> I arbiter (I cache > I walker) -+
//                                                                                                          +-> top arbiter (D > I) -> sdram_ctrl -> pins
// Data path        : core d_req/d_paddr -> MMU-D (v_req) -> D cache -> D arbiter (D cache > D walker) -+
// Each side has an FSM that adapts the core's ack protocol to the cache's req/ready/rvalid protocol (see comments). Translation faults are signaled on
// i_fault/d_fault (+cause); the core receives them as an exception (CR43 cause, CR44 address, CR45 EPC; jumps to CR41); MMU control in the core's CR46-49. With mmu_en=0 the address passes straight through.
// Physical memory = 8 MB (21-bit 32-bit word index = p_addr[22:2]).
// REV5: no DMA. Boot copier (r8032_boot) = 5th master of the SDRAM arbiter, active only at reset; 16 KB exchange buffer (r8032_xbuf) = boot image.
// BOOT (BOOT_WORDS > 0): after SDRAM initialization the boot copier copies BOOT_WORDS words from the window buffer (offset 0; initial content = INIT_IMG=1: 4 files
//   <INIT_PFX><lane>.hex) to SDRAM 0; the core stays in reset (boot_busy=1) until the end and the window belongs to the DMA during the copy. BOOT_WORDS=0: no boot (the core starts directly).
module r8032_soc #(parameter FIFO_BASE = 8'hE8, parameter INIT_CYC = 20000, parameter REF_INT = 400, parameter BOOT_WORDS = 0, parameter INIT_IMG = 0,
                   parameter CPT = 16, parameter INIT_PFX = "monitor_l", parameter [7:0] WIN_ID = 8'h00, parameter XB = 1)(   // REV12q WIN_ID: value read from port EDh (57h 'W' = the board wires the MSX window)   // INIT_PFX: boot image files <INIT_PFX>0..3.hex   // CPT: clocks per Z80 T-state (16 = 57.27 MHz, 12 = 42.95 MHz); REF_INT must follow the clock (SDRAM refresh <= 7.8 us)
    input  wire        clk, rst, irq,
    // E/S
    input  wire        io_we, io_re, input wire [7:0] io_a, io_wd, output wire [7:0] io_rd, output wire io_oe,
    output wire        io_x_we, io_x_re, output wire [7:0] io_x_a, io_x_wd, input wire [7:0] io_x_rd,
    input  wire [7:0]  port_c,
    input  wire        fm_we, fm_re, input wire [1:0] fm_a, input wire [7:0] fm_wd, output wire [7:0] fm_rd,
    // MSX exchange window (page 2, 16 KB): slot access to the buffer (address A[13:0], synchronized; s_a stable >= 1 clock before sb_re)
    input  wire        sb_we, sb_re, input wire [13:0] sb_a, input wire [7:0] sb_wd, output wire [7:0] sb_rd,
    output wire        fifo_irq, fifo_rst,
    output wire        native32, clk_sel, is_z80, is_rom, mode_busy,
    output wire [31:0] dbg_pc, output wire [7:0] dbg_f, output wire dbg_sig, output wire gov_cv,
    output wire        fl_busy_i, fl_busy_d,     // TLB flush sweep in progress (informational)
    output wire        mmu_en, mmu_user, output wire i_fault, d_fault, output wire [2:0] i_cause, d_cause,   // MMU state / fault pulses (observation)
    // SDRAM
    output wire        init_done,
    output wire        s_cke, s_cs_n, s_ras_n, s_cas_n, s_we_n, output wire [3:0] s_dqm, output wire [1:0] s_ba, output wire [10:0] s_a,
    output wire [31:0] s_dq_o, output wire s_dq_oe, input wire [31:0] s_dq_i,
    // REV16: TF card (SPI mode), ports 60h-62h (r8032_sdspi)
    output wire        sd_clk, sd_cs_n, sd_mosi, input wire sd_miso
);
    // ---------------- REV5: no DMA. The boot copier (r8032_boot) is the 5th SDRAM master; CR19..CR30 are free CRs, ports EDh/EEh/EFh are
    // not answered by the SoC (they go out on io_x like any other port), the FIFO device port and the window path of the buffer are unused.
    wire dma_cr_we; wire [3:0] dma_cr_idx; wire [31:0] dma_cr_wd; wire dma_a_avail, dma_b_space; wire [7:0] dma_a_q;   // (msx_sys outputs, unused)
    wire dma_pop = 1'b0, dma_push = 1'b0; wire [7:0] dma_wd = 8'h00;
    wire dma_irq = 1'b0, dma_io_sel = 1'b0; wire dma_inv; wire [7:0] dma_io_rd = 8'h00;
    wire fifo_win, xb_re, xb_we; wire [11:0] xb_a; wire [31:0] xb_wd, xb_q;
    wire sx_we, sx_re; wire [7:0] sx_a, sx_wd;
    assign io_x_we = sx_we; assign io_x_re = sx_re; assign io_x_a = sx_a; assign io_x_wd = sx_wd;   // (REV5: no DMA ports)
    wire sd_hit; wire [7:0] sd_rd;
    r8032_sdspi u_sd(.clk(clk), .rst(rst), .we(sx_we), .re(sx_re), .a(sx_a), .wd(sx_wd), .hit(sd_hit), .rd(sd_rd),
                     .sd_clk(sd_clk), .sd_cs_n(sd_cs_n), .sd_mosi(sd_mosi), .sd_miso(sd_miso));
    wire x_req, x_we, x_acc, x_done; wire [20:0] x_addr; wire [31:0] x_wd, x_rd; wire [3:0] x_be;
    // boot sequencer: 0 waits init_done | 1 boot_go pulse | 2 waits 1 clock | 3 waits for channel 0 to finish | 4 boot_clr pulse and releases the core
    reg boot_busy; reg [2:0] bst; wire boot_done; wire boot_go = (bst == 3'd1); wire boot_clr = (bst == 3'd4);   // separate declarations (Gowin synthesis: EX3436)
    always @(posedge clk) begin
        if (rst) begin boot_busy <= (BOOT_WORDS != 0); bst <= (BOOT_WORDS != 0) ? 3'd0 : 3'd5; end
        else case (bst)
            3'd0: if (init_done) bst <= 3'd1;
            3'd1: bst <= 3'd2;
            3'd2: bst <= 3'd3;
            3'd3: if (boot_done) bst <= 3'd4;
            3'd4: begin boot_busy <= 1'b0; bst <= 3'd5; end
            default: ;
        endcase
    end
    assign x_we = 1'b1; assign x_be = 4'hF; assign xb_we = 1'b0; assign xb_wd = 32'd0;
    r8032_boot u_boot(.clk(clk), .rst(rst), .m_req(x_req), .m_addr(x_addr), .m_wd(x_wd), .m_acc(x_acc), .m_done(x_done),
        .b_ok(!fifo_win || boot_busy), .b_re(xb_re), .b_a(xb_a), .b_q(xb_q),
        .inv(dma_inv), .boot_go(boot_go), .boot_cnt(BOOT_WORDS[18:0]), .boot_done(boot_done), .boot_clr(boot_clr));
    // REV12q: after the boot the core reads/writes the buffer at physical 800000h (r8032_memsys, XB = 1) through the same 32-bit port.
    // REV12s: XB = 0 (self-test) drops that path: the buffer then only holds the boot image and Gowin keeps it in 2 BSRAM instead of 8
    // (with 8 the register file and a cache way moved to SSRAM: +1.900 logic units, 97 % of the GW2AR-18)
    wire mxb_go, mxb_we; wire [11:0] mxb_a; wire [31:0] mxb_wd; wire [3:0] mxb_be;
    r8032_xbuf #(.INIT_IMG(INIT_IMG), .INIT_PFX(INIT_PFX)) u_xbuf(.clk(clk), .win(fifo_win && !boot_busy), .s_we(sb_we), .s_re(sb_re), .s_a(sb_a), .s_wd(sb_wd), .s_rd(sb_rd),
        .d_re(xb_re || mxb_go), .d_we(boot_busy ? xb_we : mxb_we), .d_a(boot_busy ? xb_a : mxb_a), .d_wd(boot_busy ? xb_wd : mxb_wd), .d_be(boot_busy ? 4'hF : mxb_be), .d_q(xb_q));
    // ---------------- MSX system + core ----------------
    wire [7:0] mmu_asid, fl_asid; wire [19:0] mmu_root; wire fl_all, fl_va_en, fl_asid_en, cache_inv; wire [31:0] fl_va; wire cinv_i, cinv_d; wire [31:0] cinv_va;
    wire c_i_req, c_i_ack, c_d_req, c_d_we, c_d_ack; wire [31:0] c_i_pa, c_i_rd, c_i_pan, c_d_pa, c_d_wd, c_d_rd; wire c_i_nxt; wire [1:0] c_d_sz; wire [3:0] c_d_be; wire hit_i, hit_d, wr_ok;
    // REV47: registered reset of the CPU system (rst | boot_busy goes into the clock-enable of the whole pipeline: was a critical path
    // with long routing). Releases the core 1 clock later.
    wire [31:0] c_i_va, c_i_van; wire c_i_vchg;   // REV12
    wire [60:0] c_i_vx;   // REV12m
    wire c_s_req, c_s_m; wire [31:0] c_s_pa;   // REV12g
    wire smc_miss, smc_done;   // REV56: self-modifying code (core <-> memory system)
    reg sys_rst_q; always @(posedge clk) sys_rst_q <= rst | boot_busy;
    r8032_msx_sys #(.FIFO_BASE(FIFO_BASE), .CPT(CPT), .FMATCH(1)) u_sys(.clk(clk), .rst(sys_rst_q), .irq(irq), .smc_miss(smc_miss), .smc_done(smc_done), .i_vaddr(c_i_va), .i_vaddr_n(c_i_van), .ds_req(c_s_req), .ds_paddr(c_s_pa), .ds_m(c_s_m), .i_vchg(c_i_vchg), .i_vx(c_i_vx),   // active-high INT: external request
        .i_req(c_i_req), .i_ack(c_i_ack), .i_paddr(c_i_pa), .i_paddr_n(c_i_pan), .i_nxt(c_i_nxt), .i_rdata(c_i_rd),
        .d_req(c_d_req), .d_we(c_d_we), .d_paddr(c_d_pa), .d_size(c_d_sz), .d_wdata(c_d_wd), .d_be(c_d_be), .d_ack(c_d_ack), .d_rdata(c_d_rd),
        .i_hit(hit_i), .d_hit(hit_d), .d_wr_ok(wr_ok),
        .i_flt(i_fault), .d_flt(d_fault), .i_cs(i_cause), .d_cs(d_cause), .cr_mmu_en(mmu_en), .cr_mmu_user(mmu_user), .cr_asid(mmu_asid), .cr_root(mmu_root),
        .cr_fl_all(fl_all), .cr_fl_va_en(fl_va_en), .cr_fl_asid_en(fl_asid_en), .cr_fl_va(fl_va), .cr_fl_asid(fl_asid), .cr_cinv(cache_inv), .cinv_i(cinv_i), .cinv_d(cinv_d), .cinv_va(cinv_va),
        .io_we(io_we), .io_re(io_re), .io_a(io_a), .io_wd(io_wd), .io_rd(io_rd), .io_oe(io_oe),
        .io_x_we(sx_we), .io_x_re(sx_re), .io_x_a(sx_a), .io_x_wd(sx_wd), .io_x_rd((sx_a == 8'hED) ? WIN_ID : sd_hit ? sd_rd : io_x_rd), .port_c(port_c),
        .dma_cr_we(dma_cr_we), .dma_cr_idx(dma_cr_idx), .dma_cr_wd(dma_cr_wd), .dma_pop(dma_pop), .dma_push(dma_push), .dma_wd(dma_wd),
        .dma_a_avail(dma_a_avail), .dma_a_q(dma_a_q), .dma_b_space(dma_b_space),
        .fm_we(fm_we), .fm_re(fm_re), .fm_a(fm_a), .fm_wd(fm_wd), .fm_rd(fm_rd), .fifo_irq(fifo_irq), .fifo_rst(fifo_rst), .fifo_win(fifo_win),
        .native32(native32), .clk_sel(clk_sel), .is_z80(is_z80), .is_rom(is_rom), .mode_busy(mode_busy),
        .dbg_pc(dbg_pc), .dbg_f(dbg_f), .dbg_sig(dbg_sig), .gov_cv(gov_cv));

    // ---------------- memory subsystem ----------------
    r8032_memsys #(.INIT_CYC(INIT_CYC), .REF_INT(REF_INT), .VMATCH(2), .SPEC(1), .XB(XB)) u_mem(.xb_go(mxb_go), .xb_we(mxb_we), .xb_a(mxb_a), .xb_wd(mxb_wd), .xb_be(mxb_be), .xb_q(xb_q), .c_i_vx(c_i_vx), .c_s_req(c_s_req), .c_s_m(c_s_m), .c_s_pa(c_s_pa), .c_i_va(c_i_va), .c_i_van(c_i_van), .c_i_vchg(c_i_vchg),.clk(clk), .rst(rst), .smc_en(!native32), .smc_done(smc_done), .smc_miss(smc_miss),
        .c_i_req(c_i_req), .c_i_ack(c_i_ack), .c_i_pa(c_i_pa), .c_i_pan(c_i_pan), .c_i_nxt(c_i_nxt), .c_i_rd(c_i_rd),
        .c_d_req(c_d_req), .c_d_we(c_d_we), .c_d_ack(c_d_ack), .c_d_pa(c_d_pa), .c_d_wd(c_d_wd), .c_d_be(c_d_be), .c_d_rd(c_d_rd),
        .mmu_en(mmu_en), .mmu_user(mmu_user), .mmu_asid(mmu_asid), .mmu_root(mmu_root),
        .fl_all(fl_all), .fl_va_en(fl_va_en), .fl_asid_en(fl_asid_en), .fl_va(fl_va), .fl_asid(fl_asid), .fl_busy_i(fl_busy_i), .fl_busy_d(fl_busy_d),
        .cache_inv(cache_inv | dma_inv), .cinv_i(cinv_i), .cinv_d(cinv_d), .cinv_set(cinv_va[11:4]),
        .x_req(x_req), .x_we(x_we), .x_addr(x_addr), .x_wd(x_wd), .x_be(x_be), .x_acc(x_acc), .x_done(x_done), .x_rd(x_rd), .i_fault(i_fault), .d_fault(d_fault), .i_cause(i_cause), .d_cause(d_cause),
        .init_done(init_done), .s_cke(s_cke), .s_cs_n(s_cs_n), .s_ras_n(s_ras_n), .s_cas_n(s_cas_n), .s_we_n(s_we_n), .s_dqm(s_dqm), .s_ba(s_ba), .s_a(s_a),
        .s_dq_o(s_dq_o), .s_dq_oe(s_dq_oe), .s_dq_i(s_dq_i));
endmodule
