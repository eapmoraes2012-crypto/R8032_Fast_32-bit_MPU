// fpu_d53.v - arithmetic core of the R8032 FPU: IEEE double operands and results, 53-bit precision. Reduced version of the R8064 core
// (08_fpu/rtl/fpu_seq.v): same datapath (68-bit working register X, ONE adder, multiplication with 4 DSP blocks, bit-by-bit division and root),
// same operation codes and rounding modes, but:
//   * one register format (double) and one precision (53 bits); single (24 bits) only in ST32, the integer position in FIST / RNDINT;
//   * no denormals: a denormal operand is a zero (DE), a result below 2^-1022 after rounding is a zero (UE + PE);
//   * a NaN operand gives the INDEFINITE (IE only if it is signaling): no NaN payload selection; the 80-bit unsupported formats only in LD80;
//   * 13-bit exponent arithmetic (LD80 clamps the extended exponent).
// Reference model, bit by bit: ../ref/fpref53.py.
// Operations (op): 0 ADD, 1 SUB, 2 MUL, 3 DIV, 4 SQRT, 5 CMP, 6 FILD (int64), 7 FIST (int64), 8 RNDINT, 9 LD32 (float -> double),
// 10 LD80 (80-bit extended -> double), 11 ST32 (double -> float). a (80 bits: only LD80 uses the top 16), b, op, rc must stay STABLE from
// 'start' until the next 'start'. Outputs (valid from 'done' to the next 'start'): res (double; int64 in FIST; float in res[31:0] in ST32),
// flags {PE,UE,OE,ZE,DE,IE}, up (C1), cc {c3,c2,c0} (CMP only).
// X: [67] carry, [66:3] significand (bit 66 = integer bit; a double uses [66:14]), [2:0] guard / rounding / sticky as in the R8064 core.
module fpu_d53(
    input  wire        clk, rst, start,
    input  wire [3:0]  op,
    input  wire [1:0]  rc,
    input  wire [79:0] a,
    input  wire [63:0] b,
    output wire        busy,
    output reg         done,
    output wire [63:0] res,
    output reg  [5:0]  flags,
    output reg         up,
    output reg  [2:0]  cc
);
    localparam OP_ADD = 0, OP_SUB = 1, OP_MUL = 2, OP_DIV = 3, OP_SQRT = 4, OP_CMP = 5, OP_FILD = 6, OP_FIST = 7, OP_RND = 8, OP_LD32 = 9, OP_LD80 = 10, OP_ST32 = 11;
    localparam [4:0] S_IDLE = 0, S_LD = 1, S_C0 = 2, S_C = 3, S_DEC = 4, S_OP = 5, S_SHR = 6, S_NRM = 7, S_AD0 = 8, S_AD0B = 9, S_AD1 = 10, S_AD2 = 11,
                     S_ML1 = 12, S_ML2 = 13, S_DV0 = 14, S_DV1 = 15, S_DV2 = 16, S_DV3 = 17, S_SQ0 = 18, S_SQ0B = 19, S_SQA = 20, S_SQB = 21, S_SQC = 22,
                     S_SQD = 23, S_SQE = 24, S_RI = 25, S_RI2 = 26, S_NEG = 27, S_RP0 = 28, S_RP2 = 29, S_RP3 = 30, S_FIN = 31;
    localparam [67:0] XINF = {1'b0, 64'h8000_0000_0000_0000, 3'd0};
    reg [4:0] st, ret;
    reg [67:0] X; reg [65:0] MA, MB; reg [79:0] PR; reg signed [12:0] EA, EB; reg [6:0] cn;
    reg sr, subr, mlt, meq, odd, sk; reg [1:0] emode;    // emode: 0 normal (exponent EA; zero if X = 0), 1 infinity / NaN (X holds the significand), 2 raw integer
    assign busy = (st != S_IDLE);
    // ---- classification of the double operands (a denormal is a zero) ----
    wire sa = a[63], sb = b[63]; wire [10:0] xa = a[62:52], xb = b[62:52]; wire fa0 = (a[51:0] == 52'd0), fb0 = (b[51:0] == 52'd0);
    wire za = (xa == 11'd0), zb = (xb == 11'd0), da = za && !fa0, db = zb && !fb0;
    wire ia = (xa == 11'h7FF) && fa0, ib = (xb == 11'h7FF) && fb0, na = (xa == 11'h7FF) && !fa0, nbn = (xb == 11'h7FF) && !fb0;
    wire [63:0] ma = {!za, a[51:0], 11'd0}, mb = {!zb, b[51:0], 11'd0};
    wire two = (op == OP_ADD) || (op == OP_SUB) || (op == OP_MUL) || (op == OP_DIV) || (op == OP_CMP);
    wire one = (op == OP_SQRT) || (op == OP_FIST) || (op == OP_RND) || (op == OP_ST32);
    wire ari = (op == OP_ADD) || (op == OP_SUB) || (op == OP_MUL) || (op == OP_DIV) || (op == OP_SQRT) || (op == OP_RND);
    wire st32 = (op == OP_ST32), l80 = (op == OP_LD80);
    wire fde = (one && da) || (two && (da || db));
    wire sbe = sb ^ (op == OP_SUB);
    wire n_any = na || (two && nbn);
    wire snan = (na && !a[51]) || (two && nbn && !b[51]);
    // LD32: float operand in a[31:0]
    wire fs = a[31]; wire [7:0] fe = a[30:23]; wire f0 = (a[22:0] == 23'd0);
    // LD80: extended operand
    wire [14:0] ex = a[78:64]; wire ej = a[63]; wire efr0 = (a[62:0] == 63'd0);
    wire signed [16:0] ex_ub = $signed({2'b00, ex}) - 17'sd16383;
    wire signed [12:0] ex_cl = (ex_ub > 17'sd2000) ? 13'sd2000 : (ex_ub < -17'sd2000) ? -13'sd2000 : ex_ub[12:0];
    wire xlt = xa < xb, xeq = (xa == xb);
    wire mag_gt = xeq ? (!mlt && !meq) : !xlt, mag_eq = xeq && meq;
    // ---- rounding parameters: psel 0 = 24 bits (ST32), 1 = 53 bits, 2 = integer position (FIST / RNDINT) ----
    wire [1:0] psel = st32 ? 2'd0 : (op == OP_FIST || op == OP_RND) ? 2'd2 : 2'd1;
    wire signed [12:0] emin = st32 ? -13'sd126 : -13'sd1022;
    wire signed [12:0] emax = st32 ? 13'sd127 : 13'sd1023;
    wire rb  = (psel == 2'd0) ? X[42] : (psel == 2'd1) ? X[13] : X[2];
    wire stk = (psel == 2'd0) ? |X[41:0] : (psel == 2'd1) ? |X[12:0] : |X[1:0];
    wire lsb = (psel == 2'd0) ? X[43] : (psel == 2'd1) ? X[14] : X[3];
    wire inex = rb | stk;
    wire inc = (rc == 2'd0) ? (rb && (stk || lsb)) : (rc == 2'd1) ? (inex && sr) : (rc == 2'd2) ? (inex && !sr) : 1'b0;
    wire [67:0] one_l = (psel == 2'd0) ? (68'd1 << 43) : (psel == 2'd1) ? (68'd1 << 14) : (68'd1 << 3);
    wire [67:0] msk_l = (psel == 2'd0) ? {25'h1FFFFFF, 43'd0} : (psel == 2'd1) ? {54'h3FFFFFFFFFFFFF, 14'd0} : {65'h1FFFFFFFFFFFFFFFF, 3'd0};
    wire [63:0] maxm = (psel == 2'd0) ? {24'hFFFFFF, 40'd0} : {53'h1FFFFFFFFFFFFF, 11'd0};
    wire inf_r = (rc == 2'd0) || (rc == 2'd2 && !sr) || (rc == 2'd1 && sr);
    wire signed [12:0] dexp = EA - EB;
    wire [12:0] dabs = dexp[12] ? -dexp : dexp;
    wire bbig = dexp[12] || (dexp == 0 && mlt);
    // ---- the sources of X ----
    wire [67:0] xma = {1'b0, MA[63:0], 3'd0}, xmb = {1'b0, MB[63:0], 3'd0};
    wire [67:0] shr4 = {4'd0, X[67:5], |X[4:0]}, shr1 = {1'b0, X[67:2], |X[1:0]};
    wire [67:0] shl4 = {X[63:0], 4'd0}, shl1 = {X[66:0], (st == S_SQA || st == S_SQB) && MB[65]};
    wire [67:0] qf = {1'b0, MB[65:0], sk};
    // ---- the single adder: SUM = L +/- R (in subtraction SUM[68] = 1 when L >= R) ----
    reg [67:0] L, R; reg sub; reg [67:0] smk;
    always @* begin
        L = X; R = xma; sub = 1'b1; smk = {68{1'b1}};
        case (st)
            S_AD1: begin L = xma; R = X; sub = subr; end
            S_ML1: sub = 1'b0;
            S_SQC: R = {1'b0, MA[64:0], 2'b01};
            S_NEG: begin L = 68'd0; R = X; smk = {1'b0, {67{1'b1}}}; end
            S_RI, S_RP2: begin R = inc ? one_l : 68'd0; sub = 1'b0; smk = msk_l; end
            default: ;                                                          // S_C, S_DV1: X - MA
        endcase
    end
    wire [68:0] SUM = {1'b0, L} + {1'b0, sub ? ~R : R} + {68'd0, sub};
    wire ge = SUM[68]; wire sz = (SUM[67:0] == 68'd0); wire [67:0] sumk = SUM[67:0] & smk;
    wire xz = (X == 68'd0);
    // ---- multiplication step: X <- sticky shift by 16 of (X + (MA x MB[15:0]) << 3) (the R8064 REV54 scheme) ----
    wire [83:0] msum = {16'd0, X} + {1'b0, PR, 3'd0};
    // ---- result ----
    wire [12:0] eb64 = EA + 13'sd1023, eb32 = EA + 13'sd127;
    wire [10:0] ef = (emode == 2'd1) ? 11'h7FF : X[66] ? (st32 ? {3'd0, eb32[7:0]} : eb64[10:0]) : 11'd0;
    assign res = (emode == 2'd2) ? X[66:3] : st32 ? {32'd0, sr, ef[7:0], X[65:43]} : {sr, ef, X[65:14]};
    always @(posedge clk) begin
        done <= 1'b0;
        if (rst) begin st <= S_IDLE; flags <= 0; up <= 0; cc <= 0; emode <= 0; X <= 0; sr <= 0; EA <= 0; end
        else case (st)
            S_IDLE: if (start) begin st <= S_LD; up <= 1'b0; cc <= 3'd0; flags <= 6'd0; emode <= 2'd0; sk <= 1'b0; end
            S_LD: begin MA <= l80 ? {2'b00, a[63:0]} : {2'b00, ma}; MB <= {2'b00, mb}; EA <= l80 ? ex_cl : $signed({2'b00, xa}) - 13'sd1023; EB <= $signed({2'b00, xb}) - 13'sd1023;
                        ret <= S_DEC; st <= S_C0; end
            S_C0: begin X <= xmb; st <= S_C; end
            S_C: begin mlt <= ge && !sz; meq <= sz; st <= ret; end                // X = MB against MA
            S_DEC: begin
                flags <= {4'd0, fde, 1'b0}; sr <= sa; st <= S_OP; X <= 68'd0;
                if (ari && n_any) begin sr <= 1'b1; X <= {1'b0, 64'hC000_0000_0000_0000, 3'd0}; emode <= 2'd1; flags <= {4'd0, fde, snan}; st <= S_FIN; end
                else case (op)
                    OP_ADD, OP_SUB: begin
                        if (ia || ib) begin
                            st <= S_FIN; emode <= 2'd1; X <= XINF; sr <= ia ? sa : sbe;
                            if (ia && ib && sa != sbe) begin sr <= 1'b1; X <= {1'b0, 64'hC000_0000_0000_0000, 3'd0}; flags <= {4'd0, fde, 1'b1}; end
                        end else if (za && zb) begin sr <= (sa == sbe) ? sa : (rc == 2'd1); st <= S_FIN; end
                        else if (za) begin sr <= sbe; X <= xmb; EA <= EB; st <= S_RP0; end
                        else if (zb) begin X <= xma; st <= S_RP0; end
                    end
                    OP_MUL: begin
                        sr <= sa ^ sb;
                        if ((ia && zb) || (za && ib)) begin sr <= 1'b1; X <= {1'b0, 64'hC000_0000_0000_0000, 3'd0}; emode <= 2'd1; flags <= {4'd0, fde, 1'b1}; st <= S_FIN; end
                        else if (ia || ib) begin X <= XINF; emode <= 2'd1; st <= S_FIN; end
                        else if (za || zb) st <= S_FIN;
                    end
                    OP_DIV: begin
                        sr <= sa ^ sb;
                        if ((ia && ib) || (za && zb)) begin sr <= 1'b1; X <= {1'b0, 64'hC000_0000_0000_0000, 3'd0}; emode <= 2'd1; flags <= {4'd0, fde, 1'b1}; st <= S_FIN; end
                        else if (zb) begin X <= XINF; emode <= 2'd1; flags <= {3'd0, 1'b1, fde, 1'b0}; st <= S_FIN; end
                        else if (ia) begin X <= XINF; emode <= 2'd1; st <= S_FIN; end
                        else if (ib || za) st <= S_FIN;
                    end
                    OP_SQRT: begin
                        sr <= 1'b0;
                        if (za) begin sr <= sa; st <= S_FIN; end
                        else if (sa) begin sr <= 1'b1; X <= {1'b0, 64'hC000_0000_0000_0000, 3'd0}; emode <= 2'd1; flags <= {4'd0, fde, 1'b1}; st <= S_FIN; end
                        else if (ia) begin X <= XINF; emode <= 2'd1; st <= S_FIN; end
                    end
                    OP_CMP: begin
                        st <= S_FIN; sr <= 1'b0;                                       // res = 0 (only cc matters)
                        if (na || nbn) begin cc <= 3'd7; flags <= {4'd0, fde, 1'b1}; end
                        else if (za && zb) cc <= 3'd4;
                        else if (za) cc <= {2'b00, !sb};
                        else if (zb) cc <= {2'b00, sa};
                        else if (sa == sb && mag_eq) cc <= 3'd4;
                        else if (sa != sb) cc <= {2'b00, sa};
                        else cc <= {2'b00, mag_gt ? sa : !sa};
                    end
                    OP_FILD: begin
                        flags <= 6'd0; sr <= a[63] && (a[63:0] != 64'd0); X <= {1'b0, a[63:0], 3'd0}; EA <= 13'sd63; ret <= S_RP0;
                        st <= (a[63:0] == 64'd0) ? S_FIN : a[63] ? S_NEG : S_NRM;
                    end
                    OP_FIST: begin
                        if (na || ia) begin X <= XINF; emode <= 2'd2; flags <= {4'd0, fde, 1'b1}; st <= S_FIN; end
                        else if (za) begin emode <= 2'd2; st <= S_FIN; end
                    end
                    OP_RND: begin
                        if (ia) begin X <= XINF; emode <= 2'd1; st <= S_FIN; end
                        else if (za) st <= S_FIN;
                    end
                    OP_LD32: begin
                        flags <= 6'd0; sr <= fs; st <= S_FIN; X <= {1'b0, 1'b1, a[22:0], 43'd0}; EA <= $signed({5'd0, fe}) - 13'sd127;
                        if (fe == 8'hFF) begin
                            emode <= 2'd1;
                            if (f0) X <= XINF; else begin X <= {1'b0, 2'b11, a[21:0], 43'd0}; flags <= {5'd0, !a[22]}; end
                        end else if (fe == 8'd0) begin X <= 68'd0; flags <= {4'd0, !f0, 1'b0}; end
                    end
                    OP_LD80: begin
                        flags <= 6'd0; sr <= a[79];
                        if (ex == 15'h7FFF) begin
                            st <= S_FIN; emode <= 2'd1;
                            if (!ej) begin sr <= 1'b1; X <= {1'b0, 64'hC000_0000_0000_0000, 3'd0}; flags <= 6'd1; end
                            else if (efr0) X <= XINF;
                            else begin X <= {1'b0, 2'b11, a[61:0], 3'd0}; flags <= {5'd0, !a[62]}; end
                        end else if (ex == 15'd0) begin
                            st <= S_FIN;
                            if (ej) begin sr <= 1'b1; X <= {1'b0, 64'hC000_0000_0000_0000, 3'd0}; emode <= 2'd1; flags <= 6'd1; end
                            else if (!efr0) flags <= 6'b110010;                      // extended denormal: DE + UE + PE, result zero
                        end else if (!ej) begin sr <= 1'b1; X <= {1'b0, 64'hC000_0000_0000_0000, 3'd0}; emode <= 2'd1; flags <= 6'd1; st <= S_FIN; end
                        else begin X <= {1'b0, a[63:0], 3'd0}; st <= S_RP0; end
                    end
                    OP_ST32: begin
                        if (na) begin X <= {1'b0, 2'b11, a[50:0], 14'd0}; emode <= 2'd1; flags <= {4'd0, fde, !a[51]}; st <= S_FIN; end
                        else if (ia) begin X <= XINF; emode <= 2'd1; st <= S_FIN; end
                        else if (za) st <= S_FIN;
                        else begin X <= xma; st <= S_RP0; end
                    end
                    default: begin sr <= 1'b1; X <= {1'b0, 64'hC000_0000_0000_0000, 3'd0}; emode <= 2'd1; flags <= 6'd1; st <= S_FIN; end
                endcase
            end
            S_OP: begin
                case (op)
                    OP_ADD, OP_SUB: begin ret <= S_AD0; st <= S_C0; end
                    OP_MUL: begin X <= 68'd0; cn <= 7'd4; EA <= EA + EB + 13'sd1; st <= S_ML1; end
                    OP_DIV: begin X <= xma; EA <= EA - EB; st <= S_DV0; end
                    OP_SQRT: begin MB <= MA; MA <= 66'd0; X <= 68'd0; odd <= EA[0]; EA <= {EA[12], EA[12:1]}; cn <= 7'd66; st <= S_SQ0; end
                    OP_FIST, OP_RND: begin
                        X <= xma;
                        if (EA >= 13'sd63) begin
                            st <= S_FIN;
                            if (op == OP_FIST) begin
                                X <= XINF; emode <= 2'd2;
                                if (!(EA == 13'sd63 && sa && MA[63:0] == 64'h8000_0000_0000_0000)) flags <= flags | 6'd1;
                            end else emode <= 2'd0;                                    // RNDINT: |x| >= 2^63 is already an integer
                        end else begin cn <= ((13'sd63 - EA) > 13'sd68) ? 7'd68 : (7'd63 - EA[6:0]); ret <= S_RI; st <= S_SHR; end
                    end
                    default: begin X <= xma; st <= S_RP0; end
                endcase
            end
            // ---- routines: X >> cn (with sticky) and left normalization ----
            S_SHR: begin
                if (cn >= 7'd4) begin X <= shr4; cn <= cn - 7'd4; end
                else if (cn != 7'd0) begin X <= shr1; cn <= cn - 7'd1; end
                else st <= ret;
            end
            S_NRM: begin
                if (X[66] || X[66:0] == 67'd0) st <= ret;
                else if (X[66:63] == 4'd0) begin X <= shl4; EA <= EA - 13'sd4; end
                else begin X <= shl1; EA <= EA - 13'sd1; end
            end
            // ---- add / subtract: the larger goes in MA, the smaller goes to X and is aligned ----
            S_AD0: begin
                subr <= (sa != sbe); sr <= bbig ? sbe : sa; cn <= (dabs > 13'd68) ? 7'd68 : dabs[6:0];
                if (bbig) begin MA <= MB; MB <= MA; EA <= EB; end
                st <= S_AD0B;
            end
            S_AD0B: begin X <= xmb; ret <= S_AD1; st <= S_SHR; end
            S_AD1: begin X <= sumk; st <= S_AD2; end
            S_AD2: begin
                if (subr && xz) begin sr <= (rc == 2'd1); st <= S_FIN; end
                else begin ret <= S_RP2; st <= X[67] ? S_RP0 : S_NRM; end
            end
            // ---- multiplication: 16 multiplier bits per step (4 DSP blocks), 2 clocks per step ----
            S_ML1: begin PR <= MA[63:0] * MB[15:0]; st <= S_ML2; end
            S_ML2: begin
                X <= {msum[83:17], |msum[16:0]}; MB <= {16'd0, MB[65:16]}; cn <= cn - 7'd1;
                if (cn == 7'd1) begin ret <= S_RP0; st <= S_NRM; end else st <= S_ML1;
            end
            // ---- division: X = remainder, MA = divisor, MB = quotient (66 bits); 2 clocks per bit ----
            S_DV0: begin MA <= MB; MB <= 66'd0; cn <= 7'd66; st <= S_DV1; end
            S_DV1: begin if (ge) X <= sumk; MB <= {MB[64:0], ge}; st <= S_DV2; end
            S_DV2: begin
                cn <= cn - 7'd1;
                if (cn == 7'd1) begin sk <= !xz; st <= S_DV3; end else begin X <= shl1; st <= S_DV1; end
            end
            S_DV3: begin X <= qf; ret <= S_RP0; st <= S_NRM; end
            // ---- root: X = remainder, MA = root, MB = radicand (1 bit per clock comes out at the top); 3 clocks per bit ----
            S_SQ0: begin MB <= {MB[64:0], 1'b0}; st <= odd ? S_SQ0B : S_SQA; end
            S_SQ0B: begin MB <= {MB[64:0], 1'b0}; st <= S_SQA; end
            S_SQA: begin X <= shl1; MB <= {MB[64:0], 1'b0}; st <= S_SQB; end
            S_SQB: begin X <= shl1; MB <= {MB[64:0], 1'b0}; st <= S_SQC; end
            S_SQC: begin
                if (ge) X <= sumk; MA <= {MA[64:0], ge}; cn <= cn - 7'd1;
                st <= (cn == 7'd1) ? S_SQD : S_SQA;
            end
            S_SQD: begin MB <= MA; sk <= !xz; st <= S_SQE; end
            S_SQE: begin X <= qf; st <= S_RP2; end
            // ---- FIST / RNDINT: rounds to integer ----
            S_RI: begin X <= sumk; if (inex) flags <= flags | 6'b100000; up <= inc && inex; st <= S_RI2; end
            S_RI2: begin
                st <= S_FIN;
                if (op == OP_FIST) begin
                    emode <= 2'd2; ret <= S_FIN;
                    if (!sa && X[66]) begin up <= 1'b0; X <= XINF; flags <= {4'd0, fde, 1'b1}; end
                    else if (sa) st <= S_NEG;
                end else if (X[66:3] != 64'd0) begin EA <= 13'sd63; ret <= S_FIN; st <= S_NRM; end
            end
            S_NEG: begin X <= sumk; st <= (op == OP_FILD) ? S_NRM : S_FIN; end                                 // X := -X (64 bits); used by FIST and FILD
            // ---- round and pack: round at the precision position (unbounded exponent), then the range (overflow / flush to zero) ----
            S_RP0: begin if (X[67]) begin X <= shr1; EA <= EA + 13'sd1; end st <= S_RP2; end
            S_RP2: begin X <= sumk; flags <= flags | {inex, 5'd0}; up <= inc && inex; st <= S_RP3; end
            S_RP3: begin
                if (X[67]) begin X <= shr1; EA <= EA + 13'sd1; end
                else begin
                    st <= S_FIN;
                    if (X[66] && EA > emax) begin
                        up <= inf_r; flags <= flags | 6'b101000;
                        if (inf_r) begin X <= XINF; emode <= 2'd1; end else begin X <= {1'b0, maxm, 3'd0}; EA <= emax; end
                    end else if (X[66] && EA < emin) begin
                        X <= 68'd0; up <= 1'b0; flags <= flags | 6'b110000;                // flush to zero
                    end
                end
            end
            S_FIN: begin done <= 1'b1; st <= S_IDLE; end
            default: st <= S_IDLE;
        endcase
    end
endmodule
