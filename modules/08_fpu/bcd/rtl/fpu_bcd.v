// fpu_bcd.v - R8032 mini-FPU: ST0-ST7 stack of MSX doubles (BCD, 14 digits), the four operations, compare, stack and sign operations,
// MSX load / store, status word and FSAVE / FRSTR. Same commands (fop / n / din / dhi -> r0 / r1, done pulse) as the R8064 unit (fpu_unit.v)
// and the REV7 R8032 unit (fpu_u32.v), so the core microcode and the instruction encodings are the R8064's: a program that uses only these
// instructions runs unchanged on the R8064 (there in binary IEEE, so results may differ in the last digit). The other FPU instructions are
// undefined ED opcodes in the R8032 (cause 7 with CR14.TE = 1, for software emulation); their commands are never sent here.
// Model, command by command: ../ref/bcd_model.py.
//
// Register = the MSX double as loaded little-endian: byte 0 = sign << 7 | E (excess 64; 0 = zero), bytes 1..7 = d1..d14 (high nibble first);
// value = 0.d1..d14 x 10^(E-64). Results are normalized and correctly rounded to 14 digits (round half to even). One zero (0, no sign).
// INDEF = FFFFFFFFFFFFFFFF (a value with an invalid digit is indefinite). Overflow: OE + PE, +-0.99999999999999E+63; underflow: UE + PE, 0;
// x / 0: ZE, +-max; 0 / 0: IE, INDEF. An indefinite operand gives INDEF without a flag (FCOM / FCOPP: unordered, IE).
// Commands (fop[5:4] = type):
//   0  0 FADD n, 1 FSUB n, 2 FMUL n, 3 FDIV n (ST0 := ST0 op STn), 5 FCOM n (C3 C2 C0),
//      14 FADDK n, 15 FSUBK n (REV12u, R8032 only: ST0 := ST0 +- STn x 10^-k, k = din[7:0] = register A, signed (-128..127); STn's exponent is lowered by k)
//      6 FPSDL n, 7 FPSDV n (fpsd branch, as in fpu_bcd_compact.v): pseudo-division steps repeated inside the unit, r0 = q (<= 255);
//        FPSDL: while 0 < ST0 + STn x 10^-k <= 1: ST0 := that; FPSDV: while ST0 - STn x 10^-k >= 0: ST0 := that, STn := STn + ST0 x 10^-k
//        (x' computed first with the operands swapped and held in acc); flags only from the steps taken (FPSDV: from y')
//   1  5 FCOPP (compares ST0 with ST1 and pops both), 8 FLDM (push the MSX double din, normalized), 9 FSTM (r0 := ST0)
//   2  0 FLD STn, 1 FXCH n, 2 FSTP STn, 3 FCHS, 4 FABS, 5 FINIT, 8 pop, 9 FSTSW (r0 := byte for F), 10 FLD1, 11 FLDZ
//   3  0 reads the state ({empties, status word}), 1 reads the next physical register ({r1, r0} = {0, register}), 2 writes the state (din),
//      3 writes the next physical register (din, as is)  [FSAVE / FRSTR]
// REV12k: this parallel version is the one used (with the 35.8 / 36 MHz clock); fpu_bcd_compact.v = the 4-digit serial version (REV12j,
// about 25 % less area, FMUL / FDIV about 10x slower), which still did not reach 43.2 MHz on the Tang Nano 20K (Gowin Fmax 39.9 MHz).
// Arithmetic: one 16-digit BCD adder (binary carry chain with +6 bias), digit-serial: alignment 1 digit / clock, FMUL by repeated addition
// (one addition per unit of each multiplier digit), FDIV by restoring subtraction (one trial per clock), normalization 1 digit / clock.
module fpu_bcd(
    input  wire        clk, rst, go,
    input  wire [5:0]  fop,
    input  wire [2:0]  n,
    input  wire [63:0] din,
    input  wire [15:0] dhi,
    output reg         done,
    output reg  [63:0] r0,
    output reg  [15:0] r1,
    output wire [15:0] sw,
    output wire [7:0]  empty
);
    localparam [63:0] INDEF = 64'hFFFF_FFFF_FFFF_FFFF;
    reg [63:0] stk [0:7];
    reg [7:0] stn;                // stn[i] = stk[i] has an invalid digit (indefinite): one check on the write path
    integer ii; initial for (ii = 0; ii < 8; ii = ii + 1) stk[ii] = 64'd0;
    initial stn = 8'd0;
    reg [2:0] top, pidx; reg [7:0] emp; reg [5:0] exc; reg sf, c3, c2, c1, c0;
    assign sw = {1'b0, c3, top, c2, c1, c0, 1'b0, sf, exc};
    assign empty = emp;

    // ---- formats ----
    function [55:0] mant(input [63:0] w); mant = {w[15:8], w[23:16], w[31:24], w[39:32], w[47:40], w[55:48], w[63:56]}; endfunction
    function [63:0] packw(input s, input [6:0] e, input [55:0] m);
        packw = {m[7:0], m[15:8], m[23:16], m[31:24], m[39:32], m[47:40], m[55:48], s, e};
    endfunction
    function badd(input [55:0] m);   // any digit > 9
        integer k; begin badd = 1'b0; for (k = 0; k < 14; k = k + 1) if (m[4*k+3] & (m[4*k+2] | m[4*k+1])) badd = 1'b1; end
    endfunction
    function [63:0] nines(input [63:0] x);   // 9's complement, digit by digit
        integer k; begin for (k = 0; k < 16; k = k + 1) nines[4*k +: 4] = 4'd9 - x[4*k +: 4]; end
    endfunction
    // valid number (not zero, not indefinite)
    function isnum(input [63:0] w); isnum = (w[6:0] != 7'd0) && (mant(w) != 56'd0) && !badd(mant(w)); endfunction

    // ---- the BCD adder: {co, s} = x + y + ci (16 digits, y digits <= 9) ----
    reg [63:0] ax, y6; reg aci;     // y6 = (y + 6) per digit: y + 6 for an addend, ~y (= 9's complement + 6) for a subtrahend
    function [63:0] p6(input [63:0] x); integer k; begin for (k = 0; k < 16; k = k + 1) p6[4*k +: 4] = x[4*k +: 4] + 4'd6; end endfunction
    wire [64:0] at = {1'b0, ax} + {1'b0, y6} + {64'd0, aci};
    wire [64:0] cin_v = {1'b0, ax ^ y6} ^ at;          // carry into each bit position
    reg [63:0] asum; integer kk;
    always @(*) for (kk = 0; kk < 16; kk = kk + 1) asum[4*kk +: 4] = cin_v[4*kk+4] ? at[4*kk +: 4] : (at[4*kk +: 4] - 4'd6);
    wire aco = at[64];

    // ---- stack access ----
    wire [1:0] kind = fop[5:4]; wire [3:0] code = fop[3:0];
    wire arith = (code <= 4'd3) || (code >= 4'd14);       // writes ST0 (FADDK / FSUBK = codes 14 / 15)
    wire fps = (kind == 2'd0) && (code[3:1] == 3'b011);   // FPSDL / FPSDV
    wire [9:0] kdec = (kind == 2'd0 && (code[3:1] == 3'b111 || fps)) ? {{2{din[7]}}, din[7:0]} : 10'd0;
    reg rego, ph; reg [7:0] qn;                            // internal re-issue, FPSDV phase 1 (x'), step count
    wire gx = go | rego;
    wire vph1 = (kind == 2'd0) && (code == 4'd7) && (go | ph);   // FPSDV phase 1: operands swapped
    wire [2:0] nn = (kind == 2'd1 || kind == 2'd3) ? 3'd1 : n;
    wire [2:0] ib = top + nn, im1 = top - 3'd1;
    wire ea = emp[top], eb = emp[ib], full = !emp[im1];
    wire [2:0] ia = (kind == 2'd3) ? pidx : top;
    wire [2:0] ra_i = vph1 ? ib : ia, rb_i = vph1 ? top : ib;
    wire [63:0] ra = stk[ra_i], rb = stk[rb_i], rp = ra;
    wire na = stn[ra_i], nb = stn[rb_i];

    // ---- datapath registers ----
    localparam S_IDLE = 0, S_NA = 1, S_NB = 2, S_DISP = 3, S_ALN = 4, S_ADD = 5, S_NRM = 6, S_MUL = 7, S_MFIN = 8, S_DIV = 9, S_DFIN = 10,
               S_RND = 11, S_X2 = 12, S_DIV0 = 13, S_LP = 14, S_X3 = 15;   // FPSD: next step, FPSDV write of x'
    reg [3:0] st;
    reg [3:0] op;                 // 0-3 arithmetic, 5 compare, 8 FLDM
    reg       popk;               // FCOPP: pops 2 at the end
    reg       sa, sb, za, zb;     // signs, zero operands
    reg signed [9:0] xa, xb, re;  // exponents: value = 0.mantissa x 10^x
    reg [63:0] ma, mb, acc, aux, rm;
    reg       stk_b;              // sticky (a positive amount below the last digit of rm)
    reg       rs;                 // result sign
    reg [4:0] cnt; reg [3:0] qd;
    reg [63:0] wd; reg [2:0] wi; reg we;

    task under; begin exc[0] <= 1'b1; sf <= 1'b1; c1 <= 1'b0; end endtask
    always @(posedge clk) if (we) begin stk[wi] <= wd; stn[wi] <= badd(mant(wd)); end

    wire signed [9:0] dx = xa - xb;
    wire a_lt_b = (xb > xa) || (xb == xa && mb > ma);        // |A| < |B| (normalized, non-zero)
    // rounding of rm (r1..r14 | guard r15, r16 | sticky)
    wire [3:0] gd = rm[7:4];
    wire rup = (gd > 4'd5) || (gd == 4'd5 && (rm[3:0] != 4'd0 || stk_b || rm[8]));
    wire rinx = (rm[7:0] != 8'd0) || stk_b;
    // rounded result of S_RND (also used by FPSD to test the step before writing it)
    reg [55:0] fm; reg signed [9:0] fe;
    always @(*) begin fm = rm[63:8]; fe = re; if (rup) begin if (aco) begin fm = {4'd1, 52'd0}; fe = re + 10'sd1; end else fm = asum[63:8]; end end
    wire fz = (rm == 64'd0);
    wire fovf = !fz && (fe + 10'sd64 > 10'sd127), funf = !fz && (fe + 10'sd64 < 10'sd1);
    wire [63:0] fw = (fz || funf) ? 64'd0 : fovf ? packw(rs, 7'd127, {14{4'h9}}) : packw(rs, fe[6:0] + 7'd64, fm);
    wire fp_le1 = !fz && !fovf && !funf && !rs && (fe <= 10'sd0 || (fe == 10'sd1 && fm == {4'd1, 52'd0}));   // 0 < result <= 1
    wire fp_ge0 = fz || funf || !rs;                                                                           // result >= 0

    // adder inputs (combinational, by state)
    always @(*) begin
        ax = ma; y6 = p6(mb); aci = 1'b0;
        case (st)
            S_ADD: begin ax = ma; if (sa == sb) begin y6 = p6(mb); aci = 1'b0; end else begin y6 = ~mb; aci = !stk_b; end end
            S_MUL, S_DIV0: begin ax = acc; y6 = p6({8'd0, ma[63:8]}); aci = 1'b0; end
            S_DIV: begin ax = acc; y6 = ~{8'd0, mb[63:8]}; aci = 1'b1; end
            S_RND: begin ax = {rm[63:8], 8'd0}; y6 = 64'h6666_6666_6666_6766; aci = 1'b0; end
            default: ;
        endcase
    end

    // result writer for ST0 (or push for FLDM) with packing checks
    reg signed [9:0] pe_; reg [55:0] pm_;
    always @(posedge clk) begin
        we <= 1'b0; done <= 1'b0; rego <= 1'b0;
        if (rst) begin top <= 3'd0; emp <= 8'hFF; exc <= 6'd0; sf <= 1'b0; {c3, c2, c1, c0} <= 4'd0; pidx <= 3'd0; st <= S_IDLE; r0 <= 64'd0; r1 <= 16'd0; end
        else case (st)
        S_IDLE: if (gx) begin
            if (go) begin r0 <= 64'd0; r1 <= 16'd0; qn <= 8'd0; ph <= 1'b1; end
            popk <= 1'b0;
            case (kind)
            2'd3: begin
                done <= 1'b1;
                case (code[1:0])
                    2'd0: begin r0 <= {32'd0, 8'd0, emp, sw}; pidx <= 3'd0; end
                    2'd1: begin r0 <= rp; r1 <= 16'd0; pidx <= pidx + 3'd1; end
                    2'd2: begin c3 <= din[14]; top <= din[13:11]; c2 <= din[10]; c1 <= din[9]; c0 <= din[8]; sf <= din[6]; exc <= din[5:0];
                                emp <= din[23:16]; pidx <= 3'd0; end
                    2'd3: begin we <= 1'b1; wi <= pidx; wd <= din; pidx <= pidx + 3'd1; end
                endcase
            end
            2'd2: begin
                done <= 1'b1;
                case (code)
                    4'd0: begin c1 <= 1'b0; if (eb) under;
                                we <= 1'b1; wi <= im1; wd <= (full || eb) ? INDEF : rb; top <= im1; emp[im1] <= 1'b0;
                                if (full) begin exc[0] <= 1'b1; sf <= 1'b1; c1 <= 1'b1; end end
                    4'd1: begin c1 <= 1'b0; if (ea || eb) under;
                                we <= 1'b1; wi <= top; wd <= eb ? INDEF : rb; emp[top] <= 1'b0; acc <= ea ? INDEF : ra;
                                done <= 1'b0; st <= S_X2; end
                    4'd2: begin c1 <= 1'b0; if (ea) under;
                                we <= 1'b1; wi <= ib; wd <= ea ? INDEF : ra; emp[ib] <= 1'b0; emp[top] <= 1'b1; top <= top + 3'd1;
                                if (ib == top) emp[top] <= 1'b1; end
                    4'd3, 4'd4: begin c1 <= 1'b0; if (ea) under;
                                we <= 1'b1; wi <= top; emp[top] <= 1'b0;
                                wd <= ea ? INDEF : (na || ra[6:0] == 7'd0 || mant(ra) == 56'd0) ? ra : (code == 4'd3) ? (ra ^ 64'h80) : (ra & ~64'h80); end
                    4'd5: begin top <= 3'd0; emp <= 8'hFF; exc <= 6'd0; sf <= 1'b0; {c3, c2, c1, c0} <= 4'd0; pidx <= 3'd0; end
                    4'd8: begin emp[top] <= 1'b1; top <= top + 3'd1; end
                    4'd9: r0 <= {56'd0, 1'b0, c3, 3'b000, c2, 1'b0, c0};
                    4'd10, 4'd11: begin c1 <= 1'b0;
                                we <= 1'b1; wi <= im1; wd <= full ? INDEF : (code == 4'd10) ? 64'h0000_0000_0000_1041 : 64'd0;
                                top <= im1; emp[im1] <= 1'b0;
                                if (full) begin exc[0] <= 1'b1; sf <= 1'b1; c1 <= 1'b1; end end
                    default: ;
                endcase
            end
            2'd1: if (code == 4'd9) begin            // FSTM
                done <= 1'b1; c1 <= 1'b0;
                if (ea) begin exc[0] <= 1'b1; sf <= 1'b1; r0 <= 64'd0; end
                else if (na) begin exc[0] <= 1'b1; r0 <= 64'd0; end
                else r0 <= ra;
            end else if (code == 4'd8) begin         // FLDM
                c1 <= 1'b0;
                if (full) begin done <= 1'b1; we <= 1'b1; wi <= im1; wd <= INDEF; top <= im1; emp[im1] <= 1'b0; exc[0] <= 1'b1; sf <= 1'b1; c1 <= 1'b1; end
                else begin op <= 4'd8; sa <= din[7]; xa <= {3'd0, din[6:0]} - 10'sd64; ma <= ((din[6:0] == 7'd0) || (mant(din) == 56'd0)) ? 64'd0 : {mant(din), 8'd0}; za <= (din[6:0] == 7'd0) || (mant(din) == 56'd0);
                           zb <= 1'b1; xb <= 10'sd0; mb <= 64'd0; sb <= 1'b0;
                           if (badd(mant(din))) begin done <= 1'b1; exc[0] <= 1'b1; we <= 1'b1; wi <= im1; wd <= INDEF; top <= im1; emp[im1] <= 1'b0; end
                           else st <= S_NA; end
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
                    if (arith) begin we <= 1'b1; wi <= top; wd <= INDEF; emp[top] <= 1'b0; end
                    if (code == 4'd5) begin c3 <= 1'b1; c2 <= 1'b1; c0 <= 1'b1; end
                end else if (na || nb) begin
                    done <= 1'b1; c1 <= 1'b0;
                    if (code == 4'd5) begin exc[0] <= 1'b1; c3 <= 1'b1; c2 <= 1'b1; c0 <= 1'b1; end
                    else if (fps) exc[0] <= 1'b1;
                    else begin we <= 1'b1; wi <= top; wd <= INDEF; end
                end else st <= S_NA;
            end
            endcase
            // operands (used from S_NA on)
            if (kind != 2'd1 || code != 4'd8) begin
                sa <= ra[7]; xa <= {3'd0, ra[6:0]} - 10'sd64; ma <= ((ra[6:0] == 7'd0) || (mant(ra) == 56'd0)) ? 64'd0 : {mant(ra), 8'd0}; za <= (ra[6:0] == 7'd0) || (mant(ra) == 56'd0);
                sb <= rb[7]; xb <= {3'd0, rb[6:0]} - 10'sd64 - kdec; mb <= ((rb[6:0] == 7'd0) || (mant(rb) == 56'd0)) ? 64'd0 : {mant(rb), 8'd0}; zb <= (rb[6:0] == 7'd0) || (mant(rb) == 56'd0);
            end
        end
        S_X2: begin we <= 1'b1; wi <= ib; wd <= acc; emp[ib] <= 1'b0; done <= 1'b1; st <= S_IDLE; end
        // ---- normalization of the operands (values written by FRSTR / loaded unnormalized) ----
        S_NA: if (!za && ma[63:60] == 4'd0) begin ma <= {ma[59:0], 4'd0}; xa <= xa - 10'sd1; end else st <= S_NB;
        S_NB: if (!zb && mb[63:60] == 4'd0) begin mb <= {mb[59:0], 4'd0}; xb <= xb - 10'sd1; end else st <= S_DISP;
        S_DISP: begin
            stk_b <= 1'b0;
            case (op)
            4'd5: begin                                  // compare: C3 C2 C0 = 100 equal, 001 less, 000 greater
                done <= 1'b1; st <= S_IDLE; c1 <= 1'b0; c2 <= 1'b0;
                if (za && zb) begin c3 <= 1'b1; c0 <= 1'b0; end
                else if (za) begin c3 <= 1'b0; c0 <= !sb; end
                else if (zb) begin c3 <= 1'b0; c0 <= sa; end
                else if (sa != sb) begin c3 <= 1'b0; c0 <= sa; end
                else if (xa == xb && ma == mb) begin c3 <= 1'b1; c0 <= 1'b0; end
                else begin c3 <= 1'b0; c0 <= a_lt_b ^ sa; end
                if (popk) begin emp[top] <= 1'b1; emp[top + 3'd1] <= 1'b1; top <= top + 3'd2; end
            end
            4'd8: begin mb <= 64'd0; sb <= sa; cnt <= 5'd0; st <= S_ALN; end           // FLDM: rm := A + 0 (rounding / range checks)
            4'd0, 4'd1: begin
                if (za) begin ma <= 64'd0; xa <= xb; sa <= sb ^ op[0]; sb <= sb ^ op[0]; cnt <= 5'd0; st <= S_ALN; end      // 0 +- B
                else if (zb) begin mb <= 64'd0; sb <= sa; cnt <= 5'd0; st <= S_ALN; end                                      // A +- 0
                else begin
                    // |A| >= |B| after the swap; B is aligned (shifted right) by xa - xb digits
                    if (a_lt_b) begin ma <= mb; mb <= ma; xa <= xb; xb <= xa; sa <= sb ^ op[0]; sb <= sa; cnt <= (-dx > 10'sd16) ? 5'd16 : -dx; end
                    else begin sb <= sb ^ op[0]; cnt <= (dx > 10'sd16) ? 5'd16 : dx; end
                    st <= S_ALN;
                end
            end
            4'd2: begin
                if (za || zb) begin rm <= 64'd0; st <= S_RND; end
                else begin acc <= 64'd0; aux <= 64'd0; qd <= mb[11:8]; cnt <= 5'd14; rs <= sa ^ sb; re <= xa + xb; st <= S_MUL; end
            end
            default: begin                               // 3: divide
                if (zb) begin
                    done <= 1'b1; st <= S_IDLE; c1 <= 1'b0; we <= 1'b1; wi <= top;
                    if (za) begin exc[0] <= 1'b1; wd <= INDEF; end
                    else begin exc[2] <= 1'b1; wd <= packw(sa ^ sb, 7'd127, {14{4'h9}}); end
                end else if (za) begin rm <= 64'd0; st <= S_RND; end
                else begin acc <= 64'd0; aux <= 64'd0; qd <= 4'd0; cnt <= 5'd16; rs <= sa ^ sb; re <= xa - xb; st <= S_DIV0; end
            end
            endcase
        end
        // ---- add / subtract ----
        S_ALN: if (cnt == 5'd0) st <= S_ADD;
               else begin stk_b <= stk_b | (mb[3:0] != 4'd0); mb <= {4'd0, mb[63:4]}; cnt <= cnt - 5'd1; end
        S_ADD: begin
            rs <= sa; re <= xa;
            if (sa == sb) begin
                if (aco) begin rm <= {4'd1, asum[63:4]}; stk_b <= stk_b | (asum[3:0] != 4'd0); re <= xa + 10'sd1; end
                else rm <= asum;
                st <= S_RND;
            end else begin
                // A - B - sticky (exact value = that + a positive amount below the last digit when sticky)
                rm <= asum;
                if (asum == 64'd0 && !stk_b) begin rm <= 64'd0; st <= S_RND; end
                else st <= S_NRM;
            end
        end
        S_NRM: if (rm[63:60] == 4'd0) begin rm <= {rm[59:0], 4'd0}; re <= re - 10'sd1; end else st <= S_RND;
        // ---- multiply: acc += A once per unit of the multiplier digit; then the product shifts one digit into aux ----
        S_MUL: if (qd != 4'd0) begin acc <= asum; qd <= qd - 4'd1; end
               else begin
                   aux <= {acc[3:0], aux[63:4]}; acc <= {4'd0, acc[63:4]}; mb <= {4'd0, mb[63:4]}; qd <= mb[15:12]; cnt <= cnt - 5'd1;
                   if (cnt == 5'd1) st <= S_MFIN;
               end
        S_MFIN: begin   // product = acc[55:0] (14 digits) . aux[63:8] (14 digits); a leading 0 is shifted out by S_NRM (the sticky covers the rest)
            rm <= {acc[55:0], aux[63:56]}; stk_b <= (aux[55:8] != 48'd0); st <= S_NRM;
        end
        // ---- divide: restoring, one trial subtraction per clock; 16 quotient digits ----
        S_DIV0: begin acc <= asum; st <= S_DIV; end
        S_DIV: if (aco) begin acc <= asum; qd <= qd + 4'd1; end
               else begin
                   aux <= {aux[59:0], qd}; qd <= 4'd0; acc <= {acc[59:0], 4'd0}; cnt <= cnt - 5'd1;
                   if (cnt == 5'd1) st <= S_DFIN;
               end
        S_DFIN: begin   // quotient q1.q2..q16 (q1 may be 0: S_NRM)
            stk_b <= (acc != 64'd0); rm <= aux; re <= re + 10'sd1; st <= S_NRM;
        end
        // ---- round (half to even) and write ----
        S_RND: if (fps) begin
            if (code == 4'd7 && ph) begin acc <= fw; ph <= 1'b0; rego <= 1'b1; st <= S_IDLE; end   // FPSDV: x' held, now y'
            else if (code == 4'd6 ? fp_le1 : fp_ge0) begin                                          // step taken
                we <= 1'b1; wi <= top; wd <= fw; qn <= qn + 8'd1; r0 <= {56'd0, qn + 8'd1};
                c1 <= (!fz && !fovf && !funf) ? rup : 1'b0;
                if (fovf) begin exc[3] <= 1'b1; exc[5] <= 1'b1; end
                else if (funf) begin exc[4] <= 1'b1; exc[5] <= 1'b1; end
                else if (!fz && rinx) exc[5] <= 1'b1;
                if (code == 4'd7) st <= S_X3;
                else if (qn == 8'd254) begin done <= 1'b1; st <= S_IDLE; end
                else st <= S_LP;
            end else begin done <= 1'b1; st <= S_IDLE; end
        end else begin
            done <= 1'b1; st <= S_IDLE; c1 <= 1'b0;
            if (op == 4'd8) begin we <= 1'b1; wi <= im1; top <= im1; emp[im1] <= 1'b0; end
            else begin we <= 1'b1; wi <= top; end
            if (rm == 64'd0) begin wd <= 64'd0; end
            else begin : rnd
                reg [55:0] m; reg signed [9:0] e;
                m = rm[63:8]; e = re;
                if (rup) begin if (aco) begin m = {4'd1, 52'd0}; e = e + 10'sd1; end else m = asum[63:8]; end
                if (e + 10'sd64 > 10'sd127) begin exc[3] <= 1'b1; exc[5] <= 1'b1; wd <= packw(rs, 7'd127, {14{4'h9}}); end
                else if (e + 10'sd64 < 10'sd1) begin exc[4] <= 1'b1; exc[5] <= 1'b1; wd <= 64'd0; end
                else begin
                    wd <= packw(rs, e[6:0] + 7'd64, m); c1 <= rup;
                    if (rinx) exc[5] <= 1'b1;
                end
            end
        end
        S_LP: begin rego <= 1'b1; st <= S_IDLE; end
        S_X3: begin we <= 1'b1; wi <= ib; wd <= acc; ph <= 1'b1;
                    if (qn == 8'd255) begin done <= 1'b1; st <= S_IDLE; end else st <= S_LP; end
        default: st <= S_IDLE;
        endcase
    end
endmodule
