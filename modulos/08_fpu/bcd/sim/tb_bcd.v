`timescale 1ns/1ps
// mini-FPU testbench: command sequences with the expected r0 / r1 / status word / empties and registers from ../ref/bcd_model.py.
// Default: the compact unit (fpu_bcd_compact.v); -DFAST: the fast unit (fpu_bcd.v).
module tb_bcd;
    reg clk = 0, rst = 1; always #5 clk = ~clk;
    reg go = 0; reg [5:0] fop = 0; reg [2:0] n = 0; reg [63:0] din = 0; reg [15:0] dhi = 0;
    wire done; wire [63:0] r0; wire [15:0] r1, sw; wire [7:0] empty;
`ifdef TRANS
    fpu_bcd_t dut(.clk(clk), .rst(rst), .go(go), .fop(fop), .n(n), .din(din), .dhi(dhi), .done(done), .r0(r0), .r1(r1), .sw(sw), .empty(empty));
`elsif FAST
    fpu_bcd dut(.clk(clk), .rst(rst), .go(go), .fop(fop), .n(n), .din(din), .dhi(dhi), .done(done), .r0(r0), .r1(r1), .sw(sw), .empty(empty));
`else
    fpu_bcd_c dut(.clk(clk), .rst(rst), .go(go), .fop(fop), .n(n), .din(din), .dhi(dhi), .done(done), .r0(r0), .r1(r1), .sw(sw), .empty(empty));
`endif
    integer fd, errs = 0, tot = 0, lat, r, k, lsum [0:63], lcnt [0:63], lmax [0:63];
    reg [7:0] vfop, vemp; reg [3:0] vn; reg [63:0] vdin, vr0, cr0; reg [15:0] cr1; reg [15:0] vdhi, vr1, vsw; reg hr0, hr1; reg [79:0] vst [0:7];
    reg [1023:0] fname; reg bad;
    initial begin
        for (k = 0; k < 64; k = k + 1) begin lsum[k] = 0; lcnt[k] = 0; lmax[k] = 0; end
        if (!$value$plusargs("vec=%s", fname)) fname = "uvec.txt";
        fd = $fopen(fname, "r");
        repeat (4) @(posedge clk); rst = 0; repeat (2) @(posedge clk);
        while (!$feof(fd)) begin
            r = $fscanf(fd, "%h %h %h %h %h %h %h %h %h %h %h %h %h %h %h %h %h %h\n", vfop, vn, vdin, vdhi, hr0, vr0, hr1, vr1, vsw, vemp,
                        vst[0], vst[1], vst[2], vst[3], vst[4], vst[5], vst[6], vst[7]);
            if (r == 18) begin
                @(negedge clk); go = 1; fop = vfop[5:0]; n = vn[2:0]; din = vdin; dhi = vdhi;
                @(negedge clk); go = 0; lat = 1;
                while (!done) begin @(negedge clk); lat = lat + 1; if (lat > 200000) begin $display("TIMEOUT fop=%h", vfop); $finish; end end
                cr0 = r0; cr1 = r1;     // r0 / r1 are valid in the done clock
                tot = tot + 1; lsum[vfop] = lsum[vfop] + lat; lcnt[vfop] = lcnt[vfop] + 1; if (lat > lmax[vfop]) lmax[vfop] = lat;
                @(negedge clk);
                bad = (hr0 && cr0 !== vr0) || (hr1 && cr1 !== vr1) || sw !== vsw || empty !== vemp;
                for (k = 0; k < 8; k = k + 1) if (!vemp[k] && dut.stk[k] !== vst[k][63:0]) bad = 1;
                if (bad) begin
                    errs = errs + 1;
                    if (errs <= 10) begin
                        $display("ERROR #%0d fop=%h n=%0d din=%h dhi=%h: r0=%h/%h r1=%h/%h sw=%h/%h emp=%h/%h", tot, vfop, vn, vdin, vdhi, cr0, vr0, cr1, vr1, sw, vsw, empty, vemp);
                        for (k = 0; k < 8; k = k + 1) if (!vemp[k] && dut.stk[k] !== vst[k][63:0]) $display("    st%0d dut %h model %h", k, dut.stk[k], vst[k][63:0]);
                    end
                end
            end
        end
        $display("commands: %0d  errors: %0d", tot, errs);
        for (k = 0; k < 64; k = k + 1) if (lcnt[k] > 0) $display("  fop %h: %0d, latency avg/max %0d/%0d", k, lcnt[k], lsum[k] / lcnt[k], lmax[k]);
        if (errs == 0) $display("RESULT: ALL COMMANDS PASSED"); else $display("RESULT: %0d ERRORS", errs);
        $finish;
    end
endmodule
