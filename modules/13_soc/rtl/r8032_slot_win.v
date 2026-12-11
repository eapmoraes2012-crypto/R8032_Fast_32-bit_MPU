// r8032_slot_win.v - (REV12q) MSX memory window of the R8032 cartridge board: 16 KB at 8000h-BFFFh of the cartridge's slot (page 2), mapped
// on the exchange buffer (r8032_xbuf, MSX side s_*). Needs /SLTSL and A8-A15 wired to the FPGA (R8032 cartridge board; the V9968_Cartridge
// board does not have them). Zero wait: the MSX never sees WAIT.
//
// Read (/SLTSL, /RD low, A15-A14 = 10): the address is synchronized (2 FF, as the strobes; it is stable before /RD falls); the buffer reads
//   mem[A13:0] every clock, so its byte is valid 1 clock after the strobe is seen: the block drives the bus from then on, until /RD or
//   /SLTSL rise (released asynchronously, like r8032_slot_if). Latency: 2 synchronization clocks + 1 = about 85 ns at 35.8 MHz, far below
//   the Z80 memory read (/RD low to data sampled: about 1.5 T = 420 ns at 3.58 MHz) and the R800's external-slot timing.
// Write (/SLTSL, /WR low, page 2): the data is sampled WR_DLY clocks after the synchronized /WR falls (as r8032_slot_if, data bits still
//   rising at the /WR edge on real machines), one s_we pulse per cycle.
// Ownership: the buffer answers the MSX only while it owns the window (WINDOW = 1, r8032_fifo_if); otherwise reads return FFh and writes
//   are ignored (r8032_xbuf). Outside page 2 the block does not drive the bus (the slot has nothing there).
module r8032_slot_win #(parameter WR_DLY = 8)(
    input  wire        clk, rst,
    input  wire        slot_sltsl_n, slot_rd_n, slot_wr_n,
    input  wire [15:0] slot_a,
    input  wire [7:0]  slot_d_i,
    output wire [7:0]  slot_d_o,
    output wire        slot_d_oe,
    // exchange buffer, MSX side
    output wire        sb_we, sb_re, output wire [13:0] sb_a, output wire [7:0] sb_wd, input wire [7:0] sb_rd,
    output wire        act                       // access pulse (activity LED)
);
    reg [1:0] ssl = 2'b11, srd = 2'b11, swr = 2'b11;
    reg [15:0] a_s1 = 16'd0, a_s = 16'd0;
    always @(posedge clk) begin
        ssl <= {ssl[0], slot_sltsl_n}; srd <= {srd[0], slot_rd_n}; swr <= {swr[0], slot_wr_n};
        a_s1 <= slot_a; a_s <= a_s1;
    end
    wire sl = ~ssl[1], rd = ~srd[1], wr = ~swr[1];
    wire pg2 = (a_s[15:14] == 2'b10);
    wire act_rd = sl & rd & ~wr & pg2;
    wire act_wr = sl & wr & ~rd & pg2;
    reg rd_q = 1'b0, drv = 1'b0, we_p = 1'b0; reg [3:0] wc = 4'd0; reg [7:0] d_l = 8'd0; reg [13:0] wa = 14'd0;
    always @(posedge clk) begin
        if (rst) begin rd_q <= 1'b0; drv <= 1'b0; we_p <= 1'b0; wc <= 4'd0; end
        else begin
            rd_q <= act_rd;
            drv  <= act_rd && rd_q;              // the buffer byte of this address is valid from the 2nd clock of the strobe
            we_p <= 1'b0;
            if (!act_wr) wc <= 4'd0;
            else if (wc < WR_DLY) begin
                wc <= wc + 4'd1;
                if (wc == WR_DLY - 1) begin d_l <= slot_d_i; wa <= a_s[13:0]; we_p <= 1'b1; end
            end
        end
    end
    assign sb_a  = we_p ? wa : a_s[13:0];
    assign sb_we = we_p;
    assign sb_wd = d_l;
    assign sb_re = act_rd & ~rd_q;
    assign slot_d_o  = sb_rd;
    assign slot_d_oe = drv & act_rd & ~slot_sltsl_n & ~slot_rd_n;
    assign act = sb_re | we_p;
endmodule
