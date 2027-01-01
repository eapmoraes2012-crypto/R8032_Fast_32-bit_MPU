// r8032_sdspi.v - SPI master for the TF (microSD) card of the Tang Nano 20K (REV16).
// R8032 I/O ports (core side, any mode):
//   60h DATA   write: sends the byte and receives one (8 SPI clocks, mode 0); read: the last byte received.
//              (read with b7 of CTRL = 1: the read also starts the exchange of an FFh byte; the value read is the PREVIOUS byte)
//   61h CTRL   write: b0 CS (1 = card selected, CS pin low), b7 AUTO (see DATA); read: b0 CS, b1 BUSY, b6 MISO pin (live, for diagnostics), b7 AUTO
//   62h DIV    SPI clock = clk / (2 x (DIV + 1)); reset 59 (300 kHz at 36 MHz, for the card initialization); 0 = clk / 2
// The card is used in SPI mode: CLK = pin 83, MOSI = CMD (82), MISO = DAT0 (84), CS = DAT3 (81).
module r8032_sdspi #(parameter [7:0] BASE = 8'h60)(
    input  wire       clk, rst,
    input  wire       we, re, input wire [7:0] a, wd,
    output wire       hit, output reg [7:0] rd,
    output reg        sd_clk, output wire sd_cs_n, output wire sd_mosi, input wire sd_miso
);
    reg cs, auto, busy; reg [7:0] div, cnt, sh, rx; reg [3:0] nb; reg [1:0] ms = 2'b11;
    always @(posedge clk) ms <= {ms[0], sd_miso};            // MISO synchronized for CTRL b6
    assign hit = (a[7:2] == BASE[7:2]) && (a[1:0] != 2'd3);
    assign sd_cs_n = ~cs;
    assign sd_mosi = sh[7];
    always @* case (a[1:0])
        2'd0: rd = rx;
        2'd1: rd = {auto, ms[1], 4'd0, busy, cs};
        default: rd = div;
    endcase
    wire start = !busy && ((we && a == BASE) || (re && a == BASE && auto));
    always @(posedge clk) begin
        if (rst) begin cs <= 1'b0; auto <= 1'b0; busy <= 1'b0; div <= 8'd59; cnt <= 8'd0; sh <= 8'hFF; rx <= 8'hFF; nb <= 4'd0; sd_clk <= 1'b0; end
        else begin
            if (we && a == BASE + 8'd1) begin cs <= wd[0]; auto <= wd[7]; end
            if (we && a == BASE + 8'd2) div <= wd;
            if (start) begin sh <= (we ? wd : 8'hFF); busy <= 1'b1; nb <= 4'd0; cnt <= div; sd_clk <= 1'b0; end
            else if (busy) begin
                if (cnt != 8'd0) cnt <= cnt - 8'd1;
                else begin
                    cnt <= div;
                    if (!sd_clk) begin sd_clk <= 1'b1; rx <= {rx[6:0], sd_miso}; end       // rising edge: sample MISO
                    else begin
                        sd_clk <= 1'b0; sh <= {sh[6:0], 1'b1};                                // falling edge: next MOSI bit
                        if (nb == 4'd7) busy <= 1'b0;
                        nb <= nb + 4'd1;
                    end
                end
            end
        end
    end
endmodule
