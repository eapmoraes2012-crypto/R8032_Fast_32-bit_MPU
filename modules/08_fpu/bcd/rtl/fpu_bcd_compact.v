// fpu_bcd_compact.v (module fpu_bcd_c) - R8032 mini-FPU, compact version (REV12j; the default since REV12o, R8032_FPU_FAST selects fpu_bcd): ST0-ST7 stack of MSX doubles (BCD, 14 digits), the four operations, compare, stack and
// sign operations, MSX load / store, status word and FSAVE / FRSTR. Same commands (fop / n / din / dhi -> r0 / r1, done pulse) as the R8064
// unit (fpu_unit.v), so the core microcode and the instruction encodings are the R8064's: a program that uses only these instructions runs
// unchanged on the R8064 (there in binary IEEE, so results may differ in the last digit). The other FPU instructions are undefined ED opcodes
// in the R8032 (cause 7 with CR14.TE = 1, for software emulation); their commands are never sent here. Model: ../ref/bcd_model.py.
//
// Register = the MSX double as loaded little-endian: byte 0 = sign << 7 | E (excess 64; 0 = zero), bytes 1..7 = d1..d14 (high nibble first);
// value = 0.d1..d14 x 10^(E-64). Results are normalized and correctly rounded to 14 digits (round half to even). One zero (0, no sign).
// INDEF = FFFFFFFFFFFFFFFF (a value with an invalid digit is indefinite). Overflow: OE + PE, +-0.99999999999999E+63; underflow: UE + PE, 0;
// x / 0: ZE, +-max; 0 / 0: IE, INDEF. An indefinite operand gives INDEF without a flag (FCOM / FCOPP: unordered, IE).
// Commands (fop[5:4] = type):
//   0  0 FADD n, 1 FSUB n, 2 FMUL n, 3 FDIV n (ST0 := ST0 op STn), 5 FCOM n (C3 C2 C0),
//      14 FADDK n, 15 FSUBK n (REV12u, R8032 only: ST0 := ST0 +- STn x 10^-k, k = din[7:0] = register A, signed (-128..127); STn's exponent is lowered by k
//      before the alignment, so it costs only an 8-bit subtractor in front of xb)
//      6 FPSDL n, 7 FPSDV n (fpsd branch, R8032 only): pseudo-division steps, repeated inside the unit, r0 = q (count of steps taken, <= 255):
//        FPSDL: while 0 < ST0 + STn x 10^-k <= 1: ST0 := that sum (ln: y x (1 + 10^-k) with n = 0)
//        FPSDV: while ST0 - STn x 10^-k >= 0: ST0 := that, STn := STn + ST0 x 10^-k (old ST0) (atan: vector (x, y) = (STn, ST0))
//        each step is an FADDK / FSUBK pass; flags (PE, C1, ...) only from the steps taken (FPSDV: from y')
//   1  5 FCOPP (compares ST0 with ST1 and pops both), 8 FLDM (push the MSX double din, normalized), 9 FSTM (r0 := ST0)
//   2  0 FLD STn, 1 FXCH n, 2 FSTP STn, 3 FCHS, 4 FABS, 5 FINIT, 8 pop, 9 FSTSW (r0 := byte for F), 10 FLD1, 11 FLDZ
//   3  0 reads the state ({empties, status word}), 1 reads the next physical register ({r1, r0} = {0, register}), 2 writes the state (din),
//      3 writes the next physical register (din, as is)  [FSAVE / FRSTR]
//
// Datapath (compact, REV12i): three 16-digit shift registers A, B, C and the quotient register Q; a 4-digit (16-bit) BCD adder. A "pass" adds
// or subtracts two registers 4 digits per clock (4 clocks), the registers rotating by 16 bits; digit shifts and rotations 1 or 4 digits per clock.
// Mantissa layout: {d1..d14, g1, g2} (d1 in bits 63:60, two guard digits); a sticky bit = a positive amount below the last digit.
//   FADD/FSUB: swap (|A| >= |B|), align B (1 digit / clock, sticky), pass, carry or normalization (rotation), rounding pass.
//   FMUL: product accumulated in C by repeated passes C += B (B right-aligned); C shifts out one digit per multiplier digit (2 guard digits +
//         sticky). REV12w: decimal Booth recoding: a multiplier digit d (+ carry c from the digit below) with e = d + c > 5 is done as 10 - e
//         passes C -= B and a carry into the next digit (at the end one more C += B); C is then a 10's complement value (|C| < 6 B < 10^15: top
//         digit 0 or 9) and shifts right with sign fill. 2.5 passes per digit instead of 4.5. FDIV: restoring, remainder ping-pong between A and C. REV12x: 2B and 5B are
//         computed first (registers B2, B5, read by chunk); each quotient digit tries 5B, 2B, 2B, B (at most 4 trials, about 3.5), and a
//         trial whose top 4 digits already show remainder < multiple (compare registered in S_DQ) is rejected without a pass.
// Latency (clocks): FADD/FSUB about 15-40, FMUL about 80-560 (avg ~270), FDIV about 200-750 (avg ~470), FCOM 4-10, others 1-2.
module fpu_bcd_c(
    input  wire        clk, rst, go,
    input  wire [5:0]  fop,
    input  wire [2:0]  n,
    input  wire [63:0] din,
    input  wire [15:0] dhi,
    output reg         done,
    output wire [63:0] r0,           // valid in the done clock (combinational: the result source selected by the command)
    output wire [15:0] r1,
    output wire [15:0] sw,
    output wire [7:0]  empty
);
    localparam [63:0] INDEF = 64'hFFFF_FFFF_FFFF_FFFF;
    reg [63:0] stk [0:7];
    reg [7:0] stn;                // stn[i] = stk[i] has an invalid digit (indefinite): one check on the write path
    integer ii; initial begin for (ii = 0; ii < 8; ii = ii + 1) stk[ii] = 64'd0; stn = 8'd0; end
    reg [2:0] top, pidx; reg [7:0] emp; reg [5:0] exc; reg sf, c3, c2, c1, c0;
    assign sw = {1'b0, c3, top, c2, c1, c0, 1'b0, sf, exc};
    assign empty = emp;

    function [55:0] mant(input [63:0] w); mant = {w[15:8], w[23:16], w[31:24], w[39:32], w[47:40], w[55:48], w[63:56]}; endfunction
    function [63:0] packw(input s, input [6:0] e, input [55:0] m);
        packw = {m[7:0], m[15:8], m[23:16], m[31:24], m[39:32], m[47:40], m[55:48], s, e};
    endfunction
    function badd(input [55:0] m);
        integer k; begin badd = 1'b0; for (k = 0; k < 14; k = k + 1) if (m[4*k+3] & (m[4*k+2] | m[4*k+1])) badd = 1'b1; end
    endfunction
    function [15:0] p6(input [15:0] x); integer k; begin for (k = 0; k < 4; k = k + 1) p6[4*k +: 4] = x[4*k +: 4] + 4'd6; end endfunction
    function [3:0] clz(input [63:0] x);     // leading zero digits (0..15; 15 also for zero)
        integer k; reg f; begin clz = 4'd15; f = 1'b0; for (k = 15; k >= 0; k = k - 1) if (!f && x[4*k +: 4] != 4'd0) begin clz = 15 - k; f = 1'b1; end end
    endfunction

    task under; begin exc[0] <= 1'b1; sf <= 1'b1; c1 <= 1'b0; end endtask
    reg [63:0] wd; reg [2:0] wi; reg we;
    always @(posedge clk) if (we) begin stk[wi] <= wd; stn[wi] <= badd(mant(wd)); end

    wire [1:0] kind = fop[5:4]; wire [3:0] code = fop[3:0];
    wire arith = (code <= 4'd3) || (code >= 4'd14);
    wire kadj = (kind == 2'd0) && (code[3:1] == 3'b111 || code[3:1] == 3'b011);   // STn scaled by 10^-k       // writes ST0 (FADDK / FSUBK = codes 14 / 15)
    wire [2:0] nn = (kind == 2'd1 || kind == 2'd3) ? 3'd1 : n;
    wire [2:0] ib = top + nn, im1 = top - 3'd1;
    wire ea = emp[top], eb = emp[ib], full = !emp[im1];
    wire [2:0] ia = (kind == 2'd3) ? pidx : top;
    wire fps = (kind == 2'd0) && (code[3:1] == 3'b011);   // FPSDL / FPSDV
    reg rego, ph; reg [7:0] qn;                            // internal re-issue of the command, FPSDV phase 1 (x'), step count
    wire gx = go | rego;
    wire vph1 = (kind == 2'd0) && (code == 4'd7) && (go | ph);   // FPSDV phase 1: operands swapped (x' = STn + ST0 x 10^-k)
    wire [2:0] ra_i = vph1 ? ib : ia, rb_i = vph1 ? top : ib;
    wire [63:0] ra = stk[ra_i], rb = stk[rb_i];
    wire na = stn[ra_i], nb = stn[rb_i];

    // ---- state ----
    localparam S_IDLE = 5'd0, S_X2 = 5'd1, S_NA = 5'd2, S_NB = 5'd3, S_DISP = 5'd4, S_ROT = 5'd5, S_PASS = 5'd6,
               S_SWP = 5'd8, S_AL = 5'd9, S_ADD1 = 5'd10, S_NRM = 5'd11, S_RND = 5'd12, S_RND1 = 5'd13, S_PACK = 5'd14, S_CMP1 = 5'd15,
               S_MUL = 5'd16, S_MF1 = 5'd18, S_DIV = 5'd19, S_DIV1 = 5'd20, S_DFIN = 5'd21, S_N1 = 5'd23, S_MC = 5'd27,
               S_LP = 5'd24, S_LQ = 5'd25, S_X3 = 5'd26,     // FPSD: next step, FPSDV phase 1 -> 2 (Q := x'), FPSDV write of x'
               S_M0 = 5'd28, S_M1 = 5'd29, S_M2 = 5'd30, S_M3 = 5'd31, S_M4 = 5'd17, S_DQ = 5'd22;   // FDIV: C = B, 2B (-> B2), 4B, 5B (-> B5)
    reg [4:0] st, ret;
    reg [3:0] op; reg popk;
    reg sa, sb, za, zb; reg signed [9:0] xa, xb, re; reg rs;
    reg [63:0] A, B, C, Q;
    reg [1:0] r0s; reg pinc;      // r0 source: 0 zero, 1 {empties, status word}, 2 the register read (ST0 / FSAVE), 3 FSTSW byte
    assign r0 = (r0s == 2'd1) ? {40'd0, emp, sw} : (r0s == 2'd2) ? ra : (r0s == 2'd3) ? {56'd0, 1'b0, c3, 3'b000, c2, 1'b0, c0} : {56'd0, qn};
    assign r1 = 16'd0;
    reg stkb, cy, zr, rr, up, rinx; // sticky, pass carry, pass result zero, remainder in C (divide), round up, inexact
    reg [3:0] nzp;                // highest non-zero digit of the pass result
    reg msub, bc;                 // FMUL (Booth): passes of the current digit subtract; carry into the next digit
    reg [63:0] B2, B5;            // FDIV: 2B and 5B (REV12x)
    reg [1:0] ym, ms;             // pass Y from B2 (1) / B5 (2); FDIV trial: 0 5B, 1 2B, 2 2B again, 3 B
    function [5:0] rec(input [3:0] d, input c);   // {sub, carry, passes}
        reg [4:0] e; begin e = {1'b0, d} + {4'd0, c}; rec = (e > 5'd5) ? {1'b1, 1'b1, 4'd10 - e[3:0]} : {1'b0, 1'b0, e[3:0]}; end
    endfunction
    reg [4:0] cnt, rn; reg [1:0] rreg; reg [1:0] pc; reg [3:0] qd, gA, gB;
    reg [1:0] px, py; reg psub, pdA;   // pass: X (0 A, 1 C, 2 zero), Y (0 B, 1 zero, 2 Q, 3 rounding), subtract, destination A (else C)

    // ---- the 4-digit adder ----
    wire [15:0] xs = (px == 2'd0) ? A[15:0] : (px == 2'd1) ? C[15:0] : 16'd0;
    wire [15:0] yraw = (ym == 2'd1) ? B2[16*pc +: 16] : (ym == 2'd2) ? B5[16*pc +: 16] :
                       (py == 2'd0) ? B[15:0] : (py == 2'd2) ? Q[15:0] : (py == 2'd3 && pc == 2'd0) ? 16'h0100 : 16'd0;
    wire [15:0] y6 = psub ? ~yraw : p6(yraw);
    wire [16:0] at = {1'b0, xs} + {1'b0, y6} + {16'd0, cy};
    wire [16:0] cv = {1'b0, xs ^ y6} ^ at;
    reg [15:0] s4; integer kk;
    always @(*) for (kk = 0; kk < 4; kk = kk + 1) s4[4*kk +: 4] = cv[4*kk+4] ? at[4*kk +: 4] : (at[4*kk +: 4] - 4'd6);
    wire [1:0] s4hi = (s4[15:12] != 0) ? 2'd3 : (s4[11:8] != 0) ? 2'd2 : (s4[7:4] != 0) ? 2'd1 : 2'd0;

    wire signed [9:0] dx = xa - xb;
    wire [63:0] rmd = rr ? C : A;          // divide remainder
    // FDIV trial (REV12x): multiple 5B / 2B / B, quick reject on the top 4 digits, digit decision and the new quotient digit
    wire [63:0] dvm = (ms == 2'd0) ? B5 : (ms == 2'd3) ? B : B2;
    wire [3:0] dmv = (ms == 2'd0) ? 4'd5 : (ms == 2'd3) ? 4'd1 : 4'd2;
    reg dlt;                                                               // top 4 digits: remainder < multiple (registered in S_DQ)
    wire dqr = (st == S_DIV) && dlt;                                       // quick reject: no pass
    wire ddec = dqr || (st == S_DIV1);                                     // trial decided
    wire dacc = (st == S_DIV1) && cy;                                      // accepted (no borrow)
    wire [3:0] dqn = qd + (dacc ? dmv : 4'd0);
    wire ddone = ddec && (ms == 2'd3 || (ms == 2'd2 && dacc));            // digit complete (2B twice: r = 4, no B trial)
    wire al_go = (dx != 10'sd0) && !(dx > 10'sd16 && B == 64'd0);
    wire [3:0] clza = clz(A), clzb = clz(B);
    // packing of the rounded result
    wire signed [9:0] pke = (up && cy) ? re + 10'sd1 : re;
    wire [55:0] pkm = (up && cy) ? {4'd1, 52'd0} : C[63:8];
    wire pk_zero = (C[63:8] == 56'd0) && !(up && cy);
    wire pk_ovf = (pke + 10'sd64 > 10'sd127), pk_unf = (pke + 10'sd64 < 10'sd1);
    wire fp_le1 = !pk_zero && !pk_ovf && !pk_unf && !rs && (pke <= 10'sd0 || (pke == 10'sd1 && pkm == {4'd1, 52'd0}));   // 0 < result <= 1
    wire fp_ge0 = pk_zero || pk_unf || !rs;                                                                           // result >= 0

    // ---- datapath controls (combinational): each register holds, loads, shifts right 4 bits (inserting a digit) or 16 bits (inserting a chunk) ----
    localparam R_HOLD = 3'd0, R_LOAD = 3'd1, R_SH4 = 3'd2, R_SH16 = 3'd3, R_CLR = 3'd4, R_LOW = 3'd5, R_SHL4 = 3'd6, R_WD = 3'd7;
    localparam W_RA = 4'd0, W_RB = 4'd1, W_DIN = 4'd2, W_Q = 4'd3, W_PK = 4'd4, W_ZERO = 4'd5, W_INDEF = 4'd6, W_ONE = 4'd7, W_MAX = 4'd8, W_NONE = 4'd15;
    reg [2:0] aop, bop, cop, qop; reg [3:0] a4, b4, c4; reg [15:0] a16, b16, c16; reg ald;   // ald: A loads from din (FLDM)
    reg [3:0] wsel; reg wsg; reg [1:0] wb7;
    wire ra_plain = na || ra[6:0] == 7'd0 || mant(ra) == 56'd0;
    always @(*) begin
        aop = R_HOLD; bop = R_HOLD; cop = R_HOLD; qop = R_HOLD; ald = 1'b0;
        a4 = A[3:0]; b4 = B[3:0]; c4 = C[3:0]; a16 = A[15:0]; b16 = B[15:0]; c16 = C[15:0];
        wsel = W_NONE; wsg = 1'b0; wb7 = 2'd0;
        case (st)
        S_IDLE: if (gx) begin
            aop = R_LOAD; bop = R_LOAD; ald = (kind == 2'd1 && code == 4'd8);
            if (kind == 2'd2 && code == 4'd1) qop = R_LOAD;
            case (kind)
            2'd3: if (code[1:0] == 2'd3) wsel = W_DIN;
            2'd2: case (code)
                      4'd0: wsel = (full || eb) ? W_INDEF : W_RB;
                      4'd1: wsel = eb ? W_INDEF : W_RB;
                      4'd2: wsel = ea ? W_INDEF : W_RA;
                      4'd3, 4'd4: begin wsel = ea ? W_INDEF : W_RA; wb7 = ra_plain ? 2'd0 : (code == 4'd3) ? 2'd1 : 2'd2; end
                      4'd10, 4'd11: wsel = full ? W_INDEF : (code == 4'd10) ? W_ONE : W_ZERO;
                      default: ;
                  endcase
            2'd1: if (code == 4'd8 && (full || badd(mant(din)))) wsel = W_INDEF;
            default: if ((ea || eb) ? arith : ((na || nb) && code != 4'd5 && !fps)) wsel = W_INDEF;
            endcase
        end
        S_X2: wsel = W_Q;
        S_ROT: if (rn != 5'd0) case (rreg)
                   2'd0: aop = (rn >= 5'd4) ? R_SH16 : R_SH4;
                   2'd1: bop = (rn >= 5'd4) ? R_SH16 : R_SH4;
                   default: cop = (rn >= 5'd4) ? R_SH16 : R_SH4;
               endcase
        S_PASS: begin
            if (px == 2'd0) aop = R_SH16;
            if (py == 2'd0) bop = R_SH16;
            if (py == 2'd2) qop = R_SH16;
            if (pdA) begin aop = R_SH16; a16 = s4; if (px == 2'd1) cop = R_SH16; end
            else begin cop = R_SH16; c16 = s4; end
        end
        S_SWP: begin aop = R_SH16; a16 = B[15:0]; bop = R_SH16; b16 = A[15:0]; end
        S_AL: if (al_go) begin bop = R_SH4; b4 = 4'd0; end
        S_ADD1: if (!psub && cy) begin cop = R_SH4; c4 = 4'd1; end
                else if (psub && cy && zr && !stkb) cop = R_CLR;
        S_DISP: begin
            if (op == 4'd2 || (op == 4'd3 && za && !zb)) cop = R_CLR;
            if (op == 4'd3) qop = R_CLR;
            if (op == 4'd3 && zb) begin wsel = za ? W_INDEF : W_MAX; wsg = sa ^ sb; end
        end
        S_MUL: if (qd == 4'd0) begin cop = R_SH4; c4 = (C[63:60] == 4'd9) ? 4'd9 : 4'd0; aop = R_SH4; a4 = 4'd0; end   // sign fill (Booth)
        S_MF1: cop = R_LOW;
        S_DIV, S_DIV1: if (ddone) qop = R_SHL4;
        S_PACK: begin wsel = pk_zero ? W_ZERO : pk_ovf ? W_MAX : pk_unf ? W_ZERO : W_PK; wsg = rs; end
        S_LQ: qop = R_WD;
        S_X3: wsel = W_Q;
        default: ;
        endcase
    end
    wire [63:0] lda = ald ? din : ra;
    always @(posedge clk) begin
        case (aop)
            R_LOAD: A <= ((lda[6:0] == 7'd0) || (mant(lda) == 56'd0)) ? 64'd0 : {mant(lda), 8'd0};
            R_SH4:  A <= {a4, A[63:4]};
            R_SH16: A <= {a16, A[63:16]};
            default: ;
        endcase
        case (bop)
            R_LOAD: B <= ((rb[6:0] == 7'd0) || (mant(rb) == 56'd0)) ? 64'd0 : {mant(rb), 8'd0};
            R_SH4:  B <= {b4, B[63:4]};
            R_SH16: B <= {b16, B[63:16]};
            default: ;
        endcase
        case (cop)
            R_SH4:  C <= {c4, C[63:4]};
            R_SH16: C <= {c16, C[63:16]};
            R_CLR:  C <= 64'd0;
            R_LOW:  C[7:0] <= {gA, gB};
            default: ;
        endcase
        case (qop)
            R_LOAD: Q <= ea ? INDEF : ra;
            R_SH16: Q <= {Q[15:0], Q[63:16]};
            R_CLR:  Q <= 64'd0;
            R_SHL4: Q <= {Q[59:0], dqn};
            R_WD:   Q <= wd;
            default: ;
        endcase
        if (wsel != W_NONE)
            case (wsel)
                W_RA:  wd <= {ra[63:8], (wb7 == 2'd1) ? !ra[7] : (wb7 == 2'd2) ? 1'b0 : ra[7], ra[6:0]};
                W_RB:  wd <= rb;
                W_DIN: wd <= din;
                W_Q:   wd <= Q;
                W_PK:  wd <= packw(wsg, pke[6:0] + 7'd64, pkm);
                W_ONE: wd <= 64'h0000_0000_0000_1041;
                W_MAX: wd <= packw(wsg, 7'd127, {14{4'h9}});
                W_INDEF: wd <= INDEF;
                default: wd <= 64'd0;
            endcase
    end

    always @(posedge clk) begin
        we <= 1'b0; done <= 1'b0; rego <= 1'b0;
        if (rst) begin top <= 3'd0; emp <= 8'hFF; exc <= 6'd0; sf <= 1'b0; {c3, c2, c1, c0} <= 4'd0; pidx <= 3'd0; st <= S_IDLE; r0s <= 2'd0; pinc <= 1'b0; ym <= 2'd0; ms <= 2'd0; end
        else begin
        if (pinc) begin pidx <= pidx + 3'd1; pinc <= 1'b0; end      // FSAVE read: pidx moves after the done clock
        case (st)
        S_IDLE: if (gx) begin
            if (go) begin qn <= 8'd0; ph <= 1'b1; end
            r0s <= 2'd0; popk <= 1'b0; stkb <= 1'b0;
            sa <= ra[7]; xa <= {3'd0, ra[6:0]} - 10'sd64; za <= (ra[6:0] == 7'd0) || (mant(ra) == 56'd0);
            sb <= rb[7]; xb <= {3'd0, rb[6:0]} - 10'sd64 - (kadj ? {{2{din[7]}}, din[7:0]} : 10'd0);
            zb <= (rb[6:0] == 7'd0) || (mant(rb) == 56'd0);
            case (kind)
            2'd3: begin
                done <= 1'b1;
                case (code[1:0])
                    2'd0: begin r0s <= 2'd1; pidx <= 3'd0; end
                    2'd1: begin r0s <= 2'd2; pinc <= 1'b1; end
                    2'd2: begin c3 <= din[14]; top <= din[13:11]; c2 <= din[10]; c1 <= din[9]; c0 <= din[8]; sf <= din[6]; exc <= din[5:0];
                                emp <= din[23:16]; pidx <= 3'd0; end
                    2'd3: begin we <= 1'b1; wi <= pidx; pidx <= pidx + 3'd1; end
                endcase
            end
            2'd2: begin
                done <= 1'b1;
                case (code)
                    4'd0: begin c1 <= 1'b0; if (eb) under; we <= 1'b1; wi <= im1; top <= im1; emp[im1] <= 1'b0;
                                if (full) begin exc[0] <= 1'b1; sf <= 1'b1; c1 <= 1'b1; end end
                    4'd1: begin c1 <= 1'b0; if (ea || eb) under; we <= 1'b1; wi <= top; emp[top] <= 1'b0; done <= 1'b0; st <= S_X2; end
                    4'd2: begin c1 <= 1'b0; if (ea) under; we <= 1'b1; wi <= ib; emp[ib] <= 1'b0; emp[top] <= 1'b1; top <= top + 3'd1; end
                    4'd3, 4'd4: begin c1 <= 1'b0; if (ea) under; we <= 1'b1; wi <= top; emp[top] <= 1'b0; end
                    4'd5: begin top <= 3'd0; emp <= 8'hFF; exc <= 6'd0; sf <= 1'b0; {c3, c2, c1, c0} <= 4'd0; pidx <= 3'd0; end
                    4'd8: begin emp[top] <= 1'b1; top <= top + 3'd1; end
                    4'd9: r0s <= 2'd3;
                    4'd10, 4'd11: begin c1 <= 1'b0; we <= 1'b1; wi <= im1; top <= im1; emp[im1] <= 1'b0;
                                if (full) begin exc[0] <= 1'b1; sf <= 1'b1; c1 <= 1'b1; end end
                    default: ;
                endcase
            end
            2'd1: if (code == 4'd9) begin            // FSTM
                done <= 1'b1; c1 <= 1'b0;
                if (ea) begin exc[0] <= 1'b1; sf <= 1'b1; end
                else if (na) exc[0] <= 1'b1;
                else r0s <= 2'd2;
            end else if (code == 4'd8) begin         // FLDM
                c1 <= 1'b0; op <= 4'd8;
                sa <= din[7]; xa <= {3'd0, din[6:0]} - 10'sd64; za <= (din[6:0] == 7'd0) || (mant(din) == 56'd0); zb <= 1'b1;
                if (full) begin done <= 1'b1; we <= 1'b1; wi <= im1; top <= im1; emp[im1] <= 1'b0; exc[0] <= 1'b1; sf <= 1'b1; c1 <= 1'b1; end
                else if (badd(mant(din))) begin done <= 1'b1; exc[0] <= 1'b1; we <= 1'b1; wi <= im1; top <= im1; emp[im1] <= 1'b0; end
                else st <= S_NA;
            end else begin                           // FCOPP
                popk <= 1'b1; op <= 4'd5;
                if (ea || eb) begin under; c3 <= 1'b1; c2 <= 1'b1; c0 <= 1'b1; done <= 1'b1; emp[top] <= 1'b1; emp[top + 3'd1] <= 1'b1; top <= top + 3'd2; end
                else if (na || nb) begin exc[0] <= 1'b1; c1 <= 1'b0; c3 <= 1'b1; c2 <= 1'b1; c0 <= 1'b1; done <= 1'b1;
                                       emp[top] <= 1'b1; emp[top + 3'd1] <= 1'b1; top <= top + 3'd2; end
                else st <= S_NA;
            end
            2'd0: begin
                op <= (code[3:1] == 3'b111) ? {3'd0, code[0]} : fps ? {3'd0, code[0] & !vph1} : code;   // FADDK / FSUBK / FPSD run as FADD / FSUB
                if (ea || eb) begin
                    under; done <= 1'b1;
                    if (arith) begin we <= 1'b1; wi <= top; emp[top] <= 1'b0; end
                    if (code == 4'd5) begin c3 <= 1'b1; c2 <= 1'b1; c0 <= 1'b1; end
                end else if (na || nb) begin
                    done <= 1'b1; c1 <= 1'b0;
                    if (code == 4'd5) begin exc[0] <= 1'b1; c3 <= 1'b1; c2 <= 1'b1; c0 <= 1'b1; end
                    else if (fps) exc[0] <= 1'b1;
                    else begin we <= 1'b1; wi <= top; end
                end else st <= S_NA;
            end
            endcase
        end
        S_X2: begin we <= 1'b1; wi <= ib; emp[ib] <= 1'b0; done <= 1'b1; st <= S_IDLE; end
        S_ROT: if (rn == 5'd0) st <= ret; else rn <= (rn >= 5'd4) ? rn - 5'd4 : rn - 5'd1;
        S_PASS: begin
            cy <= at[16];
            if (s4 != 16'd0) begin zr <= 1'b0; nzp <= {pc, s4hi}; end
            pc <= pc + 2'd1;
            if (pc == 2'd3) st <= ret;
        end
        S_NA: if (!za && A[63:60] == 4'd0) begin rreg <= 2'd0; rn <= 5'd16 - {1'b0, clza}; xa <= xa - $signed({6'd0, clza}); ret <= S_NB; st <= S_ROT; end
              else st <= S_NB;
        S_NB: if (!zb && B[63:60] == 4'd0) begin rreg <= 2'd1; rn <= 5'd16 - {1'b0, clzb}; xb <= xb - $signed({6'd0, clzb}); ret <= S_DISP; st <= S_ROT; end
              else st <= S_DISP;
        S_DISP: begin
            pc <= 2'd0; zr <= 1'b1; nzp <= 4'd0; cy <= 1'b0; psub <= 1'b0; pdA <= 1'b0;
            case (op)
            4'd5: begin
                c1 <= 1'b0; c2 <= 1'b0;
                if (za || zb || sa != sb || xa != xb) begin
                    done <= 1'b1; st <= S_IDLE;
                    if (za && zb) begin c3 <= 1'b1; c0 <= 1'b0; end
                    else if (za) begin c3 <= 1'b0; c0 <= !sb; end
                    else if (zb) begin c3 <= 1'b0; c0 <= sa; end
                    else if (sa != sb) begin c3 <= 1'b0; c0 <= sa; end
                    else begin c3 <= 1'b0; c0 <= (xb > xa) ^ sa; end
                    if (popk) begin emp[top] <= 1'b1; emp[top + 3'd1] <= 1'b1; top <= top + 3'd2; end
                end else begin px <= 2'd0; py <= 2'd0; psub <= 1'b1; cy <= 1'b1; ret <= S_CMP1; st <= S_PASS; end
            end
            4'd8: begin rs <= sa; re <= xa; px <= 2'd0; py <= 2'd1; ret <= S_RND; st <= S_PASS; end
            4'd0, 4'd1: begin
                sb <= sb ^ op[0];
                if (za) begin rs <= sb ^ op[0]; re <= xb; px <= 2'd2; py <= 2'd0; ret <= S_RND; st <= S_PASS; end
                else if (zb) begin rs <= sa; re <= xa; px <= 2'd0; py <= 2'd1; ret <= S_RND; st <= S_PASS; end
                else if (xb > xa) begin cnt <= 5'd0; st <= S_SWP; end
                else st <= S_AL;
            end
            4'd2: begin
                if (za || zb) st <= S_RND;
                else begin rs <= sa ^ sb; re <= xa + xb; gA <= 4'd0; gB <= 4'd0; {msub, bc, qd} <= rec(A[11:8], 1'b0); cnt <= 5'd14;
                           rreg <= 2'd1; rn <= 5'd2; ret <= S_MUL; st <= S_ROT; end
            end
            default: begin
                if (zb) begin
                    done <= 1'b1; st <= S_IDLE; c1 <= 1'b0; we <= 1'b1; wi <= top;
                    if (za) exc[0] <= 1'b1; else exc[2] <= 1'b1;
                end else if (za) st <= S_RND;
                else begin qd <= 4'd0; cnt <= 5'd16; rr <= 1'b0; rs <= sa ^ sb; re <= xa - xb + 10'sd1;
                           rreg <= 2'd0; rn <= 5'd2; ret <= S_N1; st <= S_ROT; end
            end
            endcase
        end
        S_CMP1: begin
            done <= 1'b1; st <= S_IDLE;
            if (zr) begin c3 <= 1'b1; c0 <= 1'b0; end else begin c3 <= 1'b0; c0 <= !cy ^ sa; end
            if (popk) begin emp[top] <= 1'b1; emp[top + 3'd1] <= 1'b1; top <= top + 3'd2; end
        end
        S_SWP: begin cnt <= cnt + 5'd1; if (cnt == 5'd3) begin xa <= xb; xb <= xa; sa <= sb; sb <= sa; st <= S_AL; end end
        S_AL: if (al_go) begin stkb <= stkb | (B[3:0] != 4'd0); xb <= xb + 10'sd1; end
              else begin
                  rs <= sa; re <= xa; px <= 2'd0; py <= 2'd0; pc <= 2'd0; zr <= 1'b1; nzp <= 4'd0; pdA <= 1'b0;
                  if (sa == sb) begin psub <= 1'b0; cy <= 1'b0; end else begin psub <= 1'b1; cy <= !stkb; end
                  ret <= S_ADD1; st <= S_PASS;
              end
        S_ADD1: begin
            if (!psub) begin
                if (cy) begin stkb <= stkb | (C[3:0] != 4'd0); re <= re + 10'sd1; end
                st <= S_RND;
            end else if (!cy) begin cnt <= 5'd0; st <= S_SWP; end
            else if (zr && !stkb) st <= S_RND;
            else if (nzp == 4'd15) st <= S_RND;
            else begin rreg <= 2'd2; rn <= {1'b0, nzp} + 5'd1; re <= re - $signed({6'd0, 4'd15 - nzp}); ret <= S_RND; st <= S_ROT; end
        end
        S_MUL: if (qd != 4'd0) begin px <= 2'd1; py <= 2'd0; psub <= msub; pdA <= 1'b0; cy <= msub; pc <= 2'd0; qd <= qd - 4'd1; ret <= S_MUL; st <= S_PASS; end
               else begin
                   stkb <= stkb | (gB != 4'd0); gB <= gA; gA <= C[3:0];
                   cnt <= cnt - 5'd1;
                   if (cnt == 5'd1) begin
                       if (bc) begin px <= 2'd1; py <= 2'd0; psub <= 1'b0; pdA <= 1'b0; cy <= 1'b0; pc <= 2'd0; ret <= S_MC; st <= S_PASS; end   // carry out of d1: C += B
                       else begin rreg <= 2'd2; rn <= 5'd14; ret <= S_MF1; st <= S_ROT; end
                   end else {msub, bc, qd} <= rec(A[15:12], bc);
               end
        S_MC: begin rreg <= 2'd2; rn <= 5'd14; ret <= S_MF1; st <= S_ROT; end
        S_MF1: st <= S_NRM;
        S_NRM: if (C[63:60] == 4'd0) begin rreg <= 2'd2; rn <= 5'd15; re <= re - 10'sd1; ret <= S_RND; st <= S_ROT; end
               else st <= S_RND;
        S_N1: begin rreg <= 2'd1; rn <= 5'd2; ret <= S_M0; st <= S_ROT; end
        // multiples of the divisor in C: B (zero + B), 2B (-> B2), 4B (C + B2), 5B (C + B, -> B5)
        S_M0: begin px <= 2'd2; py <= 2'd0; ym <= 2'd0; psub <= 1'b0; pdA <= 1'b0; cy <= 1'b0; pc <= 2'd0; ret <= S_M1; st <= S_PASS; end
        S_M1: begin px <= 2'd1; py <= 2'd0; cy <= 1'b0; pc <= 2'd0; ret <= S_M2; st <= S_PASS; end
        S_M2: begin B2 <= C; px <= 2'd1; py <= 2'd1; ym <= 2'd1; cy <= 1'b0; pc <= 2'd0; ret <= S_M3; st <= S_PASS; end
        S_M3: begin px <= 2'd1; py <= 2'd0; ym <= 2'd0; cy <= 1'b0; pc <= 2'd0; ret <= S_M4; st <= S_PASS; end
        S_M4: begin B5 <= C; ms <= 2'd0; st <= S_DQ; end
        S_DQ: begin dlt <= (rmd[63:48] < dvm[63:48]); st <= S_DIV; end
        S_DIV, S_DIV1: if (ddec) begin
                    if (dacc) rr <= !rr;
                    if (ddone) begin
                        qd <= 4'd0; ms <= 2'd0; cnt <= cnt - 5'd1;
                        if (cnt == 5'd1) st <= S_DFIN;
                        else begin rreg <= (dacc ? !rr : rr) ? 2'd2 : 2'd0; rn <= 5'd15; ret <= S_DQ; st <= S_ROT; end
                    end else begin
                        qd <= dqn; ms <= (ms == 2'd0) ? 2'd1 : (ms == 2'd1 && dacc) ? 2'd2 : 2'd3; st <= S_DQ;
                    end
                end else begin                                   // S_DIV: trial pass R - multiple into the other register
                    px <= rr ? 2'd1 : 2'd0; py <= (ms == 2'd3) ? 2'd0 : 2'd1; ym <= (ms == 2'd0) ? 2'd2 : (ms == 2'd3) ? 2'd0 : 2'd1;
                    psub <= 1'b1; pdA <= rr; cy <= 1'b1; pc <= 2'd0; ret <= S_DIV1; st <= S_PASS;
                end
        S_DFIN: begin ym <= 2'd0; stkb <= (rmd != 64'd0); px <= 2'd2; py <= 2'd2; psub <= 1'b0; pdA <= 1'b0; cy <= 1'b0; pc <= 2'd0; ret <= S_NRM; st <= S_PASS; end
        S_RND: begin
            up <= (C[7:4] > 4'd5) || (C[7:4] == 4'd5 && (C[3:0] != 4'd0 || stkb || C[8]));
            rinx <= (C[7:0] != 8'd0) || stkb;
            st <= S_RND1;
        end
        S_RND1: if (up) begin px <= 2'd1; py <= 2'd3; psub <= 1'b0; pdA <= 1'b0; cy <= 1'b0; pc <= 2'd0; ret <= S_PACK; st <= S_PASS; end
                else begin cy <= 1'b0; st <= S_PACK; end
        S_PACK: if (fps) begin
            if (code == 4'd7 && ph) begin ph <= 1'b0; st <= S_LQ; end            // FPSDV: x' computed (into Q next clock), now y'
            else if (code == 4'd6 ? fp_le1 : fp_ge0) begin                       // step taken: write ST0 (FPSDV: then STn := x')
                we <= 1'b1; wi <= top; qn <= qn + 8'd1;
                c1 <= (!pk_zero && !pk_ovf && !pk_unf) ? up : 1'b0;
                if (!pk_zero) begin
                    if (pk_ovf) begin exc[3] <= 1'b1; exc[5] <= 1'b1; end
                    else if (pk_unf) begin exc[4] <= 1'b1; exc[5] <= 1'b1; end
                    else if (rinx) exc[5] <= 1'b1;
                end
                if (code == 4'd7) st <= S_X3;
                else if (qn == 8'd254) begin done <= 1'b1; st <= S_IDLE; end
                else st <= S_LP;
            end else begin done <= 1'b1; st <= S_IDLE; end
        end else begin
            done <= 1'b1; st <= S_IDLE; c1 <= 1'b0;
            if (op == 4'd8) begin we <= 1'b1; wi <= im1; top <= im1; emp[im1] <= 1'b0; end
            else begin we <= 1'b1; wi <= top; end
            if (!pk_zero) begin
                if (pk_ovf) begin exc[3] <= 1'b1; exc[5] <= 1'b1; end
                else if (pk_unf) begin exc[4] <= 1'b1; exc[5] <= 1'b1; end
                else begin c1 <= up; if (rinx) exc[5] <= 1'b1; end
            end
        end
        S_LP: begin rego <= 1'b1; st <= S_IDLE; end
        S_LQ: begin rego <= 1'b1; st <= S_IDLE; end
        S_X3: begin we <= 1'b1; wi <= ib; ph <= 1'b1;
                    if (qn == 8'd255) begin done <= 1'b1; st <= S_IDLE; end else st <= S_LP; end
        default: st <= S_IDLE;
        endcase
        end
    end
endmodule
