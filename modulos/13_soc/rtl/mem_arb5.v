// mem_arb5.v - (R8032: 32-bit words, 21-bit word index) 5-master arbiter with the request REGISTERED before the SDRAM controller (extension of mem_arb4 with the DMA as m4).
// Priority: m0 (D cache) > m1 (MMU-D walker) > m2 (I cache) > m3 (MMU-I walker) > m4 (DMA). Each master holds req until acc; then waits for done (rvalid or wdone).
// Latency: accept 1 clock after req (captured in the request register); the controller receives the registered req and accepts when ready.
module mem_arb5(
    input  wire clk, rst,
// REV12g: bst = line read (4 consecutive words, 4 done pulses to the owner)
    input  wire [4:0] req, we, bst, input wire [5*21-1:0] addr, input wire [5*32-1:0] wdata, input wire [5*4-1:0] be,
    output wire [4:0] acc, done, output wire [31:0] rdata,
    output wire c_req, c_we, c_bst, output wire [20:0] c_addr, output wire [31:0] c_wdata, output wire [3:0] c_be,
    input  wire c_ready, c_rvalid, input wire [31:0] c_rdata, input wire c_wdone
);
    reg rv, busy, rwe, rbs; reg [1:0] bcnt; reg [2:0] own_r, own_b; reg [20:0] raddr; reg [31:0] rwd; reg [3:0] rbe;
    wire [2:0] pick = req[0] ? 3'd0 : req[1] ? 3'd1 : req[2] ? 3'd2 : req[3] ? 3'd3 : 3'd4;
    wire any = |req;
    wire cap = !rv && !busy && any;
    assign acc = cap ? (5'b00001 << pick) : 5'b00000;
    assign c_req = rv; assign c_we = rwe; assign c_bst = rbs; assign c_addr = raddr; assign c_wdata = rwd; assign c_be = rbe;
    wire go = rv && c_ready;
    wire fin = busy && (rwe ? c_wdone : c_rvalid);
    assign done = fin ? (5'b00001 << own_b) : 5'b00000;
    assign rdata = c_rdata;
    always @(posedge clk) begin
        if (rst) begin rv <= 0; busy <= 0; rwe <= 0; own_r <= 0; own_b <= 0; end
        else begin
            if (cap) begin rv <= 1; own_r <= pick; rwe <= we[pick]; rbs <= bst[pick]; raddr <= addr[pick*21 +: 21]; rwd <= wdata[pick*32 +: 32]; rbe <= be[pick*4 +: 4]; end
            else if (go) begin rv <= 0; busy <= 1; own_b <= own_r; bcnt <= rbs ? 2'd3 : 2'd0; end
            else if (fin) begin if (bcnt == 2'd0) busy <= 0; else bcnt <= bcnt - 2'd1; end
        end
    end
endmodule
