// fpu_bcd_trans.v (module fpu_bcd_t) - R8032 mini-FPU, compact version WITH FLN / FATN (REV12r; selected by R8032_FPU_TRANS, since REV12s
// it is not the default: ~1.600 LUT more than fpu_bcd_compact.v and the self-test no longer fits the GW2AR-18 with it): ST0-ST7 stack of MSX doubles (BCD, 14 digits), the four operations, compare, stack and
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
//   0  0 FADD n, 1 FSUB n, 2 FMUL n, 3 FDIV n (ST0 := ST0 op STn), 5 FCOM n (C3 C2 C0)
//   1  5 FCOPP (compares ST0 with ST1 and pops both), 8 FLDM (push the MSX double din, normalized), 9 FSTM (r0 := ST0)
//   2  0 FLD STn, 1 FXCH n, 2 FSTP STn, 3 FCHS, 4 FABS, 5 FINIT, 8 pop, 9 FSTSW (r0 := byte for F), 10 FLD1, 11 FLDZ
//   3  0 reads the state ({empties, status word}), 1 reads the next physical register ({r1, r0} = {0, register}), 2 writes the state (din),
//      3 writes the next physical register (din, as is)  [FSAVE / FRSTR]
//
// Datapath (compact, REV12i): three 16-digit shift registers A, B, C and the quotient register Q; a 4-digit (16-bit) BCD adder. A "pass" adds
// or subtracts two registers 4 digits per clock (4 clocks), the registers rotating by 16 bits; digit shifts and rotations 1 or 4 digits per clock.
// Mantissa layout: {d1..d14, g1, g2} (d1 in bits 63:60, two guard digits); a sticky bit = a positive amount below the last digit.
//   FADD/FSUB: swap (|A| >= |B|), align B (1 digit / clock, sticky), pass, carry or normalization (rotation), rounding pass.
//   FMUL: product accumulated in C by repeated passes C += B (B right-aligned), one per unit of each multiplier digit; C shifts out one digit per
//         multiplier digit (2 guard digits + sticky). FDIV: restoring, one trial pass per clock group, remainder ping-pong between A and C.
// Latency (clocks): FADD/FSUB about 15-40, FMUL about 80-560 (avg ~270), FDIV about 200-750 (avg ~470), FCOM 4-10, others 1-2.
// REV12r: FLN (command 3/8, ST0 := ln ST0) and FATN (3/13, ST0 := atan ST0), the R8064 commands. Model, step by step: ../ref/bcd_trans.py.
//   Same registers and adder: decimal pseudo-division (ln: v (1 +- 10^-k)) and vectoring (atan: (X, Y) rotated by atan 10^-k), the step
//   counts q_k kept in D (one digit per stage), then the Horner sum of the constants (ROM, 56 words) and the unit's FADD / FSUB for the
//   e' ln 10 / pi/2 terms. Results within 0.7 ulp (about 98 % correctly rounded). ln 0: ZE, -max; ln of a negative: IE, INDEF;
//   atan of |x| < 1e-8: x (PE). Latency: FLN about 700-1,100 clocks, FATN about 1,000-1,700.
//   Datapath additions: pass operand X = Q and destination Q, the constant operand '1 at digit p' (generalized rounding constant), copies
//   between registers, shifts with zeros in (with the rounding digit of B), the carry digit of the Horner sum.
module fpu_bcd_t(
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
    wire [2:0] nn = (kind == 2'd1 || kind == 2'd3) ? 3'd1 : n;
    wire [2:0] ib = top + nn, im1 = top - 3'd1;
    wire ea = emp[top], eb = emp[ib], full = !emp[im1];
    wire [2:0] ia = (kind == 2'd3 && code[3:2] == 2'd0) ? pidx : top;     // FSAVE reads by pidx; FLN / FATN read ST0
    wire [63:0] ra = stk[ia], rb = stk[ib];
    wire na = stn[ia], nb = stn[ib];

    // ---- state ----
    localparam S_IDLE = 6'd0, S_X2 = 6'd1, S_NA = 6'd2, S_NB = 6'd3, S_DISP = 6'd4, S_ROT = 6'd5, S_PASS = 6'd6,
               S_SWP = 6'd8, S_AL = 6'd9, S_ADD1 = 6'd10, S_NRM = 6'd11, S_RND = 6'd12, S_RND1 = 6'd13, S_PACK = 6'd14, S_CMP1 = 6'd15,
               S_MUL = 6'd16, S_MF1 = 6'd18, S_DIV = 6'd19, S_DIV1 = 6'd20, S_DFIN = 6'd21, S_N1 = 6'd23,
               // FLN / FATN (REV12r)
               S_TR = 6'd24, S_LI0 = 6'd25, S_LI1 = 6'd26, S_LI2 = 6'd27, S_LT0 = 6'd28, S_LT1 = 6'd29, S_LT2 = 6'd30, S_LT3 = 6'd31,
               S_SE = 6'd32, S_AI = 6'd33, S_AT0 = 6'd34, S_AT1 = 6'd35, S_AT2 = 6'd36, S_AT3 = 6'd37, S_AT4 = 6'd38,
               S_H0 = 6'd39, S_H1 = 6'd40, S_H2 = 6'd41, S_H3 = 6'd42, S_H3A = 6'd43, S_H4 = 6'd44,
               S_F0 = 6'd45, S_F1 = 6'd46, S_F2 = 6'd47, S_F3 = 6'd48, S_F3B = 6'd49, S_F4 = 6'd50, S_F5 = 6'd51, S_F6 = 6'd52, S_F7 = 6'd53,
               S_AI2 = 6'd54, S_AI3 = 6'd55, S_AI4 = 6'd56, S_AI9 = 6'd57, S_F0B = 6'd58;
    reg [5:0] st, ret;
    reg [3:0] op; reg popk;
    reg sa, sb, za, zb; reg signed [9:0] xa, xb, re; reg rs;
    reg [63:0] A, B, C, Q;
    reg [1:0] r0s; reg pinc;      // r0 source: 0 zero, 1 {empties, status word}, 2 the register read (ST0 / FSAVE), 3 FSTSW byte
    assign r0 = (r0s == 2'd1) ? {40'd0, emp, sw} : (r0s == 2'd2) ? ra : (r0s == 2'd3) ? {56'd0, 1'b0, c3, 3'b000, c2, 1'b0, c0} : 64'd0;
    assign r1 = 16'd0;
    reg stkb, cy, zr, rr, up, rinx; // sticky, pass carry, pass result zero, remainder in C (divide), round up, inexact
    reg [3:0] nzp;                // highest non-zero digit of the pass result
    reg [4:0] cnt, rn; reg [1:0] rreg; reg [1:0] pc; reg [3:0] qd, gA, gB;
    reg [1:0] px, py; reg psub, pdA;   // pass: X (0 A, 1 C, 2 zero, 3 Q), Y (0 B, 1 zero, 2 Q, 3 '1 at digit epos'), subtract, destination A (else C)
    reg pdQ;                            // pass destination Q (FATN)
    reg [4:0] epos;                     // digit position (0 = top) of the constant operand (13: the rounding unit)
    // FLN / FATN
    reg [63:0] D;                       // step counts q_k, one digit per stage (Horner pops the last stage first)
    reg [4:0] k, kend, kst; reg [3:0] j; reg rr2;     // stage, last stage, first Horner stage, scale; rr2: U / T in C (else A)
    reg tl1, xg1, uone, c1x, tcar, rz, finx, lz;      // v < 1 (FLN); |x| >= 1 (FATN); U = 1.0; carry of the first pass; Horner carry digit;
                                                      // shifts insert zeros; forced PE; ln v = 0
    reg [3:0] rdg; reg [5:0] ridx;      // rounding digit of the last B shift; ROM index
    reg eneg, ez; reg [2:0] et; reg [3:0] eu;         // e' (FLN): sign, zero, tens, units

    // ---- the 4-digit adder ----
    wire [15:0] xs = (px == 2'd0) ? A[15:0] : (px == 2'd1) ? C[15:0] : (px == 2'd3) ? Q[15:0] : 16'd0;
    wire [3:0] enib = 4'd15 - epos[3:0];
    wire [15:0] echunk = (pc == enib[3:2] && !epos[4]) ? (16'h0001 << {enib[1:0], 2'b00}) : 16'd0;
    wire [15:0] yraw = (py == 2'd0) ? B[15:0] : (py == 2'd2) ? Q[15:0] : (py == 2'd3) ? echunk : 16'd0;
    wire [15:0] y6 = psub ? ~yraw : p6(yraw);
    wire [16:0] at = {1'b0, xs} + {1'b0, y6} + {16'd0, cy};
    wire [16:0] cv = {1'b0, xs ^ y6} ^ at;
    reg [15:0] s4; integer kk;
    always @(*) for (kk = 0; kk < 4; kk = kk + 1) s4[4*kk +: 4] = cv[4*kk+4] ? at[4*kk +: 4] : (at[4*kk +: 4] - 4'd6);
    wire [1:0] s4hi = (s4[15:12] != 0) ? 2'd3 : (s4[11:8] != 0) ? 2'd2 : (s4[7:4] != 0) ? 2'd1 : 2'd0;

    wire signed [9:0] dx = xa - xb;
    wire [63:0] rmd = rr ? C : A;          // divide remainder
    wire al_go = (dx != 10'sd0) && !(dx > 10'sd16 && B == 64'd0);
    wire [3:0] clza = clz(A), clzb = clz(B);
    // packing of the rounded result
    wire signed [9:0] pke = (up && cy) ? re + 10'sd1 : re;
    wire [55:0] pkm = (up && cy) ? {4'd1, 52'd0} : C[63:8];
    wire pk_zero = (C[63:8] == 56'd0) && !(up && cy);
    wire pk_ovf = (pke + 10'sd64 > 10'sd127), pk_unf = (pke + 10'sd64 < 10'sd1);

    // ---- datapath controls (combinational): each register holds, loads, shifts right 4 bits (inserting a digit) or 16 bits (inserting a chunk) ----
    localparam R_HOLD = 3'd0, R_LOAD = 3'd1, R_SH4 = 3'd2, R_SH16 = 3'd3, R_CLR = 3'd4, R_LOW = 3'd5, R_SHL4 = 3'd6,
               R_CPY = 3'd7;                // B <= A / C / Q (bsl), or the ROM word (R_LOAD of B in the FLN / FATN states)
    localparam W_RA = 4'd0, W_RB = 4'd1, W_DIN = 4'd2, W_Q = 4'd3, W_PK = 4'd4, W_ZERO = 4'd5, W_INDEF = 4'd6, W_ONE = 4'd7, W_MAX = 4'd8, W_NONE = 4'd15;
    reg [2:0] aop, bop, cop, qop; reg [3:0] a4, b4, c4; reg [15:0] a16, b16, c16, q16; reg ald;   // ald: A loads from din (FLDM)
    reg [1:0] bsl;                      // B copy source: 0 A, 1 C, 2 Q, 3 the ROM word
    wire [63:0] romw;                   // constant ROM (FLN / FATN), word ridx
    wire [5:0] sh_x = {1'b0, j} + {1'b0, k} + 6'd1;   // FATN: X update shift (j + k + 1)
    wire tl1c = (A[63:56] >= 8'h20);    // FLN: M >= 0.2 (v = M < 1)
    wire signed [9:0] epv = tl1c ? xa : xa - 10'sd1;   // FLN: e'
    wire [6:0] epa = epv[9] ? -epv[6:0] : epv[6:0];
    wire [2:0] etc_ = (epa >= 7'd70) ? 3'd7 : (epa >= 7'd60) ? 3'd6 : (epa >= 7'd50) ? 3'd5 : (epa >= 7'd40) ? 3'd4 : (epa >= 7'd30) ? 3'd3 :
                      (epa >= 7'd20) ? 3'd2 : (epa >= 7'd10) ? 3'd1 : 3'd0;     // |e'| = 10 t + u (no divider)
    wire [6:0] eu_ = epa - {etc_, 3'd0} - {1'b0, etc_, 1'b0};
    // ROM BEGIN (generated by ../ref/gen_trans_rom.py from bcd_trans.py)
    function [63:0] trom(input [5:0] i);
        case (i)
            6'd0 : trom = 64'h0693147180559945;   // C_0 = 10^k ln(1 + 10^-k)
            6'd1 : trom = 64'h0953101798043249;   // C_1 = 10^k ln(1 + 10^-k)
            6'd2 : trom = 64'h0995033085316808;   // C_2 = 10^k ln(1 + 10^-k)
            6'd3 : trom = 64'h0999500333083533;   // C_3 = 10^k ln(1 + 10^-k)
            6'd4 : trom = 64'h0999950003333083;   // C_4 = 10^k ln(1 + 10^-k)
            6'd5 : trom = 64'h0999995000033333;   // C_5 = 10^k ln(1 + 10^-k)
            6'd6 : trom = 64'h0999999500000333;   // C_6 = 10^k ln(1 + 10^-k)
            6'd7 : trom = 64'h0999999950000003;   // C_7 = 10^k ln(1 + 10^-k)
            6'd8 : trom = 64'h0999999995000000;   // C_8 = 10^k ln(1 + 10^-k)
            6'd9 : trom = 64'h0999999999500000;   // C_9 = 10^k ln(1 + 10^-k)
            6'd10: trom = 64'h0999999999950000;   // C_10 = 10^k ln(1 + 10^-k)
            6'd11: trom = 64'h0999999999995000;   // C_11 = 10^k ln(1 + 10^-k)
            6'd12: trom = 64'h0999999999999500;   // C_12 = 10^k ln(1 + 10^-k)
            6'd13: trom = 64'h0999999999999950;   // C_13 = 10^k ln(1 + 10^-k)
            6'd14: trom = 64'h0999999999999995;   // C_14 = 10^k ln(1 + 10^-k)
            6'd15: trom = 64'h1000000000000000;   // 1.0
            6'd16: trom = 64'h1053605156578263;   // D_1 = -10^k ln(1 - 10^-k)
            6'd17: trom = 64'h1005033585350144;   // D_2 = -10^k ln(1 - 10^-k)
            6'd18: trom = 64'h1000500333583534;   // D_3 = -10^k ln(1 - 10^-k)
            6'd19: trom = 64'h1000050003333583;   // D_4 = -10^k ln(1 - 10^-k)
            6'd20: trom = 64'h1000005000033334;   // D_5 = -10^k ln(1 - 10^-k)
            6'd21: trom = 64'h1000000500000333;   // D_6 = -10^k ln(1 - 10^-k)
            6'd22: trom = 64'h1000000050000003;   // D_7 = -10^k ln(1 - 10^-k)
            6'd23: trom = 64'h1000000005000000;   // D_8 = -10^k ln(1 - 10^-k)
            6'd24: trom = 64'h1000000000500000;   // D_9 = -10^k ln(1 - 10^-k)
            6'd25: trom = 64'h1000000000050000;   // D_10 = -10^k ln(1 - 10^-k)
            6'd26: trom = 64'h1000000000005000;   // D_11 = -10^k ln(1 - 10^-k)
            6'd27: trom = 64'h1000000000000500;   // D_12 = -10^k ln(1 - 10^-k)
            6'd28: trom = 64'h1000000000000050;   // D_13 = -10^k ln(1 - 10^-k)
            6'd29: trom = 64'h1000000000000005;   // D_14 = -10^k ln(1 - 10^-k)
            6'd30: trom = 64'h1000000000000001;   // D_15 = -10^k ln(1 - 10^-k)
            6'd31: trom = 64'h0785398163397448;   // A_0 = 10^k atan 10^-k
            6'd32: trom = 64'h0996686524911620;   // A_1 = 10^k atan 10^-k
            6'd33: trom = 64'h0999966668666524;   // A_2 = 10^k atan 10^-k
            6'd34: trom = 64'h0999999666666867;   // A_3 = 10^k atan 10^-k
            6'd35: trom = 64'h0999999996666667;   // A_4 = 10^k atan 10^-k
            6'd36: trom = 64'h0999999999966667;   // A_5 = 10^k atan 10^-k
            6'd37: trom = 64'h0999999999999667;   // A_6 = 10^k atan 10^-k
            6'd38: trom = 64'h0999999999999997;   // A_7 = 10^k atan 10^-k
            6'd39: trom = 64'h2302585092994046;   // 1 ln 10 / 10
            6'd40: trom = 64'h4605170185988091;   // 2 ln 10 / 10
            6'd41: trom = 64'h6907755278982137;   // 3 ln 10 / 10
            6'd42: trom = 64'h9210340371976183;   // 4 ln 10 / 10
            6'd43: trom = 64'h1151292546497023;   // 5 ln 10 / 100
            6'd44: trom = 64'h1381551055796427;   // 6 ln 10 / 100
            6'd45: trom = 64'h1611809565095832;   // 7 ln 10 / 100
            6'd46: trom = 64'h1842068074395237;   // 8 ln 10 / 100
            6'd47: trom = 64'h2072326583694641;   // 9 ln 10 / 100
            6'd48: trom = 64'h0230258509299405;   // 10 ln 10 / 1000
            6'd49: trom = 64'h0460517018598809;   // 20 ln 10 / 1000
            6'd50: trom = 64'h0690775527898214;   // 30 ln 10 / 1000
            6'd51: trom = 64'h0921034037197618;   // 40 ln 10 / 1000
            6'd52: trom = 64'h1151292546497023;   // 50 ln 10 / 1000
            6'd53: trom = 64'h1381551055796427;   // 60 ln 10 / 1000
            6'd54: trom = 64'h1611809565095832;   // 70 ln 10 / 1000
            6'd55: trom = 64'h1570796326794897;   // pi/2 / 10
            default: trom = 64'd0;
        endcase
    endfunction
    // ROM END
    assign romw = trom(ridx);
    reg [3:0] wsel; reg wsg; reg [1:0] wb7;
    wire ra_plain = na || ra[6:0] == 7'd0 || mant(ra) == 56'd0;
    always @(*) begin
        aop = R_HOLD; bop = R_HOLD; cop = R_HOLD; qop = R_HOLD; ald = 1'b0;
        a4 = A[3:0]; b4 = B[3:0]; c4 = C[3:0]; a16 = A[15:0]; b16 = B[15:0]; c16 = C[15:0]; q16 = Q[15:0]; bsl = 2'd0;
        wsel = W_NONE; wsg = 1'b0; wb7 = 2'd0;
        case (st)
        S_IDLE: if (go) begin
            aop = R_LOAD; bop = R_LOAD; ald = (kind == 2'd1 && code == 4'd8);
            if (kind == 2'd2 && code == 4'd1) qop = R_LOAD;
            case (kind)
            2'd3: if (code[3:2] != 2'd0) begin if (ea || na) wsel = W_INDEF; end      // FLN / FATN of an empty / indefinite ST0
                  else if (code[1:0] == 2'd3) wsel = W_DIN;
            2'd2: case (code)
                      4'd0: wsel = (full || eb) ? W_INDEF : W_RB;
                      4'd1: wsel = eb ? W_INDEF : W_RB;
                      4'd2: wsel = ea ? W_INDEF : W_RA;
                      4'd3, 4'd4: begin wsel = ea ? W_INDEF : W_RA; wb7 = ra_plain ? 2'd0 : (code == 4'd3) ? 2'd1 : 2'd2; end
                      4'd10, 4'd11: wsel = full ? W_INDEF : (code == 4'd10) ? W_ONE : W_ZERO;
                      default: ;
                  endcase
            2'd1: if (code == 4'd8 && (full || badd(mant(din)))) wsel = W_INDEF;
            default: if ((ea || eb) ? (code <= 4'd3) : ((na || nb) && code != 4'd5)) wsel = W_INDEF;
            endcase
        end
        S_X2: wsel = W_Q;
        S_ROT: if (rn != 5'd0) case (rreg)       // rotation, or a shift with zeros in (rz)
                   2'd0: begin aop = (rn >= 5'd4) ? R_SH16 : R_SH4; if (rz) begin a4 = 4'd0; a16 = 16'd0; end end
                   2'd1: begin bop = (rn >= 5'd4) ? R_SH16 : R_SH4; if (rz) begin b4 = 4'd0; b16 = 16'd0; end end
                   default: begin cop = (rn >= 5'd4) ? R_SH16 : R_SH4; if (rz) begin c4 = 4'd0; c16 = 16'd0; end end
               endcase
        S_PASS: begin
            if (px == 2'd0) aop = R_SH16;
            if (px == 2'd1) cop = R_SH16;
            if (px == 2'd3) qop = R_SH16;
            if (py == 2'd0) bop = R_SH16;
            if (py == 2'd2) qop = R_SH16;
            if (pdQ) begin qop = R_SH16; q16 = s4; end
            else if (pdA) begin aop = R_SH16; a16 = s4; end
            else begin cop = R_SH16; c16 = s4; end
        end
        // ---- FLN / FATN ----
        S_TR: if (op == 4'd10) begin if (za) begin wsel = W_MAX; wsg = 1'b1; end else if (sa) wsel = W_INDEF; end
              else if (za) wsel = W_ZERO;
        S_LI0: if (tl1) begin bop = R_CPY; bsl = 2'd0; end
        S_LT0: if (k >= 5'd17) bop = R_CLR; else begin bop = R_CPY; bsl = rr2 ? 2'd1 : 2'd0; end
        S_AI: if (xg1 && !uone) begin bop = R_CPY; bsl = 2'd0; end
        S_AI2: cop = R_CLR;
        S_AT0: begin bop = R_CPY; bsl = 2'd2; end
        S_AT2: if (cy && !uone) begin if (sh_x >= 6'd17) bop = R_CLR; else begin bop = R_CPY; bsl = rr2 ? 2'd1 : 2'd0; end end
        S_H0: if (op == 4'd11 && xg1) cop = R_CLR;
        S_H2, S_F3, S_F6, S_F7: begin bop = R_CPY; bsl = 2'd3; end
        S_H4: if (k > kst) begin if (rr2) begin cop = R_SH4; c4 = {3'd0, tcar}; end else begin aop = R_SH4; a4 = {3'd0, tcar}; end end
        S_F1: if (ez) bop = R_CLR; else begin bop = R_CPY; bsl = 2'd3; end
        S_F4: begin bop = R_CPY; bsl = 2'd1; end
        S_F5: bop = R_CLR;
        S_SWP: begin aop = R_SH16; a16 = B[15:0]; bop = R_SH16; b16 = A[15:0]; end
        S_AL: if (al_go) begin bop = R_SH4; b4 = 4'd0; end
        S_ADD1: if (!psub && cy) begin cop = R_SH4; c4 = 4'd1; end
                else if (psub && cy && zr && !stkb) cop = R_CLR;
        S_DISP: begin
            if (op == 4'd2 || (op == 4'd3 && za && !zb)) cop = R_CLR;
            if (op == 4'd3) qop = R_CLR;
            if (op == 4'd3 && zb) begin wsel = za ? W_INDEF : W_MAX; wsg = sa ^ sb; end
        end
        S_MUL: if (qd == 4'd0) begin cop = R_SH4; c4 = 4'd0; aop = R_SH4; a4 = 4'd0; end
        S_MF1: cop = R_LOW;
        S_DIV1: if (!cy) qop = R_SHL4;
        S_PACK: begin wsel = pk_zero ? W_ZERO : pk_ovf ? W_MAX : pk_unf ? W_ZERO : W_PK; wsg = rs; end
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
            R_CLR:  B <= 64'd0;
            R_CPY:  B <= (bsl == 2'd0) ? A : (bsl == 2'd1) ? C : (bsl == 2'd2) ? Q : romw;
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
            R_SH16: Q <= {q16, Q[63:16]};
            R_CLR:  Q <= 64'd0;
            R_SHL4: Q <= {Q[59:0], qd};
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
        we <= 1'b0; done <= 1'b0;
        if (rst) begin top <= 3'd0; emp <= 8'hFF; exc <= 6'd0; sf <= 1'b0; {c3, c2, c1, c0} <= 4'd0; pidx <= 3'd0; st <= S_IDLE; r0s <= 2'd0; pinc <= 1'b0; end
        else begin
        if (pinc) begin pidx <= pidx + 3'd1; pinc <= 1'b0; end      // FSAVE read: pidx moves after the done clock
        case (st)
        S_IDLE: if (go) begin
            r0s <= 2'd0; popk <= 1'b0; stkb <= 1'b0; pdQ <= 1'b0; rz <= 1'b0; finx <= 1'b0; epos <= 5'd13;
            sa <= ra[7]; xa <= {3'd0, ra[6:0]} - 10'sd64; za <= (ra[6:0] == 7'd0) || (mant(ra) == 56'd0);
            sb <= rb[7]; xb <= {3'd0, rb[6:0]} - 10'sd64; zb <= (rb[6:0] == 7'd0) || (mant(rb) == 56'd0);
            case (kind)
            2'd3: if (code[3:2] != 2'd0) begin        // FLN (8) / FATN (13); the other transcendental commands are never sent
                c1 <= 1'b0;
                if (ea) begin under; done <= 1'b1; we <= 1'b1; wi <= top; emp[top] <= 1'b0; end
                else if (na) begin done <= 1'b1; we <= 1'b1; wi <= top; end
                else if (code == 4'd8 || code == 4'd13) begin op <= (code == 4'd8) ? 4'd10 : 4'd11; st <= S_NA; end
                else done <= 1'b1;
            end else begin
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
                op <= code;
                if (ea || eb) begin
                    under; done <= 1'b1;
                    if (code <= 4'd3) begin we <= 1'b1; wi <= top; emp[top] <= 1'b0; end
                    if (code == 4'd5) begin c3 <= 1'b1; c2 <= 1'b1; c0 <= 1'b1; end
                end else if (na || nb) begin
                    done <= 1'b1; c1 <= 1'b0;
                    if (code == 4'd5) begin exc[0] <= 1'b1; c3 <= 1'b1; c2 <= 1'b1; c0 <= 1'b1; end
                    else begin we <= 1'b1; wi <= top; end
                end else st <= S_NA;
            end
            endcase
        end
        S_X2: begin we <= 1'b1; wi <= ib; emp[ib] <= 1'b0; done <= 1'b1; st <= S_IDLE; end
        S_ROT: if (rn == 5'd0) st <= ret;
               else begin
                   rn <= (rn >= 5'd4) ? rn - 5'd4 : rn - 5'd1;
                   if (rreg == 2'd1 && rz) rdg <= (rn >= 5'd4) ? B[15:12] : B[3:0];     // highest digit shifted out of B
               end
        S_PASS: begin
            cy <= at[16];
            if (s4 != 16'd0) begin zr <= 1'b0; nzp <= {pc, s4hi}; end
            pc <= pc + 2'd1;
            if (pc == 2'd3) st <= ret;
        end
        S_NA: if (!za && A[63:60] == 4'd0) begin rreg <= 2'd0; rn <= 5'd16 - {1'b0, clza}; xa <= xa - $signed({6'd0, clza});
                                                ret <= (op >= 4'd10) ? S_TR : S_NB; st <= S_ROT; end
              else st <= (op >= 4'd10) ? S_TR : S_NB;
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
                else begin rs <= sa ^ sb; re <= xa + xb; gA <= 4'd0; gB <= 4'd0; qd <= A[11:8]; cnt <= 5'd14;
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
        S_MUL: if (qd != 4'd0) begin px <= 2'd1; py <= 2'd0; psub <= 1'b0; pdA <= 1'b0; cy <= 1'b0; pc <= 2'd0; qd <= qd - 4'd1; ret <= S_MUL; st <= S_PASS; end
               else begin
                   stkb <= stkb | (gB != 4'd0); gB <= gA; gA <= C[3:0];
                   qd <= A[15:12]; cnt <= cnt - 5'd1;
                   if (cnt == 5'd1) begin rreg <= 2'd2; rn <= 5'd14; ret <= S_MF1; st <= S_ROT; end
               end
        S_MF1: st <= S_NRM;
        S_NRM: if (C[63:60] == 4'd0) begin rreg <= 2'd2; rn <= 5'd15; re <= re - 10'sd1; ret <= S_RND; st <= S_ROT; end
               else st <= S_RND;
        S_N1: begin rreg <= 2'd1; rn <= 5'd2; ret <= S_DIV; st <= S_ROT; end
        S_DIV: begin px <= rr ? 2'd1 : 2'd0; py <= 2'd0; psub <= 1'b1; pdA <= rr; cy <= 1'b1; pc <= 2'd0; ret <= S_DIV1; st <= S_PASS; end
        S_DIV1: if (cy) begin rr <= !rr; qd <= qd + 4'd1; st <= S_DIV; end
                else begin
                    qd <= 4'd0; cnt <= cnt - 5'd1;
                    if (cnt == 5'd1) st <= S_DFIN;
                    else begin rreg <= rr ? 2'd2 : 2'd0; rn <= 5'd15; ret <= S_DIV; st <= S_ROT; end
                end
        S_DFIN: begin stkb <= (rmd != 64'd0); px <= 2'd2; py <= 2'd2; psub <= 1'b0; pdA <= 1'b0; cy <= 1'b0; pc <= 2'd0; ret <= S_NRM; st <= S_PASS; end
        S_RND: begin
            up <= (C[7:4] > 4'd5) || (C[7:4] == 4'd5 && (C[3:0] != 4'd0 || stkb || C[8]));
            rinx <= (C[7:0] != 8'd0) || stkb;
            st <= S_RND1;
        end
        S_RND1: if (up) begin px <= 2'd1; py <= 2'd3; epos <= 5'd13; psub <= 1'b0; pdA <= 1'b0; pdQ <= 1'b0; cy <= 1'b0; pc <= 2'd0; ret <= S_PACK; st <= S_PASS; end
                else begin cy <= 1'b0; st <= S_PACK; end
        S_PACK: begin
            done <= 1'b1; st <= S_IDLE; c1 <= 1'b0;
            if (op == 4'd8) begin we <= 1'b1; wi <= im1; top <= im1; emp[im1] <= 1'b0; end
            else begin we <= 1'b1; wi <= top; end
            if (!pk_zero) begin
                if (pk_ovf) begin exc[3] <= 1'b1; exc[5] <= 1'b1; end
                else if (pk_unf) begin exc[4] <= 1'b1; exc[5] <= 1'b1; end
                else begin c1 <= up; if (rinx) exc[5] <= 1'b1; end
            end
            if (finx) exc[5] <= 1'b1;
        end
        // ================= FLN / FATN (REV12r; model ../ref/bcd_trans.py) =================
        S_TR: begin                     // A = |x| mantissa (normalized), xa, sa, za
            rz <= 1'b0; D <= 64'd0; qd <= 4'd0; rr2 <= 1'b0; lz <= 1'b0; uone <= 1'b0; xg1 <= 1'b0;
            if (op == 4'd10) begin
                if (za || sa) begin             // ln 0: ZE, -max; ln of a negative: IE, INDEF
                    done <= 1'b1; st <= S_IDLE; we <= 1'b1; wi <= top; c1 <= 1'b0;
                    if (za) exc[2] <= 1'b1; else exc[0] <= 1'b1;
                end else begin
                    tl1 <= tl1c;
                    eneg <= tl1c ? xa[9] : (xa < 10'sd1);
                    ez <= tl1c ? (xa == 10'sd0) : (xa == 10'sd1);
                    et <= etc_; eu <= eu_[3:0];
                    st <= S_LI0;
                end
            end else begin
                if (za) begin done <= 1'b1; st <= S_IDLE; we <= 1'b1; wi <= top; c1 <= 1'b0; end
                else if (xa <= -10'sd8) begin finx <= 1'b1; zb <= 1'b1; st <= S_F5; end          // |x| < 1e-8: x (PE)
                else if (xa >= 10'sd15) begin ridx <= 6'd55; st <= S_F7; end                   // |x| >= 1e14: pi/2 (B, with A = 0)
                else begin
                    xg1 <= (xa >= 10'sd1); uone <= (xa == 10'sd1) && (A[63:60] < 4'd5);
                    epos <= xa[4:0] - 5'd1;
                    if (xa >= 10'sd1) begin j <= 4'd0; k <= 5'd1; kst <= 5'd1; kend <= ((xa == 10'sd1) && (A[63:60] < 4'd5)) ? 5'd16 : 5'd15; end
                    else begin j <= -xa[3:0]; k <= 5'd1 - xa[4:0]; kst <= 5'd1 - xa[4:0]; kend <= 5'd16 - xa[4:0]; end
                    st <= S_AI;
                end
            end
        end
        // ---- FLN: U = |v - 1| (uf), normalized ----
        S_LI0: begin
            pc <= 2'd0; pdQ <= 1'b0; pdA <= 1'b1; psub <= 1'b1; cy <= 1'b1; zr <= 1'b1; ret <= S_LI1; st <= S_PASS;
            if (tl1) begin px <= 2'd2; py <= 2'd0; end                 // A = 0 - B (B = A = v): 1 - v
            else begin px <= 2'd0; py <= 2'd3; epos <= 5'd0; end      // A = A - 0.1: (v - 1) / 10
        end
        S_LI1: begin
            rr2 <= 1'b0;
            if (zr) begin lz <= 1'b1; st <= S_F0; end                  // v = 1: ln v = 0
            else begin
                j <= tl1 ? clza : clza - 4'd1;
                rreg <= 2'd0; rz <= 1'b0; rn <= (clza == 4'd0) ? 5'd0 : 5'd16 - {1'b0, clza}; ret <= S_LI2; st <= S_ROT;
            end
        end
        S_LI2: begin
            k <= (tl1 && j == 4'd0) ? 5'd0 : {1'b0, j} + 5'd1; kend <= {1'b0, j} + 5'd8; kst <= {1'b0, j}; qd <= 4'd0; st <= S_LT0;
        end
        // ---- FLN trial: U' = U +- round(U 10^-k) - 10^(j-k) ----
        S_LT0: begin
            rdg <= 4'd0;
            if (k == 5'd0 || k >= 5'd17) st <= S_LT1;
            else begin rreg <= 2'd1; rz <= 1'b1; rn <= k; ret <= S_LT1; st <= S_ROT; end
        end
        S_LT1: begin
            rz <= 1'b0; pc <= 2'd0; pdQ <= 1'b0;
            px <= rr2 ? 2'd1 : 2'd0; py <= 2'd0; psub <= !tl1; cy <= tl1 ? (rdg >= 4'd5) : (rdg < 4'd5); pdA <= rr2;
            ret <= S_LT2; st <= S_PASS;
        end
        S_LT2: begin
            c1x <= cy;
            if (k == 5'd0) begin                                       // x 2: accepted when U + U carries out
                if (cy) begin rr2 <= !rr2; qd <= qd + 4'd1; st <= S_LT0; end else st <= S_SE;
            end else begin
                pc <= 2'd0; px <= rr2 ? 2'd0 : 2'd1; py <= 2'd3; epos <= k - {1'b0, j} - 5'd1; psub <= 1'b1; cy <= 1'b1; pdA <= rr2;
                ret <= S_LT3; st <= S_PASS;
            end
        end
        S_LT3: if (tl1 ? (c1x || cy) : cy) begin rr2 <= !rr2; qd <= qd + 4'd1; st <= S_LT0; end else st <= S_SE;
        S_SE: begin                                                     // end of a stage: push q_k
            D <= {D[59:0], qd}; qd <= 4'd0;
            if (k == kend) st <= S_H0;
            else begin k <= k + 5'd1; st <= (op == 4'd10) ? S_LT0 : S_AT0; end
        end
        // ---- FATN: X in Q (fx), U = Y 10^j in A / C (uf) ----
        S_AI: begin                     // X (Q) and U (A or C) through the adder: Q = 1.0 (|x| < 1, U = A), Q = A = |x| (U = 1.0: C = 0 + flag),
            pc <= 2'd0; psub <= 1'b0; cy <= 1'b0; pdA <= 1'b0;          // or Q = A / 10 = M, C = 10^-xa
            if (!xg1) begin px <= 2'd2; py <= 2'd3; epos <= 5'd0; pdQ <= 1'b1; ret <= S_AI9; st <= S_PASS; end
            else if (uone) begin px <= 2'd0; py <= 2'd1; pdQ <= 1'b1; ret <= S_AI2; st <= S_PASS; end
            else begin rdg <= 4'd0; rreg <= 2'd1; rz <= 1'b1; rn <= 5'd1; ret <= S_AI3; st <= S_ROT; end
        end
        S_AI2: begin rr2 <= 1'b1; st <= S_AI9; end
        S_AI3: begin rz <= 1'b0; pc <= 2'd0; px <= 2'd2; py <= 2'd0; pdQ <= 1'b1; ret <= S_AI4; st <= S_PASS; end
        S_AI4: begin pc <= 2'd0; px <= 2'd2; py <= 2'd3; epos <= epos; pdQ <= 1'b0; pdA <= 1'b0; rr2 <= 1'b1; ret <= S_AI9; st <= S_PASS; end
        S_AI9: begin pdQ <= 1'b0; qd <= 4'd0; st <= S_AT0; end
        S_AT0: begin
            rdg <= 4'd0;
            if (k - {1'b0, j} == 5'd1) st <= S_AT1;
            else begin rreg <= 2'd1; rz <= 1'b1; rn <= k - {1'b0, j} - 5'd1; ret <= S_AT1; st <= S_ROT; end
        end
        S_AT1: begin                                                    // U' = U - round(X 10^-s) (U = 1.0: 0 - B)
            rz <= 1'b0; pc <= 2'd0; pdQ <= 1'b0;
            px <= rr2 ? 2'd1 : 2'd0; py <= 2'd0; psub <= 1'b1; cy <= (rdg < 4'd5); pdA <= rr2;
            ret <= S_AT2; st <= S_PASS;
        end
        S_AT2: if (!(uone || cy)) st <= S_SE;
               else begin
                   rdg <= 4'd0;
                   if (uone || sh_x >= 6'd17) st <= S_AT3;
                   else begin rreg <= 2'd1; rz <= 1'b1; rn <= sh_x[4:0]; ret <= S_AT3; st <= S_ROT; end
               end
        S_AT3: begin                                                    // X' = X + round(U_old 10^-(j+k)) (U_old = 1.0: 10^-(j+k))
            rz <= 1'b0; pc <= 2'd0; px <= 2'd3; psub <= 1'b0; pdQ <= 1'b1;
            if (uone) begin py <= 2'd3; epos <= {1'b0, j} + k; cy <= 1'b0; end
            else begin py <= 2'd0; cy <= (rdg >= 4'd5); end
            ret <= S_AT4; st <= S_PASS;
        end
        S_AT4: begin pdQ <= 1'b0; rr2 <= !rr2; qd <= qd + 4'd1; uone <= 1'b0; st <= S_AT0; end
        // ---- Horner: T = q_k K_k + T / 10, k = kend .. kst (T in the register of U) ----
        S_H0: begin
            tcar <= 1'b0; rz <= 1'b0; rreg <= rr2 ? 2'd2 : 2'd0; ret <= S_H1;
            if (op == 4'd10) begin rn <= 5'd9; st <= S_ROT; end         // T = U_end 10^8 (fx)
            else if (!xg1) begin rn <= 5'd1; st <= S_ROT; end           // T = U_end 10^16 (fx)
            else begin rr2 <= 1'b1; st <= S_H1; end                     // T = 0 (C)
        end
        S_H1: begin
            qd <= D[3:0]; D <= {4'd0, D[63:4]};
            ridx <= (op == 4'd11) ? ((k <= 5'd7) ? 6'd31 + {1'b0, k} : 6'd15) :
                    tl1 ? ((k <= 5'd14) ? {1'b0, k} : 6'd15) : ((k >= 5'd1 && k <= 5'd15) ? 6'd15 + {1'b0, k} : 6'd15);
            st <= (D[3:0] == 4'd0) ? S_H4 : S_H2;
        end
        S_H2: st <= S_H3;
        S_H3: if (qd == 4'd0) st <= S_H4;
              else begin
                  pc <= 2'd0; pdQ <= 1'b0; px <= rr2 ? 2'd1 : 2'd0; py <= 2'd0; psub <= 1'b0; cy <= 1'b0; pdA <= !rr2;
                  qd <= qd - 4'd1; ret <= S_H3A; st <= S_PASS;
              end
        S_H3A: begin tcar <= tcar | cy; st <= S_H3; end
        S_H4: if (k > kst) begin tcar <= 1'b0; k <= k - 5'd1; st <= S_H1; end
              else begin ridx <= 6'd55; st <= S_F0; end
        // ---- result ----
        S_F0: if (rr2) begin pc <= 2'd0; pdQ <= 1'b0; px <= 2'd1; py <= 2'd1; psub <= 1'b0; cy <= 1'b0; pdA <= 1'b1; ret <= S_F0B; st <= S_PASS; end
              else st <= S_F0B;                                         // T to A
        S_F0B: if (op == 4'd10) begin                                   // FLN: A = |ln v| (fx), then + e' ln 10
                  xa <= 10'sd1 - $signed({6'd0, j}); sa <= tl1; za <= lz;
                  ridx <= (et == 3'd0) ? 6'd38 + {2'd0, eu} : 6'd47 + {3'd0, et};
                  st <= S_F1;
              end else begin
                  xa <= 10'sd1 - $signed({5'd0, kst});
                  if (!xg1) begin zb <= 1'b1; st <= S_F5; end
                  else begin sa <= !sa; sb <= !sa; xb <= 10'sd1; zb <= 1'b0; op <= 4'd1; st <= S_F6; end   // theta - pi/2, sign flipped
              end
        S_F1: if (ez) begin zb <= 1'b1; op <= 4'd0; st <= S_NA; end
              else if (et == 3'd0) begin xb <= (eu <= 4'd4) ? 10'sd1 : 10'sd2; sb <= eneg; zb <= 1'b0; op <= 4'd0; st <= S_NA; end
              else begin
                  pc <= 2'd0; pdQ <= 1'b0; px <= 2'd2; py <= 2'd0; psub <= 1'b0; cy <= 1'b0; pdA <= 1'b0;   // C = 10 t ln 10 (x 10^-3)
                  ridx <= 6'd38 + {2'd0, eu}; ret <= S_F2; st <= S_PASS;
              end
        S_F2: st <= (eu == 4'd0) ? S_F4 : S_F3;
        S_F3: begin rdg <= 4'd0; rreg <= 2'd1; rz <= 1'b1; rn <= (eu <= 4'd4) ? 5'd2 : 5'd1; ret <= S_F3B; st <= S_ROT; end
        S_F3B: begin
            rz <= 1'b0; pc <= 2'd0; pdQ <= 1'b0; px <= 2'd1; py <= 2'd0; psub <= 1'b0; cy <= (rdg >= 4'd5); pdA <= 1'b0;
            ret <= S_F4; st <= S_PASS;
        end
        S_F4: begin xb <= 10'sd3; sb <= eneg; zb <= 1'b0; op <= 4'd0; st <= S_NA; end
        S_F5: begin op <= 4'd0; st <= S_NA; end                         // B = 0: the value of A, rounded (op 0 with zb)
        S_F6: st <= S_NA;                                               // B = pi/2
        S_F7: begin xb <= 10'sd1; sb <= sa; za <= 1'b1; zb <= 1'b0; op <= 4'd0; st <= S_NA; end   // result = B = pi/2
        default: st <= S_IDLE;
        endcase
        end
    end
endmodule
