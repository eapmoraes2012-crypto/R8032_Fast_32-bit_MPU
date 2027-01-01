// r8032_memsys.v - SoC memory subsystem (R8032: 32-bit internal bus): MMU (I and D TLB, Sv32) + 4 KB I cache + 4 KB D cache (16 B lines) + 5-master arbiter
//  (the 5th is the DMA) + SDRAM controller (8 MB, one 32-bit word per access).
//  Core side: the core's req/ack protocol (c_i_* and c_d_*). See r8032_soc.v for the path description.
module r8032_memsys #(parameter INIT_CYC = 20000, parameter REF_INT = 400, parameter VMATCH = 0, parameter SPEC = 0, parameter XB = 0)(
    input  wire        clk, rst,
    input  wire        c_i_req, output wire c_i_ack, input wire [31:0] c_i_pa, output wire [31:0] c_i_rd,
    input  wire [31:0] c_i_pan, input wire c_i_nxt,   // FETCH2: next fetch word, offered by the core in the clock of an ack
    input  wire [31:0] c_i_va, c_i_van, input wire c_i_vchg,
    input  wire [60:0] c_i_vx,   // REV12m (VMATCH = 2): {select, flush target, fa}: c_i_va before the core's address mux   // REV12 (VMATCH = 1): untranslated addresses of c_i_pa / c_i_pan, translation-change pulse
    input  wire        c_s_req, c_s_m, input wire [31:0] c_s_pa,   // REV12g: speculative data read (see below)
    input  wire        c_d_req, c_d_we, output wire c_d_ack, input wire [31:0] c_d_pa, input wire [31:0] c_d_wd, input wire [3:0] c_d_be, output wire [31:0] c_d_rd,
    input  wire        mmu_en, mmu_user, input wire [7:0] mmu_asid, input wire [19:0] mmu_root,
    input  wire        fl_all, fl_va_en, fl_asid_en, input wire [31:0] fl_va, input wire [7:0] fl_asid, output wire fl_busy_i, fl_busy_d,
    input  wire        cache_inv,
    input  wire        cinv_i, cinv_d, input wire [7:0] cinv_set,   // REV14: ICINV / DCINV: invalidate the line of set cinv_set (any tag)
    input  wire        smc_done, output reg smc_miss,   // REV56: core refetch decision / the stores since the last decision hit no I-cache line
    input  wire        smc_en,    // REV56: governed modes (Z80/R800): every core store invalidates its I-cache line before the next fetch (self-modifying code)
    // 5th SDRAM master (DMA, lowest priority): protocol req until acc, then wait for done (rdata valid on the done clock)
    input  wire        x_req, x_we, input wire [20:0] x_addr, input wire [31:0] x_wd, input wire [3:0] x_be, output wire x_acc, x_done, output wire [31:0] x_rd,
    output reg         i_fault, d_fault, output reg [2:0] i_cause, d_cause,
    // REV12q (XB = 1): core data accesses to physical 800000h-FFFFFFh (bit 23) go to the 16 KB exchange buffer (r8032_xbuf, 32-bit port,
    // byte enables; mirrored every 16 KB), not to the D cache / SDRAM: xb_go marks the access clock (address, we, data, be), the word read
    // is xb_q one clock later (when the core is acked). Instruction fetch from there is not supported.
    output wire        xb_go, xb_we, output wire [11:0] xb_a, output wire [31:0] xb_wd, output wire [3:0] xb_be, input wire [31:0] xb_q,
    output wire        init_done,
    output wire        s_cke, s_cs_n, s_ras_n, s_cas_n, s_we_n, output wire [3:0] s_dqm, output wire [1:0] s_ba, output wire [10:0] s_a,
    output wire [31:0] s_dq_o, output wire s_dq_oe, input wire [31:0] s_dq_i
);
    // ---------------- instruction side ----------------
    wire iv_ready, iv_pvalid, iv_pfault; wire [31:0] iv_paddr; wire [2:0] iv_pcause;
    wire iw_req, iw_accept, iw_done; wire [20:0] iw_addr;
    wire ic_ready, ic_rvalid; wire [31:0] ic_rdata;
    wire ic_mreq, ic_mwe, ic_maccept, ic_mdone; wire [20:0] ic_maddr; wire [31:0] ic_mwd; wire [3:0] ic_mbe;
    wire [31:0] arbI_rdata;
    reg [1:0] ist; reg [31:0] ipa; reg i_ack_r; reg i_ic_sent; reg i_cancel;
    wire ican = i_cancel || !c_i_req;   // the core withdrew the request (front-end flush): the in-flight response is discarded
    localparam S_IDLE = 2'd0, S_XL = 2'd1, S_CREQ = 2'd2, S_WAIT = 2'd3;
    // REV48: with the MMU off (en = 0 is a pure pass-through of the low 32 bits) the request skips the 2 translation clocks: IDLE -> CREQ directly
    reg smc_pend, smc_full, ic_inv_ln, ic_inv_all, smc_any, ic_inv_any; reg [7:0] smc_set; reg [10:0] smc_tag; wire dc_wb_idle;
    reg lk_v; reg [7:0] lk_set; reg [10:0] lk_tag; wire ic_lk_hit;   // REV56: I-cache lookup of the stored line, one clock after the store
    // REV56: while a store's I-line invalidation is pending, only fetches of THAT line wait (all fetches if two lines are pending); the
    // prefetch of other lines goes on, so the refetch after the store finds them in the cache as before
    wire smc_blk = (smc_pend && (smc_full || (smc_any ? (c_i_pa[11:4] == smc_set) : (c_i_pa[22:4] == {smc_tag, smc_set})))) || ic_inv_ln || ic_inv_all;
    wire i_new   = (ist == S_IDLE) && c_i_req && !i_ack_r && !smc_blk;   // !i_ack_r: on the fault-ack clock the core still holds the request (do not accept again)
    wire i_byp   = i_new && !mmu_en;
    wire iv_req  = i_new && mmu_en;
    // REV54: with the MMU off the request goes to the I-cache in the SAME clock (IDLE -> WAIT): 2 clocks per fetch instead of 3
    // FETCH2 (R8032-REV3), MMU off: in the clock a fetch hit is returned, the next word the core offers (c_i_nxt, c_i_pan) is sent to the I cache
    // at once (the I cache accepts back to back, B2B = 1): one 4-byte fetch per clock instead of one every 2 clocks
    wire smc_blk_n = (smc_pend && (smc_full || (smc_any ? (c_i_pan[11:4] == smc_set) : (c_i_pan[22:4] == {smc_tag, smc_set})))) || ic_inv_ln || ic_inv_all;
    // FETCH2: with the MMU off a word is acked only if it is the one the core requests NOW (ipa == c_i_pa): after a branch the core simply
    // requests the new address; a word still in flight for the old one is discarded and the new address goes to the I cache in that clock (i_rep)
    // REV12 (VMATCH = 1, timing): the comparison uses the untranslated address of the word in flight (ipv) and of the request (c_i_va), so it
    // no longer waits for the MSX mapper translation; ipv_ok is cleared whenever the translation may change (c_i_vchg): then the word is
    // simply re-requested (i_rep), as for a mismatch. Different addresses that map to the same word also re-request (rare; only slower).
    reg [29:0] ipv; reg ipv_ok;
    // REV12m (VMATCH = 2, timing): both candidates of the core's fetch address are compared and the result is selected afterwards, so the
    // flush select (fanout register in the core) no longer heads the 30-bit compare -> ack -> queue / I-cache / uop-ROM paths
    (* syn_keep = 1, keep = 1 *) wire iv_mfa = (ipv == c_i_vx[29:0]);
    (* syn_keep = 1, keep = 1 *) wire iv_mft = (ipv == c_i_vx[59:30]);
    wire iv_m = (VMATCH == 2) ? (c_i_vx[60] ? iv_mft : iv_mfa) : (ipv == c_i_va[31:2]);
    wire i_match = mmu_en || (VMATCH ? (ipv_ok && iv_m) : (ipa[22:2] == c_i_pa[22:2]));
