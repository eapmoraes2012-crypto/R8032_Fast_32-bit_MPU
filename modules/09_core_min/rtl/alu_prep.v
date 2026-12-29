// alu_prep.v - (R8032, 32 bits) R-stage logic: selects operands and decodes the ALU control (register the output before the X stage).
// ctl: [0] inv  [1] cin1  [2] cin0  [3] is_sub  [4] keep_c  [5] arith  [6] and  [7] or  [8] xor  [9] cpl
//      [10] shl [11] shr  [12] sar  [13] rol    [14] ror   [15] cp     [16] undef
//      [17] insc (SHL/SHR insert the old C: RL/RR)  [18] ins1 (SHL inserts 1: SLL)  [19] daa (8-bit decimal adjust)
//      [20] shl4 / [21] shr4 (4-bit shift without flags: RLD/RRD)
// ci (in the core) = cin1 ? (fin[0] ^ cin0) : cin0
module alu_prep(
    input  wire [31:0] a,
    input  wire [31:0] b,
    input  wire [4:0]  op,
    input  wire [1:0]  sz,
    input  wire [7:0]  fin,
    input  wire        one4,   // REV14: INC/DEC step 4 (word-mode LDIR iteration)
    output wire [31:0] xa,     // X operand already masked by size
    output wire [31:0] yb,     // operand B masked (without inversion)
    output wire [31:0] yy,     // adder operand Y (masked, with inversion)
    output wire        ci,     // carry-in already resolved
    output reg  [21:0] ctl
);
    // (REV44: operands by 1-bit selectors instead of a wide case - the case became ~4 thousand cells in yosys)
    reg [31:0] xr, br_;
    localparam ADD=5'd0, ADC=5'd1, SUB=5'd2, SBC=5'd3, AND_=5'd4, OR_=5'd5, XOR_=5'd6, CP=5'd7,
               INC=5'd8, DEC=5'd9, NEG=5'd10, CPL=5'd11, SHL=5'd12, SHR=5'd13, SAR=5'd14, ROL=5'd15, ROR=5'd16,
               RL=5'd17, RR=5'd18, SLL=5'd19, DAA=5'd20, SHL4=5'd21, SHR4=5'd22;
    wire is_neg = (op == NEG);
    wire is_one = (op == INC) || (op == DEC);
    always @* begin
        xr  = is_neg ? 32'd0 : a;
        br_ = is_neg ? a : (is_one ? (one4 ? 32'd4 : 32'd1) : b);
        ctl = 22'd0;
        case (op)
            ADD: ctl[5] = 1'b1;
            ADC: begin ctl[5] = 1'b1; ctl[1] = 1'b1; end
            SUB: begin ctl[5] = 1'b1; ctl[0] = 1'b1; ctl[2] = 1'b1; ctl[3] = 1'b1; end
            CP:  begin ctl[5] = 1'b1; ctl[0] = 1'b1; ctl[2] = 1'b1; ctl[3] = 1'b1; ctl[15] = 1'b1; end
            SBC: begin ctl[5] = 1'b1; ctl[0] = 1'b1; ctl[1] = 1'b1; ctl[2] = 1'b1; ctl[3] = 1'b1; end
            INC: begin ctl[5] = 1'b1; ctl[4] = 1'b1; end
            DEC: begin ctl[5] = 1'b1; ctl[0] = 1'b1; ctl[2] = 1'b1; ctl[3] = 1'b1; ctl[4] = 1'b1; end
            NEG: begin ctl[5] = 1'b1; ctl[0] = 1'b1; ctl[2] = 1'b1; ctl[3] = 1'b1; end
            AND_: ctl[6] = 1'b1;
            OR_:  ctl[7] = 1'b1;
            XOR_: ctl[8] = 1'b1;
            CPL:  ctl[9] = 1'b1;
            SHL:  ctl[10] = 1'b1;
            SHR:  ctl[11] = 1'b1;
            SAR:  ctl[12] = 1'b1;
            ROL:  ctl[13] = 1'b1;
            ROR:  ctl[14] = 1'b1;
            RL:   begin ctl[10] = 1'b1; ctl[17] = 1'b1; end
            RR:   begin ctl[11] = 1'b1; ctl[17] = 1'b1; end
            SLL:  begin ctl[10] = 1'b1; ctl[18] = 1'b1; end
            DAA:  ctl[19] = 1'b1;
            SHL4: ctl[20] = 1'b1;
            SHR4: ctl[21] = 1'b1;
            default: ctl[16] = 1'b1;
        endcase
    end
    wire [31:0] m = (sz == 2'd0) ? 32'h0000_00FF : (sz == 2'd1) ? 32'h0000_FFFF : 32'hFFFF_FFFF;   // R8032: sz 2/3 = 32 bits
    assign xa = xr & m;
    assign yb = br_ & m;
    assign yy = (br_ ^ {32{ctl[0]}}) & m;
    assign ci = ctl[1] ? (fin[0] ^ ctl[2]) : ctl[2];
endmodule
