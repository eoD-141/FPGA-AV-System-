// ============================================================================
// tb_udp_ip_rx.v  --  udp_ip_rx against ref_model.py (rx_frames.hex):
//   Part 1: 6 good frames, lines (5,6,7 of frame 3) and (0,1,3 of frame 4):
//           every pixel lands at line*160+x, 6 frame_ok, 1 frame_commit (before
//           the first write of frame 4), 2 line_missing (8..119 and 2 lost).
//   Part 2: corrupted copies of a good frame, each must be dropped (no writes)
//           and counted: EtherType, IP checksum, IP length, protocol ->
//           ip_err; destination IP, UDP port, UDP length -> udp_drop;
//           short frame (200 bytes) -> ip_err; frame_good = 0 -> dropped
//           silently (mac_rx counts it).
//   Bytes arrive one every 4 clocks, as from mii_rx.
// ============================================================================
`timescale 1ns/1ps
module tb_udp_ip_rx;
    reg clk = 0;
    always #10 clk = ~clk;
    reg rst = 1;
    reg [7:0] in_data = 0;
    reg in_valid = 0, in_sop = 0, in_eop = 0, frame_good = 0;
    reg [31:0] my_ip = 32'h0A000002;
    reg [31:0] timestamp = 0;
    always @(posedge clk) timestamp <= timestamp + 1;

    wire wr_en, frame_commit, frame_ok, ip_err, udp_drop, line_missing, latency_valid;
    wire [14:0] wr_addr;
    wire [11:0] wr_pixel;
    wire [31:0] latency;

    udp_ip_rx dut (.clk(clk), .rst(rst), .in_data(in_data), .in_valid(in_valid), .in_sop(in_sop),
        .in_eop(in_eop), .frame_good(frame_good), .my_ip(my_ip), .timestamp(timestamp),
        .wr_en(wr_en), .wr_addr(wr_addr), .wr_pixel(wr_pixel), .frame_commit(frame_commit),
        .frame_ok(frame_ok), .ip_err(ip_err), .udp_drop(udp_drop), .line_missing(line_missing),
        .latency(latency), .latency_valid(latency_valid));

    reg [7:0]  frames [0:290*6-1];
    reg [11:0] pixels [0:160*6-1];
    reg [15:0] lines  [0:11];
    reg [7:0]  f [0:299];
    reg [11:0] fb [0:19199];
    integer n_wr = 0, n_ok = 0, n_commit = 0, n_ip = 0, n_udp = 0, n_miss = 0, n_lat = 0;
    integer first_wr_frame4 = -1, commit_time = -1;
    integer errors = 0, i, j;

    always @(posedge clk) begin
        if (wr_en) begin
            fb[wr_addr] = wr_pixel; n_wr = n_wr + 1;
            if (first_wr_frame4 < 0 && n_ok >= 4) first_wr_frame4 = $time;
        end
        if (frame_ok) n_ok = n_ok + 1;
        if (frame_commit) begin n_commit = n_commit + 1; commit_time = $time; end
        if (ip_err) n_ip = n_ip + 1;
        if (udp_drop) n_udp = n_udp + 1;
        if (line_missing) n_miss = n_miss + 1;
        if (latency_valid) n_lat = n_lat + 1;
    end

    task send(input integer len, input good);
        integer k;
        begin
            for (k = 0; k < len; k = k + 1) begin
                @(negedge clk);
                in_valid = 1; in_data = f[k]; in_sop = (k == 0); in_eop = (k == len - 1);
                frame_good = (k == len - 1) ? good : 1'b0;
                @(negedge clk); in_valid = 0; in_sop = 0; in_eop = 0; frame_good = 0;
                repeat (2) @(negedge clk);
            end
            repeat (60) @(negedge clk);
        end
    endtask

    task load(input integer n);
        integer k;
        for (k = 0; k < 290; k = k + 1) f[k] = frames[n*290 + k];
    endtask

    task expect_drop(input [255:0] name, input integer d_ip, input integer d_udp);
        integer w0, i0, u0, o0;
        begin
            w0 = n_wr; i0 = n_ip; u0 = n_udp; o0 = n_ok;
            send(290, 1);
            if (n_wr != w0 || n_ok != o0 || n_ip - i0 != d_ip || n_udp - u0 != d_udp) begin
                errors = errors + 1;
                $display("ERROR %0s: writes %0d ok %0d ip_err %0d udp_drop %0d", name, n_wr - w0, n_ok - o0, n_ip - i0, n_udp - u0);
            end else $display("  ok  %0s dropped and counted", name);
        end
    endtask

    initial begin
        $readmemh("rx_frames.hex", frames);
        $readmemh("rx_pixels.hex", pixels);
        $readmemh("rx_lines.hex", lines);
        for (i = 0; i < 19200; i = i + 1) fb[i] = 12'hEEE;
        repeat (5) @(posedge clk);
        rst <= 0;

        // ---- Part 1 ----
        for (i = 0; i < 6; i = i + 1) begin load(i); send(290, 1); end
        repeat (300) @(posedge clk);
        for (i = 0; i < 6; i = i + 1)
            for (j = 0; j < 160; j = j + 1)
                if (fb[lines[2*i]*160 + j] !== pixels[i*160 + j]) begin
                    errors = errors + 1;
                    if (errors < 10) $display("ERROR line %0d x %0d: %h expected %h", lines[2*i], j, fb[lines[2*i]*160 + j], pixels[i*160 + j]);
                end
        if (n_ok != 6 || n_wr != 960 || n_commit != 1 || n_miss != 2 || n_lat != 6 || n_ip != 0 || n_udp != 0) begin
            errors = errors + 1;
            $display("ERROR part 1: ok=%0d writes=%0d commit=%0d missing=%0d lat=%0d ip=%0d udp=%0d",
                     n_ok, n_wr, n_commit, n_miss, n_lat, n_ip, n_udp);
        end
        if (!(commit_time > 0 && commit_time < first_wr_frame4)) begin
            errors = errors + 1; $display("ERROR: frame_commit not before the first write of frame 4");
        end
        $display("  ok  6 good lines written; frame_commit before frame 4; line_missing=%0d; latency=%0d clocks", n_miss, latency);

        // ---- Part 2 ----
        load(0); f[12] = 8'h86;                 expect_drop("EtherType", 1, 0);
        load(0); f[25] = f[25] ^ 8'h01;         expect_drop("IP checksum", 1, 0);
        load(0); f[17] = f[17] + 1;             expect_drop("IP length", 1, 0);
        load(0); f[23] = 8'd6;                  expect_drop("protocol", 1, 0);
        load(0); my_ip = 32'h0A000001;          expect_drop("destination IP", 0, 1); my_ip = 32'h0A000002;
        load(0); f[37] = f[37] ^ 8'h01;         expect_drop("UDP port", 0, 1);
        load(0); f[39] = f[39] + 1;             expect_drop("UDP length", 0, 1);
        load(0);
        begin : short_frame
            integer w0, i0;
            w0 = n_wr; i0 = n_ip;
            send(200, 1);
            if (n_wr != w0 || n_ip - i0 != 1) begin errors = errors + 1; $display("ERROR short frame not dropped/counted"); end
            else $display("  ok  short frame dropped and counted");
        end
        load(0);
        begin : bad_fcs
            integer w0, o0, i0, u0;
            w0 = n_wr; o0 = n_ok; i0 = n_ip; u0 = n_udp;
            send(290, 0);
            if (n_wr != w0 || n_ok != o0 || n_ip != i0 || n_udp != u0) begin errors = errors + 1; $display("ERROR frame_good=0 not dropped"); end
            else $display("  ok  frame_good = 0 dropped (counted by mac_rx)");
        end
        // A good frame still works afterwards
        load(1); begin : after integer o0; o0 = n_ok; send(290, 1); if (n_ok != o0 + 1) begin errors = errors + 1; $display("ERROR good frame after errors not committed"); end end

        $display("tb_udp_ip_rx: errors=%0d -> %s", errors, errors ? "FAIL" : "PASS");
        $finish;
    end
endmodule
