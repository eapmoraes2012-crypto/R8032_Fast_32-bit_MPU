// mul_unit.v - R8032 multiplier (4 18x18 multipliers in parallel, in DSP).
//   sz: 0=8, 1=16, 2=32 bits (3 = alias of 32); sgn: 1 = signed. 2*sz-bit product in ONE pass (pipeline, 1 operation per clock).
//   Stages: S1 (operand mux, 18-bit limbs) -> S2 (4 36-bit products, DSP) -> S3a (partial sums) -> S3b (weighted sum) -> prod/out_valid.
//   Latency (operation accepted at cycle 0 until out_valid): 5 clocks. ready is always 1.
module mul_unit(
    input  wire        clk, rst,
    input  wire        in_valid,
    input  wire [1:0]  sz,
    input  wire        sgn,
    input  wire [31:0] a, b,
    output wire        ready,
    output reg         out_valid,
    output reg  [63:0] prod,
    input  wire        lo,          // REV14: only the low half is wanted: lo_valid / lo_prod one clock earlier, and no out_valid
    output wire        lo_valid,
    output wire [31:0] lo_prod
);
    assign ready = 1'b1;
    // extension to 32 bits for small operations
    wire [31:0] a32 = (sz == 2'd0) ? {{24{sgn & a[7]}},  a[7:0]}  : (sz == 2'd1) ? {{16{sgn & a[15]}}, a[15:0]} : a;
    wire [31:0] b32 = (sz == 2'd0) ? {{24{sgn & b[7]}},  b[7:0]}  : (sz == 2'd1) ? {{16{sgn & b[15]}}, b[15:0]} : b;
    // 16-bit limbs (18 bits when signed): signed top if sgn
    function [17:0] ext(input [15:0] v, input s); ext = s ? {{2{v[15]}}, v} : {2'b00, v}; endfunction
    wire signed [17:0] xn0 = ext(a32[15:0], 1'b0), xn1 = ext(a32[31:16], sgn);
    wire signed [17:0] yn0 = ext(b32[15:0], 1'b0), yn1 = ext(b32[31:16], sgn);
    reg signed [17:0] x0, x1, y0, y1; reg v1; reg l1, l2, l3;
    reg signed [35:0] p00, p10, p01, p11; reg v2;
    reg signed [51:0] t0, t1; reg v3;
    wire signed [51:0] w0 = $signed(p00) + ($signed(p10) <<< 16);     // a_lo*b_lo + (a_hi*b_lo << 16)
    wire signed [51:0] w1 = $signed(p01) + ($signed(p11) <<< 16);     // a_lo*b_hi + (a_hi*b_hi << 16)
    wire signed [67:0] w_sum = t0 + (t1 <<< 16);
    always @(posedge clk) begin
        if (rst) begin v1 <= 0; v2 <= 0; v3 <= 0; out_valid <= 0; l1 <= 0; l2 <= 0; l3 <= 0; end
        else begin
            l1 <= in_valid && lo; l2 <= l1; l3 <= l2;
            v1 <= in_valid; x0 <= xn0; x1 <= xn1; y0 <= yn0; y1 <= yn1;
            v2 <= v1; p00 <= x0 * y0; p10 <= x1 * y0; p01 <= x0 * y1; p11 <= x1 * y1;
            v3 <= v2; t0 <= w0; t1 <= w1;
            out_valid <= v3 && !l3; if (v3) prod <= w_sum[63:0];
        end
    end
    assign lo_valid = v3 && l3;
    assign lo_prod = w_sum[31:0];
endmodule
