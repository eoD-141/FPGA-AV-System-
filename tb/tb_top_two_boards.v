// ============================================================================
// tb_top_two_boards.v  --  Two whole boards (top.v, RZ-EasyFPGA A2.2 build)
//                          cross-wired as on the bench: board A's ETH_TX_*
//                          to board B's ETH_RX_* and the other way round.
//
// Board A: DIP1 OFF (Board A), DIP2 OFF; INMP441 mic model on its audio pins.
// Board B: DIP1 ON  (Board B), DIP2 OFF; PCM5102A DAC model on its audio pins.
// The two boards have their own 50 MHz crystals: board B's runs 100 ppm fast,
// and the boards leave reset at different times. Compiled with SIM_FAST_LINES
// (a line every 1 500 clocks) like tb_top_loopback; M9K frame buffer
// (SDRAM_MODE = 0), which tb_top_loopback_sdram already checks against SDRAM.
//
//   Part 1: video both ways with no FCS, IP, UDP, size or MAC error and no
//           missing line on either board; LED0 (link up) lit on both.
//   Part 2: board B's VGA shows board A's colour bars: one whole picture
//           pixel by pixel (12-bit) and on the 1-bit pins (dithering model).
//   Part 3: audio from A's mic plays on B's DAC pins: every sample in order
//           (or a concealed lost packet), none silent; B's LED3 lit.
//   Part 4: link pull: the A -> B wires are cut at a random moment, in the
//           middle of a frame, for 12 ms. Board B: link_up drops (LED0 off)
//           and the screen turns dark blue (no stale picture); board A keeps
//           receiving B's video with no error. At most one damaged frame
//           (the one cut in half) is counted, and it never reaches the screen.
//   Part 5: replug: board B's link comes back, lines are committed again,
//           the picture is the colour bars again, and audio locks again and
//           plays 1 000 samples in order (no wrong, repeated or silent
//           sample once the new stream has started). During the cut B's
//           audio must have stopped (LED3 off), not replayed old samples.
//   Part 6: a 1 us glitch on board B's receive clock in the middle of a
//           frame: at most one damaged frame, no IP/UDP error, and the
//           picture is still right.
// ============================================================================
`timescale 1ns/1ps
module tb_top_two_boards;
    reg clk_a = 0; always #10    clk_a = ~clk_a;              // 50 MHz
    reg clk_b = 0; always #9.999 clk_b = ~clk_b;              // 50 MHz + 100 ppm
    reg RESET_A = 1'b0, RESET_B = 1'b0;
    wire [3:0] KEY_A = 4'b1111;                               // Board A, no loopback
    wire [3:0] KEY_B = 4'b1110;                               // DIP1 ON: Board B

    // ---- The wires between the boards (3 ns), with a cut and a clock glitch ----
    reg cut_ab = 1'b0, glitch_b = 1'b0;
    wire       a_txc, a_txen, b_txc, b_txen; wire [3:0] a_txd, b_txd;
    wire       a_rxc, a_rxdv, b_rxc, b_rxdv; wire [3:0] a_rxd, b_rxd;
    wire       b_txc_g = glitch_b ? 1'b0 : a_txc;             // B's RX clock held low
    assign #3 {a_rxc, a_rxdv, a_rxd} = {b_txc, b_txen, b_txd};
    assign #3 {b_rxc, b_rxdv, b_rxd} = cut_ab ? 6'b0 : {b_txc_g, a_txen, a_txd};

    // ---- Audio: mic on A's pins, DAC on B's pins ----
    wire a_bck, a_ws, a_data, b_bck, b_ws, b_data;
    reg  m_sd = 1'b0;
    assign a_data = m_sd;

    wire [3:0] LED_A, LED_B, DIG_A, DIG_B; wire [7:0] SEG_A, SEG_B;
    wire ar, ag, ab, ahs, avs, br, bg, bb, bhs, bvs;
    wire [11:0] da_addr, db_addr; wire [1:0] da_ba, db_ba; wire [15:0] da_dq, db_dq;
    wire [7:0] da_c, db_c;

    top #(.SDRAM_MODE(0)) A (.CLK_50(clk_a), .RESET_N(RESET_A), .KEY_N(KEY_A), .LED_N(LED_A),
        .SEG(SEG_A), .DIG(DIG_A), .VGA_R(ar), .VGA_G(ag), .VGA_B(ab), .VGA_HS(ahs), .VGA_VS(avs),
        .ETH_TX_CLK(a_txc), .ETH_TX_EN(a_txen), .ETH_TXD(a_txd), .ETH_RX_CLK(a_rxc), .ETH_RX_DV(a_rxdv), .ETH_RXD(a_rxd),
        .AUD_BCK(a_bck), .AUD_WS(a_ws), .AUD_DATA(a_data),
        .DRAM_ADDR(da_addr), .DRAM_BA(da_ba), .DRAM_CAS_N(da_c[0]), .DRAM_CKE(da_c[1]), .DRAM_CLK(da_c[2]),
        .DRAM_CS_N(da_c[3]), .DRAM_DQ(da_dq), .DRAM_LDQM(da_c[4]), .DRAM_RAS_N(da_c[5]), .DRAM_UDQM(da_c[6]), .DRAM_WE_N(da_c[7]));
    top #(.SDRAM_MODE(0)) B (.CLK_50(clk_b), .RESET_N(RESET_B), .KEY_N(KEY_B), .LED_N(LED_B),
        .SEG(SEG_B), .DIG(DIG_B), .VGA_R(br), .VGA_G(bg), .VGA_B(bb), .VGA_HS(bhs), .VGA_VS(bvs),
        .ETH_TX_CLK(b_txc), .ETH_TX_EN(b_txen), .ETH_TXD(b_txd), .ETH_RX_CLK(b_rxc), .ETH_RX_DV(b_rxdv), .ETH_RXD(b_rxd),
        .AUD_BCK(b_bck), .AUD_WS(b_ws), .AUD_DATA(b_data),
        .DRAM_ADDR(db_addr), .DRAM_BA(db_ba), .DRAM_CAS_N(db_c[0]), .DRAM_CKE(db_c[1]), .DRAM_CLK(db_c[2]),
        .DRAM_CS_N(db_c[3]), .DRAM_DQ(db_dq), .DRAM_LDQM(db_c[4]), .DRAM_RAS_N(db_c[5]), .DRAM_UDQM(db_c[6]), .DRAM_WE_N(db_c[7]));
    defparam A.u_board_io.TICK_CLKS = 4;  defparam A.u_board_io.DEB_TICKS = 10;  defparam A.u_board_io.LONG_TICKS = 1000;
    defparam B.u_board_io.TICK_CLKS = 4;  defparam B.u_board_io.DEB_TICKS = 10;  defparam B.u_board_io.LONG_TICKS = 1000;
`ifndef CORE_ONLY   // the core-only build (no display) is also run: -DCORE_ONLY
    defparam A.u_seg.SCAN_CLKS = 64;  defparam A.u_seg.BLANK_CLKS = 8;  defparam A.u_seg.LABEL_CLKS = 3000;
    defparam B.u_seg.SCAN_CLKS = 64;  defparam B.u_seg.BLANK_CLKS = 8;  defparam B.u_seg.LABEL_CLKS = 3000;
