// alu_core_s.v - (R8032) 32-bit ALU core in 2 STAGES (32-bit adder split into 2 x 16).
// Stage A (inputs = X2 registers): low 16-bit sum (+ci), logic/shift, sum Z in parallel, hc/sign bits -> B registers.
// Stage B (outputs valid 1 clock later): high 16-bit sum with the carry from stage A, size mask, flags.
// sz: 0 = 8, 1 = 16, 2 = 32 bits; 3 is an alias of 32 bits (there is no 64-bit size).
// 'en' = 0 freezes the B registers (pipeline hold).
module alu_core_s(
    input  wire        clk, en,
    input  wire [31:0] xa, yb, yy,
    input  wire        ci,
    input  wire [21:0] ctl,
    input  wire [1:0]  sz,
    input  wire [7:0]  fin,      // F for stage B (the current F)
    input  wire [7:0]  fin_a,    // REV10: F for stage A (X2): the current F, or the flags of the uop in stage B forwarded (1-clock flag readers)
    output wire [31:0] res,
    output wire [7:0]  fout,
    output wire        cf_nb,    // REV12: C of fout for an 8/16-bit operation, without the high-half adder (flag forwarding to X2)
    output wire [1:0]  xa53,     // bits 5 and 3 of operand A (X/Y flags of BIT n,r)
    output wire        hc12,     // half-carry from bit 11 -> 12 (H flag of the Z80 16-bit adds: ADD/ADC/SBC HL,rr)
    output wire [31:0] res_a     // OPT9: the complete result already in stage A (X2), for forwarding only (flags stay in stage B)
);
    // ---------------- stage A
    wire c_and=ctl[6], c_or=ctl[7], c_xor=ctl[8], c_cpl=ctl[9], c_shl=ctl[10], c_shr=ctl[11], c_sar=ctl[12], c_rol=ctl[13], c_ror=ctl[14];
    wire [31:0] m   = (sz == 2'd0) ? 32'h0000_00FF : (sz == 2'd1) ? 32'h0000_FFFF : 32'hFFFF_FFFF;
    wire [4:0]  msb = (sz == 2'd0) ? 5'd7 : (sz == 2'd1) ? 5'd15 : 5'd31;
    wire [31:0] x = xa, bm = yb, y = yy;
    wire [16:0] lo = {1'b0, x[15:0]} + {1'b0, y[15:0]} + {16'd0, ci};
    wire top = x[msb], low = x[0];
    wire c_insc = ctl[17], c_ins1 = ctl[18], c_daa = ctl[19];
    wire ins = (c_insc & fin_a[0]) | c_ins1;            // bit that enters from below in RL / SLL
    // DAA (8 bits, Z80 rules): adjust 06h if H or low nibble > 9; 60h if C or A > 99h; add or subtract according to N
    wire       daa_lo = fin_a[4] || (x[3:0] > 4'd9);
    wire       daa_c  = fin_a[0] || (x[7:0] > 8'h99);
    wire [7:0] daa_t  = {1'b0, daa_c, daa_c, 1'b0, 1'b0, daa_lo, daa_lo, 1'b0};
    wire [7:0] daa_r  = fin_a[1] ? (x[7:0] - daa_t) : (x[7:0] + daa_t);
    wire       daa_h  = fin_a[1] ? (fin_a[4] && (x[3:0] < 4'd6)) : (x[3:0] > 4'd9);
    // Logic / shift result. The controls are mutually exclusive (one per operation), so the selector is a parallel AND-OR, with no priority
    // chain; DAA only touches the low byte (the rest stays 0) and the shifts share one path to the left and one to the right.
    wire c_lft = c_shl | c_rol, c_rgt = c_shr | c_sar | c_ror;
    wire in_l = (c_rol & top) | (c_shl & ins);                                  // bit entering at the bottom
    wire in_r = (c_sar & top) | (c_ror & low) | (c_shr & c_insc & fin_a[0]);      // bit entering at the top
    wire [31:0] lr_l = ((x << 1) & m) | {31'd0, in_l};
    wire [31:0] lr_r = (x >> 1) | ({31'd0, in_r} << msb);
    wire [31:0] lr = ({32{c_and}} & (x & bm)) | ({32{c_or}} & (x | bm)) | ({32{c_xor}} & (x ^ bm)) | ({32{c_cpl}} & (~x & m)) |
                     ({32{c_lft}} & lr_l) | ({32{c_rgt}} & lr_r) | ({32{ctl[20]}} & ((x << 4) & m)) | ({32{ctl[21]}} & (x >> 4)) |
                     {24'd0, {8{c_daa}} & daa_r};
    wire sh_out = (c_daa & daa_c) | (c_lft & top) | (c_rgt & low);
    wire par_a = ~^lr[7:0];
    wire [31:0] zk = {(x[30:0] | y[30:0]), ci};
    wire za_a  = ((((x ^ y) ^ zk) & m) == 32'd0);      // x+y+ci==0 without waiting for the carry chain
    wire hc_a  = c_daa ? daa_h : (x[4] ^ bm[4] ^ lo[4]);
    wire hc12_a = x[12] ^ bm[12] ^ lo[12];
    wire [31:0] sum_a = x + y + {31'd0, ci};
    assign res_a = ctl[16] ? 32'd0 : ((ctl[5] ? sum_a : lr) & m);
    // stage B registers
    reg [16:0] lo_b; reg [15:0] xh_b, yh_b; reg [31:0] lr_b;
    reg sh_b, par_b, za_b, hc_b, xs_b, ys_b, yb5_b, yb3_b, hc12_b;
    reg [21:0] ctl_b; reg [1:0] xa53_b; assign xa53 = xa53_b; reg [1:0] sz_b;
    always @(posedge clk) if (en) begin
        lo_b <= lo; xh_b <= x[31:16]; yh_b <= y[31:16]; lr_b <= lr; sh_b <= sh_out;
        par_b <= par_a; za_b <= za_a; hc_b <= hc_a; hc12_b <= hc12_a; xa53_b <= {x[5], x[3]}; xs_b <= x[msb]; ys_b <= y[msb];
        yb5_b <= bm[5]; yb3_b <= bm[3]; ctl_b <= ctl; sz_b <= sz;
    end
    // ---------------- stage B (REV4: the flags kept from F are the CURRENT F, written in order by the stage-B uops: a uop issued 1 clock
    // after a flag producer is in stage B right after it; before REV4 F was sampled in stage A, which needed uops >= 2 clocks apart)
    wire keep_c=ctl_b[4], arith=ctl_b[5], is_sub=ctl_b[3], is_cp=ctl_b[15], undef=ctl_b[16];
    wire b_and=ctl_b[6], b_or=ctl_b[7], b_xor=ctl_b[8], b_cpl=ctl_b[9];
    wire is_logic = b_and | b_or | b_xor;
    wire is_shift = ctl_b[10] | ctl_b[11] | ctl_b[12] | ctl_b[13] | ctl_b[14];
    wire b_daa = ctl_b[19];
    assign hc12 = hc12_b;
    wire        big  = sz_b[1];                       // 32-bit size (2 or its alias 3)
    wire [31:0] mb   = (sz_b == 2'd0) ? 32'h0000_00FF : (sz_b == 2'd1) ? 32'h0000_FFFF : 32'hFFFF_FFFF;
    wire [4:0]  msbb = (sz_b == 2'd0) ? 5'd7 : (sz_b == 2'd1) ? 5'd15 : 5'd31;
    wire [16:0] hs   = {1'b0, xh_b} + {1'b0, yh_b} + {16'd0, lo_b[16]};
    wire [31:0] sum  = {hs[15:0], lo_b[15:0]};
    wire [31:0] sres = sum & mb;
    // carry and sign bit: only the 32-bit case depends on the high sum (hs); the others come from lo_b (registered)
    wire cout = big ? hs[16] : (sz_b == 2'd1) ? lo_b[16] : lo_b[8];
    wire rs   = big ? hs[15] : (sz_b == 2'd1) ? lo_b[15] : lo_b[7];
    wire ovf  = (xs_b == ys_b) && (rs != xs_b);
    wire [31:0] r = arith ? sres : lr_b;
    assign res = (undef ? 32'd0 : r) & mb;
    wire c_o = arith ? (keep_c ? fin[0] : (is_sub ? ~cout : cout)) : ((is_shift | b_daa) ? sh_b : 1'b0);
    wire s_o = arith ? rs : lr_b[msbb];
    wire zl_b = ((lr_b & mb) == 32'd0);                 // Z of the logic path: computed in stage B (cuts the stage A path)
    wire z_o = arith ? za_b : zl_b;
    wire [7:0] f_nor;
    assign f_nor[7] = s_o;
    assign f_nor[6] = z_o;
    assign f_nor[5] = is_cp ? yb5_b : r[5];
    assign f_nor[4] = (arith | b_daa) ? hc_b : (b_and | b_cpl);
    assign f_nor[3] = is_cp ? yb3_b : r[3];
    assign f_nor[2] = arith ? ovf : (is_logic | is_shift | b_daa) ? par_b : (b_cpl ? fin[2] : 1'b0);
    assign f_nor[1] = arith ? is_sub : b_daa ? fin[1] : b_cpl;
    assign f_nor[0] = b_cpl ? fin[0] : c_o;
    assign fout = undef ? fin : b_cpl ? {fin[7], fin[6], f_nor[5:0]} : f_nor;
    wire cout_nb = (sz_b == 2'd1) ? lo_b[16] : lo_b[8];
    assign cf_nb = (undef | b_cpl) ? fin[0] : arith ? (keep_c ? fin[0] : (is_sub ? ~cout_nb : cout_nb)) : ((is_shift | b_daa) ? sh_b : 1'b0);
endmodule

// r8032_bitu - REV14 bit unit (uop bit 103): barrel shifts/rotates by n, CLZ, POPC, BSWAP, sign extension and bit fields.
// Combinational, evaluated in X3 from the registered X2 operands (a = xa masked by size, b = yb, old = old destination value); its
// result is registered into M and delivered like a load (dependents wait 3 clocks, forwarding from M), so it is off the X2 / X3 ALU paths.
// op (uop alu field): 0 SHL, 2 SHR, 4 SAR, 5 ROL, 6 ROR (n = b[4:0]; W rotates are modulo 16), 7 CLZ, 11 POPC, 12 BSWAP, 13 SEXB, 14 SEXW,
// 15 BFEXT, 16 BFEXS (r = field of a at pos = b[4:0], length len = b[13:8], 1..32, zero / sign extended), 19 BFINS (r = old with the field
// pos/len replaced by the low len bits of a). The codes avoid the alu_prep operand transforms (8, 9, 10) and the X2 flag readers (1, 3, 17, 18, 20).
// Flags: S, Z, X, Y, P (low byte) from the result, H = N = 0; C = last bit shifted out (SHL/SHR/SAR, 0 when n = 0), bit rotated into the
// other end (ROL/ROR), operand = 0 (CLZ), otherwise 0.
module r8032_bitu(
    input  wire [31:0] a, b, old,
    input  wire [4:0]  op,
    input  wire [1:0]  sz,
    output reg  [31:0] r,
    output wire [7:0]  f
);
    localparam SHL = 5'd0, SHR = 5'd2, SAR = 5'd4, ROL = 5'd5, ROR = 5'd6, CLZ = 5'd7, POPC = 5'd11, BSW = 5'd12, SXB = 5'd13, SXW = 5'd14,
               BFX = 5'd15, BFS = 5'd16, BFI = 5'd19;
    wire        big = sz[1];
    wire [31:0] m   = big ? 32'hFFFF_FFFF : 32'h0000_FFFF;
    wire [4:0]  n   = b[4:0];
    wire [5:0]  len = b[13:8];
    wire [5:0]  sz6 = big ? 6'd32 : 6'd16;
    wire [4:0]  k   = big ? n : {1'b0, n[3:0]};
    wire [31:0] rot = big ? a : {a[15:0], a[15:0]};
    wire        sgn = big ? a[31] : a[15];
    wire [31:0] asx = big ? a : {{16{a[15]}}, a[15:0]};
    // one funnel shifter for every shift / rotate / field: window [s+31:s] of {hi, lo}; the bit below the window is the last bit shifted out right
    reg [31:0] hi, lo; reg [5:0] s;
    always @* begin
        hi = 32'd0; lo = a; s = 6'd0;
        case (op)
            SHL, BFI: begin hi = a; lo = 32'd0; s = 6'd32 - {1'b0, n}; end
            SHR, BFX, BFS: s = {1'b0, n};
            SAR: begin hi = {32{sgn}}; lo = asx; s = {1'b0, n}; end
            ROL: begin hi = rot; lo = rot; s = sz6 - {1'b0, k}; end
            ROR: begin hi = rot; lo = rot; s = {1'b0, k}; end
            default: ;
        endcase
    end
    wire [64:0] fo = {hi, lo, 1'b0} >> s;
    wire [31:0] sh = fo[32:1];
    wire        c_r = fo[0];
    wire [5:0]  ci  = sz6 - {1'b0, n};
    wire        c_l = (n != 5'd0) && ({1'b0, n} <= sz6) && a[ci[4:0]];
    // thermometer masks: bit i set when i < t (t = 0..32+)
    function [31:0] therm(input [6:0] t); integer i; begin for (i = 0; i < 32; i = i + 1) therm[i] = (i < t); end endfunction
    wire [31:0] mlen = therm({1'b0, len});
    wire [31:0] mins = therm({1'b0, len} + {2'b00, n}) & ~therm({2'b00, n});
    wire [4:0]  lm1 = len[4:0] - 5'd1;
    wire        fsg = (len != 6'd0) && sh[lm1];
    // count leading zeros (W: within 16 bits) and population count
    wire [31:0] cx = big ? a : {a[15:0], 16'hFFFF};
    reg [5:0] clz; reg [5:0] pop; integer j;
    always @* begin
        clz = 6'd32;
        for (j = 0; j < 32; j = j + 1) if (cx[j]) clz = 6'd31 - j[5:0];
        pop = 6'd0;
        for (j = 0; j < 32; j = j + 1) pop = pop + {5'd0, a[j]};
    end
    reg c;
    always @* begin
        c = 1'b0;
        case (op)
            SHL: begin r = sh & m; c = c_l; end
            SHR, SAR: begin r = sh & m; c = c_r; end
            ROL: begin r = sh & m; c = (n != 5'd0) && sh[0]; end
            ROR: begin r = sh & m; c = (n != 5'd0) && (big ? sh[31] : sh[15]); end
            CLZ: begin r = {26'd0, clz}; c = (clz == sz6); end
            POPC: r = {26'd0, pop};
            BSW: r = big ? {a[7:0], a[15:8], a[23:16], a[31:24]} : {16'd0, a[7:0], a[15:8]};
            SXB: r = {{24{a[7]}}, a[7:0]};
            SXW: r = {{16{a[15]}}, a[15:0]};
            BFX: r = sh & mlen;
            BFS: r = (sh & mlen) | (fsg ? ~mlen : 32'd0);
            BFI: r = (old & ~mins) | (sh & mins);
            default: r = 32'd0;
        endcase
    end
    wire [31:0] rm = r & m;
    assign f = {big ? rm[31] : rm[15], rm == 32'd0, rm[5], 1'b0, rm[3], ~^rm[7:0], 1'b0, c};
endmodule