`ifndef SYNTHESIS
    always @(posedge clk) if (VMATCH == 2 && !rst && c_i_req && (c_i_vx[60] ? c_i_vx[59:30] : c_i_vx[29:0]) != c_i_va[31:2])
        $display("R8032 REV12m IVX MISMATCH va=%h vx=%h", c_i_va, c_i_vx);
`endif
    wire i_hitv  = (ist == S_WAIT) && ic_rvalid && !ican;
    wire i_pipe  = i_hitv && i_match && c_i_nxt && !mmu_en && !smc_blk_n && ic_ready;
    wire i_rep   = i_hitv && !i_match && !smc_blk && ic_ready;
    wire ic_req  = (ist == S_CREQ) || i_byp || i_pipe || i_rep;
    // REV12e (timing): the address mux does not wait for the request conditions (store-invalidation compare, I-cache ready): when they block
    // the request the I cache does not accept it, so its address is irrelevant
    wire i_pipe_s = i_hitv && i_match && c_i_nxt && !mmu_en, i_rep_s = i_hitv && !i_match;
    wire [20:0] ic_addr = i_pipe_s ? c_i_pan[22:2] : (i_rep_s || ist == S_IDLE) ? c_i_pa[22:2] : ipa[22:2];
    wire i_acc_v = iv_req && iv_ready;
    always @(posedge clk) begin
        if (rst) begin i_cancel <= 1'b0; ist <= S_IDLE; i_fault <= 1'b0; i_cause <= 3'd0; i_ack_r <= 1'b0; ipa <= 32'd0; ipv_ok <= 1'b0; end
        else begin
            i_ack_r <= 1'b0; i_fault <= 1'b0;
            if (ist == S_IDLE) i_cancel <= 1'b0; else if (!c_i_req) i_cancel <= 1'b1;
            case (ist)
                S_IDLE: if (i_byp) begin ipa <= c_i_pa; ipv <= c_i_va[31:2]; ipv_ok <= 1'b1; ist <= ic_ready ? S_WAIT : S_CREQ; end
                        else if (i_acc_v) ist <= S_XL;
                S_XL: if (iv_pvalid) begin
                          if (ican) ist <= S_IDLE;
                          else if (iv_pfault) begin i_fault <= 1'b1; i_cause <= iv_pcause; i_ack_r <= 1'b1; ist <= S_IDLE; end
                          else begin ipa <= iv_paddr; ist <= S_CREQ; end
                      end
                S_CREQ: if (ic_ready) ist <= S_WAIT;
                S_WAIT: if (ic_rvalid) begin if (i_pipe) begin ipa <= c_i_pan; ipv <= c_i_van[31:2]; ipv_ok <= 1'b1; end else if (i_rep) begin ipa <= c_i_pa; ipv <= c_i_va[31:2]; ipv_ok <= 1'b1; end else ist <= S_IDLE; end
                default: ist <= S_IDLE;
            endcase
            if (c_i_vchg) ipv_ok <= 1'b0;   // after the case: wins over a load in the same clock (translated with the old registers)
        end
    end
    assign c_i_ack = (i_hitv && i_match) || i_ack_r;
    assign c_i_rd  = i_ack_r ? 32'd0 : ic_rdata;
    mmu #(.NENT(2), .STATS(0)) u_mmu_i(.clk(clk), .rst(rst), .en(mmu_en), .user(mmu_user), .asid(mmu_asid), .root_ppn(mmu_root),
        .fl_all(fl_all), .fl_va_en(fl_va_en), .fl_asid_en(fl_asid_en), .fl_va(fl_va), .fl_asid(fl_asid),
        .v_req(iv_req), .v_addr(c_i_pa), .v_acc(2'd2), .ready(iv_ready), .fl_busy(fl_busy_i), .p_valid(iv_pvalid), .p_addr(iv_paddr), .p_fault(iv_pfault), .p_cause(iv_pcause),
        .m_req(iw_req), .m_addr(iw_addr), .m_accept(iw_accept), .m_done(iw_done), .m_rdata(arbI_rdata), .st_hit(), .st_miss(), .st_walk(), .st_fault());
    wire ic_mbst, dc_mbst;   // line-fill burst requests of the caches (declared before the cache instances)
    cache_dm #(.WR(0), .IDX(8), .STATS(0), .B2B(1)) u_ic(.s_req(1'b0), .s_addr(21'd0), .s_ok(),.clk(clk), .rst(rst), .inv(cache_inv | ic_inv_all), .inv_ln(ic_inv_ln), .inv_set(smc_set), .inv_tag(smc_tag), .inv_any(ic_inv_any), .wb_idle(), .lk_set(lk_set), .lk_tag(lk_tag), .lk_hit(ic_lk_hit), .req(ic_req), .we(1'b0), .addr(ic_addr), .wdata(32'd0), .be(4'd0),
        .ready(ic_ready), .rvalid(ic_rvalid), .rdata(ic_rdata), .m_req(ic_mreq), .m_we(ic_mwe), .m_burst(ic_mbst), .m_addr(ic_maddr), .m_wdata(ic_mwd), .m_be(ic_mbe),
        .m_accept(ic_maccept), .m_done(ic_mdone), .m_rdata(arbI_rdata), .st_rd_hit(), .st_rd_miss(), .st_wr(), .st_wr_hit());

    // ---------------- data side ----------------
    wire dv_ready, dv_pvalid, dv_pfault; wire [31:0] dv_paddr; wire [2:0] dv_pcause;
    wire dw_req, dw_accept, dw_done; wire [20:0] dw_addr;
    wire dc_ready, dc_rvalid; wire [31:0] dc_rdata;
    wire dc_mreq, dc_mwe, dc_maccept, dc_mdone; wire [20:0] dc_maddr; wire [31:0] dc_mwd; wire [3:0] dc_mbe;
    wire [31:0] arbD_rdata;
    reg [1:0] dst; reg [31:0] dpa; reg d_ack_r; reg d_wfast; reg c_d_ack_q; reg d_fault_w; reg [2:0] d_cause_w; wire c_d_ack_w; wire [31:0] c_d_rd_w;
    // OPT4: a posted write (no fault possible: MMU off, or translated already) is acked straight from the d_ack_r register, 1 clock earlier
    // OPT5: a read hit is acked to the core in the clock the cache answers (rvalid comes from registered hit bits; data straight from the BSRAM)
    wire d_rfast = (dst == S_WAIT) && dc_rvalid;
    // OPT10: with the MMU off a posted write accepted by the D cache is acked in the SAME clock (dc_ready comes from registers)
    wire d_wnow = d_byp && dc_ready && c_d_we;
    // REV12g (SPEC = 1, MMU off): the load in X3 offers its word (c_s_req, c_s_pa); the D cache reads it in a clock its read port is free.
    // In the load's first clock in M (c_s_m) a speculative hit (s_ok) is acked at once with that word: no request, no wait clock.
    // Not done in a clock in which the translation may change (c_i_vchg: mapper / mode writes).
    wire ds_ok;
    wire s_fast = (SPEC != 0) && c_s_m && ds_ok && (dst == S_IDLE) && c_d_req && !c_d_we && !d_ack_r && !c_d_ack_q && !mmu_en;
    assign c_d_ack = c_d_ack_q || (d_ack_r && d_wfast) || d_rfast || d_wnow || s_fast || xb_ack;
    reg xb_busy, xb_ack, xb_wr; reg [13:2] xb_pa;   // REV12q: exchange-buffer access (XB)
    wire d_new  = (dst == S_IDLE) && c_d_req && !d_ack_r && !c_d_ack_q && !xb_busy && !xb_ack;   // same: posted/fault ack with the core's request still in the air
    wire d_xb   = (XB != 0) && d_new && !mmu_en && c_d_pa[23];                      // REV12q: MMU off, buffer region
    wire d_byp  = d_new && !mmu_en && !s_fast && !d_xb;                            // REV48: MMU off -> straight to the cache
    wire dv_req = d_new && mmu_en;
    // REV55: with the MMU off the access goes to the D-cache in the SAME clock (IDLE -> WAIT, or the posted write acked at once): 1 clock less per access
    wire dc_req = (dst == S_CREQ) || d_byp;
    wire [20:0] dc_addr = (dst == S_IDLE) ? c_d_pa[22:2] : dpa[22:2];
    wire d_acc_v = dv_req && dv_ready;
    always @(posedge clk) begin
        if (rst) begin dst <= S_IDLE; d_fault_w <= 1'b0; d_cause_w <= 3'd0; d_ack_r <= 1'b0; dpa <= 32'd0; end
        else begin
            d_ack_r <= 1'b0; d_fault_w <= 1'b0; d_wfast <= 1'b0;
            case (dst)
                S_IDLE: if (d_byp) begin
                            dpa <= c_d_pa;
                            if (!dc_ready) dst <= S_CREQ;
                            else if (c_d_we) begin end   // posted write accepted now: acked in this clock (d_wnow, OPT10)
                            else dst <= S_WAIT;
                        end
                        else if (d_acc_v) dst <= S_XL;
                S_XL: if (dv_pvalid) begin
                          if (dv_pfault) begin d_fault_w <= 1'b1; d_cause_w <= dv_pcause; d_ack_r <= 1'b1; dst <= S_IDLE; end
                          else if ((XB != 0) && dv_paddr[23]) dst <= S_IDLE;   // REV12q: translated into the buffer region (xb_busy set below)
                          else begin dpa <= dv_paddr; dst <= S_CREQ; end
                      end
                S_CREQ: if (dc_ready) begin
                            if (c_d_we) begin d_ack_r <= 1'b1; d_wfast <= 1'b1; dst <= S_IDLE; end      // posted write into the cache buffer: ack on the next clock
                            else dst <= S_WAIT;
                        end
                S_WAIT: if (dc_rvalid) dst <= S_IDLE;
                default: dst <= S_IDLE;
            endcase
        end
    end
    assign c_d_ack_w = (dst == S_WAIT && dc_rvalid) || d_ack_r;
    // REV56 self-modifying code (governed modes): a core store accepted by the D cache marks its line set; when the write buffer has drained
    // to the SDRAM the I-cache line of that set is invalidated (two different sets before the drain: whole I cache). Fetches wait meanwhile;
    // the core refetches after every store in these modes, so the bytes already in its queue are discarded too.
    wire dc_wacc = dc_req && c_d_we && dc_ready;
    always @(posedge clk) begin
        ic_inv_ln <= 1'b0; ic_inv_all <= 1'b0;
        lk_v <= 1'b0;
        if (smc_en && dc_wacc) begin lk_v <= 1'b1; lk_set <= dc_addr[9:2]; lk_tag <= dc_addr[20:10]; end
        if (rst || smc_done) smc_miss <= 1'b1;
        if (lk_v && ic_lk_hit) smc_miss <= 1'b0;
        if (rst) begin smc_pend <= 1'b0; smc_full <= 1'b0; smc_set <= 7'd0; smc_any <= 1'b0; end
        else if (cinv_i) begin   // REV14 ICINV: the line of that set (any tag), once the stores before it have drained
            if (smc_pend && (smc_set != cinv_set || !smc_any)) smc_full <= 1'b1;
            smc_pend <= 1'b1; smc_set <= cinv_set; smc_any <= 1'b1;
        end else if (smc_en && dc_wacc) begin
            if (smc_pend && (smc_any || smc_set != dc_addr[9:2] || smc_tag != dc_addr[20:10])) smc_full <= 1'b1;
            smc_pend <= 1'b1; smc_set <= dc_addr[9:2]; smc_tag <= dc_addr[20:10];
        end else if (smc_pend && dc_wb_idle) begin
            ic_inv_ln <= !smc_full; ic_inv_all <= smc_full; ic_inv_any <= smc_any; smc_pend <= 1'b0; smc_full <= 1'b0; smc_any <= 1'b0;
        end
    end
    assign c_d_rd_w  = d_ack_r ? 32'd0 : dc_rdata;
    assign c_d_rd = (d_rfast || s_fast) ? dc_rdata : xb_ack ? xb_q : 32'd0;
    // REV12q: exchange-buffer access: 1 clock of access (xb_busy: address/we/data to the buffer), ack with the word on the next clock
    wire xb_mmu = (XB != 0) && (dst == S_XL) && dv_pvalid && !dv_pfault && dv_paddr[23];
    always @(posedge clk) begin
        if (rst) begin xb_busy <= 1'b0; xb_ack <= 1'b0; xb_wr <= 1'b0; xb_pa <= 12'd0; end
        else begin
            xb_ack <= xb_busy;
            if (d_xb || xb_mmu) begin xb_busy <= 1'b1; xb_wr <= c_d_we; xb_pa <= d_xb ? c_d_pa[13:2] : dv_paddr[13:2]; end
            else xb_busy <= 1'b0;
        end
    end
    assign xb_go = xb_busy; assign xb_we = xb_busy && xb_wr; assign xb_a = xb_pa; assign xb_wd = c_d_wd; assign xb_be = c_d_be;
    // ack, data and data fault registered before reaching the core (+1 clock per access): takes the cache hit logic off the core's stall/flush path
    always @(posedge clk) begin
        if (rst) begin c_d_ack_q <= 1'b0; d_fault <= 1'b0; d_cause <= 3'd0; end
        else begin c_d_ack_q <= d_ack_r && !d_wfast; d_fault <= d_fault_w; d_cause <= d_cause_w; end   // registered: fault acks only
    end
    mmu #(.NENT(2), .STATS(0)) u_mmu_d(.clk(clk), .rst(rst), .en(mmu_en), .user(mmu_user), .asid(mmu_asid), .root_ppn(mmu_root),
        .fl_all(fl_all), .fl_va_en(fl_va_en), .fl_asid_en(fl_asid_en), .fl_va(fl_va), .fl_asid(fl_asid),
        .v_req(dv_req), .v_addr(c_d_pa), .v_acc(c_d_we ? 2'd1 : 2'd0), .ready(dv_ready), .fl_busy(fl_busy_d), .p_valid(dv_pvalid), .p_addr(dv_paddr), .p_fault(dv_pfault), .p_cause(dv_pcause),
        .m_req(dw_req), .m_addr(dw_addr), .m_accept(dw_accept), .m_done(dw_done), .m_rdata(arbD_rdata), .st_hit(), .st_miss(), .st_walk(), .st_fault());
    cache_dm #(.WR(1), .IDX(8), .STATS(0), .B2B(0), .SPEC(SPEC), .LKC(0)) u_dc(.s_req(c_s_req && !mmu_en && !c_i_vchg && !((XB != 0) && c_s_pa[23])), .s_addr(c_s_pa[22:2]), .s_ok(ds_ok),.clk(clk), .rst(rst), .inv(cache_inv), .inv_ln(cinv_d), .inv_set(cinv_set), .inv_tag(11'd0), .inv_any(1'b1), .wb_idle(dc_wb_idle), .lk_set(8'd0), .lk_tag(11'd0), .lk_hit(), .req(dc_req), .we(c_d_we), .addr(dc_addr), .wdata(c_d_wd), .be(c_d_be),
        .ready(dc_ready), .rvalid(dc_rvalid), .rdata(dc_rdata), .m_req(dc_mreq), .m_we(dc_mwe), .m_burst(dc_mbst), .m_addr(dc_maddr), .m_wdata(dc_mwd), .m_be(dc_mbe),
        .m_accept(dc_maccept), .m_done(dc_mdone), .m_rdata(arbD_rdata), .st_rd_hit(), .st_rd_miss(), .st_wr(), .st_wr_hit());

    // ---------------- 5-master arbiter (registered request) -> SDRAM ----------------
