// regmerge.v - (R8032) partial write: merges "new" into the register's old value (the upper part is preserved).
// wsz: 0 = low byte [7:0], 1 = high byte [15:8], 2 = 16 bits, 3/4 = 32 bits (full register).
module regmerge(
    input  wire [31:0] old,
    input  wire [31:0] newv,
    input  wire [2:0]  wsz,
    output reg  [31:0] out
);
    always @* begin
        case (wsz)
            3'd0:    out = {old[31:8],  newv[7:0]};
            3'd1:    out = {old[31:16], newv[7:0], old[7:0]};
            3'd2:    out = {old[31:16], newv[15:0]};
            default: out = newv;
        endcase
    end
endmodule
