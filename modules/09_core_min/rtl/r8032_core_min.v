// r8032_core_min.v - CORE of the R8032 (32-bit CPU binary compatible with the Z80 and the R800).
// REV9 (2026-12-04): the REV6 core (ALU + branch fusion, 1-clock chains, capture lookahead), with the REV8 ISA (no FPU, no WAKE) and the
//   REV8 clock (CPT 8: 28.64 MHz cartridge, 27 MHz self-test). It passed the board self-test 14/14 at 27 MHz (diagB_rev6_27mhz, 04/12/2026).
// R8032: no FPU and no 64-bit instruction/resource; internal datapath and buses are 32 bits wide:
//   32 B prefetch queue (8 x 32-bit words, 4 bytes per fetch) + 13-byte aligner, ED decoder (ROM_A/ROM_B/ctrl, R8032 ROMs: Q-size and FPU opcodes
//   decode as undefined ED opcodes), main page ROM, uop ROM in BSRAM, 64x32 register file (3 reads), register mapping (EXX/EX AF), immediate
//   extraction (up to 32 bits), forwarding (X2/M/W) with load-use interlock, 2-stage 32-bit ALU, 32-bit address adder and branch-target adder,
//   32-bit LSU (4-byte words, byte enables, word-crossing in 2 beats), flags, branch resolved in X2, 32-bit MUL/DIV unit, 32-bit timer + interrupt.
//   The uop 'sz' field keeps its 2 bits: 0 = 8, 1 = 16, 2 = 32 bits; the value 3 is an ALIAS of 32 bits everywhere.
// Decoder: is two overlapped stages (A: capture + ROMs + length; B: decoded candidate + issue). Issue floor: 1 uop every 4 clocks
//   (5 after load/IN/MUL-DIV), between instructions as well as inside a chain.
// Static branch prediction in stage A (JP/JR/CALL, RET with a return stack, backward conditional), verified in X2; refetch after
//   instructions that write CRs / privileged ones.
// R8032-REV2 (27/11/2026): fewer clocks per instruction in native mode (OPT1..OPT15 in the comments; docs/R8032_Optimizations.md): merged partial
//   writes forwarded from X2/X3/M, issue every 2 clocks, early chain uop read, direct stage-A loads + second aligner port (1 instruction / 2 clocks),
//   ED id at +1 clock, block-repeat prediction, soft skip, 16-entry RAS with checkpoint, store + SP write-back. Governed modes: same timing as REV1.
// R8032-REV3 (28/11/2026): faster fetch (FETCH2 in the comments): pipelined fetch (i_nxt / i_addr_n), branch target requested at once (FMATCH),
//   stage A loaded from the fetch data, valid-byte count of captured windows, next instruction's first uop read when a chain ends.
// R8032-REV4 (28/11/2026): 1-clock issue floor in native mode (REV4 in the comments): the control word and first uop of a window loaded
//   straight into stage A are read in the load clock (lookahead), A passes a main-page instruction to B one clock later, B's register indices
//   are computed from stage A in the transfer clock (B issues in its first clock), the first uop of an instruction may issue 1 clock after the
//   previous uop, with an X1 bypass of the producer's X2 value for a dependent uop; loads / IN / MUL-DIV are tracked with their age (3 entries);
//   the flags kept from F are the current F in X3. Still 2 clocks: chain uops, a flag reader in X2 after a flag writer. ED instructions: 3 clocks.
module r8032_core_min #(
    parameter FMATCH     = 0,   // FETCH2: 1 = the memory acks only the word of the address requested now (r8032_memsys): no withdraw after branches
    parameter UOP_FILE   = "uop.mem",
    parameter MAINC_FILE = "mainctrl.mem"
)(
    input  wire        clk, rst, irq,
    output wire        i_req,
    output wire [31:0] i_addr,
    output wire [60:0] i_vx,       // REV12m (timing): {fetch-flush select, flush target[31:2], fa[31:2]}: i_addr before its mux (memsys compares both)
    output wire [31:0] i_addr_n,   // FETCH2: address of the next word (fa + 4), translated in parallel by the MSX system
    output wire        i_nxt,      // FETCH2: in the clock of an i_ack, the core also wants the next word (i_addr_n): it may be accepted now
    input  wire        i_ack,
    input  wire [31:0] i_rdata,
    output wire        d_req,
    output wire        d_we,
    output wire [31:0] d_addr,
    output wire [1:0]  d_size,
    output wire [31:0] d_wdata, output wire [3:0] d_be,
    input  wire        d_ack,
    output wire        ds_req,          // REV12g: speculative data read: the load in X3 (native mode, one word), address ds_addr
    output wire [31:0] ds_addr,
    output reg         ds_m,            // REV12g: the load now in M is the one offered on ds_req in the previous clock (its first clock in M)
    input  wire [31:0] d_rdata,
    // translation exceptions (pulse aligned to the ack) and MMU/cache control (CR46..49)
    input  wire        i_flt, d_flt, input wire [2:0] i_cs, d_cs,
    output wire        cr_mmu_en, cr_mmu_user, output wire [7:0] cr_asid, output wire [19:0] cr_root,
    output wire        cr_fl_all, cr_fl_va_en, cr_fl_asid_en, output wire [31:0] cr_fl_va, output wire [7:0] cr_fl_asid, output wire cr_cinv,
    output wire        cinv_i, cinv_d, output wire [31:0] cinv_va,   // REV14: ICINV / DCINV (rr): one-line cache invalidation by address (W stage)
    output wire        dma_cr_we, output wire [3:0] dma_cr_idx, output wire [31:0] dma_cr_wd,   // writes (MTCR/LDCR) to CR19..CR30 (bank indices 51..62) -> DMA
    output wire [31:0] dbg_pc,
    output wire [7:0]  dbg_f,
    output wire        dbg_sig,
    // timing governor (Z80/R800 modes): gov_go holds the issue; gov_* describe the candidate instruction
    input  wire        gov_go,
    input  wire        gov_wait,        // 1 = governed modes (Z80/R800): an extra decode phase for the timing table
    input  wire        smc_miss,        // REV56: the stores since the last smc_done hit no I-cache line (the refetch after them can be skipped)
    output wire        smc_done,        // REV56: the refetch decision after a store was taken (memory system: restart the smc_miss accumulation)
    input  wire [7:0]  port_c,          // register C (port of the IN r,(C) / OUT (C),r forms), supplied by the wrapper
    output wire [2:0]  gov_page,
    output wire [7:0]  gov_op,
    output wire [7:0]  gov_port,
    output wire        gov_cv,
    output wire        gov_alt_ev,
    output wire        gov_boundary,
    output wire        io_we, io_re, output wire [7:0] io_a, io_wd, input wire [7:0] io_rdata,   // 8-bit I/O (IN/OUT)
    output wire [15:0] gov_pc,          // address of the candidate instruction
    output wire [3:0]  gov_len,         // length (bytes) of the candidate
    output wire        gov_dev,         // data access completed
    output wire [15:0] gov_daddr,
    output wire [1:0]  gov_dsize,
    output wire        gov_dwe
);
    // ============ address width ============
    // R8032: addresses are 32 bits (PC, fetch, effective addresses, branch targets, EPC); arithmetic wraps modulo 2^32.
    // ============ global control ============
    wire hold;                    // M waiting for the data bus
    wire flush_br;                // taken branch (X2)
    wire irq_take;                // interrupt accepted
    reg iff2; reg [1:0] im; reg [7:0] ireg; reg irq_ent;   // im: 0/1 = RST 38h, 2 = vectored by I, 3 = legacy (jumps to 'vec', without pushing)
    wire irq_new = (im != 2'd3);
    reg [31:0] npc, epc;   // epc: PC saved on interrupt acceptance; only the testbenches read it (synthesis discards it)
    // REGISTERED flush (cuts flags -> condition -> flush -> reset of the whole front-end): a taken branch costs +1 clock
    // (REV50: pc_last removed - an younger instruction may already be issued when one faults in M; the PC travels with the uop: pc_x1..pc_m)
    reg c_en, c_user, c_te; wire ex_take_m; reg md_q, mdu_done; wire [7:0] mdu_f;   // declared here because they are used before the blocks that define them
    reg trap_q;                   // the candidate raises an exception instead of executing (privileged in user mode, not implemented, SCALL)
    reg [31:0] ex_pcd;            // PC of the instruction that faulted in M (EPC)
    wire ex_take, ex_take_d; reg ex_act; reg [1:0] exk; reg ex_isd, ex_we; reg [2:0] ex_cs;
    wire br_fl;
    // REV6 fusion: a single-uop instruction in B (no memory / branch / MUL-DIV / I/O / serialization) issues together with a JR cc / JP cc
    // that is complete in A (native mode). The issued uop carries the branch, which is resolved in M with the registered F (all older
    // flag writes done, the uop's own included): the same absolute time as the separate branch in X2, but without its issue slot.
    wire fuse, br_fm; wire [4:0] fz_len; reg fz_m; reg [31:0] fzt_m; reg [3:0] fzrs_m; reg [4:0] fzrc_m;
    wire redir; wire [5:0] r_pend; wire [31:0] p_tgt;   // REV51: predicted branch in stage A (defined with stage A)
    reg  serf_q, serf_st; wire serf_fl, serf_skip;   // REV51: CR write / privileged instruction drained: refetch from the next instruction (translation, mode, ...)
    wire flush_raw = br_fl | (irq_take & ~irq_new) | ex_take | serf_fl;
    reg  flush_q; reg [31:0] flush_tgt_q;
    wire flush = flush_q;
    wire [31:0] flush_tgt = flush_tgt_q;
    wire [31:0] flush_tgt_raw;
    // REV11 (timing): a private copy of flush_q for the fetch request (flush_q has a huge fanout; the flush -> fetch address -> I-cache tag
    // compare path was among the worst in Gowin)
    (* keep = 1, syn_preserve = 1 *) reg flush_qf;
    always @(posedge clk) begin
        if (rst) flush_q <= 1'b0; else flush_q <= flush_raw;
        if (rst) flush_qf <= 1'b0; else flush_qf <= flush_raw;
        flush_tgt_q <= flush_tgt_raw;
    end
    reg  [31:0] dpc_q;
    reg  [7:0]  fl;
    wire [31:0] ldval;
    reg  [31:0] tmr, tcmp, vec; reg ie, irq_pend;

    // ============ F: fetch + 32-byte queue ============
    reg [31:0] qw [0:7];          // R8032: 32-byte queue = 8 words of 32 bits (one word per fetch)
    reg [2:0]  wp;
    reg [5:0]  qcnt;
    reg [4:0]  qoff;
    reg [1:0]  skip;
    reg        drop, ireq_r;
    reg        ifp; reg [31:0] ifa; reg [2:0] ifc;     // pending fetch fault: word address and cause
    reg [31:0] fa;
    reg [31:2] fa4;   // REV5b (timing): fa + 4 kept in a register (i_addr_n no longer goes through an adder before the mapper and the I cache)
    // FETCH2: with the MMU off the memory system acks only the word of the address requested now, so the target of a flush is requested in the
    // flush clock itself and the request is never withdrawn after a branch (a word in flight for the old address is discarded there)
    wire fm = (FMATCH != 0) && !cr_mmu_en;
    wire fl_req = flush_qf && fm;
    assign i_req  = ireq_r || fl_req;
    assign i_addr = fl_req ? {flush_tgt[31:2], 2'b00} : fa;
    assign i_vx = {fl_req, flush_tgt[31:2], fa[31:2]};
    // FETCH2 (R8032-REV3): pipelined fetch. In the clock a word arrives the memory system may already accept the request for the next word
    // (i_addr_n); the core then holds that same address as its request, so both cases (accepted now / accepted next clock) are consistent.
    // Room is checked conservatively from registers (qcnt <= 24: the word in this clock and the next one fit).
    assign i_addr_n = {fa4, 2'b00};
`ifndef SYNTHESIS
    always @(posedge clk) if (!rst && fa4 != fa[31:2] + 30'd1) $display("R8032 REV5b FA4 MISMATCH fa=%h fa4=%h", fa, {fa4, 2'b00});
`endif
    wire consume; wire [3:0] clen;
    wire got = i_ack && ireq_r && !drop;
    wire [5:0] addn = got ? (6'd4 - {4'd0, skip}) : 6'd0;
    assign i_nxt = got && !flush && !i_flt && (qcnt <= 6'd24);
    wire [4:0] clen_c = {1'b0, clen} + (fuse ? fz_len : 5'd0);   // REV6: a fused JR/JP is consumed with B's instruction
    wire [5:0] subn = consume ? {1'b0, clen_c} : 6'd0;
    always @(posedge clk) begin
        if (rst) begin wp <= 0; qcnt <= 0; qoff <= 0; skip <= 0; drop <= 0; ireq_r <= 0; fa <= 32'd0; fa4 <= 30'd1; ifp <= 1'b0; ifa <= 32'd0; ifc <= 3'd0; end
        else if (flush) begin
            wp <= 0; qcnt <= 0; qoff <= {3'b000, flush_tgt[1:0]}; skip <= flush_tgt[1:0]; fa <= {flush_tgt[31:2], 2'b00}; fa4 <= flush_tgt[31:2] + 30'd1;
            drop <= 1'b0; ifp <= 1'b0;
            // request may be withdrawn before the ack (the cache fetch interface accepts cancellation). REV54: when nothing is in flight
            // (no request, or its ack is in this clock) the request to the new address goes out at once (saves the re-request clock)
            ireq_r <= fm ? 1'b1 : (!ireq_r || i_ack);
        end else if (redir) begin
            // REV51: predicted branch: fetch restarts at the target; the r_pend bytes of B/A stay counted just before it (never read again)
            wp <= 0; qcnt <= r_pend; qoff <= {3'b000, p_tgt[1:0]} - r_pend[4:0]; skip <= p_tgt[1:0]; fa <= {p_tgt[31:2], 2'b00}; fa4 <= p_tgt[31:2] + 30'd1;
            // REV54: as in the flush. FETCH2: if the next word was offered in this clock it may be in flight: withdraw for one clock (cancel)
            drop <= 1'b0; ireq_r <= fm ? 1'b1 : (i_nxt ? 1'b0 : (!ireq_r || i_ack));
        end else begin
            if (i_ack && ireq_r) begin
                // REV48: back-to-back fetch: keep the request up if the queue will still have room for 4 more bytes (saves the re-request clock)
                ireq_r <= !drop && !i_flt && (qcnt + addn - subn <= 6'd28);
                if (drop) drop <= 1'b0;
                else begin
                    qw[wp] <= i_rdata;
                    wp <= wp + 3'd1; fa <= fa + 32'd4; fa4 <= fa4 + 30'd1; skip <= 2'd0;
                    if (i_flt && !ifp) begin ifp <= 1'b1; ifa <= fa; ifc <= i_cs; end
                end
            end else if (!ireq_r && !drop && qcnt <= 6'd28) ireq_r <= 1'b1;
            qcnt <= qcnt + addn - subn;
            if (consume) qoff <= qoff + clen_c;
        end
    end
    // REV12 (timing): LENGTH PREDECODE of the queue. For every queue byte, the length of a main-page / CB / DD-FD instruction that starts
    // there (plf: 2 bytes are enough: DD/FD + op, or the op), written when the word arrives; the last byte of a word is finished when the
    // next word arrives (lb3). Stage A then takes the length of its instruction from a register array indexed by apos, instead of
    // mainc_q + prefixes (the start of the stage-A loop). ED-page lengths still come from the ED decoder (edl_q).
    function [3:0] plf(input [7:0] b0, input [7:0] b1);
        reg px;
        begin
            px = (b0 == 8'hDD || b0 == 8'hFD) && !(b1 == 8'hDD || b1 == 8'hFD || b1 == 8'hED);
            plf = px ? (4'd1 + mlen(b1) + {3'd0, mhl(b1)}) : mlen(b0);
        end
    endfunction
    reg [127:0] plv; reg [7:0] lb3; reg lb3v;
    wire q_wr = !rst && !flush && !redir && i_ack && ireq_r && !drop;
    wire [7:0] qd0 = i_rdata[7:0], qd1 = i_rdata[15:8], qd2 = i_rdata[23:16], qd3 = i_rdata[31:24];
    wire [2:0] wpm1 = wp - 3'd1;
    genvar gq;
    generate for (gq = 0; gq < 32; gq = gq + 1) begin : g_plen
        always @(posedge clk)
            if (q_wr && wp == gq / 4)
                plv[4*gq +: 4] <= plf((gq % 4 == 0) ? qd0 : (gq % 4 == 1) ? qd1 : (gq % 4 == 2) ? qd2 : qd3,
                                      (gq % 4 == 0) ? qd1 : (gq % 4 == 1) ? qd2 : (gq % 4 == 2) ? qd3 : 8'h00);
            else if (q_wr && lb3v && (gq % 4 == 3) && wpm1 == gq / 4)
                plv[4*gq +: 4] <= plf(lb3, qd0);
    end endgenerate
    always @(posedge clk)
        if (rst || flush || redir) lb3v <= 1'b0;
        else if (q_wr) begin lb3 <= qd3; lb3v <= 1'b1; end
    // aligner: 4 consecutive 32-bit words starting at alo[4:2], then byte shift (alo[1:0]) -> 13-byte window.
    // REV50: alo = decode offset of stage A (the instruction being decoded, or the next one once its length is known); qoff = queue head
    // (first byte of the instruction in stage B). The bytes between qoff and alo stay in the queue until B consumes them.
    reg [4:0] alo;
    wire [2:0] aw0 = alo[4:2];
    wire [127:0] rot = {qw[aw0 + 3'd3], qw[aw0 + 3'd2], qw[aw0 + 3'd1], qw[aw0]};
    wire [127:0] shf = rot >> {alo[1:0], 3'b000};
    wire [103:0] win = shf[103:0];
    // OPT3: second aligner port at the NEXT instruction (alo_n = A's offset + its length), used in the clock A's length becomes known,
    // so the next window is captured one clock earlier (front end: one instruction every 3 clocks instead of 4)
    wire [4:0] alo_n;
    wire [2:0] awn = alo_n[4:2];
    wire [127:0] rot_n = {qw[awn + 3'd3], qw[awn + 3'd2], qw[awn + 3'd1], qw[awn]};
    wire [127:0] shf_n = rot_n >> {alo_n[1:0], 3'b000};

    // ============ D: decoder in two overlapped stages (REV50) ============
    // Stage A (decode): capture of the window (win_q), prefix removal (dwa), ED decoder ROMs, main-page ROM, uop ROM read, length.
    // Stage B (issue): holds a COMPLETE decoded instruction (window, first uop, ED fields, PC, length); register indices, interlocks, issue.
    // A works on instruction N+1 while B waits to issue N: as soon as the length of A's instruction is known, the aligner moves to the
    // next one (alo), so the decode of consecutive instructions overlaps. Before REV50 the next instruction was only captured after the
    // last one was issued (>= 8 clocks per instruction); now the floor is set by B (4 clocks, 5 after a load / IN / MUL-DIV uop,
    // the same spacing as the uops of a chain, which the back end already handles).
    // Governed modes (Z80/R800): B waits >= 4 clocks with the candidate stable before the issue (timing table + classifier latency).
    reg         av;               // stage A holds an instruction (dwa)
    reg [2:0]   as;               // clocks since dwa was loaded (saturates at 7)
    reg         look;             // A's length is known and all its bytes are in dwa: the aligner points to the next instruction
    reg [103:0] dwa;              // A window, prefixes removed
    reg [103:0] win_q; reg wq_v;  // window snapshot (cuts the queue -> aligner -> decoder ROM path); wq_v: captured, waiting for dwa
    reg [4:0]   apos, cpos;       // queue offsets of A's instruction and of the captured one
    reg [31:0]  pca, cpc, npca;   // PCs: A's instruction, captured instruction, next one to capture
    reg [1:0]   xya, banka; reg is_eda, is_cba, irq_enta;
    reg         dv;               // stage B valid (candidate instruction)
    reg [2:0]   bs;               // clocks since B was loaded (saturates at 7)
    reg [103:0] dwin;             // B window
    reg [31:0]  dpc;              // address of the instruction in B
    reg [106:0] uB;               // first uop of the instruction in B
    reg         edb_ill, edb_bk, edb_l12;   // ED decoder fields of B's instruction
    reg         pred_b; reg [31:0] ptgt_b;
    reg [3:0] rs_b, rs_xr, rs_x1, rs_x2; reg [4:0] rc_b, rc_xr, rc_x1, rc_x2; reg rt_b, rt_xr, rt_x1, rt_x2;   // OPT15: RAS checkpoint with the branch           // REV51: B's instruction was predicted taken to ptgt_b (fetch already redirected)
    // bank prefix: ED 0B (shadow) / ED 0E (N0-N3) / ED 0D (N4-N7) before an instruction of the ED page
    reg [1:0]   bank;             // 0 none, 1 shadow, 2 N0-N3, 3 N4-N7 (B)
    wire pfx_w = (win_q[7:0] == 8'hED) && (win_q[15:8] == 8'h0B || win_q[15:8] == 8'h0E || win_q[15:8] == 8'h0D);
    wire bank_on = (bank != 2'd0);
    wire banka_on = (banka != 2'd0);
    wire [7:0] b1 = dwin[7:0], b2 = dwin[15:8], b3 = dwin[23:16], b4 = dwin[31:24];   // B
    wire [7:0] a1 = dwa[7:0],  a2 = dwa[15:8],  a3 = dwa[23:16], a4 = dwa[31:24];   // A
    reg is_cb;                    // CB prefix: the uop comes from region 768 + second byte (B)
    // DD / FD prefix (IX / IY): removed from the window on capture, like the bank prefix. The instruction uses the SAME uop as the main page:
    // the HL index (3) becomes IX/IY (9/10), except in the marked operands (u[90]: D and B; u[91]: A), and the uops with u[92] add the displacement d to the address.
    // DD/FD followed by DD, FD or ED is not treated as a prefix (executes as a 1-byte NOP and the next byte starts another instruction).
    reg [1:0]   xy;               // 0 none, 1 IX, 2 IY (B)
    wire xy_on = (xy != 2'd0);
    wire xya_on = (xya != 2'd0);
    wire pfx_xy = (win_q[7:0] == 8'hDD || win_q[7:0] == 8'hFD) && !(win_q[15:8] == 8'hDD || win_q[15:8] == 8'hFD || win_q[15:8] == 8'hED);
    // OPT8: the same prefix removal as a function, for the windows loaded straight into stage A (without win_q)
    function [109:0] pfx(input [103:0] w);   // {window without prefix, xy, bank, is_ed, is_cb}
        reg pw_, px_;
        begin
            pw_ = (w[7:0] == 8'hED) && (w[15:8] == 8'h0B || w[15:8] == 8'h0E || w[15:8] == 8'h0D);
            px_ = (w[7:0] == 8'hDD || w[7:0] == 8'hFD) && !(w[15:8] == 8'hDD || w[15:8] == 8'hFD || w[15:8] == 8'hED);
            pfx[109:6] = pw_ ? {8'h00, w[103:16], 8'hED} : px_ ? {8'h00, w[103:8]} : w;
            pfx[5:4] = !px_ ? 2'd0 : (w[7:0] == 8'hDD) ? 2'd1 : 2'd2;
            pfx[3:2] = pw_ ? ((w[15:8] == 8'h0B) ? 2'd1 : (w[15:8] == 8'h0E) ? 2'd2 : 2'd3) : 2'd0;
            pfx[1] = (w[7:0] == 8'hED);
            pfx[0] = px_ ? (w[15:8] == 8'hCB) : (w[7:0] == 8'hCB);
        end
    endfunction
    // BEGIN mainlen (generated by sim/gen_mainlen.py from mainctrl.mem: length of the main-page instruction, without prefixes)
    function [3:0] mlen(input [7:0] op);
        case (op)
            8'h06, 8'h0E, 8'h10, 8'h16, 8'h18, 8'h1E, 8'h20, 8'h26, 8'h28, 8'h2E, 8'h30, 8'h36,
            8'h38, 8'h3E, 8'hC6, 8'hCB, 8'hCE, 8'hD3, 8'hD6, 8'hDB, 8'hDE, 8'hE6, 8'hEE, 8'hF6,
            8'hFE: mlen = 4'd2;
            8'h01, 8'h11, 8'h21, 8'h22, 8'h2A, 8'h31, 8'h32, 8'h3A, 8'hC2, 8'hC3, 8'hC4, 8'hCA,
            8'hCC, 8'hCD, 8'hD2, 8'hD4, 8'hDA, 8'hDC, 8'hE2, 8'hE4, 8'hEA, 8'hEC, 8'hF2, 8'hF4,
            8'hFA, 8'hFC: mlen = 4'd3;
            default: mlen = 4'd1;
        endcase
    endfunction
    function mhl(input [7:0] op);
        case (op)
            8'h34, 8'h35, 8'h36, 8'h46, 8'h4E, 8'h56, 8'h5E, 8'h66, 8'h6E, 8'h70, 8'h71, 8'h72,
            8'h73, 8'h74, 8'h75, 8'h77, 8'h7E, 8'h86, 8'h8E, 8'h96, 8'h9E, 8'hA6, 8'hAE, 8'hB6,
            8'hBE, 8'hCB: mhl = 1'b1;
            default: mhl = 1'b0;
        endcase
    endfunction
    // END mainlen
    // OPT12: bytes a window needs before stage A takes it directly: the whole instruction (main page, CB), 3 (ED: page + modifier byte), 4 (DD/FD, bank prefix)
    function [3:0] opn(input [15:0] w);
        opn = (w[7:0] == 8'hDD || w[7:0] == 8'hFD) ? 4'd4 :
              (w[7:0] == 8'hED) ? ((w[15:8] == 8'h0B || w[15:8] == 8'h0E || w[15:8] == 8'h0D) ? 4'd4 : 4'd3) :
              mlen(w[7:0]);   // main page and CB: the whole instruction (so it can go to B at once)
    endfunction
    wire [103:0] dwin_n = pfx_w ? {8'h00, win_q[103:16], 8'hED} : pfx_xy ? {8'h00, win_q[103:8]} : win_q;
    reg is_ed;                    // B
    wire [9:0] ed_id; wire ed_ill; wire [3:0] ed_len; wire [4:0] ed_nr, ed_nw; wire [1:0] ed_nio; wire [7:0] ed_ex; wire [1:0] ed_pen; wire ed_hc, ed_z80, ed_bk;
    wire [3:0] ed_len1;
    // REV10: the ED decoder reads the bytes of the window being loaded into A (ED lookahead, edla) in the load clock, so the ED id is valid
    // at as = 0 and the instruction goes to B one clock earlier (2 clocks per ED-page instruction instead of 3). -DR8032_NO_EDLA disables it.
    wire [7:0] dec_b2, dec_b3; wire edla;
    r8032_decode u_dec(.clk(clk), .b2(dec_b2), .b3(dec_b3), .id(ed_id), .illegal(ed_ill), .len(ed_len), .nr(ed_nr), .nw(ed_nw), .nio(ed_nio), .ex(ed_ex), .pen_code(ed_pen), .has_cond(ed_hc), .is_z80(ed_z80), .bankable(ed_bk), .len1(ed_len1));
    // REV5b (timing): ED-page effective length (2 if illegal) registered from the +1 decoder outputs: equals (ed_ill ? 2 : ed_len) of the
    // next clock, so it is the same value in every clock, but its path to stage A starts at a flip-flop
    // REV12: ehold = A holds a lookahead-decoded ED instruction past its first clock: the decoder is already decoding the next candidate
    wire ehold;
    reg [9:0] idh; reg illh, bkh; reg [3:0] lenh;
    reg [3:0] edl_q; always @(posedge clk) if (!ehold) begin edl_q <= ed_ill ? 4'd2 : ed_len1; idh <= ed_id; illh <= ed_ill; end
    wire [9:0] ed_id_e = ehold ? idh : ed_id;
    wire ed_ill_e = ehold ? illh : ed_ill;
    reg [31:0] mainc [0:255];
    reg [106:0] uopm  [0:2047];
    initial begin $readmemh(MAINC_FILE, mainc); $readmemh(UOP_FILE, uopm); end
    reg [31:0] mainc_q; reg [106:0] uop_q;
    // micro-operation sequencer: u[49]=more uops, u[62:52]=address of the next one. Space: main 0-255, ED 256+id, CB 768-1023, DDCB/FDCB 1792-2047, chains 1024-1791
    // The uop ROM has one port: B's chain (seq) has priority; A's first-uop read is repeated after the chain (u_mine says uop_q is A's).
    reg seq; reg [10:0] nxt_r; reg [2:0] seqc;
    wire [10:0] base_a = irq_enta ? (im == 2'd2 ? 11'd601 : 11'd600) : is_eda ? (11'd256 + {1'b0, ed_id_e}) : is_cba ? (xya_on ? {3'b111, a3} : {3'b011, a2}) : {3'b000, a1};   // DD CB d op: region 1792 + op
    wire issue; wire [106:0] u; wire dl_a, dl_b, p_any; wire u_last;
    reg sk_q; reg [31:0] sk_pc, sk_n; wire sk_go, sk_term, sk_blk;   // OPT14: soft skip (see the X2 branch)
    // OPT7: the next uop of a chain is read in the clock its predecessor issues (valid 1 clock later, indices 2 clocks later)
    // FETCH2: when the LAST uop of a chain issues, the ROM already reads A's first uop (A can go to B 1 clock earlier)
    wire seq_nx = seq && !(issue && u_last);
    // REV4: a window loaded straight into stage A (dl_a/dl_b/dl_r, main page or CB) has its main-page control word and its first uop read
    // in the load clock (pre_ld), so A can pass it to B one clock later (as = 0): one instruction per clock through the decoder
    wire pre_ld; wire [10:0] base_dl; wire [7:0] op_dl;
`ifdef R8032_CHAIN2
    wire [10:0] uaddr = (issue && u[49]) ? u[62:52] : seq_nx ? nxt_r : pre_ld ? base_dl : base_a;
`else
    // REV6: the chain uops come from a second port of the uop ROM (c2_q, below): this port is only stage A's
    wire [10:0] uaddr = pre_ld ? base_dl : base_a;
`endif
    wire [31:0] mc_dl;   // REV5: control word of the window being loaded, looked up for the 3 candidate windows in parallel (selected late)
    always @(posedge clk) begin mainc_q <= pre_ld ? mc_dl : mainc[a1]; uop_q <= uopm[uaddr]; end
    // REV6 chains at 1 clock (native mode): port 2 of the uop ROM always holds the uop AFTER the current one (c2_q): it is read when B is
    // loaded (the next of A's first uop) and, at each issue, the next of c2_q. At the issue of uop k, cur_q <= c2_q (uop k+1) and the
    // register indices of k+1 are computed from c2_q and registered (iA_q...), so k+1 may issue in the next clock.
    reg [106:0] c2_q, cur_q; reg [10:0] a2_r; reg cfast_q;
    wire [10:0] a2addr = (xfer && !fuse) ? uop_q[62:52] : (issue && u[49]) ? c2_q[62:52] : a2_r;
    always @(posedge clk) begin c2_q <= uopm[a2addr]; a2_r <= a2addr; if (issue && u[49]) cur_q <= c2_q; end
    // A length: main page valid 1 clock after dwa (mainc_q), ED page 2 clocks after (control ROM); registered for B (clen)
    // REV12 (timing): the prefix bytes of A (bank prefix 1, DD/FD 1) are added from a 2-bit register loaded with A (pfxa = banka_on + xya_on)
    reg [1:0] pfxa;
    // REV12b: A's main-page length (alen_q) and the position of the instruction after it (nq = apos + alen_q) are REGISTERS, loaded
    // together with A: the predecoded length is looked up at the candidate positions, all of them registers (cpos for win_q, alo for the
    // aligner and the fetch data, nq for the instruction after A), in parallel, and selected late. alo_n is then nq (a register) when
    // valid (nqv), so the stage-A loop starts at a flip-flop. Not valid (alen_v = 0) after an ED-page instruction (its length comes from the
    // ED decoder): the length is then looked up at as = 0 and the instruction waits one clock (as >= 1).
    function [3:0] plook(input [127:0] pv, input [4:0] ps); plook = pv[{ps, 2'b00} +: 4]; endfunction
    reg [3:0] alen_q; reg alen_v; reg [4:0] nq; reg nqv;
    wire [3:0] clen_m = alen_q;
    wire [3:0] clen_rawa = irq_enta ? 4'd0 : is_eda ? (edl_q + {2'd0, pfxa}) : clen_m;
`ifndef SYNTHESIS
    // simulation check: the predecoded length equals the decoded one whenever the latter is valid
    always @(posedge clk) if (!rst && av && !irq_enta && !is_eda && ((pre && alen_v) || as != 3'd0) &&
                              clen_m != mainc_q[3:0] + {2'd0, pfxa} + {3'd0, xya_on && mainc_q[4]})
        $display("PLEN MISMATCH t=%0t pc=%h apos=%0d as=%0d plen=%0d mainc=%0d", $time, pca, apos, as, clen_m, mainc_q[3:0] + {2'd0, pfxa} + {3'd0, xya_on && mainc_q[4]});
`endif   // mainc[4]: operand (HL) -> +1 byte (d) with DD/FD
    reg [3:0] clen_ra; always @(posedge clk) clen_ra <= clen_rawa;
    reg [3:0] a_nb;
    reg  edp;
    assign ehold = av && edp && (as != 3'd0);
    always @(posedge clk) if (av && edp && as == 3'd1) begin bkh <= ed_bk; lenh <= ed_len; end   // c_q is A's in its 2nd clock
    wire ed_bk_e = (edp && as >= 3'd2) ? bkh : ed_bk;
    wire [3:0] ed_len_e = (edp && as >= 3'd2) ? lenh : ed_len;
    // REV10: A's ED-page instruction was loaded with the ED lookahead (its id is valid at as = 0)
    reg  pre;                     // REV4: A was loaded with the lookahead read (mainc_q / uop_q already hold its control word / first uop at as = 0)
    wire len_ok = av && (irq_enta || (is_eda ? ((as >= 3'd2) || (edp && as >= 3'd1)) : ((as >= 3'd1) || (pre && alen_v))));
    wire base_ok = av && (irq_enta || !is_eda || (as >= 3'd1) || edp);   // OPT11: ED id valid 1 clock after dwa
    reg u_mine;                   // uop_q holds the first uop of A's instruction (A was not reloaded and the port was not used by a chain)
    wire a_load;
    reg [3:0] clen_r;
    assign clen = clen_r;
    reg ifx_q; reg [31:0] ifd_q; reg ifxa_q; reg [31:0] ifda_q;
    reg hz_q;   // partial-write interlock (see below)
    // bytes available in the queue from the aligner position (alo) and from A's instruction (apos); the dwa window lags 2 clocks (win -> win_q -> dwa)
    wire [4:0] adist = alo - qoff;
    wire signed [7:0] avl = $signed({2'b00, qcnt}) - $signed({3'b000, adist});
    // REV12e: the ED-page length (edl_q) is added to apf = apos + pfxa (registered one clock after A is loaded; an ED instruction's
    // length is only used from as >= 1), so clen_rawa (prefix add + mux) is no longer on the next-position path; IRQ entry: length 0
    // REV12g: for an ED-page instruction nq is also a register: apos + prefixes + the decoder's length, added in the clock the decoder ROM
    // output is A's (as = 0 with the lookahead, edp; as = 1 otherwise), one clock before the length is used (len_ok: as >= 1 / as >= 2)
    assign alo_n = nqv ? nq : apos;
`ifndef SYNTHESIS
    always @(posedge clk) if (!rst && len_ok && alo_n != apos + {1'b0, clen_rawa}) $display("ALO_N MISMATCH t=%0t apos=%0d alo_n=%0d clen=%0d", $time, apos, alo_n, clen_rawa);
`endif
    // REV5 (timing, same values): avl_n = qcnt - ((apos + len - qoff) mod 32) computed as avp - len (+32 when pdist + len wraps), so the
    // queue-distance subtraction no longer follows the length adder (avp = qcnt - pdist is ready from registers)
    wire [5:0] pdl_s = {1'b0, apos - qoff} + {2'b00, clen_rawa};
    wire signed [7:0] avl_n = avp - $signed({4'd0, clen_rawa}) + (pdl_s[5] ? 8'sd32 : 8'sd0);
    wire [4:0] pdist = apos - qoff;
    wire signed [7:0] avp = $signed({2'b00, qcnt}) - $signed({3'b000, pdist});
    reg signed [7:0] avp1; always @(posedge clk) avp1 <= avp;
    // A complete: length known and all its bytes already in dwa (or a fetch fault near it: B then takes it and raises the exception)
    wire a_cmpl_now = len_ok && ((pre && as == 3'd0) ? ({1'b0, a_nb} >= {1'b0, clen_rawa}) : (avp1 >= $signed({4'd0, clen_rawa})));   // REV4: avp1 is 1 clock late
    reg  acq;
    wire look_set = av && !look && a_cmpl_now;
`ifdef R8032_CHAIN2
    assign u = seq ? uop_q : uB;      // the current uop: B's first, then the chain's (ROM output)
`else
    assign u = seq ? cur_q : uB;      // REV6: the current uop: B's first, then the chain's (port 2)
`endif
    // REV4: with the indices computed from stage A in the transfer clock (fidx), native mode issues in the clock after the transfer (bs = 0);
    // the trap and fetch-fault checks of that clock are done combinationally (trap_q / ifx_q are only valid from bs = 1)
    reg fidx; wire b_trap0, g1_ok;
    wire b_ready = dv && (gov_wait ? (bs >= 3'd4) : ((bs >= 3'd1) || (fidx && !b_trap0 && !ifp)));
    reg  pipe_empty_q, issue_q;   // registered: empty pipeline / issue in the previous clock (defined with the X2 stage)
    reg [5:0] iA_q, iB_q, iD_q;   // registered register-file indices (defined with the issue fields)
    reg  ser_q;                   // the last issued instruction changes state read by later decode/issue (CR, mode, I/O, EI/DI/IM, EXX): wait for an empty pipeline
    reg  irq_arm_q;
    assign issue = b_ready && !sk_blk && f_rd_ok && !ld_wait && !dep2 && !hold && !flush && !(serf_q && !seq) && (gov_go || seq) && ((seqc == 3'd0) || g1_ok) && !hz_q && !(ifx_q && !seq) && !trap_q &&
                 !(!seq && (irq_arm_q || (ser_q && !(pipe_empty_q && !issue_q)))) && !((u[45] || u[46]) && !(pipe_empty_q && !issue_q));
    // EXX / EX AF,AF' switch the register map AT the issue: they wait until no older instruction can still fault (a fault restarts the older one)
    assign u_last = !u[49];
    // OPT2: a uop that reads F as an operand in XR (u[89]: PUSH AF ...) must not be in XR while a flag producer is in X3 (F written at the end of X3)
    reg [2:0] gap; always @(posedge clk) if (rst || flush) gap <= 3'd7; else if (issue) gap <= 3'd1; else if (!hold && gap != 3'd7) gap <= gap + 3'd1;
    wire f_rd_ok = !u[89] || (gap >= 3'd4);
    // OPT4: the value of a load / IN / MUL-DIV read is only forwarded from W: a dependent uop (any of its 3 register-file reads) issues 4 clocks after it (OPT5; was 5)
    // OPT5: the value is forwarded from M (merged there): the dependent uop must be in XR when the producer is in M -> 4 clocks
    // OPT7: issue 2 clocks after the previous uop only when it does not read its result (registers; F is read in X2 or later, after its X3),
    // the previous uop is not a MUL/DIV uop (F written when it leaves M) and the mode is native; otherwise 3 clocks (X3 forwarding)
    reg p_wr, p_md; reg [5:0] p_d;
    always @(posedge clk) if (rst || flush) begin p_wr <= 1'b0; p_md <= 1'b0; end else if (issue) begin p_wr <= u[10]; p_md <= u[98]; p_d <= iD_q; end
    wire dep2 = (gap < 3'd3) && (gov_wait || p_md);   // OPT9: register dependencies are forwarded from X2
    // REV4: issue in the clock right after the previous uop (1-clock floor) when, in native mode, the new uop is the first of an instruction
    // (chain uops: next uop and indices 2 clocks later), it reads no register the previous uop writes (A, B, or D for a partial write: the
    // value only exists from X2), and it reads no flag early (carry-in / shift insert / DAA / condition in X2, F as operand) after a flag writer
    reg p_fw, p_fwx; always @(posedge clk) if (rst || flush) begin p_fw <= 1'b0; p_fwx <= 1'b0; end else if (issue) begin p_fw <= u[16] || u[86] || u[46] || u[98]; p_fwx <= u[46] || u[98] || (u[16] && u[6]); end   // REV12: 32-bit flag writers are not forwarded
    // (rd_fe / g1_ok are assigned after u_iss)
    // REV4: with uops 1 clock apart a later uop no longer means the load is old enough: the last 3 load / IN / MUL-DIV destinations are kept
    // with their own age (clocks the pipeline moved since their issue); a uop that reads one of them waits until it is 4 clocks old
    reg [2:0] lv; reg [5:0] ld0, ld1, ld2; reg [2:0] la0, la1, la2;
    wire ld_new = u[10] && (u[8] || u[50] || u[98]);
    always @(posedge clk) begin
        if (rst || flush) lv <= 3'd0;
        else if (!hold) begin
            if (issue) begin lv <= {lv[1:0], ld_new}; ld2 <= ld1; la2 <= (la1 == 3'd7) ? la1 : la1 + 3'd1; ld1 <= ld0; la1 <= (la0 == 3'd7) ? la0 : la0 + 3'd1; ld0 <= iD_q; la0 <= 3'd1; end
            else begin if (la0 != 3'd7) la0 <= la0 + 3'd1; if (la1 != 3'd7) la1 <= la1 + 3'd1; if (la2 != 3'd7) la2 <= la2 + 3'd1; end
        end
    end
    // (all operands passed as arguments: a function call in a continuous assignment is only re-evaluated when its arguments change)
`ifdef R8032_NO_LDF
    localparam [2:0] LDU = 3'd4;
`else
    localparam [2:0] LDU = 3'd3;   // REV10: load-use 3 clocks (X1 bypass from M, zm_*)
`endif
    function ldr(input v, input [5:0] d, input [2:0] a, input [5:0] ia, input [5:0] ib, input [5:0] id, input pwu, input au);
        ldr = v && (((a < LDU) && (ia == d || ib == d || (id == d && pwu))) || ((a < 3'd4) && au && ia == d)); endfunction   // REV11: operand A used as an address / branch target: 4 clocks (no M bypass into the adders)   // D: old value only read by a partial write
    // REV14: CMOVL also reads the old destination value (D port: kept when the condition is false), although it writes all 32 bits
    wire pw_u = pw(u) || (!u[11] && ((u[14:12] != 3'd0) || u[81] || u[71]));
    wire au_u = u[8] || u[9] || u[11] || u[50] || u[51] || u[66] || u[70] || u[15] || (u[14:12] != 3'd0) || u[81] || u[71];   // REV11: A feeds addr_x2 / tgt_x2
    wire ld_wait = ldr(lv[0], ld0, la0, iA_q, iB_q, iD_q, pw_u, au_u) || ldr(lv[1], ld1, la1, iA_q, iB_q, iD_q, pw_u, au_u) || ldr(lv[2], ld2, la2, iA_q, iB_q, iD_q, pw_u, au_u);
    assign consume = (issue && u_last) || sk_term;   // OPT14: a soft skip also retires B's instruction (its remaining uops are discarded)
    // OPT8: main-page instructions go to B as soon as their length is known (as = 1; predicted branches wait 1 clock for pred_a)
    // a_nb: valid bytes of a window loaded directly (OPT8); its completeness is known in the clock the length is (dwa only grows afterwards)
    reg [3:0] cnb; wire a_fast = len_ok && ({1'b0, a_nb} >= {1'b0, clen_rawa});
    wire xfer = av && u_mine && (acq || a_fast || ifxa_q) && !(look_set && p_any) && (irq_enta ? (as >= 3'd1) : is_eda ? (as >= (gov_wait ? 3'd3 : edp ? 3'd1 : 3'd2)) : ((as >= 3'd2) || (as == 3'd1 && !gov_wait && !p_any) || (as == 3'd0 && pre && !gov_wait && !p_any))) && (!dv || (consume && !gov_wait));   // A -> B (OPT2: also in the clock B issues its last uop)
    assign a_load = (irq_take && irq_new) || (wq_v && (!av || xfer)) || dl_a || dl_b || dl_r;
    // REV6 fusion (see the declaration): A = JR cc (20 28 30 38) or JP cc (11ccc010), no prefix, no fetch fault; B = one plain uop
    wire fz_aok = pfx_none && !ifxa_q && ((a1[7:6] == 2'b00 && a1[5] && a1[2:0] == 3'b000) || (a1[7:6] == 2'b11 && a1[2:0] == 3'b010));
    wire fz_bok = !gov_wait && !seq && u_last && !u[8] && !u[9] && !u[11] && !u[98] && !u[50] && !u[51] && !u[45] && !u[46] && !u[77] &&
                  (u[76:74] == 3'd0) && !u[102] && !u[104] && !u[105] && !(u[10] && iD_q[5]) && !irq_ent && !en_ill && !pred_b;
`ifdef R8032_NO_FUSE
    assign fuse = 1'b0;
`else
    // only when B writes flags (the separate branch would wait 2 clocks for them: same resolution time) or the branch is predicted taken
    // (a correct prediction is the common case); otherwise the separate branch resolves 1 clock earlier, which pays on a misprediction
    assign fuse = issue && fz_bok && xfer && fz_aok && (u[16] || pred_a);
`endif
    assign fz_len = a1[7] ? 5'd3 : 5'd2;
    wire [2:0]  fz_cc = a1[7] ? a1[5:3] : {1'b0, a1[4:3]};                 // Z80 cc: NZ Z NC C PO PE P M
    wire [31:0] fz_nx = pred_a ? ptgt_a : (pca + {27'd0, fz_len});          // next instruction after the pair (as predicted)
    wire [31:0] fz_tk = a1[7] ? {pca[31:16], a3, a2} : (pca + 32'd2 + {{24{a2[7]}}, a2});   // branch target
    wire [31:0] fz_alt = pred_a ? (pca + {27'd0, fz_len}) : fz_tk;          // where to go if the prediction is wrong
`ifdef R8032_CHAIN2
    always @(posedge clk) u_mine <= !rst && !flush && ((base_ok && !seq_nx && !a_load && !(issue && u[49])) || pre_ld);
`else
    always @(posedge clk) u_mine <= !rst && !flush && ((base_ok && !a_load) || pre_ld);
`endif
    always @(posedge clk) begin
        if (rst || flush) begin seq <= 1'b0; seqc <= 3'd0; end
        else begin
            if (seqc != 3'd0 && !hold) seqc <= seqc - 3'd1;   // only counts when the pipeline advances (a hold freezes the producers)
            // REV50: the same spacing applies between instructions: 4 clocks (X3/M forwarding); 5 after load/IN/MUL-DIV: the aligned data is only forwarded from W
            // OPT2: 3 clocks between uops (forwarding from X3); 5 after load / IN / MUL-DIV read (their data is forwarded from W)
            // OPT4: always 3; a uop that READS the destination of a load / IN / MUL-DIV read waits 5 (ld_wait below)
            if (issue) seqc <= 3'd1;   // OPT7: 2 clocks if independent of the previous uop (dep2), else 3
            if (sk_term) seq <= 1'b0;
            else if (issue && !u_last) begin seq <= 1'b1; nxt_r <= u[62:52]; end
            else if (issue) seq <= 1'b0;
        end
    end
    // ser_q: set by an instruction whose effect is read at decode/issue time by the next ones (CR writes, I/O incl. the mode port, EI/DI/RETN/IM,
    // privileged): the next instruction waits for an empty pipeline (as before REV50, when every instruction waited for the previous one)
    always @(posedge clk) begin
        if (rst || flush) ser_q <= 1'b0;
        else if (issue) ser_q <= (u[10] && (iD_q[5] || iD_q == 6'd29)) || u[77] || (u[76:74] != 3'd0) || u[50] || u[51] || u[102] || u[104] || u[105];
        else if (pipe_empty_q && !issue_q) ser_q <= 1'b0;
    end
    // serf_q: the instruction may change how the next ones are fetched (MMU, privilege, mode): when it has left the pipeline, the front end
    // (prefetched bytes, stage A, B, predicted targets) is discarded and the fetch restarts at the next instruction (npc)
    always @(posedge clk) begin
        if (rst || flush || serf_skip) begin serf_q <= 1'b0; serf_st <= 1'b0; end
        else if (issue && ((u[10] && (iD_q[5] || iD_q == 6'd29)) || u[77] || u[102] || u[105]) && (u[76:74] == 3'd0)) begin serf_q <= 1'b1; serf_st <= 1'b0; end   // (EI/DI/RETN/IM do not affect the fetch)
        else if (issue && gov_wait && u[9]) begin serf_q <= 1'b1; if (!serf_q) serf_st <= 1'b1; end
        // REV56: in the governed modes (Z80/R800) a memory store also holds the next instruction until it has left the pipeline; then, if the
        // store's line was in the I cache (or being filled), the front end is refetched (self-modifying code: the memory system invalidates that
        // line before the refetch); otherwise the bytes already fetched are kept. The Z80/R800 time of a store covers the wait.
    end
    wire serf_rdy = serf_q && !seq && pipe_empty_q && !issue_q && !flush_q && !ex_act;
    assign serf_skip = serf_rdy && serf_st && (smc_miss == 1'b1);
    assign serf_fl = serf_rdy && !serf_skip;
    assign smc_done = serf_rdy && serf_st;
    // ---- REV51: branch prediction in stage A (static) with verification in X2
    // Unprefixed Z80 opcodes, once A's bytes are complete: JP nn (C3), JR e (18), CALL nn (CD) always; RET (C9) from a 4-entry return stack;
    // JR cc,e / DJNZ e backward (e < 0) and JP cc,nn backward (nn <= PC) predicted taken. The fetch restarts at the predicted target at once
    // (the queue is rebased; the bytes of the instructions still in A/B stay counted as 'virtual' bytes before the target, consumed as usual).
    // The branch uop carries the prediction; X2 compares: taken to the same target = no flush, otherwise the normal flush (to the computed
    // target, or to the next instruction when a predicted branch is not taken). A wrong prediction therefore only costs the old penalty.
    wire        pfx_none = !is_eda && !is_cba && !xya_on && !banka_on && !irq_enta;
    wire [31:0] a_nx = (pca + {28'd0, clen_rawa});                         // next sequential address of A's instruction
    wire [31:0] a_jr = (a_nx + {{24{a2[7]}}, a2});                         // relative target
    wire [31:0] a_jp = {pca[31:16], a3, a2};                               // absolute 16-bit target (upper bits of the PC kept)
    reg  [31:0] ras [0:15]; reg [3:0] rsp; reg [4:0] rcnt;                        // return stack (prediction only; OPT13: 16 entries, was 4)
    wire [31:0] ras_top = ras[rsp - 4'd1];
    wire p_jp  = pfx_none && (a1 == 8'hC3);
    wire p_jr  = pfx_none && (a1 == 8'h18);
    wire p_cl  = pfx_none && (a1 == 8'hCD);
    wire p_rt  = pfx_none && (a1 == 8'hC9) && (rcnt != 5'd0);
    wire p_jrc = pfx_none && (a1 == 8'h10 || a1 == 8'h20 || a1 == 8'h28 || a1 == 8'h30 || a1 == 8'h38) && a2[7];
    wire p_jpc = pfx_none && (a1[7:6] == 2'b11) && (a1[2:0] == 3'b010) && ({a3, a2} <= pca[15:0]);
    // OPT6: repeated block instructions (ED B0-B3, B8-BB: LDIR CPIR INIR OTIR LDDR CPDR INDR OTDR) predicted as repeating (target = own PC):
    // the iterations no longer flush the front end; only the last one (BC = 0 / B = 0 / match) is a misprediction
    wire p_blk = is_eda && !is_cba && !xya_on && !banka_on && !irq_enta && (((a2[7:4] == 4'hB) && !a2[2]) || (a2 == 8'h22 && (a3 == 8'h13 || a3 == 8'h14)));   // REV14: + LDIRL, FILLL (REV15: ED 22 13 / ED 22 14)
    assign p_any = p_jp || p_jr || p_cl || p_rt || p_jrc || p_jpc || p_blk;
    assign p_tgt = p_blk ? pca : (p_jr || p_jrc) ? a_jr : p_rt ? ras_top : a_jp;
    assign redir = look_set && p_any && !ifp && !(irq_take && irq_new);                                          // (a pending fetch fault keeps the sequential path)
    reg  pred_a; reg [31:0] ptgt_a;
    // bytes of the instructions in B (not consumed in this clock) and in A that stay counted in the queue after the redirect
    assign r_pend = ((dv && !consume) ? {2'd0, clen} : 6'd0) + {2'd0, clen_rawa};
    reg ras_fix; reg [3:0] ras_rsp; reg [4:0] ras_rc;
    always @(posedge clk) begin
        ras_fix <= br_fl && !ex_take;
        ras_rsp <= br_fm ? fzrs_m : (rt_x2 && cond_ok && rc_x2 != 5'd0) ? rs_x2 - 4'd1 : rs_x2;
        ras_rc  <= br_fm ? fzrc_m : (rt_x2 && cond_ok && rc_x2 != 5'd0) ? rc_x2 - 5'd1 : rc_x2;
    end
    always @(posedge clk) begin
        if (rst) begin rsp <= 4'd0; rcnt <= 5'd0; end
        // OPT15: after a branch redirect the RAS returns to the state the branch saw in stage A (undoes the younger, discarded predictions);
        // the final branch of a taken RET cc (never predicted) also pops its entry
        else if (ras_fix) begin rsp <= ras_rsp; rcnt <= ras_rc; end
        else if (redir && p_cl) begin ras[rsp] <= a_nx; rsp <= rsp + 4'd1; if (rcnt != 5'd16) rcnt <= rcnt + 5'd1; end
        else if (redir && p_rt) begin rsp <= rsp - 4'd1; rcnt <= rcnt - 5'd1; end
    end
    // ---- stage A
    // OPT8 (native mode): direct loads of stage A from the aligner, without the win_q clock: dl_a = A empty, window at alo; dl_b = A's instruction
    // goes to B in the clock its length becomes known and the next one is loaded from the second aligner port (alo_n) -> 1 instruction / 2 clocks
    assign dl_a = !gov_wait && !wq_v && !av && (avl >= $signed({4'd0, opn(win[15:0])})) && !(irq_take && irq_new);
    assign dl_b = !gov_wait && !wq_v && look_set && xfer && !redir && (avl_n >= $signed({4'd0, opn(shf_n[15:0])})) && !(irq_take && irq_new);
    // FETCH2: dl_r = A empty and waiting for exactly the word arriving now (queue end): loaded straight from the fetch data (1 clock earlier)
    wire [31:0]  rd_sh = i_rdata >> {skip, 3'b000};
    wire dl_r = !gov_wait && !wq_v && !av && got && (avl == 8'sd0) && (addn >= {2'd0, opn(rd_sh[15:0])}) && !(irq_take && irq_new) && !flush;   // (redir needs av: not possible here)
    wire [103:0] dl_w = dl_r ? {72'd0, rd_sh} : dl_b ? shf_n[103:0] : win;
    // REV5 (timing, same values): prefix removal and control-word lookup of the 3 candidate windows in parallel, selected after dl_b / dl_r
    wire [109:0] dlp_r = pfx({72'd0, rd_sh}), dlp_b = pfx(shf_n[103:0]), dlp_a = pfx(win);
    // REV12b: predecoded length of each load candidate (positions from registers; the fetch-data candidate decoded directly)
    wire [3:0] la_w = plook(plv, cpos), la_a = plook(plv, alo), la_b = plook(plv, nq), la_r = plf(rd_sh[7:0], rd_sh[15:8]);
    wire [109:0] dl_p = dl_r ? dlp_r : dl_b ? dlp_b : dlp_a;
    wire [31:0] mc_r = mainc[dlp_r[13:6]], mc_b = mainc[dlp_b[13:6]], mc_a = mainc[dlp_a[13:6]];
    // REV6: a load of A from the capture register (win_q) also gets the lookahead read (control word + first uop in the load clock), so
    // that A can pass it to B one clock later; the fused JR/JP otherwise leaves a 2-clock hole before the next instruction
    wire wq_ld = wq_v && (!av || xfer) && !(irq_take && irq_new);
    wire [109:0] dlp_q = pfx(win_q);
    wire [31:0] mc_q = mainc[dlp_q[13:6]];
    assign mc_dl = wq_ld ? mc_q : dl_r ? mc_r : dl_b ? mc_b : mc_a;
    // REV4 lookahead: the ROM port must be free (no chain uop read) and the window must not be an ED-page instruction (its id comes from the ED decoder)
    wire dl_any = dl_a || dl_b || dl_r;
    assign op_dl = dl_p[13:6];
    function [10:0] basef(input [109:0] q); basef = q[0] ? ((q[5:4] != 2'd0) ? {3'b111, q[29:22]} : {3'b011, q[21:14]}) : {3'b000, q[13:6]}; endfunction
    wire [10:0] bdl_r = basef(dlp_r), bdl_b = basef(dlp_b), bdl_a = basef(dlp_a);
    wire [10:0] bdl_q = basef(dlp_q);
    assign base_dl = wq_ld ? bdl_q : dl_r ? bdl_r : dl_b ? bdl_b : bdl_a;
    // REV12 (timing): the ED decoder always decodes the CANDIDATE window, the one the next load of A would take (chosen from registers in
    // the same way as the load conditions: win_q if valid, else the window after A's instruction if A is full, else the aligner window or
    // the fetch data). The late load decision no longer selects the decoder input; it only sets edp. While A holds an ED instruction that
    // was loaded this way (edp), its decoder results are kept in registers (idh, illh, edl_q, bkh, lenh); an ED instruction loaded without
    // the lookahead (governed modes) has the decoder fed with A's own bytes (sel_a), as before REV10.
    wire sel_a = av && is_eda && !edp;
    wire [109:0] cand_p = wq_v ? dlp_q : av ? dlp_b : (avl == 8'sd0) ? dlp_r : dlp_a;
`ifdef R8032_NO_EDLA
    assign edla = 1'b0;
`else
    assign edla = (wq_ld || dl_any) && cand_p[1] && !sel_a && !gov_wait && !flush && !rst;
`endif
    assign dec_b2 = sel_a ? a2 : cand_p[21:14];
    assign dec_b3 = sel_a ? a3 : cand_p[29:22];
`ifdef R8032_NO_WQPRE
    wire wq_pre = 1'b0;
`else
    wire wq_pre = wq_ld && !dlp_q[1] && !gov_wait;
`endif
`ifdef R8032_CHAIN2
    assign pre_ld = ((dl_any && !dl_p[1]) || wq_pre) && !seq_nx && !(issue && u[49]) && !flush && !rst;
`else
    assign pre_ld = ((dl_any && !dl_p[1]) || wq_pre) && !flush && !rst;
`endif
    always @(posedge clk) begin
        if (rst || flush) begin
            av <= 1'b0; alen_v <= 1'b0; nqv <= 1'b0; wq_v <= 1'b0; look <= 1'b0; acq <= 1'b0; irq_enta <= 1'b0; pre <= 1'b0; edp <= 1'b0; xya <= 2'd0; banka <= 2'd0; pfxa <= 2'd0; is_eda <= 1'b0; is_cba <= 1'b0;
            alo <= rst ? 5'd0 : {3'b000, flush_tgt[1:0]}; npca <= rst ? 32'd0 : flush_tgt;
        end else if (irq_take && irq_new) begin
            // interrupt entry: pseudo-instruction (opcode FF for the governor) that pushes the PC and jumps (IM0/1: 0038h; IM2: [I:FF]).
            // The candidate in B (not issued) is discarded; A restarts at the queue head (B's instruction, PC = npc).
            irq_enta <= 1'b1; alen_v <= 1'b0; nqv <= 1'b0; av <= 1'b1; as <= 3'd0; wq_v <= 1'b0; pre <= 1'b0; edp <= 1'b0; look <= 1'b0; acq <= 1'b1; pca <= npc; npca <= npc; pred_a <= 1'b0; is_eda <= 1'b0; is_cba <= 1'b0; banka <= 2'd0; xya <= 2'd0; pfxa <= 2'd0;
            apos <= qoff; alo <= qoff;
            dwa <= (im == 2'd2) ? {72'd0, ireg, 8'hFF, 8'hFF} : {80'd0, 16'h0038, 8'hFF};   // IM2: bytes 1..2 = [I:FF]
        end else begin
            if (av && as != 3'd7) as <= as + 3'd1;
            // capture: the opcode bytes are in (4: prefix + ED/CB + 2 bytes); with A busy, only after A's length is known (look)
            if (dl_a || dl_b || dl_r) win_q <= dl_w;   // OPT8: win_q = A's raw window (the refresh below keeps it while bytes arrive)
            else if (!wq_v && look_set && !redir && !gov_wait && avl_n >= 8'sd4) begin win_q <= shf_n[103:0]; wq_v <= 1'b1; cpos <= alo_n; cpc <= a_nx; cnb <= (avl_n >= 8'sd13) ? 4'd13 : avl_n[3:0]; end   // OPT3
            else if (!wq_v && (!av || look) && avl >= 8'sd4) begin win_q <= win; wq_v <= 1'b1; cpos <= alo; cpc <= npca; cnb <= (avl >= 8'sd13) ? 4'd13 : avl[3:0]; end
            else if (av && !look && !irq_enta) win_q <= win;     // window refresh while A's trailing bytes are still arriving
            if (av && !look && !irq_enta) dwa <= dwin_n;
            if (redir) begin alo <= {3'b000, p_tgt[1:0]}; npca <= p_tgt; look <= 1'b1; pred_a <= 1'b1; ptgt_a <= p_tgt; end
            else if (look_set) begin alo <= apos + {1'b0, clen_rawa}; npca <= a_nx; look <= 1'b1; end
            acq <= av && (acq || a_cmpl_now);
            if (wq_v && (!av || xfer)) begin
                dwa <= dwin_n;   // removes the bank prefix (ED <pfx> op ... -> ED op ...) or the DD/FD
                xya <= !pfx_xy ? 2'd0 : (win_q[7:0] == 8'hDD) ? 2'd1 : 2'd2;
                banka <= pfx_w ? ((win_q[15:8] == 8'h0B) ? 2'd1 : (win_q[15:8] == 8'h0E) ? 2'd2 : 2'd3) : 2'd0;
                pfxa <= {1'b0, pfx_w} + {1'b0, pfx_xy};
                is_eda <= (win_q[7:0] == 8'hED);
                is_cba <= pfx_xy ? (win_q[15:8] == 8'hCB) : (win_q[7:0] == 8'hCB);
                alen_q <= la_w; alen_v <= 1'b1; nq <= cpos + {1'b0, la_w}; nqv <= (win_q[7:0] != 8'hED);
                irq_enta <= 1'b0; wq_v <= 1'b0; av <= 1'b1; as <= 3'd0; look <= 1'b0; acq <= 1'b0; pre <= pre_ld; edp <= edla; apos <= cpos; pca <= cpc; pred_a <= 1'b0; a_nb <= gov_wait ? 4'd0 : cnb;   // FETCH2: bytes captured in win_q
            end else if (xfer) begin av <= 1'b0; look <= 1'b0; acq <= 1'b0; irq_enta <= 1'b0; end
            else if (av && is_eda && !irq_enta && !nqv && (edp ? (as == 3'd0) : (as == 3'd1))) begin
                nq <= apos + {3'd0, pfxa} + {1'b0, (ed_ill ? 4'd2 : ed_len1)}; nqv <= 1'b1; end
            else if (av && as == 3'd0 && !alen_v && !irq_enta) begin alen_q <= plook(plv, apos); alen_v <= 1'b1; nq <= apos + {1'b0, plook(plv, apos)}; nqv <= !is_eda; end
            if (dl_a || dl_b || dl_r) begin
                dwa <= dl_p[109:6]; xya <= dl_p[5:4]; banka <= dl_p[3:2]; is_eda <= dl_p[1]; is_cba <= dl_p[0];
                pfxa <= {1'b0, dl_p[3:2] != 2'd0} + {1'b0, dl_p[5:4] != 2'd0};
                alen_q <= dl_r ? la_r : dl_b ? la_b : la_a; alen_v <= dl_r || !dl_b || nqv;
                nq <= dl_r ? (alo + {1'b0, la_r}) : dl_b ? (nq + {1'b0, la_b}) : (alo + {1'b0, la_a}); nqv <= !dl_p[1] && (dl_r || !dl_b || nqv);
                irq_enta <= 1'b0; av <= 1'b1; as <= 3'd0; look <= 1'b0; acq <= 1'b0; pred_a <= 1'b0; pre <= pre_ld; edp <= edla;
                apos <= (!dl_r && dl_b) ? alo_n : alo; pca <= (!dl_r && dl_b) ? a_nx : npca;
                a_nb <= dl_r ? addn[3:0] : ((dl_b ? avl_n : avl) >= 8'sd13) ? 4'd13 : (dl_b ? avl_n[3:0] : avl[3:0]);
            end
        end
    end
    // ---- stage B
    always @(posedge clk) begin
        if (rst || flush || (irq_take && irq_new)) begin dv <= 1'b0; irq_ent <= 1'b0; xy <= 2'd0; end
        else if (xfer && !fuse) begin
            rs_b <= rsp; rc_b <= rcnt; rt_b <= pfx_none && (a1[7:6] == 2'b11) && (a1[2:0] == 3'b000);   // RET cc
            dv <= 1'b1; bs <= 3'd0; dwin <= dwa; uB <= uop_q; dpc <= pca; clen_r <= clen_rawa; pred_b <= pred_a; ptgt_b <= ptgt_a;
            is_ed <= is_eda; is_cb <= is_cba; xy <= xya; bank <= banka; irq_ent <= irq_enta;
            edb_ill <= ed_ill_e; edb_bk <= ed_bk_e; edb_l12 <= (ed_len_e > 4'd12);
        end else begin
            if (dv && bs != 3'd7) bs <= bs + 3'd1;
            if (consume) begin dv <= 1'b0; irq_ent <= 1'b0; end
        end
    end
    // PC counter (address of the next instruction)
    always @(posedge clk) begin
        if (rst) dpc_q <= 32'd0;
        else if (flush) dpc_q <= flush_tgt;
        else if (fuse) dpc_q <= fz_nx;
        else if (consume) dpc_q <= pred_b ? ptgt_b : (dpc + {28'd0, clen});
    end

    // ============ issue: fields, registers, immediate ============
    reg sw_main, sw_af;
    wire f_pos = u[20];
    wire [7:0] fb = is_ed ? b3 : b1;          // ED page: register fields come from the modifier byte (b3)
    // REV15 new format (ED 20h..27h): ED pp op [P1 P0] - the fields of the REV14 encodings move: b3[5:3] -> b4[7:4] (P1), b3[2:0] -> b4[3:0]
    // (P0), b2[5:3] -> op[3:0]; 4-bit codes AX BC DE HL AX' BC' DE' HL' R0..R7 (rmap16); 8-bit registers: Z80 code in the low 3 bits
    wire nf = is_ed && (b2[7:3] == 5'b00100);
    wire [3:0] nD = f_pos ? b4[7:4] : b4[3:0];
    wire [3:0] nA = f_pos ? b4[3:0] : b4[7:4];
    wire [3:0] nB = u[100] ? b3[3:0] : b4[3:0];
    wire [2:0] rrD = nf ? nD[2:0] : f_pos ? fb[5:3] : fb[2:0];
    wire [2:0] rrA = nf ? nA[2:0] : f_pos ? fb[2:0] : fb[5:3];
    wire [2:0] rrB = nf ? nB[2:0] : u[100] ? b2[5:3] : is_ed ? b3[2:0] : b2[2:0];   // u[100]: field in the 2nd byte (MLTUB A,r do R800: ED C1..F9)
    wire [5:0] mD0, mA0, mB0; wire vD0, vA0, vB0;
    regmap_b u_md(.rr(rrD), .swap_main(sw_main), .swap_af(sw_af), .bank(bank), .idx(mD0), .valid(vD0));
    regmap_b u_ma(.rr(rrA), .swap_main(sw_main), .swap_af(sw_af), .bank(bank), .idx(mA0), .valid(vA0));
    regmap_b u_mb(.rr(rrB), .swap_main(sw_main), .swap_af(sw_af), .bank(bank), .idx(mB0), .valid(vB0));
    function [5:0] rmap16(input [3:0] c, input sm, input sa);   // REV15: AX BC DE HL (EXX / EX AF state), AX' BC' DE' HL' (the other set), R0..R7 = 16..23
        case (c)
            4'd0: rmap16 = sa ? 6'd5 : 6'd0;
            4'd1, 4'd2, 4'd3: rmap16 = sm ? {2'b00, c} + 6'd5 : {2'b00, c};
            4'd4: rmap16 = sa ? 6'd0 : 6'd5;
            4'd5, 4'd6, 4'd7: rmap16 = sm ? {2'b00, c} - 6'd4 : {2'b00, c} + 6'd1;
            default: rmap16 = {3'b010, c[2:0]};
        endcase
    endfunction
    wire [5:0] mD = nf ? rmap16(nD, sw_main, sw_af) : mD0;
    wire [5:0] mA = nf ? rmap16(nA, sw_main, sw_af) : mA0;
    wire [5:0] mB = nf ? rmap16(nB, sw_main, sw_af) : mB0;
    wire vD = nf || vD0, vA = nf || vA0, vB = nf || vB0;
    // illegal banked instruction: illegal id, no bankable operand, 8-bit operand in bank N, IX/IY in bank, or prefix + 13 bytes
    wire bank_ill = bank_on && (edb_ill || !edb_bk || (bank[1] && u[6:5] == 2'd0) || edb_l12 ||
                                (u[17] && !vD) || (u[18] && !vA) || (u[19] && !vB));
    // R8032: the reserved instructions are id 0 in the R8032 decode ROMs, so they arrive here as edb_ill
    wire en_ill = is_ed && (edb_ill || bank_ill);   // illegal (exception: in this skeleton it becomes a NOP without write)
    wire [5:0] crn = (u[101] && !nf) ? {1'b1, b3[7:3]} : {1'b1, b3[4:0]};   // u[101]: LDCR/STCR (CR in b3[7:3], register in b3[2:0]); REV15: CR in op[4:0]
    //         // MTCR/MFCR: CR n = register-file index 32+n (ED 0A n = MFCR, ED 0C n = MTCR)
    // EXPLICIT uop indices (0 AX, 1 BC, 2 DE, 3 HL) also obey EXX / EX AF,AF' (before only the rr fields obeyed: LDIR after EXX used the wrong group)
    function [5:0] xsw(input [5:0] i, input sm, input sa, input [1:0] ix);   // sm/sa/ix as arguments: the function is re-evaluated when the swap changes
        xsw = (i == 6'd3 && ix != 2'd0) ? (ix == 2'd1 ? 6'd9 : 6'd10) :
              (i == 6'd0) ? (sa ? 6'd5 : 6'd0) : (i >= 6'd1 && i <= 6'd3 && sm) ? (i + 6'd5) : i;
    endfunction
    wire [1:0] xy_db = u[90] ? 2'd0 : xy, xy_a = u[91] ? 2'd0 : xy;
    // u[95]: the destination field is an 8-bit register with the Z80 r code (B C D E H L - A): pair BC/DE/HL/AX + high byte for B, D, H (SARB/SHLB/SHRB u)
    wire [5:0] r8i = (rrD == 3'd7) ? 6'd0 : {4'd0, rrD[2:1]} + 6'd1;
    wire       r8h = u[95] && (rrD != 3'd7) && !rrD[0];
    wire [5:0] iD = u[77] ? crn : u[95] ? xsw(r8i, sw_main, sw_af, 2'd0) : u[17] ? mD : xsw(u[26:21], sw_main, sw_af, xy_db);
    wire [5:0] jui = (b2[1:0] == 2'd3) ? 6'd0 : {4'd0, b2[1:0]} + 6'd1;      // u[105]: JP USER,(uu): ED B4 BC, B5 DE, B6 HL, B7 AX
    wire [5:0] iA = u[47] ? iD : u[78] ? crn : u[105] ? xsw(jui, sw_main, sw_af, 2'd0) : (u[18] ? mA : xsw(u[32:27], sw_main, sw_af, xy_a));   // u[47]: source A = destination (2 operands)
    // u[99]: source B is an 8-bit register with the Z80 r code (MLTxB, DIVxB)
    wire [5:0] r8bi = (rrB == 3'd7) ? 6'd0 : {4'd0, rrB[2:1]} + 6'd1;
    wire       r8bh = u[99] && (rrB != 3'd7) && !rrB[0];
    wire [5:0] iB = u[99] ? xsw(r8bi, sw_main, sw_af, 2'd0) : u[19] ? mB : xsw(u[38:33], sw_main, sw_af, xy_db);
    // registered indices (stable >= 1 clock before issue): takes uop ROM -> regmap -> register file address off the same cycle
    // u[96]: the branch condition comes from the Z80 cc field in b3[5:3] (NZ Z NC C PO PE P M); u[97]: uses the OPPOSITE condition (skip branch of CALL cc / RET cc)
    wire [2:0] ccf = (nf ? b4[6:4] : fb[5:3]) ^ {2'b00, u[97]};   // opposite = swaps bit 0 of the code (REV15: cc in P1)
    wire [3:0] ccm = (ccf == 3'd0) ? 4'b0010 : (ccf == 3'd1) ? 4'b0001 : (ccf == 3'd2) ? 4'b0100 : (ccf == 3'd3) ? 4'b0011 :
                     (ccf == 3'd4) ? 4'b0110 : (ccf == 3'd5) ? 4'b0101 : (ccf == 3'd6) ? 4'b1000 : 4'b0111;   // {condx, cond}
    reg [106:0] u_iss;
    always @* begin
        u_iss = u;
        if (u[96]) begin u_iss[14:12] = ccm[2:0]; u_iss[81] = ccm[3]; end
        if (r8h)   begin u_iss[48] = 1'b1; u_iss[72] = !u[8]; end   // REV14: a load into B/D/H: high byte, address not shifted
        if (r8bh)  u_iss[80] = 1'b1;
    end
    // REV4: the same indices computed from stage A (its first uop in uop_q, window dwa), registered in the A -> B transfer clock
    function [6:0] rmapf(input [2:0] rr, input sm0, input sa0, input [1:0] bk);   // = regmap_b: {valid, idx}
        reg sm_, sa_;
        begin
            sm_ = (bk == 2'b01) ? ~sm0 : sm0; sa_ = (bk == 2'b01) ? ~sa0 : sa0;
            case (rr)
                3'b000: rmapf = {1'b1, bk[1] ? {3'b010, bk[0], 2'd0} : (sm_ ? 6'd6 : 6'd1)};
                3'b010: rmapf = {1'b1, bk[1] ? {3'b010, bk[0], 2'd1} : (sm_ ? 6'd7 : 6'd2)};
                3'b100: rmapf = {1'b1, bk[1] ? {3'b010, bk[0], 2'd2} : (sm_ ? 6'd8 : 6'd3)};
                3'b111: rmapf = {1'b1, bk[1] ? {3'b010, bk[0], 2'd3} : (sa_ ? 6'd5 : 6'd0)};
                3'b011: rmapf = {(bk == 2'b00), 6'd10};
                3'b101: rmapf = {(bk == 2'b00), 6'd9};
                default: rmapf = 7'd0;
            endcase
        end
    endfunction
    function [17:0] idxf(input [106:0] uu, input [7:0] w1, input [7:0] w2, input [7:0] w3, input [7:0] w4, input ised, input [1:0] xyv, input [1:0] bk, input sm0, input sa0);   // {iD, iA, iB}
        reg [7:0] fbx; reg [2:0] rd, ra, rb; reg [3:0] nd, na, nb; reg [5:0] md, ma, mb, cr, r8, r8b, ju, xd; reg [1:0] xdb, xa_; reg nfx;
        begin
            nfx = ised && (w2[7:3] == 5'b00100);                                       // REV15 new format
            fbx = ised ? w3 : w1;
            nd = uu[20] ? w4[7:4] : w4[3:0]; na = uu[20] ? w4[3:0] : w4[7:4]; nb = uu[100] ? w3[3:0] : w4[3:0];
            rd = nfx ? nd[2:0] : uu[20] ? fbx[5:3] : fbx[2:0]; ra = nfx ? na[2:0] : uu[20] ? fbx[2:0] : fbx[5:3];
            rb = nfx ? nb[2:0] : uu[100] ? w2[5:3] : ised ? w3[2:0] : w2[2:0];
            md = nfx ? rmap16(nd, sm0, sa0) : rmapf(rd, sm0, sa0, bk); ma = nfx ? rmap16(na, sm0, sa0) : rmapf(ra, sm0, sa0, bk);
            mb = nfx ? rmap16(nb, sm0, sa0) : rmapf(rb, sm0, sa0, bk);
            cr = (uu[101] && !nfx) ? {1'b1, w3[7:3]} : {1'b1, w3[4:0]};
            xdb = uu[90] ? 2'd0 : xyv; xa_ = uu[91] ? 2'd0 : xyv;
            r8 = (rd == 3'd7) ? 6'd0 : {4'd0, rd[2:1]} + 6'd1;
            r8b = (rb == 3'd7) ? 6'd0 : {4'd0, rb[2:1]} + 6'd1;
            ju = (w2[1:0] == 2'd3) ? 6'd0 : {4'd0, w2[1:0]} + 6'd1;
            xd = uu[77] ? cr : uu[95] ? xsw(r8, sm0, sa0, 2'd0) : uu[17] ? md : xsw(uu[26:21], sm0, sa0, xdb);
            idxf[17:12] = xd;
            idxf[11:6]  = uu[47] ? xd : uu[78] ? cr : uu[105] ? xsw(ju, sm0, sa0, 2'd0) : (uu[18] ? ma : xsw(uu[32:27], sm0, sa0, xa_));
            idxf[5:0]   = uu[99] ? xsw(r8b, sm0, sa0, 2'd0) : uu[19] ? mb : xsw(uu[38:33], sm0, sa0, xdb);
        end
    endfunction
    wire [17:0] idx_a = idxf(uop_q, a1, a2, a3, a4, is_eda, xya, banka, sw_main, sw_af);
`ifdef R8032_CHAIN2
    wire cfast_ld = 1'b0;
`else
    // (not after a branch uop: the SKIP of CALL cc / RET cc kills the younger uops of its instruction by PC one clock after its X2, and a
    //  uop issued 1 clock after it would still be in X1 in the detection clock, forwarding its value to the next instruction)
    wire cfast_ld = issue && u[49] && !u[11] && !gov_wait && !irq_ent && !u[45] && !u[46];   // REV6: indices of the next chain uop (port 2)
`endif
    wire [17:0] idx_c = idxf(c2_q, b1, b2, b3, b4, is_ed, xy, bank, sw_main, sw_af);
    wire fidx_ld = xfer && !irq_enta && !(issue && (u[45] || u[46]));   // EXX / EX AF change the map at their issue: B recomputes (bs = 1)
    always @(posedge clk) begin
        if (fidx_ld) begin iD_q <= idx_a[17:12]; iA_q <= idx_a[11:6]; iB_q <= idx_a[5:0]; end
        else if (cfast_ld) begin iD_q <= idx_c[17:12]; iA_q <= idx_c[11:6]; iB_q <= idx_c[5:0]; end
        else begin iA_q <= iA; iB_q <= iB; iD_q <= iD; end
        if (rst || flush) cfast_q <= 1'b0; else if (issue) cfast_q <= cfast_ld;
        if (rst || flush || (irq_take && irq_new)) fidx <= 1'b0; else if (xfer && !fuse) fidx <= fidx_ld; else if (issue) fidx <= 1'b0;
    end
    wire rd_fe_o = (u_iss[14:12] != 3'd0) || u_iss[81] || u_iss[71] || u[89];                                       // conditions, F as operand
    wire rd_fe_a = (u[4:0] == 5'd1) || (u[4:0] == 5'd3) || (u[4:0] == 5'd17) || (u[4:0] == 5'd18) || (u[4:0] == 5'd20);   // ALU flag readers in X2
    wire rd_fe = rd_fe_o || rd_fe_a;
`ifdef R8032_NO_FFWD
    wire fe_blk = p_fw && rd_fe;
`else
    wire fe_blk = (p_fw && rd_fe_o) || (p_fwx && rd_fe_a);   // REV10: the ALU readers get the flags forwarded from X3 (fl_x2)
`endif
    assign g1_ok = (!seq || cfast_q) && !gov_wait && !p_md && !fe_blk;   // REV6: also a chain uop whose indices came from port 2   // register RAW on the previous uop: X1 bypass (zy_*)
`ifndef SYNTHESIS
    // REV6: checks the port-2 indices of a chain uop against the ones computed from the uop itself
    reg chk_c; reg [106:0] uop_dbg; always @(posedge clk) begin chk_c <= cfast_ld && !flush; if (issue && u[49]) uop_dbg <= uopm[u[62:52]]; end
    always @(posedge clk) if (!rst && !flush && chk_c && dv && seq && (iA_q != iA || iB_q != iB || iD_q != iD || cur_q !== uop_dbg))
        $display("R8032 REV6 CHAIN IDX MISMATCH pc=%h A %0d/%0d B %0d/%0d D %0d/%0d", dpc, iA_q, iA, iB_q, iB, iD_q, iD);
    // checks the stage-A indices against the ones stage B computes (same uop and window)
    always @(posedge clk) if (!rst && !flush && dv && fidx && bs == 3'd0 && !seq && (iA_q != iA || iB_q != iB || iD_q != iD))
        $display("R8032 REV4 IDX MISMATCH pc=%h A %0d/%0d B %0d/%0d D %0d/%0d", dpc, iA_q, iA, iB_q, iB, iD_q, iD);
`endif
    // REV47: a single shift amount (2 bytes with DD/FD + u[93]) and one shifter (before: two 104-bit shifters and a mux)
    wire [2:0] isa = (xy_on && u[93]) ? 3'd2 : u[41:39];
    wire [103:0] ishw = dwin >> {isa, 3'b000}; wire [31:0] ish = ishw[31:0];   // u[93]: with DD/FD the immediate comes after the displacement (LD (IX+d),n)
    reg [31:0] immv;
    always @* case (u[43:42])
        2'd0: immv = u[44] ? {{24{ish[7]}},  ish[7:0]}  : {24'd0, ish[7:0]};
        2'd1: immv = u[44] ? {{16{ish[15]}}, ish[15:0]} : {16'd0, ish[15:0]};
        default: immv = ish[31:0];   // isz 2 (and 3, alias): 32 bits
    endcase
    always @(posedge clk) begin
        if (rst) begin sw_main <= 0; sw_af <= 0; end
        else if (issue) begin
            if (u[45] && u[46]) begin sw_main <= 1'b0; sw_af <= 1'b0; end  // EXINI (exx+exaf together): back to the reset state: main group AND AF (undoes EXX and EX AF,AF')
            else begin if (u[45]) sw_main <= ~sw_main; if (u[46]) sw_af <= ~sw_af; end
        end
    end

    // ============ register file (3 reads: A, B and the old destination value) ============
    reg         pr_xr, pr_x1, pr_x2; reg [31:0] pt_xr, pt_x1, pt_x2, pcn_x2;   // REV51: predicted branch and its target
    reg fz_xr, fz_x1, fz_x2, fz_x3, fzp_xr, fzp_x1, fzp_x2, fzp_x3, fzp_m; reg [2:0] fzc_xr, fzc_x1, fzc_x2, fzc_x3, fzc_m;
    reg [31:0] fzt_xr, fzt_x1, fzt_x2, fzt_x3; reg [3:0] fzrs_xr, fzrs_x1, fzrs_x2, fzrs_x3; reg [4:0] fzrc_xr, fzrc_x1, fzrc_x2, fzrc_x3;
    reg         v_xr; reg [106:0] u_xr; reg [31:0] pcn_xr, imm_xr, pc_xr; reg [5:0] a_xr, b_xr, d_xr; reg [4:0] ob3_xr; reg xyd_xr; reg [7:0] dsp_xr;
    // under hold the XR stage stays stalled: the read address becomes its own (a_xr/b_xr/d_xr), otherwise the synchronous register file output would follow the next candidate
    wire [31:0] rf_a, rf_b, rf_d;
    wire        w_we; wire [5:0] w_addr; wire [31:0] w_data;
    regfile32 u_rf1(.clk(clk), .we(w_we), .waddr(w_addr), .wdata(w_data), .raddr_a(hold ? a_xr : iA_q), .raddr_b(hold ? b_xr : iB_q), .rdata_a(rf_a), .rdata_b(rf_b));
    regfile32_d u_rf2(.clk(clk), .we(w_we), .waddr(w_addr), .wdata(w_data), .raddr_a(hold ? d_xr : iD_q), .rdata_a(rf_d));   // REV49: 3rd read port in LUT RAM (frees 2 BSRAM)

    // ============ XR: read + forwarding ============
    wire        flush_x = flush;
    always @(posedge clk) begin
        if (rst || flush_x) v_xr <= 0;
        else if (!hold) begin
            rs_xr <= rs_b; rc_xr <= rc_b; rt_xr <= rt_b && u_last;
            fz_xr <= fuse; fzc_xr <= fz_cc; fzp_xr <= pred_a; fzt_xr <= fz_alt; fzrs_xr <= rsp; fzrc_xr <= rcnt;
            v_xr <= issue && !en_ill; u_xr <= u_iss; pr_xr <= pred_b && u[11]; pt_xr <= ptgt_b; imm_xr <= u[63] ? 32'd0 : immv; pcn_xr <= (dpc + {28'd0, clen}); pc_xr <= dpc; a_xr <= iA_q; b_xr <= iB_q; d_xr <= iD_q; ob3_xr <= (u[43:42] == 2'd0) ? {2'b00, ish[5:3]} : (u[43:42] == 2'd1) ? {1'b0, ish[6:3]} : ish[7:3]; xyd_xr <= xy_on && u[92]; dsp_xr <= dwin[15:8];
        end
    end
    // X2 / M / W produce the values to forward
    reg [31:0] st_x1, old_x1;   // write data / old destination value accompany the instruction in X1 (before they were overwritten every clock)
    reg         v_x1; reg [106:0] u_x1; reg [31:0] opa_x1, opb_x1, imm_x1, pcn_x1, pc_x1; reg [5:0] d_x1;
    reg [31:0]  pc_x2, pc_x3, pc_m;   // REV50: PC of the instruction in each stage (EPC of a fault in M)
        reg         v_x2; reg [106:0] u_x2; reg [31:0] xa_x2, yb_x2, yy_x2, addr_x2, tgt_x2, st_x2, old_x2; reg ci_x2; reg [21:0] ctl_x2; reg [5:0] d_x2;
    reg         v_m;  reg [106:0] u_m;  reg [31:0] res_m, addr_m, st_m, old_m; reg [5:0] d_m; reg dn_m;
    reg         v_w;  reg [106:0] u_w;  reg [31:0] res_w; reg [5:0] d_w;
    // 2-stage ALU: A in X2 (low 32-bit sum), B in X3 (high 32-bit sum + flags). Result/flags valid in stage X3.
    reg         fw_x3; reg [2:0] ck_x3;   // REV12m (timing): X3 flag-forward select and C source, decoded when the uop enters X3
    reg         v_x3; reg [106:0] u_x3; reg [31:0] addr_x3, st_x3, old_x3; reg [5:0] d_x3;
    reg [31:0] fa_x2, fa_x3; reg [2:0] fn_x2, fn_x3;   // REV12h: FPU uop operands (A, n) carried to M, where the command is sent
    wire cmk_x2; reg cmk_x3;   // REV14: CMOVL with a false condition (X2 / X3)
    wire [31:0] x3_res, x3_mrg, m_val, x2_res, x2_mrg; wire [7:0] x3_f; wire x3_hc12, x3_cfnb; wire [1:0] x3_xa53;
    // OPT7: the carry-in (ADC/SBC) is resolved in X2 with the current F (alu_prep did it in X1): F is read no earlier than X2
    // REV10 flag forwarding: an ALU flag reader in X2 (ADC/SBC carry-in, RL/RR insert, DAA) issued 1 clock after a flag writer gets the
    // writer's new flags from X3 (f_new) instead of F (written at the end of X3). Branch conditions still read F (path to the front end).
    // -DR8032_NO_FFWD disables it (the reader waits 2 clocks, as before).
    wire [7:0] fl_x2;
    wire ci_x2e = ctl_x2[1] ? (fl_x2[0] ^ ctl_x2[2]) : ctl_x2[2];
    alu_core_s u_core(.clk(clk), .en(!hold), .xa(xa_x2), .yb(yb_x2), .yy(yy_x2), .ci(ci_x2e), .ctl(ctl_x2), .sz(u_x2[6:5]), .fin(fl), .fin_a(fl_x2), .res(x3_res), .fout(x3_f), .cf_nb(x3_cfnb), .xa53(x3_xa53), .hc12(x3_hc12), .res_a(x2_res));
    // forwarding: X3 (ALU) > M (ALU result/address: res_m) > W (res_w, already with the aligned load data).
    // LOAD/IN data is never forwarded from M (the 64-bit aligner + sign extension was in the middle of the path): the hz interlock waits for the load to arrive in W.
    // forwarding selectors PRE-COMPUTED in the previous clock (comparators off the critical XR -> X1 path).
    // Since instructions are issued >=4 clocks apart, the producer in X3 never coincides with the consumer in XR: the X3 branch was removed.
    wire [5:0]  nx_a = (rst || flush_x || hold) ? a_xr : iA_q;
    wire [5:0]  nx_b = (rst || flush_x || hold) ? b_xr : iB_q;
    wire [5:0]  nx_d = (rst || flush_x || hold) ? d_xr : iD_q;   // OPT1: old destination value forwarded too (partial writes)
    wire        nx_vm  = rst ? 1'b0 : ex_take_d ? 1'b0 : hold ? v_m : v_x3;
    wire        nx_m_wr = nx_vm && (hold ? u_m[10] : u_x3[10]);
    wire [5:0]  nx_dm  = hold ? d_m : d_x3;
    wire        nx_vw  = rst ? 1'b0 : ex_act ? 1'b1 : (v_m && !hold && !ex_take_d);
    wire        nx_w_wr = nx_vw && (ex_act ? 1'b1 : u_m[10]);
    wire [5:0]  nx_dw  = ex_act ? ((exk == 2'd0) ? 6'd44 : (exk == 2'd1) ? 6'd43 : (exk == 2'd2) ? 6'd45 : 6'd50) : d_m;
    // OPT2: X3 forwarding (the producer issued 3 clocks before the consumer is in X3 when the consumer is in XR)
    wire        nx_vx3 = rst ? 1'b0 : hold ? v_x3 : (v_x2 && !(kx2 && sk_go));
    wire        nx_x3_wr = nx_vx3 && (hold ? u_x3[10] : u_x2[10]);
    wire [5:0]  nx_dx3 = hold ? d_x3 : d_x2;
    reg sx_a, sx_b, sx_d;
    // OPT9: X2 forwarding (the producer issued 2 clocks before the consumer): complete ALU result of stage A, merged like in X3
    wire        nx_vx2 = rst ? 1'b0 : hold ? v_x2 : (v_x1 && !kx1);
    wire        nx_x2_wr = nx_vx2 && (hold ? u_x2[10] : u_x1[10]);
    wire [5:0]  nx_dx2 = hold ? d_x2 : d_x1;
    reg sy_a, sy_b, sy_d;
    always @(posedge clk) begin sy_a <= nx_x2_wr && (nx_dx2 == nx_a); sy_b <= nx_x2_wr && (nx_dx2 == nx_b); sy_d <= nx_x2_wr && (nx_dx2 == nx_d); end
    wire [2:0] wsz_x2 = u_x2[48] ? 3'd1 : (u_x2[6:5] == 2'd0) ? 3'd0 : (u_x2[6:5] == 2'd1) ? 3'd2 : 3'd4;
    regmerge u_mrg2(.old(u_x2[67] ? 32'd0 : old_x2), .newv((u_x2[8] || u_x2[9]) ? addr_x2 : cmk_x2 ? old_x2 : x2_res), .wsz(wsz_x2), .out(x2_mrg));
    always @(posedge clk) begin sx_a <= nx_x3_wr && (nx_dx3 == nx_a); sx_b <= nx_x3_wr && (nx_dx3 == nx_b); sx_d <= nx_x3_wr && (nx_dx3 == nx_d); end
    wire [31:0] x3_fv = x3_mrg;
    reg sm_a, sw_a, sm_b, sw_b, sm_d, sw_d;
    always @(posedge clk) begin
        sm_a <= nx_m_wr && (nx_dm == nx_a);
        sw_a <= nx_w_wr && (nx_dw == nx_a) && !(nx_m_wr && (nx_dm == nx_a));
        sm_b <= nx_m_wr && (nx_dm == nx_b);
        sw_b <= nx_w_wr && (nx_dw == nx_b) && !(nx_m_wr && (nx_dm == nx_b));
        sm_d <= nx_m_wr && (nx_dm == nx_d);
        sw_d <= nx_w_wr && (nx_dw == nx_d) && !(nx_m_wr && (nx_dm == nx_d));
    end
    // OPT1: the ALU result is merged with the old destination value in X3 -> M (res_m is the COMPLETE register value) and the W value is
    // forwarded after the merge (w_data): partial (8/16-bit, high byte) writes forward like full ones, without the partial-write interlock.
    // OPT5: M forwards m_val = the complete value (loads / IN / MUL-DIV reads merged in M; XR only advances when M has its data)
    wire [31:0] fa_a0 = sy_a ? x2_mrg : sx_a ? x3_fv : sm_a ? m_val : sw_a ? w_data : rf_a;
    // REV13: register-file index 31 is never written; as source A it reads as the PC of the next instruction ((PC+dd) addressing, LEAL)
    // REV14: index 30 reads as the free-running clock counter (RDCYC)
    wire [31:0] fa_a = (a_xr == 6'd31) ? pcn_xr : (a_xr == 6'd30) ? tmr : fa_a0;
    wire [31:0] fa_b = sy_b ? x2_mrg : sx_b ? x3_fv : sm_b ? m_val : sw_b ? w_data : rf_b;
    wire [31:0] fa_d = sy_d ? x2_mrg : sx_d ? x3_fv : sm_d ? m_val : sw_d ? w_data : rf_d;
    // load-use interlock: instruction in XR depends on a load in X1/X2/M -> hold in XR
    wire ld_dep = v_xr && ((v_x3 && u_x3[8] && u_x3[10] && (d_x3 == a_xr || d_x3 == b_xr)) ||
                           (v_x1 && u_x1[8] && u_x1[10] && (d_x1 == a_xr || d_x1 == b_xr)) ||
                           (v_x2 && u_x2[8] && u_x2[10] && (d_x2 == a_xr || d_x2 == b_xr)) ||
                           (v_m  && u_m[8]  && u_m[10]  && (d_m  == a_xr || d_m  == b_xr)));
    // (ld_dep is not used to stall in this 1-instruction-every-4-clocks skeleton, but the comparator is counted in the area)
    reg ld_dep_q; always @(posedge clk) ld_dep_q <= ld_dep;

    // ============ X1: selects B operands/immediate; AGU and branch target ============
    // constant immediate -(1<<isz) (uop[79], PUSH/CALL/INT): chosen here, from the registered u_xr, and not at the uop ROM output (BSRAM -> imm_xr path was the critical one)
    // u[88:87] = immediate derived from the byte pointed to by ioff: 1 = RST vector (n*8) | 2 = bit mask (1<<n) | 3 = inverted mask.
    // n = bits [5:3] (isz = 0: Z80), [6:3] (isz = 1: BITW/RESW/SETW) ou [7:3] (isz = 2: BITL/RESL/SETL)
    wire [31:0] bitm_xr = 32'd1 << ob3_xr;
    wire [31:0] immk_xr = xyd_xr ? {{24{dsp_xr[7]}}, dsp_xr} :      // (IX+d) / (IY+d)
                          u_xr[79] ? (32'hFFFF_FFFF << u_xr[43:42]) :
                          (u_xr[88:87] == 2'd1) ? {26'd0, ob3_xr[2:0], 3'b000} : (u_xr[88:87] == 2'd2) ? bitm_xr : (u_xr[88:87] == 2'd3) ? ~bitm_xr : imm_xr;
    // operand B: u[89] = flags (F) | u[80] = register >> 8 (high byte: B, D, H)
    wire [31:0] fb_b = u_xr[89] ? {24'd0, fl} : u_xr[80] ? (fa_b >> 8) : fa_b;
    always @(posedge clk) begin
        if (rst || flush) v_x1 <= 0;
        else if (!hold) begin
            rs_x1 <= rs_xr; rc_x1 <= rc_xr; rt_x1 <= rt_xr; fz_x1 <= fz_xr; fzc_x1 <= fzc_xr; fzp_x1 <= fzp_xr; fzt_x1 <= fzt_xr; fzrs_x1 <= fzrs_xr; fzrc_x1 <= fzrc_xr;
            v_x1 <= v_xr && !kxr; u_x1 <= u_xr; opa_x1 <= u_xr[72] ? (fa_a >> 8) : fa_a; opb_x1 <= u_xr[7] ? immk_xr : fb_b; imm_x1 <= immk_xr; pcn_x1 <= pcn_xr; pc_x1 <= pc_xr; d_x1 <= d_xr; pr_x1 <= pr_xr; pt_x1 <= pt_xr;
            st_x1 <= u_xr[65] ? pcn_xr : fb_b; old_x1 <= fa_d;
        end
    end
    wire [31:0] xa, yb, yy; wire ci; wire [21:0] ctl;
    // REV4: X1 bypass. A uop issued 1 clock after its producer is in X1 while the producer is in X2: its operands were read before the
    // producer had a value, so in X1 they are replaced by the producer's complete (merged) X2 value, with the same transforms XR applies
    // (high byte >> 8 for u[72] / u[80]; not for an immediate B, F as B, or PC as store data). zy_*: registered selectors (producer in X1 and
    // consumer in XR when the pipeline moved).
    reg zy_a, zy_b, zy_d;
    always @(posedge clk) begin
        if (rst || flush) begin zy_a <= 1'b0; zy_b <= 1'b0; zy_d <= 1'b0; end
        else if (!hold) begin
            zy_a <= v_xr && v_x1 && !kx1 && u_x1[10] && (d_x1 == a_xr);
            zy_b <= v_xr && v_x1 && !kx1 && u_x1[10] && (d_x1 == b_xr);
            zy_d <= v_xr && v_x1 && !kx1 && u_x1[10] && (d_x1 == d_xr);
        end
    end
    // REV10: X1 bypass from M. A uop issued 3 clocks after a load / IN / MUL-DIV read was in XR while the producer was in X3 (no data
    // yet: XR took x3_fv); it is in X1 while the producer is in M, where m_val (the merged value) is valid in the clock M completes (the
    // pipeline only moves then). zm_*: the XR source was X3 (and no younger X2 producer) and the X3 uop is a load-type uop.
    reg zm_a, zm_b, zm_d;
    wire lw_x3 = u_x3[8] || u_x3[50] || u_x3[98];
    always @(posedge clk) begin
        if (rst || flush) begin zm_a <= 1'b0; zm_b <= 1'b0; zm_d <= 1'b0; end
        else if (!hold) begin
            zm_a <= v_xr && v_x3 && lw_x3 && sx_a && !sy_a;
            zm_b <= v_xr && v_x3 && lw_x3 && sx_b && !sy_b;
            zm_d <= v_xr && v_x3 && lw_x3 && sx_d && !sy_d;
        end
    end
    wire za = zy_a || zm_a, zb = zy_b || zm_b, zd = zy_d || zm_d;
    wire [31:0] za_v = zy_a ? x2_mrg : m_val, zb_v = zy_b ? x2_mrg : m_val, zd_v = zy_d ? x2_mrg : m_val;
    wire [31:0] opa_e = za ? (u_x1[72] ? (za_v >> 8) : za_v) : opa_x1;
    wire [31:0] opa_ea = zy_a ? (u_x1[72] ? (x2_mrg >> 8) : x2_mrg) : opa_x1;   // REV11: for the address / target adders: no M bypass (timing)
    wire zy_bb = zb && !u_x1[89];
    wire [31:0] opb_e = (zy_bb && !u_x1[7]) ? (u_x1[80] ? (zb_v >> 8) : zb_v) : opb_x1;
    wire [31:0] st_e  = (zy_bb && !u_x1[65]) ? (u_x1[80] ? (zb_v >> 8) : zb_v) : st_x1;
    wire [31:0] old_e = zd ? zd_v : old_x1;
    // REV14 word-mode LDIR (native mode): the uops of LDIR carry u[73] (unused by them otherwise). In X1 the new HL and DE (adjust uops)
    // and BC (decrement uop) of the iteration are seen; when BC stays >= 4, HL and DE are 4-byte aligned and DE - HL is not 1..3 (the byte
    // order of an overlapping copy), the NEXT iteration moves 4 bytes: 32-bit load / store and steps of 4. The first iteration is always a
    // byte one; any other uop in X1 ends the mode. Only BC >= 4 and the overlap rule matter for correctness (alignment only for speed).
    reg wm; reg [31:0] hl_n, de_n;
    wire u1_inc = (u_x1[4:0] == 5'd8), u1_dec = (u_x1[4:0] == 5'd9), u1_mem = u_x1[8] || u_x1[9];
    wire mk_x1 = u_x1[73] && (u1_mem || u_x1[11] || u1_inc || u1_dec);
    wire inc4 = mk_x1 && wm && (u1_inc || u1_dec) && !u1_mem;
    wire [31:0] wstp = wm ? 32'd4 : 32'd1;
    wire [15:0] bc_n = opa_e[15:0] - wstp[15:0], dmh = de_n[15:0] - hl_n[15:0];
    always @(posedge clk) begin
        if (rst) wm <= 1'b0;
        else if (!hold && v_x1 && !kx1) begin
            if (!mk_x1) wm <= 1'b0;
            else if (u1_inc && !u1_mem && u_x1[26:21] == 6'd3) hl_n <= opa_e + wstp;
            else if (u1_inc && !u1_mem && u_x1[26:21] == 6'd2) de_n <= opa_e + wstp;
            else if (u1_dec && !u1_mem && u_x1[26:21] == 6'd1)
`ifdef R8032_NO_WLDIR
                wm <= 1'b0;   // (testbenches that compare LDIR iteration by iteration with a Z80 model)
`else
                wm <= !gov_wait && (bc_n >= 16'd4) && (hl_n[1:0] == 2'd0) && (de_n[1:0] == 2'd0) && !(dmh == 16'd1 || dmh == 16'd2 || dmh == 16'd3);
`endif
        end
    end
    alu_prep u_prep(.a(opa_e), .b(opb_e), .op(u_x1[4:0]), .sz(u_x1[6:5]), .fin(fl), .one4(inc4), .xa(xa), .yb(yb), .yy(yy), .ci(ci), .ctl(ctl));
    always @(posedge clk) begin
        if (rst || flush) v_x2 <= 0;
        else if (!hold) begin
            rs_x2 <= rs_x1; rc_x2 <= rc_x1; rt_x2 <= rt_x1; fz_x2 <= fz_x1; fzc_x2 <= fzc_x1; fzp_x2 <= fzp_x1; fzt_x2 <= fzt_x1; fzrs_x2 <= fzrs_x1; fzrc_x2 <= fzrc_x1;
            v_x2 <= v_x1 && !kx1; u_x2 <= u_x1; xa_x2 <= xa; yb_x2 <= yb; yy_x2 <= yy; ci_x2 <= ci; ctl_x2 <= ctl; d_x2 <= d_x1;
            st_x2 <= st_e; old_x2 <= old_e; fa_x2 <= opa_e; fn_x2 <= opb_e[2:0]; pc_x2 <= pc_x1; pr_x2 <= pr_x1; pt_x2 <= pt_x1; pcn_x2 <= pcn_x1;
            addr_x2 <= (opa_ea + imm_x1);
            if (mk_x1 && wm && u1_mem) u_x2[6:5] <= 2'd2;   // REV14: word-mode LDIR load / store
            tgt_x2 <= (u_x1[70] ? pc_x1 : u_x1[66] ? (opa_ea + imm_x1) : u_x1[15] ? (pcn_x1 + imm_x1) : opa_ea);
        end
    end

    // flag fusion of block instructions: u[69:68] = 0 normal ALU | 1 only PV := (res != 0) | 2 S,Z,H,N from the ALU (keeps PV and C) | 3 PV := (res != 0), H = N = 0
    wire [31:0] szm = (u_x3[6:5] == 2'd0) ? 32'hFF : (u_x3[6:5] == 2'd1) ? 32'hFFFF : 32'hFFFF_FFFF;
    wire nzres = |(x3_res & szm);
    reg [7:0] f_new0; wire [7:0] f_leg = {f_new0[7:3], (u_x3[76:74] == 3'd7) ? iff2 : f_new0[2], f_new0[1], u_x3[73] ? fl[0] : f_new0[0]};   // u[73]: keeps C (IN r,(C))
    // u[85:82] = fop: Z80 flag rules that do not come directly from the ALU (0 = previous behavior)
    reg [7:0] f_new;
    always @* case (u_x3[84:82])
        4'd1: f_new = {fl[7:6], x3_res[5], 1'b0, x3_res[3], fl[2], 1'b0, x3_f[0]};                 // RLCA/RRCA/RLA/RRA: only C, H=N=0, X/Y of the result
        4'd2: f_new = {fl[7:6], x3_res[13], x3_hc12, x3_res[11], fl[2], 1'b0, x3_f[0]};            // ADD HL,rr: C, H (bit 11), N=0, X/Y of the high byte
        4'd3: f_new = {x3_f[7:6], x3_res[13], x3_hc12, x3_res[11], x3_f[2:0]};                     // ADC/SBC HL,rr: all of them, H and X/Y from the high byte
        4'd4: f_new = {fl[7:6], x3_res[5], 1'b0, x3_res[3], fl[2], 1'b0, 1'b1};                    // SCF (result = A)
        4'd5: f_new = {fl[7:6], x3_res[5], fl[0], x3_res[3], fl[2], 1'b0, ~fl[0]};                 // CCF (result = A)
        4'd7: f_new = {x3_f[7:6], x3_xa53[1], 1'b1, x3_xa53[0], x3_f[6], 1'b0, fl[0]};               // BIT n,r (AND with the mask): S/Z of the result, PV = Z, X/Y of the operand
        4'd6: f_new = x3_res[7:0];                                                                 // F := result (POP AF)
        default: f_new = f_leg;
    endcase
    always @* case (u_x3[69:68])
        2'd0: f_new0 = x3_f;
        2'd1: f_new0 = {fl[7:3], nzres, fl[1:0]};
        2'd2: f_new0 = {x3_f[7:3], fl[2], x3_f[1], fl[0]};
        default: f_new0 = {fl[7:5], 1'b0, fl[3], nzres, 1'b0, fl[0]};
    endcase
    // ============ X2: ALU (core), flags, branch ============
    wire [7:0] f = fl;
    // REV12 (timing): only C, H and N are forwarded (the X2 readers use only those), and only from 8/16-bit writers: C then comes from
    // the registered low half (x3_cfnb), not through the high-half adder (the 32-bit writers block the 1-clock issue: p_fwx)
    // REV12m (timing): the forward select (fw_x3) and the C source (ck_x3: 0 cfnb, 1 one, 2 ~C, 3 C, 4 res[0]) are decoded from u_x2 when the
    // uop enters X3 (same values as the decode of u_x3 below; checked in simulation), so the X2 carry-in no longer waits for that decode
    function [2:0] ckf(input [106:0] uu);
        case (uu[84:82])
            3'd1, 3'd2, 3'd3: ckf = 3'd0;
            3'd4: ckf = 3'd1;
            3'd5: ckf = 3'd2;
            3'd7: ckf = 3'd3;
            3'd6: ckf = 3'd4;
            default: ckf = uu[73] ? 3'd3 : (uu[69:68] == 2'd0) ? 3'd0 : 3'd3;
        endcase
    endfunction
    reg c_fwd;
    always @* case (ck_x3)
        3'd0: c_fwd = x3_cfnb;
        3'd1: c_fwd = 1'b1;
        3'd2: c_fwd = ~fl[0];
        3'd4: c_fwd = x3_res[0];
        default: c_fwd = fl[0];
    endcase
    assign fl_x2 = (v_x3 && fw_x3) ? {fl[7:5], f_new[4], fl[3:2], f_new[1], c_fwd} : fl;
`ifndef SYNTHESIS
    always @(posedge clk) if (!rst && (fw_x3 != (u_x3[16] && !u_x3[98] && !u_x3[46] && !u_x3[6]) || ck_x3 != ckf(u_x3)))
        $display("R8032 REV12m FWX3 MISMATCH u_x3=%h fw=%b ck=%d", u_x3, fw_x3, ck_x3);
`endif
    reg cond_ok0;
    always @* case (u_x2[14:12])
        3'd0: cond_ok0 = 1'b1;
        3'd1: cond_ok0 = f[6];
        3'd2: cond_ok0 = !f[6];
        3'd3: cond_ok0 = f[0];
        3'd4: cond_ok0 = !f[0];
        3'd5: cond_ok0 = f[2];
        3'd6: cond_ok0 = !f[2];
        default: cond_ok0 = f[7];
    endcase
    // u[81] = extended conditions: 0 = P (S=0) | 1 = tz (zero result of the uop marked with u[86]; DJNZ does not change flags) | 2 = not-tz
    reg tz;
    wire cond_x = (u_x2[14:12] == 3'd0) ? !f[7] : (u_x2[14:12] == 3'd1) ? tz : !tz;
    wire cond_ok = u_x2[81] ? cond_x : u_x2[71] ? (f[2] && !f[6]) : cond_ok0;     // u[71]: PV and not-Z (CPIR/CPDR)
    // REV14 CMOVL: a NON-branch uop with a condition writes its result only if the condition holds (else the old value: same forwarding)
    assign cmk_x2 = !u_x2[11] && ((u_x2[14:12] != 3'd0) || u_x2[81] || u_x2[71]) && !cond_ok;
    // REV51: flush_br = taken branch (also when predicted, for the testbenches); br_fl = the front-end must be redirected (not predicted and
    // taken, or predicted and not taken / other target)
    wire kx2;
    wire br_x2 = v_x2 && !flush_q && u_x2[11] && !hold && !kx2 && !br_fm;   // REV6: an older fused branch in M wins
    // OPT14 (native mode): a taken branch that was not predicted and whose target is the next instruction (the SKIP of CALL cc / RET cc with a
    // false condition, JR/JP to the next address) does not flush: the front end is already there. Only the younger uops of the SAME
    // instruction are discarded (XR/X1/X2, by PC) in the next clock the pipeline moves, and B's instruction is retired if it is still there.
    wire sk_det = br_x2 && cond_ok && !pr_x2 && (tgt_x2 == pcn_x2) && !gov_wait;
    always @(posedge clk) begin
        if (rst || flush) sk_q <= 1'b0;
        else if (sk_det) begin sk_q <= 1'b1; sk_pc <= pc_x2; sk_n <= pcn_x2; end
        else if (!hold) sk_q <= 1'b0;
    end
    assign sk_go = sk_q && !hold;
    assign sk_blk = sk_q && dv && (dpc == sk_pc);
    assign sk_term = sk_go && dv && (dpc == sk_pc);
    wire kxr = sk_go && v_xr && (pc_xr == sk_pc), kx1 = sk_go && v_x1 && (pc_x1 == sk_pc);
    assign kx2 = sk_q && v_x2 && (pc_x2 == sk_pc);
    assign flush_br = br_x2 && cond_ok;
    assign br_fl = br_fm || (br_x2 && (pr_x2 ? (!cond_ok || (tgt_x2 != pt_x2)) : (cond_ok && !sk_det)));
    // empty pipeline and 'issue' of the previous cycle registered (takes the conjunction of the v_* off the interrupt path); the issue_q term covers the cycle in which the registered empty is still late
    always @(posedge clk) begin pipe_empty_q <= !v_xr && !v_x1 && !v_x2 && !v_x3 && !v_m && !v_w; issue_q <= issue; end
    // EI only takes effect after the following instruction: ei_cnt = 1 after the EI leaves the decoder; any other completed instruction clears it
    reg ei_cnt;
    reg serf_fq; always @(posedge clk) serf_fq <= serf_fl && !ex_take;   // the flush of this clock is a refetch (keeps the EI delay)
    always @(posedge clk) begin
        if (rst || (flush && !serf_fq)) ei_cnt <= 1'b0;
        else if (consume) ei_cnt <= (u[76:74] == 3'd1) && !irq_ent;
    end
    // irq_arm_q: slow part of the condition (pending INT, IE, EI delay) registered; the 1-clock delay is covered by flush_q / dv (INT and exception entry) and by the pipeline being empty
    always @(posedge clk) irq_arm_q <= rst ? 1'b0 : (irq_pend && ie && !ei_cnt);
    // REV50: B may hold a candidate (discarded; the issue stops while irq_arm_q). irq_enta / irq_ent: the entry already started (irq_arm_q is 1 clock late)
    assign irq_take = irq_arm_q && !flush_q && pipe_empty_q && !issue_q && !seq && !c_user && !irq_enta && !irq_ent && !serf_q;   // hold implies v_m (pipe_empty_q = 0)
    assign flush_tgt_raw = br_fm ? fzt_m : (br_x2 && !ex_take) ? (cond_ok ? tgt_x2 : pcn_x2) : (serf_fl && !ex_take) ? npc : vec;
    // PC of the next instruction (architectural) and PC saved on interrupt. In a repeated block (LDIR...) the branch to its own PC
    // leaves npc = PC of the instruction, so the interrupt between iterations resumes exactly the repeat (BC/HL/DE already updated).
    always @(posedge clk) begin
        if (rst) begin npc <= 32'd0; epc <= 32'd0; end
        else begin
            if (irq_take) epc <= npc;
            if (flush_q) npc <= flush_tgt; else if (fuse) npc <= fz_nx; else if (consume) npc <= pred_b ? ptgt_b : (dpc + {28'd0, clen});
        end
    end
    // F' (EX AF,AF' also swaps the flags; EXINI = exx+exaf together goes back to the main F). The swap travels in the pipeline (X3), in order with the flag writes.
    reg [7:0] fl2; reg sw_f;
    always @(posedge clk) begin
        if (rst) begin fl <= 8'd0; fl2 <= 8'd0; sw_f <= 1'b0; tz <= 1'b0; end
        else if (v_x3 && !hold && !br_fm) begin
            if (u_x3[46] && (!u_x3[45] || sw_f)) begin fl <= fl2; fl2 <= fl; sw_f <= u_x3[45] ? 1'b0 : ~sw_f; end
            else if (u_x3[16] && !u_x3[98]) fl <= f_new;   // u[98] (MLT/DIV): the flags come from the unit, further below
            if (md_q && mdu_done && u_m[16] && !ex_take_m) fl <= mdu_f;      // MLT/DIV: flags when the uop that triggered leaves M (hold = 0 in this clock)
            if (u_x3[86]) tz <= !nzres;
        end
        else if (!rst && md_q && mdu_done && u_m[16] && !ex_take_m) fl <= mdu_f;
    end
    // X3: second half of the ALU (the data below only crosses the stage)
    always @(posedge clk) begin
        if (rst) v_x3 <= 0;
        else if (!hold) begin
            fz_x3 <= fz_x2; fzc_x3 <= fzc_x2; fzp_x3 <= fzp_x2; fzt_x3 <= fzt_x2; fzrs_x3 <= fzrs_x2; fzrc_x3 <= fzrc_x2;
            v_x3 <= v_x2 && !flush_q && !ex_take && !(kx2 && sk_go) && !br_fm; u_x3 <= u_x2; fw_x3 <= u_x2[16] && !u_x2[98] && !u_x2[46] && !u_x2[6]; cmk_x3 <= cmk_x2; ck_x3 <= ckf(u_x2); d_x3 <= d_x2; pc_x3 <= pc_x2; addr_x3 <= addr_x2; st_x3 <= st_x2; old_x3 <= old_x2; fa_x3 <= fa_x2; fn_x3 <= fn_x2;
        end
    end

    // partial-write interlock: an in-flight uop that PARTIALLY writes a register (8/16/32 bits without zero-extension, or high byte) leaves the
    // complete value only in W; the consumer (read of A/B, or merge of the old destination) would wait for an incomplete/old value. Blocks issue while there is a
    // partial producer for the same register, and also any in-flight producer when the new uop is partial to the same destination (WAW). Registered: consecutive
    // uops are >= 4 clocks apart, so the 1-clock delay does not let a hazard through.
    function pw(input [106:0] uu); pw = uu[10] && (uu[48] || (!uu[6] && !uu[67])); endfunction   // R8032: 32-bit writes (sz 2/3) are full writes
    function wr_(input [106:0] uu); wr_ = uu[10]; endfunction
    wire new_part = pw(u);
    wire [5:0] ra_ = iA_q, rb_ = iB_q, rd_ = iD_q;
    wire hz = (v_xr && ((pw(u_xr) && (d_xr == ra_ || d_xr == rb_ || d_xr == rd_)) || (new_part && wr_(u_xr) && d_xr == rd_))) ||
              (v_x1 && ((pw(u_x1) && (d_x1 == ra_ || d_x1 == rb_ || d_x1 == rd_)) || (new_part && wr_(u_x1) && d_x1 == rd_))) ||
              (v_x2 && ((pw(u_x2) && (d_x2 == ra_ || d_x2 == rb_ || d_x2 == rd_)) || (new_part && wr_(u_x2) && d_x2 == rd_))) ||
              (v_x3 && ((pw(u_x3) && (d_x3 == ra_ || d_x3 == rb_ || d_x3 == rd_)) || (new_part && wr_(u_x3) && d_x3 == rd_))) ||
              (v_m  && ((pw(u_m)  && (d_m  == ra_ || d_m  == rb_ || d_m  == rd_)) || (new_part && wr_(u_m)  && d_m  == rd_)));
    // REV50: no W term - a consumer issued while the producer is in W reads the register file, whose read-first bypass returns the MERGED value
    // being written (regfile32/regfile32_d: wq_d = w_data); with hz registered, the issue happens 1 clock after the producer reached W.
    always @(posedge clk) hz_q <= 1'b0;   // OPT1: no partial-write interlock (merge in X3/W + forwarding of the merged value)

    // ============ M: data access ============
    reg mm_q;                    // registered m_mem (same priority/enable as v_m/u_m): takes 1 LUT level off hold and ex_take_d (c_d_ack -> hold/flush path)
    wire m_mem = mm_q;           // = v_m && (u_m[8] || u_m[9])
    reg  dreq_r;
    always @(posedge clk) begin
        if (rst) dreq_r <= 0;
        else if (m_mem && !dreq_r && !d_ack) dreq_r <= 1'b1;
        else if (d_ack) dreq_r <= 1'b0;
    end
    // Data interface with byte enables: d_addr is always aligned to 4 bytes (32-bit word), d_wdata already comes positioned in the lane and d_be
    // marks the valid bytes. An access that crosses the 4-byte word (offset + size > 4) becomes TWO transactions (beat 0: word A, beat 1: word A+4).
    // crosses the word: computed in X3 and registered with the uop (off the hold path)
    reg xing;
    wire [1:0] off_x3 = addr_x3[1:0];
    wire xing_x3 = (u_x3[6:5] == 2'd1 && off_x3 == 2'd3) || (u_x3[6] && off_x3 != 2'd0);
    reg beat; reg [31:0] rd0;
    wire [3:0] bmask = (u_m[6:5] == 2'd0) ? 4'h1 : (u_m[6:5] == 2'd1) ? 4'h3 : 4'hF;
    wire [7:0] bme = {4'h0, bmask} << addr_m[1:0];         // byte mask in the 8-byte window {word A+4, word A}
    // a single 32-bit rotator serves both beats: lane L receives byte (L - offset) mod 4; d_be selects the valid lanes
    function [31:0] rotl8(input [31:0] v, input [1:0] n);   // rotate left by n bytes: byte L of the result = byte (L - n) mod 4 of v
        reg [31:0] r1;
        begin   // 2 levels of 2:1 multiplexers (1, 2 bytes)
            r1 = n[0] ? {v[23:0], v[31:24]} : v;
            rotl8 = n[1] ? {r1[15:0], r1[31:16]} : r1;
        end
    endfunction
    wire [31:0] strot = rotl8(st_m, addr_m[1:0]);
    assign d_req   = m_mem && !dn_m;
    // REV12g: the load in X3 offers its word address to the memory system, which reads the D-cache word and tag with it in a free clock;
    // in the load's first clock in M (ds_m) a hit is then answered at once (no wait clock). Only plain memory loads that do not cross the word.
    wire ds_x3 = v_x3 && u_x3[8] && !u_x3[9] && !xing_x3 && !gov_wait;
    assign ds_req = ds_x3; assign ds_addr = {addr_x3[31:2], 2'b00};
    assign d_we    = u_m[9];
    reg [31:0] addr4_m;   // address of the next word, added in X3 and registered (no adder on the output path)
    assign d_addr  = beat ? addr4_m : {addr_m[31:2], 2'b00};
    assign d_size  = {u_m[6], u_m[5] & ~u_m[6]};          // 0 = 8, 1 = 16, 2 = 32 bits (uop size 3 is an alias of 32 bits)
    assign d_be    = beat ? bme[7:4] : bme[3:0];
    assign d_wdata = strot;
    wire [31:0] ldrot  = rotl8(d_rdata, 2'd0 - addr_m[1:0]);   // byte j = word[(j + shift) mod 4]
    wire [31:0] lomask = 32'hFFFF_FFFF >> {addr_m[1:0], 3'b000};                                              // bytes j < 4 - offset come from beat 0
    wire [31:0] ldsh   = xing ? ((ldrot & ~lomask) | (rd0 & lomask)) : ldrot;
    always @(posedge clk) begin
        if (rst) beat <= 1'b0;
        else if (m_mem && d_ack) begin
            if (xing && !beat && !d_flt) begin beat <= 1'b1; rd0 <= ldrot; end else beat <= 1'b0;
        end
    end
    reg [31:0] ldval_r;
    always @* case (u_m[6:5])
        2'd0: ldval_r = u_m[44] ? {{24{ldsh[7]}},  ldsh[7:0]}  : {24'd0, ldsh[7:0]};
        2'd1: ldval_r = u_m[44] ? {{16{ldsh[15]}}, ldsh[15:0]} : {16'd0, ldsh[15:0]};
        default: ldval_r = ldsh;
    endcase
    assign io_we = v_m && u_m[51] && !hold;
    assign io_re = v_m && u_m[50] && !hold;
    assign io_a  = addr_m[7:0];
    wire [1:0] iolane = u_m[63] ? u_m[40:39] : 2'd0;                  // byte lane (INW/OUTW/INL/OUTL: successive bytes on the same port)
    assign io_wd = (st_m >> {iolane, 3'b000});
    // ---- multiplication and division (u[98]): mul_unit / div_unit of module 03 (R8032: 32-bit datapath, sz 0/1/2 = 8/16/32 bits).
    //      uop alu field: [4] = keeps the high part of the dividend (operand A: AH for B, DE for W and L);
    //      [3] = reads an already-ready result ([1:0]: 0 low product / quotient, 1 high product / remainder, 2 product[31:16]);
    //      otherwise TRIGGERS: [1] division, [0] signed; size = sz. The uop that triggers does not write: it waits in M (hold) until the unit finishes.
    //      MLTxL: DE:AX = AX * rr (64-bit product); DIVxL: DE:AX / rr -> AX = quotient, DE = remainder.
    reg  [31:0] mdu_a, mdu_b, mdu_hi, mdu_r0, mdu_r1; reg [1:0] mdu_sz; reg mdu_sgn, mdu_isdiv, mul_go, div_go;
    reg mdu_lw; wire mul_lov; wire [31:0] mul_lo;   // REV14: low-half multiply (alu[2]: MULW/MULL/MACx): result 1 clock earlier, written by the triggering uop
    wire mul_rdy, mul_ov, div_busy, div_dn, div_err; wire [63:0] mul_p; wire [31:0] div_q, div_r;
    reg mdu_err; reg ex_ovr; reg [31:0] ex_aux, ex_epcv; reg [4:0] ex_cau; reg ex_pu;   // (declared here: used before the declaration)
    // REV12h: mini-FPU (u[106], always together with u[98]: same wait in M, same read path). Unit: ../../08_fpu/bcd/rtl/fpu_bcd.v (MSX BCD doubles,
    // 14 digits; same commands as the R8064 unit). alu field with u[106]: [4] stages an operand word ([0] = 0: dhi := A[15:0]; [0] = 1: din[63:32] := A);
    // [3] reads the result ([1:0]: 0 r0[31:0], 1 r0[63:32], 3 r1); otherwise FIRES command dI (u[26:21]) with n = B[2:0] and din = {staged word, A}.
    // The FPU instructions the mini-FPU does not have are undefined ED opcodes (cause 7 with CR14.TE = 1). R8032_NO_FPU: no unit (commands end at once).
    // REV12h: the FPU keeps state, so its uops act only when they ENTER M (in program order, never on a wrong path: a branch resolved in M kills
    // X3, an exception in M kills the instruction): staging, or firing the command (the uop then waits in M for done, fpd). Own result latches.
    reg mdu_fp, fp_go; reg [5:0] fp_op; reg [2:0] fp_n; reg [31:0] fp_dmid, fp_dlo; reg [15:0] fp_dhi; reg [15:0] mdu_r2; reg fpd; reg [63:0] fp_q0; reg [15:0] fp_q1;
    wire fp_done; wire [63:0] fp_r0; wire [15:0] fp_r1, fp_sw; wire [7:0] fp_emp;
`ifndef R8032_NO_FPU
`ifdef R8032_FPU_FAST    // 16-digit parallel unit
    fpu_bcd u_fpu(.clk(clk), .rst(rst), .go(fp_go), .fop(fp_op), .n(fp_n), .din({fp_dmid, fp_dlo}), .dhi(fp_dhi), .done(fp_done), .r0(fp_r0), .r1(fp_r1), .sw(fp_sw), .empty(fp_emp));
`else                    // REV12o: the compact unit (fpu_bcd_c, 4 digits per step) is the default
    fpu_bcd_c u_fpu(.clk(clk), .rst(rst), .go(fp_go), .fop(fp_op), .n(fp_n), .din({fp_dmid, fp_dlo}), .dhi(fp_dhi), .done(fp_done), .r0(fp_r0), .r1(fp_r1), .sw(fp_sw), .empty(fp_emp));
`endif
`else
    assign fp_done = fp_go | mdu_fp; assign fp_r0 = 64'd0; assign fp_r1 = 16'd0; assign fp_sw = 16'd0; assign fp_emp = 8'hFF;
`endif
    mul_unit u_mul(.clk(clk), .rst(rst), .in_valid(mul_go), .sz(mdu_sz), .sgn(mdu_sgn), .a(mdu_a), .b(mdu_b), .ready(mul_rdy), .out_valid(mul_ov), .prod(mul_p), .lo(mdu_lw), .lo_valid(mul_lov), .lo_prod(mul_lo));
    div_unit u_div(.clk(clk), .rst(rst), .start(div_go), .sz(mdu_sz), .sgn(mdu_sgn), .hi(mdu_hi), .lo(mdu_a), .d(mdu_b), .busy(div_busy), .done(div_dn), .q(div_q), .r(div_r), .err(div_err));
    always @(posedge clk) begin
        mul_go <= 1'b0; div_go <= 1'b0;
        if (rst) begin mdu_done <= 1'b0; mdu_fp <= 1'b0; end
        else begin
            if (!hold && !flush && v_x1 && u_x1[98] && !u_x1[106] && !kx1) begin
                if (u_x1[4]) mdu_hi <= opa_e;
                else if (!u_x1[3]) begin
                    mdu_a <= opa_e; mdu_b <= opb_e; mdu_sz <= {u_x1[6], u_x1[5] & ~u_x1[6]}; mdu_sgn <= u_x1[0]; mdu_isdiv <= u_x1[1]; mdu_lw <= u_x1[2] && !u_x1[1]; mdu_done <= 1'b0; mdu_fp <= 1'b0;
                    if (u_x1[1]) div_go <= 1'b1; else mul_go <= 1'b1;
                end
            end
            if (mdu_isdiv ? div_dn : (mul_ov || mul_lov)) begin
                mdu_done <= 1'b1; mdu_err <= mdu_isdiv && div_err;
                // divide error (zero divisor or out-of-range quotient): quotient = all ones, remainder = low part of the dividend (used only if the exception is disabled)
                mdu_r0 <= !mdu_isdiv ? (mul_lov ? mul_lo : mul_p[31:0]) : div_err ? 32'hFFFF_FFFF : div_q;
                mdu_r1 <= !mdu_isdiv ? mul_p[63:32] : div_err ? mdu_a : div_r;
            end
            if (md_q && mdu_done && !u_m[106]) mdu_done <= 1'b0;      // the uop that started it leaves M on this clock
        end
    end
    // MLT/DIV flags (written if the triggering uop has fwe): Z = zero product/quotient; C = MLT: the high half is significant (unsigned: != 0, as on the R800;
    // signed: != sign extension of the low) | DIV: error; S = sign of the result (signed forms only); PV = C in the signed forms and in division; H and N kept; X = Y = 0.
    wire [31:0] mdu_m  = (mdu_sz == 2'd0) ? 32'hFF : (mdu_sz == 2'd1) ? 32'hFFFF : 32'hFFFF_FFFF;
    wire [31:0] mdu_lo = mdu_r0 & mdu_m;
    wire [31:0] mdu_hi2 = (mdu_sz == 2'd0) ? {24'd0, mdu_r0[15:8]} : (mdu_sz == 2'd1) ? {16'd0, mdu_r0[31:16]} : mdu_r1;
    wire mdu_los = (mdu_sz == 2'd0) ? mdu_r0[7] : (mdu_sz == 2'd1) ? mdu_r0[15] : mdu_r0[31];
    wire mdu_his = (mdu_sz == 2'd0) ? mdu_r0[15] : (mdu_sz == 2'd1) ? mdu_r0[31] : mdu_r1[31];
    wire mdu_c = mdu_isdiv ? mdu_err : mdu_sgn ? (mdu_hi2 != (mdu_los ? mdu_m : 32'd0)) : (mdu_hi2 != 32'd0);
    wire mdu_z = mdu_isdiv ? (!mdu_err && mdu_lo == 32'd0) : (mdu_lo == 32'd0 && mdu_hi2 == 32'd0);
    wire mdu_s = mdu_sgn && (mdu_isdiv ? (!mdu_err && mdu_los) : mdu_his);
    wire [31:0] mdu_lo_v = mdu_r0 & mdu_m; wire mdu_lo_z = (mdu_lo_v == 32'd0);
    assign mdu_f = mdu_lw ? {mdu_los, mdu_lo_z, 1'b0, fl[4], 1'b0, 1'b0, fl[1], 1'b0} :      // REV14 low-half multiply: S, Z of the result; C = PV = 0
                   {mdu_s, mdu_z, 1'b0, fl[4], 1'b0, (mdu_sgn | mdu_isdiv) & mdu_c, fl[1], mdu_c};

    assign ex_take_m = md_q && mdu_done && mdu_err && c_te && !u_m[106];      // divide error with the exception enabled (CR14 bit 2): the instruction is aborted, cause 6
    wire [31:0] mdu_out = u_m[106] ? ((u_m[1:0] == 2'd0) ? fp_q0[31:0] : (u_m[1:0] == 2'd1) ? fp_q0[63:32] : {16'd0, fp_q1}) :
                          (u_m[1:0] == 2'd0) ? mdu_r0 : (u_m[1:0] == 2'd1) ? mdu_r1 : {16'd0, mdu_r0[31:16]};
    assign ldval = u_m[8] ? ldval_r : u_m[50] ? ({24'd0, io_rdata} << {iolane, 3'b000}) : u_m[98] ? mdu_out : res_m;
    assign hold = (m_mem && !(d_ack && (!xing || beat))) || (md_q && !(u_m[106] ? fpd : mdu_done));
    // REV6: fused branch resolved in M with F (registered): wrong prediction -> flush; the younger uop in X3 does not enter M nor write F
    reg fz_tk_m;
    always @* case (fzc_m[2:1])
        2'd0: fz_tk_m = fzc_m[0] ? fl[6] : !fl[6];
        2'd1: fz_tk_m = fzc_m[0] ? fl[0] : !fl[0];
        2'd2: fz_tk_m = fzc_m[0] ? fl[2] : !fl[2];
        default: fz_tk_m = fzc_m[0] ? fl[7] : !fl[7];
    endcase
    assign br_fm = v_m && fz_m && !hold && (fz_tk_m != fzp_m);
    wire x3_go = v_x3 && !br_fm;
    always @(posedge clk) begin
        fp_go <= 1'b0;
        if (rst) fpd <= 1'b0;
        else begin
            if (!ex_take_d && !hold && x3_go && u_x3[98] && u_x3[106]) begin
                if (u_x3[4]) begin if (u_x3[0]) fp_dmid <= fa_x3; else fp_dhi <= fa_x3[15:0]; end
                else if (!u_x3[3]) begin fp_go <= 1'b1; fp_op <= u_x3[26:21]; fp_n <= fn_x3; fp_dlo <= fa_x3; fpd <= 1'b0; end
            end
            if (fp_done) begin fpd <= 1'b1; fp_q0 <= fp_r0; fp_q1 <= fp_r1; end
            else if (md_q && u_m[106] && fpd) fpd <= 1'b0;      // the uop that fired leaves M on this clock
        end
    end
    always @(posedge clk) begin
        if (rst) begin v_m <= 0; dn_m <= 0; mm_q <= 0; md_q <= 0; ds_m <= 1'b0; end
        else if (ex_take_d) begin v_m <= 1'b0; mm_q <= 1'b0; md_q <= 1'b0; ds_m <= 1'b0; end
        else if (hold) ds_m <= 1'b0;
        else if (!hold) begin
            ds_m <= x3_go && ds_x3;
            md_q <= x3_go && u_x3[98] && !u_x3[4] && !u_x3[3];
            v_m <= x3_go; mm_q <= x3_go && (u_x3[8] || u_x3[9]);
            fz_m <= fz_x3; fzc_m <= fzc_x3; fzp_m <= fzp_x3; fzt_m <= fzt_x3; fzrs_m <= fzrs_x3; fzrc_m <= fzrc_x3; u_m <= u_x3; d_m <= d_x3; dn_m <= 1'b0;
            res_m <= x3_mrg; addr_m <= addr_x3;   // OPT4: res_m = merged ALU result, or the merged address (a store may write it back: PUSH/CALL SP)
            pc_m <= pc_x3; st_m <= st_x3; old_m <= old_x3; xing <= xing_x3; addr4_m <= {addr_x3[31:2], 2'b00} + 32'd4;
        end
    end

    // ============ W: partial write + bank ============
    wire [31:0] merged;
    // OPT1: merge of the ALU result in X3 (loads / IN / MUL-DIV results are still merged in W, their data arrives in M)
    wire [2:0] wsz_x3 = u_x3[48] ? 3'd1 : (u_x3[6:5] == 2'd0) ? 3'd0 : (u_x3[6:5] == 2'd1) ? 3'd2 : 3'd4;
    regmerge u_mrg3(.old(u_x3[67] ? 32'd0 : old_x3), .newv((u_x3[8] || u_x3[9]) ? addr_x3 : cmk_x3 ? old_x3 : x3_res), .wsz(wsz_x3), .out(x3_mrg));
    // write size and zeroing of the old value computed in M and registered (takes the adder and muxes off the W -> register file path)
    reg [2:0] wsz_w; reg [31:0] oldz_w;
    wire lw_m = u_m[8] || u_m[50] || u_m[98];   // the value is not res_m (load / IN / MUL-DIV): merged in M (OPT5)
    wire [2:0] wsz_l = u_m[48] ? 3'd1 : (u_m[6:5] == 2'd0) ? 3'd0 : (u_m[6:5] == 2'd1) ? 3'd2 : 3'd4;
    wire [31:0] m_mrg;
    regmerge u_mrgm(.old(u_m[67] ? 32'd0 : old_m), .newv(ldval), .wsz(wsz_l), .out(m_mrg));
    assign m_val = lw_m ? m_mrg : res_m;
    wire [2:0] wsz_m = 3'd4; wire [2:0] wsz_unused = u_m[48] ? 3'd1 : (u_m[6:5] == 2'd0) ? 3'd0 : (u_m[6:5] == 2'd1) ? 3'd2 : 3'd4;   // sz 2/3: full 32-bit write
    regmerge u_mrg(.old(oldz_w), .newv(res_w), .wsz(wsz_w), .out(merged));   // wsz: 0 low byte, 1 high byte, 2 16 bits, 4 32 bits; u[67] = zero-extends
    assign w_we   = v_w && u_w[10];
    assign w_addr = d_w;
    assign w_data = merged;
    always @(posedge clk) begin
        if (rst) v_w <= 0;
        else if (ex_act) begin   // injection of the exception CRs (43 cause, 44 address, 45 EPC) by stage W; the pipeline is empty
            v_w <= 1'b1; u_w <= 107'h400; d_w <= (exk == 2'd0) ? 6'd44 : (exk == 2'd1) ? 6'd43 : (exk == 2'd2) ? 6'd45 : 6'd50;   // k0: address (addr_m still holds in this clock), k1: cause, k2: EPC (ex_pcd/dpc stay stable)
            res_w <= (exk == 2'd3) ? {30'd0, ex_pu, 1'b0} :
                     ex_ovr ? ((exk == 2'd0) ? ex_aux : (exk == 2'd1) ? {27'd0, ex_cau} : ex_epcv) :
                     (exk == 2'd0) ? (ex_isd ? addr_m : ifa) : (exk == 2'd1) ? {27'd0, ex_we, ex_isd, ex_cs} : (ex_isd ? ex_pcd : dpc); wsz_w <= 3'd4; oldz_w <= 32'd0;
        end else begin
            v_w <= v_m && !hold && !ex_take_d; u_w <= u_m; d_w <= d_m; res_w <= m_val; wsz_w <= wsz_m; oldz_w <= 32'd0;
        end
    end

    // ============ translation exceptions ============
    // D: the access in M finished with d_flt (ack with data 0, write discarded by the memory): kills M/W/X3, flushes the front-end, jumps to 'vec'. EPC = PC of the instruction
    //    (pc_m, REV50); the restart executes the whole instruction again. RESTARTABLE (rev22): the uop that accesses memory is the FIRST with a visible effect: PUSH/CALL/INT entry write to [SP-2]
    //    (constant immediate immc) and only then update SP; POP/RET/LDIR/CPIR/OUTI (and IM2) read before altering registers (TMP is not visible). NOT restartable: INI/INIR/IND/INDR (the port read already happened).
    //    Fault during INT entry: IFF2 := 1 and the INT is requested again (RETN restores IFF1 and the INT is accepted again).
    // I: the fetched word faulted; the exception is taken at the instruction boundary (empty pipeline) when the candidate instruction is <= 12 bytes from the word (EPC = dpc).
    assign ex_take_d = (m_mem && d_ack && d_flt) || ex_take_m;
    wire ex_take_i = dv && !seq && ifx_q && !serf_q && !ex_act && pipe_empty_q && !issue_q && !m_mem && !ex_take_d;
    // TRAPS taken at the instruction boundary, instead of executing the candidate (the candidate in B is stable >= 2 clocks before the issue):
    //   u[102] privileged instruction in user mode (cause 7, aux 2) | illegal ED, if CR14 bit 2 = 1 (cause 7, aux 0) | u[104] SCALL (cause 5, aux = n)
    wire t_priv = u[102] && c_user, t_unimp = en_ill && c_te, t_scall = u[104];
    assign b_trap0 = t_priv || t_unimp || t_scall;
    always @(posedge clk) trap_q <= !rst && !flush && dv && !seq && !irq_ent && (t_priv || t_unimp || t_scall);
    wire ex_take_t = trap_q && b_ready && !seq && gov_go && !serf_q && !ex_act && pipe_empty_q && !issue_q && !m_mem && !md_q && !ex_take_d && !ex_take_i;
    // interrupt accepted in USER MODE: enters as an exception (cause 0, EPC = next instruction), so the handler runs in supervisor mode and returns with SYSRT
    wire irq_trap = irq_arm_q && !ex_act && !serf_q && !flush_q && pipe_empty_q && !issue_q && !seq && c_user && !ex_take_d;
    assign ex_take = ex_take_d | ex_take_i | ex_take_t | irq_trap;
    // values written to the CRs by the entry: k0 CR12 (address/auxiliary), k1 CR11 (cause), k2 CR13 (EPC), k3 CR18 (mode: {previous user, 0})
    always @(posedge clk) begin
        // REV51: full-width distance (after a predicted branch the faulting word may be far from the instructions still in A/B)
        ifd_q <= (ifa - dpc);   // fault word within -3..+12 bytes of the candidate (negative = candidate already inside the word)
        ifx_q <= ifp && (ifd_q <= 32'd12 || ifd_q >= 32'hFFFF_FFFD);
        ifda_q <= (ifa - pca);  // the same for A's instruction: B takes it even if incomplete, to raise the exception at the boundary
        ifxa_q <= ifp && av && (ifda_q <= 32'd12 || ifda_q >= 32'hFFFF_FFFD);
        if (rst) begin ex_act <= 1'b0; exk <= 2'd0; end
        else if (ex_take) begin
            ex_act <= 1'b1; exk <= 2'd0; ex_isd <= ex_take_d; ex_we <= u_m[9]; ex_cs <= ex_take_d ? d_cs : ifc; ex_pu <= c_user;
            ex_ovr <= ex_take_m || (!ex_take_d && !ex_take_i);
            ex_pcd <= pc_m;
            if (ex_take_m)                   begin ex_cau <= 5'd6; ex_aux <= 32'd0; ex_epcv <= pc_m; end
            else if (!ex_take_d && !ex_take_i && ex_take_t) begin
                ex_cau  <= t_scall && !t_priv && !t_unimp ? 5'd5 : 5'd7;
                ex_aux  <= t_priv ? 32'd2 : t_unimp ? 32'd0 : {24'd0, nf ? b4 : b3};   // REV15: SCALL n = ED 23 08 n
                ex_epcv <= (t_scall && !t_priv && !t_unimp) ? ((dpc + {28'd0, clen})) : dpc;
            end else                         begin ex_cau <= 5'd0; ex_aux <= 32'd0; ex_epcv <= npc; end
        end else if (ex_act) begin exk <= exk + 2'd1; if (exk == 2'd3) ex_act <= 1'b0; end
    end
    // CR46 = {asid[15:8], user[1], en[0]} | CR47 = root (PPN, 20 b) | CR48 = write -> TLB flush by VA | CR49 = write: b0 all, b1 by ASID ([15:8]), b2 invalidates caches
    // MODE (see PRIVILEGE_MODEL.txt): CR18 (index 50) = {previous user [1], user [0]}. Entry into any exception makes previous := current, current := supervisor
    // (already in the exception clock, so the handler fetch uses supervisor permissions); SYSRT shifts CR18 one bit to the right.
    // CR14 bit 2 = TE: enables the unimplemented / illegal instruction and divide error exceptions. CR14 bit 1 (user) is still accepted on write, for compatibility.
    reg [7:0] c_asid; reg [19:0] c_root;
    wire cw = v_w && u_w[10];
    always @(posedge clk) begin
        if (rst) begin c_en <= 1'b0; c_user <= 1'b0; c_te <= 1'b0; c_asid <= 8'd0; c_root <= 20'd0; end
        else begin
            if (cw && d_w == 6'd46) begin c_en <= res_w[0]; c_user <= res_w[1]; c_te <= res_w[2]; c_asid <= res_w[15:8]; end
            if (cw && d_w == 6'd47) c_root <= res_w[19:0];
            if (cw && d_w == 6'd50) c_user <= res_w[0];
            if (ex_take) c_user <= 1'b0;
        end
    end
    assign cr_mmu_en = c_en; assign cr_mmu_user = c_user; assign cr_asid = c_asid; assign cr_root = c_root;
    // combinational pulses in the clock in which the write is in W (res_w valid in that clock)
    assign cr_fl_va_en = cw && d_w == 6'd48; assign cr_fl_va = res_w;
    assign cr_fl_all = cw && d_w == 6'd49 && res_w[0]; assign cr_fl_asid_en = cw && d_w == 6'd49 && res_w[1]; assign cr_fl_asid = res_w[15:8]; assign cr_cinv = cw && d_w == 6'd49 && res_w[2];
    assign cinv_i = cw && d_w == 6'd29; assign cinv_d = cw && d_w == 6'd28; assign cinv_va = res_w;   // REV14
    wire [5:0] dma_dm = d_w - 6'd51;
    assign dma_cr_we = cw && d_w >= 6'd51 && d_w <= 6'd62; assign dma_cr_idx = dma_dm[3:0]; assign dma_cr_wd = res_w;

    // ============ 32-bit timer + interrupt ============
    always @(posedge clk) begin
        if (rst) begin tmr <= 0; tcmp <= 32'hFFFF_FFFF; vec <= 32'h0000_0040; ie <= 0; iff2 <= 0; im <= 2'd3; ireg <= 8'd0; irq_pend <= 0; end
        else begin
            tmr <= tmr + 32'd1;
            if (v_w && u_w[10] && d_w == 6'd40) tcmp <= res_w;
            if (v_w && u_w[10] && d_w == 6'd41) vec  <= res_w;
            if (v_w && u_w[10] && d_w == 6'd42) begin ie <= res_w[0]; iff2 <= res_w[0]; end
            if (v_w && u_w[10] && d_w == 6'd14) ireg <= res_w[7:0];       // register I (index 14 of the bank)
            // u[76:74] = misc: 1 EI | 2 DI | 3 RETN/RETI (IFF1 := IFF2) | 4,5,6 IM 0,1,2 | 7 flags de LD A,I (PV := IFF2)
            if (v_w && u_w[76:74] == 3'd1) begin ie <= 1'b1; iff2 <= 1'b1; end
            if (v_w && u_w[76:74] == 3'd2) begin ie <= 1'b0; iff2 <= 1'b0; end
            if (v_w && u_w[76:74] == 3'd3) ie <= iff2;
            if (v_w && u_w[76:74] == 3'd4) im <= 2'd0;
            if (v_w && u_w[76:74] == 3'd5) im <= 2'd1;
            if (v_w && u_w[76:74] == 3'd6) im <= 2'd2;
            if (irq_take || irq_trap) irq_pend <= 1'b0;
            else if (irq || (tmr == tcmp)) irq_pend <= 1'b1;   // INT is level-sensitive: if it stays active, it requests again as soon as IFF1 allows
            if (ex_take_d && irq_ent) irq_pend <= 1'b1;         // the INT entry was aborted by a fault: request again (it is accepted again after RETN)
            if (ex_take) begin iff2 <= (ex_take_d && irq_ent) ? 1'b1 : ie; ie <= 1'b0; end   // fault on INT entry (pushing PC/reading vector): the program had IFF1=1, RETN restores it      // exception: IFF1 saved in IFF2 (RETN restores), interrupts disabled
            if (irq_take) begin ie <= 1'b0; iff2 <= 1'b0; end   // interrupt entry disables new ones (the handler re-enables by writing CR42)
        end
    end

    // description of the candidate instruction for the governor (Z80 pages: 0 main, 1 CB, 2 ED, 3 DD, 4 FD, 5 DDCB, 6 FDCB)
    // the DD/FD prefix was already removed from the window (xy): b1 = opcode; with CB, b2 = d and b3 = opcode
    wire pfx_dd = (xy == 2'd1), pfx_fd = (xy == 2'd2);
    wire dfcb = xy_on && is_cb;
    assign gov_page = irq_ent ? 3'd7 : dfcb ? (pfx_dd ? 3'd5 : 3'd6) : is_cb ? 3'd1 : is_ed ? 3'd2 : pfx_dd ? 3'd3 : pfx_fd ? 3'd4 : 3'd0;
    assign gov_op   = irq_ent ? 8'd0 : dfcb ? b3 : (is_cb || is_ed) ? b2 : b1;
    wire io_n = (b1 == 8'hD3) || (b1 == 8'hDB);
    assign gov_port = io_n ? b2 : port_c;
    assign gov_cv   = issue && !seq;
    // NOT-TAKEN conditional branch: uses the alternate timing. u[94]: 'skip' branch (CALL cc / RET cc skip the rest of the chain when the Z80 condition is FALSE):
    // there the alternative time applies when the jump IS taken
    assign gov_alt_ev = v_x2 && u_x2[11] && (u_x2[94] ? cond_ok : !cond_ok) && !hold;
    assign gov_boundary = !v_xr && !v_x1 && !v_x2 && !v_x3 && !v_m && !v_w;   // empty pipeline
    assign gov_pc = dpc[15:0]; assign gov_len = clen;
    assign gov_dev = m_mem && d_ack; assign gov_daddr = addr_m[15:0]; assign gov_dsize = u_m[6:5]; assign gov_dwe = u_m[9];
    assign dbg_pc  = dpc_q;
    assign dbg_f   = fl;
    // observation signal (keeps the logic alive in synthesis): parity tree in 2 registered stages, so it does not become an artificial critical path
    reg [15:0] dbg_p; reg dbg_s;
    always @(posedge clk) begin
        dbg_p <= {^w_data[31:24], ^w_data[23:16], ^w_data[15:8], ^w_data[7:0], ^d_wdata[31:24], ^d_wdata[23:16], ^d_wdata[15:8], ^d_wdata[7:0],
                  ^d_addr[31:16], ^d_addr[15:0], ^i_addr[31:16], ^i_addr[15:0], ^{w_addr, w_we, i_req, d_req, d_we, d_size}, ^{tmr[31], ld_dep_q, merged[0]}, 2'b00};
        dbg_s <= ^dbg_p;
    end
    assign dbg_sig = dbg_s;
endmodule
