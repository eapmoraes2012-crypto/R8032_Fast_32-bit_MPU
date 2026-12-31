`timescale 1ns/1ps
// tb_selftest.v - the self-test of the bare Tang Nano 20K (r8032_selftest: SoC + r8032_st_io, firmware fw/selftest_l0..3.hex) with the SDRAM model.
// SIM = 1 (status bit 7): the firmware shortens the SDRAM test to 64 KB; BAUD_DIV = 8 (the UART is decoded here and printed).
// Ends at the "Press KEY2" line: checks "RESULT: ALL OK". +key: also presses KEY2 once and checks that the tests run a second time.
// REV16: SD card model on the TF pins (+sdimg=<image>; without it the slot is empty and the SD tests are skipped).
// -DSDONLY: firmware fw/selftest_sd_l* (only the SD card tests).
module tb_selftest;
    reg clk = 0; always #11.574 clk = ~clk;    // 43.2 MHz
    reg rst = 1, key2 = 0;
    wire uart_tx, init_done; wire [2:0] fw_led;
    wire s_cke, s_cs_n, s_ras_n, s_cas_n, s_we_n, s_dq_oe; wire [3:0] s_dqm; wire [1:0] s_ba; wire [10:0] s_a; wire [31:0] s_dq_o, mdq;
    localparam BD = 8;
`ifdef SDONLY
    localparam PFX = "../fw/selftest_sd_l";
`else
    localparam PFX = "../fw/selftest_l";
`endif
    wire sd_clk, sd_cmd, sd_dat3, sd_dat0;
    sd_model card(.sck(sd_clk), .cs_n(sd_dat3), .mosi(sd_cmd), .miso(sd_dat0));
    r8032_selftest #(.BAUD_DIV(BD), .CPT(12), .INIT_CYC(2000), .SIM(1), .F57(0), .INIT_PFX(PFX)) dut(.clk(clk), .rst(rst), .key2(key2),
        .uart_tx(uart_tx), .init_done(init_done), .fw_led(fw_led),
        .s_cke(s_cke), .s_cs_n(s_cs_n), .s_ras_n(s_ras_n), .s_cas_n(s_cas_n), .s_we_n(s_we_n), .s_dqm(s_dqm), .s_ba(s_ba), .s_a(s_a),
        .s_dq_o(s_dq_o), .s_dq_oe(s_dq_oe), .s_dq_i(s_dq_oe ? s_dq_o : mdq),
        .sd_clk(sd_clk), .sd_cmd(sd_cmd), .sd_dat3(sd_dat3), .sd_dat0(sd_dat0));
    sdram_model mdl(.clk(clk), .cke(s_cke), .cs_n(s_cs_n), .ras_n(s_ras_n), .cas_n(s_cas_n), .we_n(s_we_n), .dqm(s_dqm), .ba(s_ba), .a(s_a),
        .dq_i(s_dq_o), .dq_oe(s_dq_oe), .dq_o(mdq));
    // UART receiver (BD clocks per bit)
    reg [8*200-1:0] line = 0; integer nch = 0, nall = 0, nkey = 0, i, cnt = 0; reg [7:0] ch; reg busy = 0; integer ph = 0, nb = 0;
    always @(posedge clk) begin
        if (!busy) begin if (!uart_tx) begin busy <= 1; ph <= BD + BD / 2; nb <= 0; end end
        else if (ph != 0) ph <= ph - 1;
        else if (nb < 8) begin ch[nb] <= uart_tx; nb <= nb + 1; ph <= BD - 1; end
        else begin busy <= 0;
            if (ch == 8'd10) begin
                $display("UART| %0s", line); $fflush();
                if (line[8*nch-1 -: 8*14] == "RESULT: ALL OK") nall = nall + 1;
                if (line[8*nch-1 -: 8*10] == "Press KEY2") nkey = nkey + 1;
                nch = 0; line = 0;
            end else if (ch != 8'd13) begin line = {line[8*199-1:0], ch}; nch = nch + 1; end
        end
    end
    integer timeout = 0, k;
    initial begin
        repeat (8) @(posedge clk); rst = 0;
        fork begin wait (nkey >= 1); end begin repeat (400000000) @(posedge clk); end join_any
        if ($test$plusargs("key") && nkey >= 1) begin
            repeat (2000) @(posedge clk); key2 = 1;
            fork begin wait (nkey >= 2); end begin repeat (400000000) @(posedge clk); end join_any
        end
        repeat (100) @(posedge clk);
        $display("RESULT: SELFTEST %0s (ALL OK lines %0d, runs %0d, LEDs %b, SDRAM violations %0d)",
                 (nkey >= 1 && nall == nkey && fw_led == 3'b010) ? "OK" : "FAILED", nall, nkey, fw_led, mdl.viol);
        $finish;
    end
endmodule
