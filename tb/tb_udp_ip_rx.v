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
//   Part 3: audio (UDP port 5001). A good frame turned into an audio packet
//           (both ports 5001, frame_id = sequence 0x1234) gives its 160
//           halves only on aud_wr_en/aud_wr_idx/aud_wr_half, in order, with
//           aud_seq = 0x1234 held; no frame buffer write, no frame_ok,
//           frame_commit, line_missing or latency_valid. An audio packet with
//           a line number of 200 is still taken (line not checked for audio).
//           An audio packet with a bad IP checksum, or on port 5002, is
//           dropped. The next video line follows on from the one before the
//           audio, with no frame_commit or line_missing.
//   Part 4: every single-bit flip in bytes 0..49 (Ethernet, IPv4, UDP and
//           video headers) of a good frame, 400 cases: a flip in a checked
//           field (EtherType, any IPv4 header byte via the checksum,
//           destination port, UDP length, line number >= 120) drops the
//           frame with exactly one ip_err or udp_drop and no write; a flip in
//           an unchecked field (MAC addresses, which mac_rx checks; source
//           port; UDP checksum; frame ID; timestamp; a line number still
//           < 120) is accepted with 160 writes; port 5000 -> 5001 turns the
//           line into an audio packet. Any flip in the pixels is accepted.
//   Part 5: lengths: 0-byte-gap frames, 1, 2, 13, 41, 49, 50, 289, 291, 300,
//           600 bytes (the offset counter saturates at 511) and a frame
//           whose eop never comes (the next sop restarts): wrong lengths are
//           ip_err, never written; good frames sent back to back with no gap
//           all land correctly.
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
    wire        aud_wr_en;
    wire [7:0]  aud_wr_idx;
    wire [11:0] aud_wr_half;
    wire [15:0] aud_seq;

    udp_ip_rx dut (.clk(clk), .rst(rst), .in_data(in_data), .in_valid(in_valid), .in_sop(in_sop),
        .in_eop(in_eop), .frame_good(frame_good), .my_ip(my_ip), .timestamp(timestamp),
        .wr_en(wr_en), .wr_addr(wr_addr), .wr_pixel(wr_pixel), .frame_commit(frame_commit),
        .aud_wr_en(aud_wr_en), .aud_wr_idx(aud_wr_idx), .aud_wr_half(aud_wr_half), .aud_seq(aud_seq),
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
    integer n_aud = 0, aud_bad = 0;
    reg [15:0] aud_exp_seq = 16'h0000;
    reg [11:0] aud_exp [0:159];
    always @(posedge clk) if (aud_wr_en) begin
        if (aud_wr_idx !== n_aud % 160 || aud_wr_half !== aud_exp[n_aud % 160] || aud_seq !== aud_exp_seq) begin
            aud_bad = aud_bad + 1;
            if (aud_bad < 5) $display("ERROR audio write %0d: idx %0d half %h seq %h", n_aud, aud_wr_idx, aud_wr_half, aud_seq);
        end
        n_aud = n_aud + 1;
    end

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

    integer gap = 60;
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
            repeat (gap) @(negedge clk);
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
        load(0); f[37] = f[37] ^ 8'h02;         expect_drop("UDP port", 0, 1);   // 5002 (5001 is audio now)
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
        if (n_aud != 0) begin errors = errors + 1; $display("ERROR: audio writes from video frames"); end

        // ---- Part 3: audio on port 5001 ----
        // load(1) was line 6 of frame 3; its pixels are the audio halves.
        for (j = 0; j < 160; j = j + 1) aud_exp[j] = pixels[160 + j];
        begin : audio
            integer w0, o0, c0, m0, l0, i0, u0;
            repeat (300) @(posedge clk);          // the last copy is finished
            w0 = n_wr; o0 = n_ok; c0 = n_commit; m0 = n_miss; l0 = n_lat;
            load(1); f[35] = 8'h89; f[37] = 8'h89; f[42] = 8'h12; f[43] = 8'h34;
            aud_exp_seq = 16'h1234;
            send(290, 1); repeat (300) @(posedge clk);
            if (n_aud != 160 || aud_bad != 0 || n_wr != w0 || n_ok != o0 || n_commit != c0 || n_miss != m0 || n_lat != l0) begin
                errors = errors + 1;
                $display("ERROR audio packet: audio writes %0d (bad %0d), fb writes %0d, ok %0d, commit %0d, missing %0d, lat %0d",
                         n_aud, aud_bad, n_wr - w0, n_ok - o0, n_commit - c0, n_miss - m0, n_lat - l0);
            end else $display("  ok  audio packet: 160 halves to the audio outputs only, aud_seq = %h", aud_seq);

            load(1); f[35] = 8'h89; f[37] = 8'h89; f[42] = 8'h12; f[43] = 8'h35; f[45] = 8'd200;
            aud_exp_seq = 16'h1235;
            send(290, 1); repeat (300) @(posedge clk);
            if (n_aud != 320 || aud_bad != 0) begin errors = errors + 1; $display("ERROR audio packet with line 200 not taken"); end
            else $display("  ok  audio packet with line number 200 taken");

            i0 = n_ip; u0 = n_udp;
            load(1); f[35] = 8'h89; f[37] = 8'h89; f[25] = f[25] ^ 8'h01;
            send(290, 1);
            if (n_aud != 320 || n_ip != i0 + 1) begin errors = errors + 1; $display("ERROR audio packet with bad IP checksum not dropped"); end
            else $display("  ok  audio packet with bad IP checksum dropped and counted");
            load(1); f[35] = 8'h8A; f[37] = 8'h8A;
            send(290, 1);
            if (n_aud != 320 || n_udp != u0 + 1) begin errors = errors + 1; $display("ERROR port 5002 not dropped"); end
            else $display("  ok  port 5002 dropped and counted");

            // Next video line: line 7 of frame 3 follows line 6 of frame 3
            o0 = n_ok; c0 = n_commit; m0 = n_miss;
            load(2); send(290, 1);
            repeat (300) @(posedge clk);
            if (n_ok != o0 + 1 || n_commit != c0 || n_miss != m0) begin
                errors = errors + 1;
                $display("ERROR video after audio: ok %0d commit %0d missing %0d", n_ok - o0, n_commit - c0, n_miss - m0);
            end else $display("  ok  video bookkeeping not disturbed by audio");
            for (j = 0; j < 160; j = j + 1)
                if (fb[lines[4]*160 + j] !== pixels[2*160 + j]) begin errors = errors + 1; j = 160; $display("ERROR video line after audio wrong"); end
        end

        // ---- Part 4: every single-bit flip in the headers ----
        begin : flips
            integer o_, b_, w0, o0, i0, u0, a0, line0, kind, p4bad;
            p4bad = 0;
            repeat (300) @(posedge clk);
            load(0); line0 = f[45];
            for (o_ = 0; o_ < 50; o_ = o_ + 1)
                for (b_ = 0; b_ < 8; b_ = b_ + 1) begin
                    load(0); f[o_] = f[o_] ^ (8'd1 << b_);
                    // kind 0 = dropped with one event, 1 = accepted (video), 2 = accepted (audio)
                    if (o_ >= 12 && o_ <= 33)                         kind = 0;
                    else if (o_ == 37 && b_ == 0)                     kind = 2;   // 0x88 -> 0x89
                    else if (o_ >= 36 && o_ <= 39)                    kind = 0;
                    else if (o_ == 44)                                kind = 0;   // line >= 256
                    else if (o_ == 45)                                kind = ((line0 ^ (1 << b_)) < 120) ? 1 : 0;
                    else                                              kind = 1;
                    w0 = n_wr; o0 = n_ok; i0 = n_ip; u0 = n_udp; a0 = n_aud;
                    if (kind == 2) begin aud_exp_seq = {f[42], f[43]}; for (j = 0; j < 160; j = j + 1) aud_exp[j] = pixels[j]; end
                    send(290, 1); repeat (200) @(posedge clk);
                    if ((kind == 0 && (n_wr != w0 || n_ok != o0 || n_aud != a0 || (n_ip - i0) + (n_udp - u0) != 1)) ||
                        (kind == 1 && (n_wr - w0 != 160 || n_ok - o0 != 1 || n_aud != a0 || n_ip != i0 || n_udp != u0)) ||
                        (kind == 2 && (n_wr != w0 || n_ok != o0 || n_aud - a0 != 160 || n_ip != i0 || n_udp != u0))) begin
                        p4bad = p4bad + 1;
                        if (p4bad < 6) $display("ERROR flip byte %0d bit %0d (kind %0d): writes %0d ok %0d aud %0d ip %0d udp %0d",
                                                o_, b_, kind, n_wr - w0, n_ok - o0, n_aud - a0, n_ip - i0, n_udp - u0);
                    end
                end
            // a flip in the pixels is not this block's business (the FCS catches it): accepted
            load(0); f[50 + {$random} % 240] = f[50 + {$random} % 240] ^ 8'h10;
            w0 = n_wr; send(290, 1); repeat (200) @(posedge clk);
            if (n_wr - w0 != 160) p4bad = p4bad + 1;
            if (aud_bad != 0) p4bad = p4bad + 1;
            errors = errors + p4bad;
            if (p4bad == 0) $display("  ok  400 single-bit header flips: checked fields dropped with one event, others accepted");
        end

        // ---- Part 5: lengths and back-to-back frames ----
        begin : lengths
            integer L [0:9]; integer q, w0, o0, i0, p5bad;
            L[0] = 1; L[1] = 2; L[2] = 13; L[3] = 41; L[4] = 49; L[5] = 50; L[6] = 289; L[7] = 291; L[8] = 300; L[9] = 600;
            p5bad = 0;
            for (q = 0; q < 10; q = q + 1) begin
                load(0); for (j = 290; j < 300; j = j + 1) f[j] = j;
                w0 = n_wr; o0 = n_ok; i0 = n_ip;
                if (L[q] <= 300) send(L[q], 1);
                else begin                                      // 600 bytes: header, then filler
                    for (j = 0; j < L[q]; j = j + 1) begin
                        @(negedge clk); in_valid = 1; in_data = (j < 290) ? f[j] : j; in_sop = (j == 0); in_eop = (j == L[q] - 1);
                        frame_good = in_eop; @(negedge clk); in_valid = 0; in_sop = 0; in_eop = 0; frame_good = 0;
                        repeat (2) @(negedge clk);
                    end
                    repeat (60) @(negedge clk);
                end
                repeat (200) @(posedge clk);
                if (n_wr != w0 || n_ok != o0 || n_ip - i0 != 1) begin
                    p5bad = p5bad + 1; $display("ERROR length %0d: writes %0d ok %0d ip_err %0d", L[q], n_wr - w0, n_ok - o0, n_ip - i0);
                end
            end
            // eop never comes: 150 bytes, then a new frame starts
            load(0); w0 = n_wr; o0 = n_ok; i0 = n_ip;
            for (j = 0; j < 150; j = j + 1) begin
                @(negedge clk); in_valid = 1; in_data = f[j]; in_sop = (j == 0);
                @(negedge clk); in_valid = 0; in_sop = 0; repeat (2) @(negedge clk);
            end
            load(1); send(290, 1); repeat (200) @(posedge clk);
            if (n_wr - w0 != 160 || n_ok - o0 != 1 || n_ip != i0) begin
                p5bad = p5bad + 1; $display("ERROR frame without eop then a good frame: writes %0d ok %0d ip %0d", n_wr - w0, n_ok - o0, n_ip - i0);
            end
            // Six good frames back to back, no gap at all
            for (i = 0; i < 19200; i = i + 1) fb[i] = 12'hEEE;
            gap = 0; w0 = n_wr; o0 = n_ok;
            for (i = 0; i < 6; i = i + 1) begin load(i); send(290, 1); end
            gap = 60; repeat (400) @(posedge clk);
            if (n_wr - w0 != 960 || n_ok - o0 != 6) begin p5bad = p5bad + 1; $display("ERROR back to back: writes %0d ok %0d", n_wr - w0, n_ok - o0); end
            for (i = 0; i < 6; i = i + 1)
                for (j = 0; j < 160; j = j + 1)
                    if (fb[lines[2*i]*160 + j] !== pixels[i*160 + j]) begin p5bad = p5bad + 1; j = 160; $display("ERROR back to back: line %0d wrong", lines[2*i]); end
            errors = errors + p5bad;
            if (p5bad == 0) $display("  ok  10 wrong lengths dropped as ip_err, lost eop recovered, 6 frames back to back all correct");
        end

        $display("tb_udp_ip_rx: errors=%0d -> %s", errors, errors ? "FAIL" : "PASS");
        $finish;
    end
endmodule
