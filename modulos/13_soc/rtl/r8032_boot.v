// r8032_boot.v - (R8032-REV5) boot copier of the SoC. The R8032 has no DMA since REV5: this block only copies the boot image from the
// 16 KB exchange buffer to the SDRAM (buffer word i -> SDRAM word i, i = 0..boot_cnt-1, one 32-bit word at a time) after the SDRAM
// initialization, then pulses 'inv' (invalidates both caches) and raises boot_done. It is the 5th (lowest-priority) memory master.
module r8032_boot(
    input  wire        clk, rst,
    // physical-memory master (32-bit word index; arbiter protocol: req until acc, then wait for done)
    output wire        m_req, output wire [20:0] m_addr, output wire [31:0] m_wd,
    input  wire        m_acc, m_done,
    // exchange buffer (read port; data 1 clock after b_re; b_ok = the buffer is not being used by the MSX)
    input  wire        b_ok, output wire b_re, output wire [11:0] b_a, input wire [31:0] b_q,
    output reg         inv,
    input  wire        boot_go, input wire [18:0] boot_cnt, output wire boot_done, input wire boot_clr
);
    localparam [2:0] B_IDLE = 0, B_RD = 1, B_LAT = 2, B_WR = 3, B_WT = 4;
    reg [2:0] bs; reg [18:0] bn; reg [11:0] ba; reg [20:0] bd; reg [31:0] bq; reg bdone;
    assign b_re = (bs == B_RD) && b_ok; assign b_a = ba;
    assign m_req = (bs == B_WR); assign m_addr = bd; assign m_wd = bq;
    assign boot_done = bdone;
    always @(posedge clk) begin
        inv <= 1'b0;
        if (rst) begin bs <= B_IDLE; bdone <= 1'b0; end
        else begin
            if (boot_clr) bdone <= 1'b0;
            case (bs)
                B_IDLE: if (boot_go) begin bn <= boot_cnt; ba <= 12'd0; bd <= 21'd0; bdone <= 1'b0;
                                           if (boot_cnt == 19'd0) begin bdone <= 1'b1; inv <= 1'b1; end else bs <= B_RD; end
                B_RD:   if (b_ok) bs <= B_LAT;
                B_LAT:  begin bq <= b_q; bs <= B_WR; end
                B_WR:   if (m_acc) bs <= B_WT;
                B_WT:   if (m_done) begin
                            bn <= bn - 19'd1; ba <= ba + 12'd1; bd <= bd + 21'd1;
                            if (bn == 19'd1) begin bdone <= 1'b1; inv <= 1'b1; bs <= B_IDLE; end else bs <= B_RD;
                        end
                default: bs <= B_IDLE;
            endcase
        end
    end
endmodule