// m0 = D cache, m1 = MMU-D walker, m2 = I cache, m3 = MMU-I walker, m4 = DMA
    wire t_req, t_we, t_bst;
    wire t_ready, t_rvalid, t_wdone; wire [20:0] t_addr; wire [31:0] t_wd, top_rdata, sd_rdata; wire [3:0] t_be;
    wire [4:0] a_acc, a_done;
    mem_arb5 u_arb(.clk(clk), .rst(rst),
        .req({x_req, iw_req, ic_mreq, dw_req, dc_mreq}), .we({x_we, 1'b0, ic_mwe, 1'b0, dc_mwe}), .bst({1'b0, 1'b0, ic_mbst, 1'b0, dc_mbst}),
        .addr({x_addr, iw_addr, ic_maddr, dw_addr, dc_maddr}), .wdata({x_wd, 32'd0, ic_mwd, 32'd0, dc_mwd}), .be({x_be, 4'd0, ic_mbe, 4'd0, dc_mbe}),
        .acc(a_acc), .done(a_done), .rdata(top_rdata),
        .c_req(t_req), .c_we(t_we), .c_bst(t_bst), .c_addr(t_addr), .c_wdata(t_wd), .c_be(t_be), .c_ready(t_ready), .c_rvalid(t_rvalid), .c_rdata(sd_rdata), .c_wdone(t_wdone));
    assign dc_maccept = a_acc[0]; assign dc_mdone = a_done[0];
    assign dw_accept  = a_acc[1]; assign dw_done  = a_done[1];
    assign ic_maccept = a_acc[2]; assign ic_mdone = a_done[2];
    assign iw_accept  = a_acc[3]; assign iw_done  = a_done[3];
    assign x_acc = a_acc[4]; assign x_done = a_done[4]; assign x_rd = top_rdata;
    assign arbD_rdata = top_rdata; assign arbI_rdata = top_rdata;
    sdram_ctrl #(.INIT_CYC(INIT_CYC), .REF_INT(REF_INT)) u_sdram(.clk(clk), .rst(rst), .req(t_req), .we(t_we), .burst(t_bst), .addr(t_addr), .wdata(t_wd), .be(t_be),
        .ready(t_ready), .rvalid(t_rvalid), .rdata(sd_rdata), .wdone(t_wdone), .init_done(init_done),
        .s_cke(s_cke), .s_cs_n(s_cs_n), .s_ras_n(s_ras_n), .s_cas_n(s_cas_n), .s_we_n(s_we_n), .s_dqm(s_dqm), .s_ba(s_ba), .s_a(s_a), .s_dq_o(s_dq_o), .s_dq_oe(s_dq_oe), .s_dq_i(s_dq_i));
endmodule
