// sd_model.v - simulation model of an SDHC card in SPI mode (REV16), backed by a disk image file (512-byte sectors, LBA addressing).
// Commands: CMD0, CMD8, CMD55 + ACMD41, CMD58 (CCS = 1), CMD16, CMD17 (read), CMD24 (write), CMD12, CMD9 (CSD v2); others answer R1 = 04h.
// The image is opened with +sdimg=<file> ("r+b"); writes go to the file; without +sdimg the slot is empty. NCR = 1 byte, read latency 2 bytes, write busy 3 bytes.
`timescale 1ns/1ps
module sd_model(input wire sck, input wire cs_n, input wire mosi, output wire miso);
    integer fd = 0, nsect = 0;
    reg [7:0] rxb = 8'hFF, txb = 8'hFF; reg [2:0] bc = 3'd0; reg outbit = 1'b1;
    reg [7:0] cmd [0:5]; integer ci = 0;
    reg [7:0] q [0:1023]; integer qh = 0, qt = 0;          // response queue
    reg [7:0] sec [0:511];
    reg idle = 1'b1; reg acmd = 1'b0;
    integer wstate = 0, wcnt = 0; reg [31:0] warg = 0;    // write: 0 none, 1 wait token, 2 data, 3 crc
    integer i, r, stat_rd = 0, stat_wr = 0, skip0 = 0;   // +sdcmd0skip=N: the first N CMD0 get no answer (slow card)
    reg [8*256-1:0] fname;
    assign miso = (cs_n || fd == 0) ? 1'b1 : outbit;     // no +sdimg: no card (MISO stays high)
    initial begin
        if (!$value$plusargs("sdcmd0skip=%d", skip0)) skip0 = 0;
        if ($value$plusargs("sdimg=%s", fname)) begin
            fd = $fopen(fname, "r+b");
            if (fd == 0) $display("SD MODEL: cannot open %0s", fname);
            else begin r = $fseek(fd, 0, 2); nsect = $ftell(fd) / 512; $display("SD MODEL: %0s, %0d sectors", fname, nsect); end
        end
    end
    task push(input [7:0] b); begin q[qt] = b; qt = (qt + 1) % 1024; end endtask
    task push_r1(input [7:0] b); begin push(8'hFF); push(b); end endtask
    task do_cmd;
        reg [5:0] c; reg [31:0] arg;
        begin
            c = cmd[0][5:0]; arg = {cmd[1], cmd[2], cmd[3], cmd[4]};
            if (acmd && c == 6'd41) begin acmd = 1'b0; push_r1(idle ? 8'h01 : 8'h00); idle = 1'b0; end
            else begin
                acmd = 1'b0;
                case (c)
                    6'd0:  if (skip0 > 0) skip0 = skip0 - 1; else begin idle = 1'b1; push_r1(8'h01); end
                    6'd8:  begin push_r1({7'd0, idle}); push(8'h00); push(8'h00); push(8'h01); push(arg[7:0]); end
                    6'd55: begin acmd = 1'b1; push_r1({7'd0, idle}); end
                    6'd58: begin push_r1({7'd0, idle}); push(8'hC0); push(8'hFF); push(8'h80); push(8'h00); end
                    6'd16, 6'd12: push_r1(8'h00);
                    6'd9:  begin push_r1(8'h00); push(8'hFF); push(8'hFE);                        // CSD v2.0: C_SIZE = nsect / 1024 - 1
                                 push(8'h40); push(8'h0E); push(8'h00); push(8'h32); push(8'h5B); push(8'h59); push(8'h00);
                                 push({2'b00, 6'(((nsect / 1024) - 1) >> 16)}); push(8'(((nsect / 1024) - 1) >> 8)); push(8'((nsect / 1024) - 1));
                                 push(8'h7F); push(8'h80); push(8'h0A); push(8'h40); push(8'h00); push(8'h01); push(8'hFF); push(8'hFF); end
                    6'd17: begin
                        if (fd == 0 || arg >= nsect) push_r1(8'h40);
                        else begin
                            push_r1(8'h00); push(8'hFF); push(8'hFF); push(8'hFE);
                            r = $fseek(fd, arg * 512, 0); r = $fread(sec, fd);
                            for (i = 0; i < 512; i = i + 1) push(sec[i]);
                            push(8'h00); push(8'h00); stat_rd = stat_rd + 1;
                        end
                    end
                    6'd24: begin
                        if (fd == 0 || arg >= nsect) push_r1(8'h40);
                        else begin push_r1(8'h00); wstate = 1; warg = arg; end
                    end
                    default: push_r1(8'h04);
                endcase
            end
        end
    endtask
    task got_byte(input [7:0] b);
        begin
            if (wstate == 1) begin if (b == 8'hFE) begin wstate = 2; wcnt = 0; end end
            else if (wstate == 2) begin sec[wcnt] = b; wcnt = wcnt + 1; if (wcnt == 512) begin wstate = 3; wcnt = 0; end end
            else if (wstate == 3) begin
                wcnt = wcnt + 1;
                if (wcnt == 2) begin
                    wstate = 0;
                    r = $fseek(fd, warg * 512, 0);
                    for (i = 0; i < 512; i = i + 1) $fwrite(fd, "%c", sec[i]);
                    $fflush(fd); stat_wr = stat_wr + 1;
                    push(8'h05); push(8'h00); push(8'h00); push(8'h00);
                end
            end
            else if (ci == 0) begin if (b[7:6] == 2'b01) begin cmd[0] = b; ci = 1; end end
            else begin cmd[ci] = b; ci = ci + 1; if (ci == 6) begin ci = 0; do_cmd; end end
        end
    endtask
    always @(negedge cs_n) begin bc = 0; end
    always @(posedge sck) if (!cs_n) begin
        rxb = {rxb[6:0], mosi};
        bc = bc + 3'd1;
        if (bc == 3'd0) got_byte(rxb);
    end
    always @(negedge sck or negedge cs_n) if (!cs_n) begin
        if (bc == 3'd0) begin                                   // start of a byte: next byte of the queue (FFh when empty)
            if (qh != qt) begin txb = q[qh]; qh = (qh + 1) % 1024; end else txb = 8'hFF;
            outbit = txb[7];
        end else outbit = txb[7 - bc];
    end
endmodule