`endif

    integer errors = 0;

    // ---- Event counts on each board ----
    integer a_ok = 0, a_bad = 0, a_miss = 0, b_ok = 0, b_fcs = 0, b_other = 0, b_ipudp = 0, b_miss = 0;
    always @(posedge clk_a) begin
        if (A.frame_ok) a_ok = a_ok + 1;
        if (A.ev_fcs || A.ev_mac || A.ev_size || A.ev_rx || A.ip_err || A.udp_drop) a_bad = a_bad + 1;
        if (A.line_missing) a_miss = a_miss + 1;
    end
    always @(posedge clk_b) begin
        if (B.frame_ok) b_ok = b_ok + 1;
        if (B.ev_fcs) b_fcs = b_fcs + 1;
        if (B.ev_mac || B.ev_size || B.ev_rx) b_other = b_other + 1;
        if (B.ip_err || B.udp_drop) b_ipudp = b_ipudp + 1;
        if (B.line_missing) b_miss = b_miss + 1;
    end
    // A damaged line must never be shown: no overflow in either frame buffer
    always @(posedge clk_a) if (A.fifo_overflow) begin errors = errors + 1; $display("ERROR: board A RX FIFO overflow"); end
    always @(posedge clk_b) if (B.fifo_overflow) begin errors = errors + 1; $display("ERROR: board B RX FIFO overflow"); end

    // ---- Board B's screen: 12-bit picture and dithered pins ----
    reg [11:0] bars [0:15];
    initial begin
        bars[0]=12'hFFF; bars[1]=12'hFF0; bars[2]=12'h0FF; bars[3]=12'h0F0; bars[4]=12'hF0F;
        bars[5]=12'hF00; bars[6]=12'h00F; bars[7]=12'h000; bars[8]=12'h888; bars[9]=12'hF80;
    end
    reg [9:0] hq [0:3]; reg [9:0] vq [0:3];
    integer i;
    always @(posedge B.clk_pix) begin
        hq[0] <= B.h; vq[0] <= B.v;
        for (i = 1; i < 4; i = i + 1) begin hq[i] <= hq[i-1]; vq[i] <= vq[i-1]; end
    end
    function [3:0] bay(input [1:0] y, input [1:0] x);
        reg [63:0] m; begin m = 64'h5D7F_91B3_6E4C_A280; bay = m[{y, x}*4 +: 4]; end
    endfunction
    function [2:0] dith(input [11:0] c, input [1:0] x, input [1:0] y);
        integer ch, l, n; reg [2:0] o;
        begin
            for (ch = 0; ch < 3; ch = ch + 1) begin
                l = (c >> (4*(2-ch))) & 15; n = l + (l >= 8);
                o[2-ch] = (n > bay(y, x));
            end
            dith = o;
        end
    endfunction
    reg [2:0] pin_exp1 = 0, pin_exp2 = 0; reg hs_e1 = 1, hs_e2 = 1, vs_e1 = 1, vs_e2 = 1;
    reg checking = 0; reg [11:0] expect_flat = 12'hFFF;  // FFF = colour bars, else one flat colour
    integer bad = 0, checked = 0, badpin = 0;
    always @(posedge B.clk_pix) begin
        pin_exp1 <= dith(B.vga_rgb12, hq[3][1:0], vq[3][1:0]); pin_exp2 <= pin_exp1;
        hs_e1 <= B.hs12; hs_e2 <= hs_e1; vs_e1 <= B.vs12; vs_e2 <= vs_e1;
        if (checking && ({br, bg, bb} !== pin_exp2 || bhs !== hs_e2 || bvs !== vs_e2)) badpin = badpin + 1;
        if (checking && hq[3] < 640 && vq[3] < 480) begin
            checked = checked + 1;
            if (B.vga_rgb12 !== ((expect_flat == 12'hFFF) ? bars[hq[3] >> 6] : expect_flat)) begin
                bad = bad + 1;
                if (bad < 5) $display("ERROR board B screen (%0d,%0d) = %h", hq[3], vq[3], B.vga_rgb12);
            end
        end
    end
    task check_picture(input [11:0] flat, input [8*24-1:0] what);
        begin
            expect_flat = flat; bad = 0; checked = 0; badpin = 0;
            wait (B.v == 500); wait (B.v == 524); checking = 1;
            wait (B.v == 481); checking = 0;
            if (bad != 0 || checked != 640*480 || badpin != 0) begin
                errors = errors + 1; $display("ERROR: board B, %0s: %0d of %0d pixels wrong, %0d pin mismatches", what, bad, checked, badpin);
            end else $display("  board B screen = %0s (%0d pixels), pins = dithered picture", what, checked);
        end
    endtask

    // ---- Mic model (INMP441) on board A's audio pins: sample n = (n * 9E3779B1)[23:0] ----
    reg        m_ws_last = 1'b1;
    integer    m_pos = 99;
    reg [31:0] m_n = 32'd0, m_prod;
    reg [23:0] m_word = 24'd0;
    always @(posedge a_bck) begin
        if (a_ws !== m_ws_last) begin
            m_pos = 0;
            if (a_ws == 1'b0) begin m_n = m_n + 1; m_prod = m_n * 32'h9E3779B1; m_word = m_prod[23:0]; end
        end else m_pos = m_pos + 1;
        m_ws_last = a_ws;
    end
    always @(negedge a_bck) begin : mic_out
        integer k;
        k = m_pos + 1;
        if (m_ws_last == 1'b0 && k >= 1 && k <= 24) m_sd <= #30 m_word[24 - k];
        else                                        m_sd <= #30 1'b0;
    end

    // ---- DAC model (PCM5102A) on board B's audio PINS. Allowed steps: +1,
    //      +81 / +161 (concealed packets), -79 (real copy after a stand-in).
    //      rearm = forget the lock (after the link comes back) ----
    reg        d_ws_last = 1'b1, rearm = 1'b0;
    integer    d_pos = 99, cur, prev = 0, run_ok = 0, a_locked = 0, a_played = 0;
    integer    a_fill = 0, a_badsmp = 0, a_silent = 0;
    reg [23:0] d_shreg = 24'd0;
    reg [47:0] d_prod;
    always @(posedge b_bck) begin
        if (rearm) begin a_locked = 0; run_ok = 0; a_played = 0; a_fill = 0; a_badsmp = 0; a_silent = 0; end
        if (b_ws !== d_ws_last) d_pos = 0; else d_pos = d_pos + 1;
        if (d_pos >= 1 && d_pos <= 24) d_shreg = {d_shreg[22:0], b_data};
        if (d_pos == 24 && b_ws == 1'b0) begin
            d_prod = d_shreg * 48'h8B2F51;              // inverse of 9E3779B1 mod 2^24
            cur    = d_prod[23:0];
            if (!a_locked) begin
                if (d_shreg != 24'd0 && run_ok == 1 && cur == prev + 1) a_locked = 1;
                run_ok = (d_shreg != 24'd0) ? 1 : 0;
                prev   = cur;
            end else begin
                a_played = a_played + 1;
                if (d_shreg == 24'd0) a_silent = a_silent + 1;
                else begin
                    if (cur == prev + 81)        a_fill = a_fill + 1;
                    else if (cur == prev + 161)  a_fill = a_fill + 2;
                    else if (cur == prev - 79)   ;
                    else if (cur != prev + 1) begin
                        a_badsmp = a_badsmp + 1;
                        if (a_badsmp <= 3) $display("ERROR audio: played sample %0d right after %0d", cur, prev);
                    end
                    prev = cur;
                end
            end
        end
        d_ws_last = b_ws;
    end
    task check_audio(input [8*16-1:0] when);
        begin
            $display("  audio %0s: %0d samples played in order after lock, %0d concealed, %0d bad, %0d silent, B LED3=%b",
                     when, a_played, a_fill, a_badsmp, a_silent, LED_B[3]);
            if (!a_locked || a_played < 1000 || a_badsmp != 0 || a_silent != 0 || LED_B[3] !== 1'b0) begin
                errors = errors + 1; $display("ERROR: audio A -> B (%0s)", when);
            end
        end
    endtask

    integer a0, b0, bf0, bo0, bi0, bm0, am0, cut_at;
    initial begin
        #500  RESET_A = 1;
        #1234 RESET_B = 1;

        // Part 1: video both ways
        wait (a_ok >= 250 && b_ok >= 250);
        if (a_bad || a_miss || b_fcs || b_other || b_ipudp || b_miss) begin
            errors = errors + 1;
            $display("ERROR part 1: A bad=%0d missing=%0d; B fcs=%0d other=%0d ip/udp=%0d missing=%0d", a_bad, a_miss, b_fcs, b_other, b_ipudp, b_miss);
        end
        if (LED_A[0] !== 1'b0 || LED_B[0] !== 1'b0) begin errors = errors + 1; $display("ERROR: LED0 (link up) A=%b B=%b", LED_A[0], LED_B[0]); end
        $display("  part 1: A received %0d lines, B received %0d lines, no error, no missing line, both links up", a_ok, b_ok);

        // Part 2: B shows A's colour bars
        check_picture(12'hFFF, "colour bars");

        // Part 3: audio A -> B
        wait (a_played >= 1000);
        check_audio("before the cut");

        // Part 4: pull the A -> B wires in the middle of a frame
        bf0 = b_fcs; bo0 = b_other; bi0 = b_ipudp; a0 = a_ok; am0 = a_bad + a_miss;
        wait (a_txen === 1'b1);
        cut_at = 20 + {$random} % 500;                  // nibbles into the frame (a frame is 604)
        repeat (cut_at) @(posedge a_txc);
        cut_ab = 1'b1;
        $display("  part 4: A -> B wires cut %0d nibbles into a frame", cut_at);
        b0 = b_ok;
        #11_000_000;                                    // 11 ms > LINK_DOWN_CLKS (10 ms)
        if (B.link_up !== 1'b0 || LED_B[0] !== 1'b1) begin
            errors = errors + 1; $display("ERROR: board B link_up=%b LED0=%b 11 ms after the cut", B.link_up, LED_B[0]);
        end
        if (b_ok != b0) begin errors = errors + 1; $display("ERROR: board B committed %0d lines with no wire", b_ok - b0); end
        if (B.aud_playing !== 1'b0 || LED_B[3] !== 1'b1) begin
            errors = errors + 1; $display("ERROR: board B still says audio playing (LED3=%b) 11 ms after the cut", LED_B[3]);
        end
        check_picture(12'h004, "dark blue (no link)");
        if (a_ok - a0 < 200 || a_bad + a_miss != am0 || LED_A[0] !== 1'b0) begin
            errors = errors + 1; $display("ERROR: board A while A -> B was cut: %0d lines, %0d new errors, LED0=%b", a_ok - a0, a_bad + a_miss - am0, LED_A[0]);
        end else $display("  board A kept receiving B's video: %0d lines, no error", a_ok - a0);
        if (b_fcs - bf0 + b_other - bo0 > 1 || b_ipudp != bi0) begin
            errors = errors + 1; $display("ERROR: the cut gave %0d damaged frames and %0d IP/UDP errors on B", b_fcs - bf0 + b_other - bo0, b_ipudp - bi0);
        end else $display("  board B: link down, LED0 off, %0d damaged frame(s) counted, none shown", b_fcs - bf0 + b_other - bo0);

        // Part 5: replug, at a random moment (maybe mid-frame too)
        repeat ({$random} % 700) @(posedge a_txc);
        cut_ab = 1'b0;
        rearm = 1'b1; @(posedge b_bck); @(posedge b_bck); rearm = 1'b0;   // the stream starts again: relock
        bf0 = b_fcs; bo0 = b_other; bi0 = b_ipudp; b0 = b_ok;
        wait (b_ok - b0 >= 250);
        if (B.link_up !== 1'b1 || LED_B[0] !== 1'b0 || b_fcs - bf0 + b_other - bo0 > 1 || b_ipudp != bi0) begin
            errors = errors + 1; $display("ERROR replug: link_up=%b, %0d damaged frames, %0d IP/UDP errors", B.link_up, b_fcs - bf0 + b_other - bo0, b_ipudp - bi0);
        end else $display("  part 5: replugged, %0d lines committed, link up, %0d damaged frame(s) (the first, cut in half)", b_ok - b0, b_fcs - bf0 + b_other - bo0);
        check_picture(12'hFFF, "colour bars again");
        wait (a_played >= 1000);
        check_audio("after replug");

        // Part 6: a 1 us glitch on B's receive clock in the middle of a frame
        bf0 = b_fcs; bo0 = b_other; bi0 = b_ipudp; b0 = b_ok;
        wait (a_txen === 1'b1);
        repeat (20 + {$random} % 500) @(posedge a_txc);
        glitch_b = 1'b1; #1000; glitch_b = 1'b0;
        wait (b_ok - b0 >= 150);
        if (b_fcs - bf0 + b_other - bo0 > 1 || b_ipudp != bi0) begin
            errors = errors + 1; $display("ERROR glitch: %0d damaged frames, %0d IP/UDP errors", b_fcs - bf0 + b_other - bo0, b_ipudp - bi0);
        end else $display("  part 6: RX clock glitch -> %0d damaged frame(s), dropped", b_fcs - bf0 + b_other - bo0);
        check_picture(12'hFFF, "colour bars after glitch");

        $display("tb_top_two_boards: errors=%0d -> %s", errors, errors ? "FAIL" : "PASS");
        $finish;
    end
    initial begin #900_000_000; $display("tb_top_two_boards: TIMEOUT A=%0d B=%0d -> FAIL", a_ok, b_ok); $finish; end
endmodule
