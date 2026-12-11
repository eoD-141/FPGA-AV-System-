// ============================================================================
// tb_rx_stress.v  --  Randomised error soak of the whole receive chain
//                     (mii_rx -> mac_rx -> udp_ip_rx), checked against the
//                     software model in scripts/stress_gen.py.
//
// What it does:
//   Part 1 (soak). Sends every frame of stress_stim.txt on the MII pins: good
//     frames mixed with bit flips anywhere, cut frames, odd nibbles, short/long/
//     missing preambles, runts, oversized frames, wrong MACs, every checked
//     header field wrong, line numbers out of range, skipped lines, frame id
//     jumps, noise bursts and link-clock pauses. Each frame uses its own link
//     clock (23..27 MHz, up to +-1.5 ns jitter per half period) and its own gap
//     (1..60 nibbles). Every mac_rx outcome (G F M S R) and every udp_ip_rx
//     outcome (OK IP UDP, with frame_commit, line_missing and the line number)
//     must come out in exactly the predicted order, and the 160 pixels written
//     for each accepted line must match the frame. Good audio packets (UDP
//     port 5001) are mixed in: each must come out on the audio outputs
//     (outcome A, its sequence number on aud_seq, its 160 halves in order)
//     and nothing else. No byte may be lost in the mii_rx FIFO.
//   Part 2 (reset mid-frame). 20 times: start a good frame, reset everything at
//     a random point inside it, then send 3 good frames: all 3 must be accepted.
//   Part 3 (reset while the link clock is stopped). The other board is switched
//     off (link clock stops) after it sent data, this board is reset, then the
//     other board comes back. The next 5 good frames must be accepted with no
//     stray error and no FIFO overflow.
//
// Needs stress_stim.txt, stress_mac.txt, stress_udp.txt, stress_pix.hex and
// stress_good.txt from
// `python3 scripts/stress_gen.py` in the working folder.
// ============================================================================
`timescale 1ns/1ps
module tb_rx_stress;
    localparam H_PIXELS = 160;
    localparam MAX_NIB  = 4096;
    localparam MAX_EXP  = 4096;

    // ---- Clocks ----
    reg  clk = 1'b0;
    always #10 clk = ~clk;                       // clk_sys 50 MHz

    integer half_ps   = 20000;                   // Link half period (ps)
    integer jitter_ps = 0;                       // +- jitter on each half period (ps)
    integer seed      = 7;
    reg     eth_run   = 1'b1;
    reg     eth_clk   = 1'b0;
    always begin
        #((half_ps + (jitter_ps == 0 ? 0 : ($random(seed) % jitter_ps))) / 1000.0);
        if (eth_run) eth_clk = ~eth_clk;
    end

    reg  arst_n = 1'b0;
    wire rst, rst_link;
    reset_sync u_rst_sys  (.clk(clk),     .arst_n(arst_n), .rst(rst));
    reset_sync u_rst_link (.clk(eth_clk), .arst_n(arst_n), .rst(rst_link));

    reg       rx_dv = 1'b0;
    reg [3:0] rxd   = 4'd0;

    // ---- Design under test ----
    wire [7:0] mii_byte;
    wire       mii_valid, mii_first, mii_last, link_clk_ok, fifo_overflow;
    mii_rx u_mii_rx (
        .eth_rx_clk(eth_clk), .eth_rx_dv(rx_dv), .eth_rxd(rxd), .rst_link(rst_link),
        .clk(clk), .rst(rst), .out_byte(mii_byte), .out_valid(mii_valid),
        .out_first(mii_first), .out_last(mii_last), .link_clk_ok(link_clk_ok),
        .fifo_overflow(fifo_overflow));

    wire [7:0] od;
    wire       ov, osop, oeop, good, ev_byte, ev_fcs, ev_mac, ev_size, ev_rx, link_up;
    mac_rx u_mac_rx (
        .clk(clk), .rst(rst), .my_mac(48'h02_00_00_00_00_02),
        .in_byte(mii_byte), .in_valid(mii_valid), .in_first(mii_first), .in_last(mii_last),
        .out_data(od), .out_valid(ov), .out_sop(osop), .out_eop(oeop), .frame_good(good),
        .out_ready(1'b1), .rx_byte(ev_byte), .fcs_err(ev_fcs), .mac_drop(ev_mac),
        .size_err(ev_size), .rx_err(ev_rx), .link_up(link_up));

    wire        wr_en, frame_commit, frame_ok, ip_err, udp_drop, line_missing, latency_valid;
    wire [14:0] wr_addr;
    wire [11:0] wr_pixel;
    wire [31:0] latency;
    wire        aud_wr_en;
    wire [7:0]  aud_wr_idx;
    wire [11:0] aud_wr_half;
    wire [15:0] aud_seq;
    udp_ip_rx u_udp_rx (
        .clk(clk), .rst(rst), .in_data(od), .in_valid(ov), .in_sop(osop), .in_eop(oeop),
        .frame_good(good), .my_ip(32'h0A_00_00_02), .timestamp(32'd0),
        .wr_en(wr_en), .wr_addr(wr_addr), .wr_pixel(wr_pixel), .frame_commit(frame_commit),
        .aud_wr_en(aud_wr_en), .aud_wr_idx(aud_wr_idx), .aud_wr_half(aud_wr_half), .aud_seq(aud_seq),
        .frame_ok(frame_ok), .ip_err(ip_err), .udp_drop(udp_drop), .line_missing(line_missing),
        .latency(latency), .latency_valid(latency_valid));

    // ---- Expected results ----
    reg [7:0]  mac_exp [0:MAX_EXP-1];            // 'G' 'F' 'M' 'S' 'R'
    reg [7:0]  udp_kind[0:MAX_EXP-1];            // 'O' 'A' 'I' 'U'
    reg [15:0] udp_seq [0:MAX_EXP-1];            // audio sequence number ('A')
    reg        udp_cm  [0:MAX_EXP-1];
    reg        udp_ms  [0:MAX_EXP-1];
    reg [6:0]  udp_ln  [0:MAX_EXP-1];
    reg [11:0] pix_exp [0:MAX_EXP*H_PIXELS-1];
    integer    n_mac, n_udp;

    // ---- Scoreboard ----
    reg     checking = 1'b0;                     // Part 1 only: compare with the model
    integer errors = 0;
    integer mac_i = 0, udp_i = 0, pix_i = 0;
    integer px_left = 0, px_line = 0, px_n = 0;
    integer cnt_g = 0, cnt_f = 0, cnt_m = 0, cnt_s = 0, cnt_r = 0;
    integer cnt_bytes = 0;                       // Bytes leaving the mii_rx FIFO
    integer cnt_ok = 0, cnt_ip = 0, cnt_udp = 0, cnt_commit = 0, cnt_miss = 0, cnt_wr = 0;
    integer cnt_aud = 0, cnt_aud_wr = 0, aud_left = 0, aud_n = 0;

    task mac_event(input [7:0] e);
        begin
            if (checking) begin
                if (mac_i >= n_mac) begin
                    errors = errors + 1;
                    if (errors < 20) $display("  ERROR: extra mac_rx event %s at %0t", e, $time);
                end else if (mac_exp[mac_i] != e) begin
                    errors = errors + 1;
                    if (errors < 20) $display("  ERROR: mac_rx event #%0d is %s, model says %s (%0t)",
                                              mac_i, e, mac_exp[mac_i], $time);
                end
                mac_i = mac_i + 1;
            end
        end
    endtask

    task udp_event(input [7:0] e, input cm, input ms);
        begin
            if (checking) begin
                if (udp_i >= n_udp) begin
                    errors = errors + 1;
                    if (errors < 20) $display("  ERROR: extra udp_ip_rx event %s at %0t", e, $time);
                end else if (udp_kind[udp_i] != e ||
                             (e == "O" && (udp_cm[udp_i] != cm || udp_ms[udp_i] != ms)) ||
                             (e == "A" && udp_seq[udp_i] !== aud_seq)) begin
                    errors = errors + 1;
                    if (errors < 20) $display("  ERROR: udp_ip_rx event #%0d is %s c%0d m%0d, model says %s c%0d m%0d (%0t)",
                                              udp_i, e, cm, ms, udp_kind[udp_i], udp_cm[udp_i], udp_ms[udp_i], $time);
                end
                if (e == "O") begin
                    px_left = H_PIXELS;
                    px_line = (udp_i < n_udp) ? udp_ln[udp_i] : 0;
                    px_n    = 0;
                end
                if (e == "A") begin
                    aud_left = H_PIXELS;
                    aud_n    = 0;
                end
                udp_i = udp_i + 1;
            end
        end
    endtask

    always @(posedge clk) if (mii_valid) cnt_bytes = cnt_bytes + 1;

    always @(posedge clk) begin
        if (good)    begin cnt_g = cnt_g + 1; mac_event("G"); end
        if (ev_fcs)  begin cnt_f = cnt_f + 1; mac_event("F"); end
        if (ev_mac)  begin cnt_m = cnt_m + 1; mac_event("M"); end
        if (ev_size) begin cnt_s = cnt_s + 1; mac_event("S"); end
        if (ev_rx)   begin cnt_r = cnt_r + 1; mac_event("R"); end
        if (ev_fcs + ev_mac + ev_size + good > 1) begin
            errors = errors + 1; $display("  ERROR: two mac_rx outcomes in one clock at %0t", $time);
        end
        if (frame_ok) begin
            cnt_ok = cnt_ok + 1; cnt_commit = cnt_commit + frame_commit; cnt_miss = cnt_miss + line_missing;
            udp_event("O", frame_commit, line_missing);
        end
        if (ip_err)   begin cnt_ip  = cnt_ip  + 1; udp_event("I", 1'b0, 1'b0); end
        if (udp_drop) begin cnt_udp = cnt_udp + 1; udp_event("U", 1'b0, 1'b0); end
        // Audio: no event pulse; the first half of a copy (index 0) marks the outcome
        if (aud_wr_en) begin
            cnt_aud_wr = cnt_aud_wr + 1;
            if (aud_wr_idx == 8'd0) begin cnt_aud = cnt_aud + 1; udp_event("A", 1'b0, 1'b0); end
            if (checking) begin
                if (aud_left == 0) begin
                    errors = errors + 1;
                    if (errors < 20) $display("  ERROR: audio write without an accepted audio packet at %0t", $time);
                end else begin
                    if (aud_wr_idx !== aud_n || aud_wr_half !== pix_exp[pix_i]) begin
                        errors = errors + 1;
                        if (errors < 20) $display("  ERROR: audio write idx %0d half %h, expected idx %0d half %h (%0t)",
                                                  aud_wr_idx, aud_wr_half, aud_n, pix_exp[pix_i], $time);
                    end
                    aud_n = aud_n + 1; aud_left = aud_left - 1; pix_i = pix_i + 1;
                end
            end
        end
        if (wr_en) begin
            cnt_wr = cnt_wr + 1;
            if (checking) begin
                if (px_left == 0) begin
                    errors = errors + 1;
                    if (errors < 20) $display("  ERROR: frame buffer write without an accepted line at %0t", $time);
                end else begin
                    if (wr_addr !== px_line * H_PIXELS + px_n || wr_pixel !== pix_exp[pix_i]) begin
                        errors = errors + 1;
                        if (errors < 20) $display("  ERROR: pixel write addr %0d data %h, expected addr %0d data %h (%0t)",
                                                  wr_addr, wr_pixel, px_line * H_PIXELS + px_n, pix_exp[pix_i], $time);
                    end
                    px_n = px_n + 1; px_left = px_left - 1; pix_i = pix_i + 1;
                end
            end
        end
    end

    // ---- MII sender ----
    reg [3:0] nib [0:MAX_NIB-1];
    integer   n_nib, ifg, pause_at, pause_ns;

    task send_nibbles;
        integer k;
        begin
            for (k = 0; k < n_nib; k = k + 1) begin
                if (k == pause_at) begin
                    eth_run = 1'b0; #(pause_ns); eth_run = 1'b1;
                end
                @(posedge eth_clk); #1;
                rx_dv = 1'b1; rxd = nib[k];
            end
            for (k = 0; k < ifg; k = k + 1) begin
                @(posedge eth_clk); #1;
                rx_dv = 1'b0; rxd = 4'd0;
            end
        end
    endtask

    // Load nibbles of a frame from the stimulus file (one hex char per nibble)
    integer fd, rc, c;
    task read_record;
        integer k;
        begin
            rc = $fscanf(fd, "%d %d %d %d %d %d\n", n_nib, ifg, half_ps, jitter_ps, pause_at, pause_ns);
            for (k = 0; k < n_nib; k = k + 1) begin
                c = $fgetc(fd);
                nib[k] = (c >= "a") ? (c - "a" + 10) : (c - "0");
            end
            c = $fgetc(fd);                          // newline
        end
    endtask

    // A good frame (line 0 of frame 0) kept for parts 2 and 3
    reg [3:0] good_nib [0:MAX_NIB-1];
    integer   good_len;
    task load_good;
        integer k;
        begin
            n_nib = good_len; ifg = 24; pause_at = -1;
            for (k = 0; k < good_len; k = k + 1) nib[k] = good_nib[k];
        end
    endtask

    integer i, k, n_frames, mfd, base_g, base_ok, base_other, base_bytes, cut;
    reg [8*8-1:0] word;
    integer a1, a2, a3;

    initial begin
        // ---- Expected results ----
        mfd = $fopen("stress_mac.txt", "r");
        rc = $fscanf(mfd, "%d\n", n_mac);
        for (i = 0; i < n_mac; i = i + 1) begin
            rc = $fscanf(mfd, "%s\n", word);
            mac_exp[i] = word[7:0];
        end
        $fclose(mfd);
        mfd = $fopen("stress_udp.txt", "r");
        rc = $fscanf(mfd, "%d\n", n_udp);
        for (i = 0; i < n_udp; i = i + 1) begin
            rc = $fscanf(mfd, "%s", word);
            udp_kind[i] = (word[15:0] == "OK") ? "O" : (word[15:0] == "IP") ? "I" :
                          (word[23:0] == "AUD") ? "A" : "U";
            if (udp_kind[i] == "O") begin
                rc = $fscanf(mfd, "%d %d %d", a1, a2, a3);
                udp_cm[i] = a1; udp_ms[i] = a2; udp_ln[i] = a3;
            end
            if (udp_kind[i] == "A") begin
                rc = $fscanf(mfd, "%d", a1);
                udp_seq[i] = a1;
            end
            c = $fgetc(mfd);
        end
        $fclose(mfd);
        $readmemh("stress_pix.hex", pix_exp);

        fd = $fopen("stress_stim.txt", "r");
        if (fd == 0) begin $display("tb_rx_stress: stress_stim.txt missing -> FAIL"); $finish; end
        rc = $fscanf(fd, "%d\n", n_frames);
        mfd = $fopen("stress_good.txt", "r");
        rc = $fscanf(mfd, "%d\n", good_len);
        for (k = 0; k < good_len; k = k + 1) begin
            c = $fgetc(mfd);
            good_nib[k] = (c >= "a") ? (c - "a" + 10) : (c - "0");
        end
        $fclose(mfd);

        #200 arst_n = 1'b1;
        #2000;

        // ================= Part 1: soak =================
        checking = 1'b1;
        for (i = 0; i < n_frames; i = i + 1) begin
            read_record;
            send_nibbles;
            if (i % 250 == 249) $display("  part 1: %0d frames sent, errors so far %0d", i + 1, errors);
        end
        $fclose(fd);
        half_ps = 20000; jitter_ps = 0;
        repeat (2000) @(posedge clk);
        checking = 1'b0;
        if (mac_i != n_mac) begin errors = errors + 1; $display("  ERROR: %0d mac_rx outcomes, model %0d", mac_i, n_mac); end
        if (udp_i != n_udp) begin errors = errors + 1; $display("  ERROR: %0d udp_ip_rx outcomes, model %0d", udp_i, n_udp); end
        if (px_left != 0)   begin errors = errors + 1; $display("  ERROR: %0d pixel writes missing at the end", px_left); end
        if (aud_left != 0)  begin errors = errors + 1; $display("  ERROR: %0d audio writes missing at the end", aud_left); end
        if (cnt_aud == 0)   begin errors = errors + 1; $display("  ERROR: no audio packet in the soak"); end
        if (fifo_overflow)  begin errors = errors + 1; $display("  ERROR: mii_rx FIFO overflowed during the soak"); end
        $display("  part 1: %0d frames: G=%0d F=%0d M=%0d S=%0d R=%0d | OK=%0d AUD=%0d IP=%0d UDP=%0d commit=%0d missing=%0d | %0d pixel writes, %0d audio writes",
                 n_frames, cnt_g, cnt_f, cnt_m, cnt_s, cnt_r, cnt_ok, cnt_aud, cnt_ip, cnt_udp, cnt_commit, cnt_miss, cnt_wr, cnt_aud_wr);

        // ================= Part 2: reset in the middle of a frame =================
        for (i = 0; i < 20; i = i + 1) begin
            load_good;
            cut = 1 + ({$random(seed)} % (good_len - 2));
            fork
                begin
                    for (k = 0; k < cut; k = k + 1) begin @(posedge eth_clk); #1; rx_dv = 1'b1; rxd = nib[k]; end
                    @(posedge eth_clk); #1; rx_dv = 1'b0; rxd = 4'd0;
                end
                begin
                    // reset lands somewhere while (or shortly after) the frame is on the wire
                    #({$random(seed)} % (cut * 40 + 40) + 1);
                    arst_n = 1'b0;
                end
            join
            #({$random(seed)} % 2000 + 100);
            arst_n = 1'b1;
            repeat (20) @(posedge clk);
            base_g = cnt_g; base_ok = cnt_ok; base_other = cnt_f + cnt_m + cnt_s + cnt_r + cnt_ip + cnt_udp;
            for (k = 0; k < 3; k = k + 1) begin load_good; send_nibbles; end
            repeat (400) @(posedge clk);
            if (cnt_g - base_g != 3 || cnt_ok - base_ok != 3 ||
                cnt_f + cnt_m + cnt_s + cnt_r + cnt_ip + cnt_udp != base_other) begin
                errors = errors + 1;
                $display("  ERROR: part 2 run %0d (cut at nibble %0d): after reset G=%0d OK=%0d other=%0d (want 3 3 0)",
                         i, cut, cnt_g - base_g, cnt_ok - base_ok,
                         cnt_f + cnt_m + cnt_s + cnt_r + cnt_ip + cnt_udp - base_other);
            end
        end
        $display("  part 2: 20 resets in the middle of a frame done, errors so far %0d", errors);

        // ================= Part 3: reset while the link clock is stopped =================
        for (i = 0; i < 6; i = i + 1) begin
            // Send 1..3 frames so the FIFO write pointer stops at different places
            for (k = 0; k <= i % 3; k = k + 1) begin load_good; send_nibbles; end
            if (i >= 3) begin                    // also stop with half a frame sent
                load_good; n_nib = 100 + 60 * i; ifg = 0; send_nibbles;
            end
            @(posedge eth_clk); #1; rx_dv = 1'b0;
            eth_run = 1'b0;                       // other board switched off
            #5000;
            base_bytes = cnt_bytes;
            arst_n = 1'b0; #1000; arst_n = 1'b1;  // this board is reset meanwhile
            #20000;
            if (cnt_bytes != base_bytes) begin
                errors = errors + 1;
                $display("  ERROR: part 3 run %0d: %0d stale bytes left the mii_rx FIFO after reset with no link clock",
                         i, cnt_bytes - base_bytes);
            end
            base_bytes = cnt_bytes;
            base_g = cnt_g; base_ok = cnt_ok; base_other = cnt_f + cnt_m + cnt_s + cnt_r + cnt_ip + cnt_udp;
            eth_run = 1'b1;                       // other board back
            #2000;
            for (k = 0; k < 5; k = k + 1) begin load_good; send_nibbles; end
            repeat (400) @(posedge clk);
            if (cnt_g - base_g != 5 || cnt_ok - base_ok != 5 || cnt_bytes - base_bytes != 5 * 302 ||
                cnt_f + cnt_m + cnt_s + cnt_r + cnt_ip + cnt_udp != base_other || fifo_overflow) begin
                errors = errors + 1;
                $display("  ERROR: part 3 run %0d: after link clock returns G=%0d OK=%0d bytes=%0d other=%0d overflow=%0d (want 5 5 1510 0 0)",
                         i, cnt_g - base_g, cnt_ok - base_ok, cnt_bytes - base_bytes,
                         cnt_f + cnt_m + cnt_s + cnt_r + cnt_ip + cnt_udp - base_other, fifo_overflow);
            end
        end
        $display("  part 3: 6 resets with the link clock stopped done");

        $display("tb_rx_stress: %0d frames + 26 reset cases, errors=%0d -> %s",
                 n_frames, errors, errors == 0 ? "PASS" : "FAIL");
        $finish;
    end

    initial begin
        #2_000_000_000;
        $display("tb_rx_stress: timeout -> FAIL");
        $finish;
    end
endmodule
