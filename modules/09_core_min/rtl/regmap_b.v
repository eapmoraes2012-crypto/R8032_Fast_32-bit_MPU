// regmap_b.v - rr field (3 bits) -> physical index, with the register swaps of EXX and EX AF,AF'.
// rr: 000 BC, 010 DE, 011 IY, 100 HL, 101 IX, 111 AX; 001 and 110 are NOT registers (valid=0).
// REV13: the bank prefixes (ED 0B shadow, ED 0E N0-N3, ED 0D N4-N7) are removed, so there is no bank input.
module regmap_b(
    input  wire [2:0] rr,
    input  wire       swap_main,   // EXX: BC/DE/HL <-> BC'/DE'/HL'
    input  wire       swap_af,     // EX AF,AF': AX <-> AX'
    output reg  [5:0] idx,
    output reg        valid
);
    always @* begin
        valid = 1'b1;
        case (rr)
            3'b000: idx = swap_main ? 6'd6 : 6'd1;   // BC
            3'b010: idx = swap_main ? 6'd7 : 6'd2;   // DE
            3'b100: idx = swap_main ? 6'd8 : 6'd3;   // HL
            3'b111: idx = swap_af   ? 6'd5 : 6'd0;   // AX
            3'b011: idx = 6'd10;                     // IY
            3'b101: idx = 6'd9;                      // IX
            default: begin idx = 6'd0; valid = 1'b0; end
        endcase
    end
endmodule
