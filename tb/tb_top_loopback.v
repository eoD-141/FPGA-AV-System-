// ============================================================================
// tb_top_loopback.v  --  The whole design (top.v, RZ-EasyFPGA A2.2 build) on
//                        one board, with the six jumper wires ETH_TX_* ->
//                        ETH_RX_* modelled (Wave 3 rows 14 and 15 in
//                        simulation).
//
// DIP1 OFF (Board A, so the mic is on the audio pins), DIP2 ON (loopback),
// source = colour bars. Compiled with SIM_FAST_LINES (a line every 1 500
// clocks instead of 7 000) so whole video frames fit in a short simulation.
// The key debounce, long-press and display scan times are shortened with
// defparam; everything else is the real design.
//   Part 1: lines are sent, received and committed with no FCS, IP or UDP
//           error and no lost line; then one whole VGA picture is compared
//           pixel by pixel with the colour bars, scaled 4x: the 12-bit
//           picture (before dithering) exactly, and the 1-bit VGA pins
//           against an independent model of the 4x4 Bayer dithering, with
//           HSYNC/VSYNC on the same clock as the colour.
//           The 4-digit display shows HEX3..HEX0 of stats_display, digit by
//           digit (checked on every scan), and those show the good count.
//   Part 2: the PC turns injection on (1 frame in 10; there is no switch for
//           it on this board): FCS errors are counted, the damaged lines
//           never reach the screen, and good frames keep arriving.
//   Part 3: the PC dashboard (HMI) path, read page by page as
//           hmi_bridge.tcl does: a snapshot matches the counts seen here;
//           the PC turns injection off and no more FCS errors arrive; the
//           PC clears the counters.
//   Part 4: the keys: KEY4 short press -> next display page and the mode
//           letter on the leftmost digit; KEY3 press -> next video source;
//           KEY4 held -> counters cleared; a 2-clock glitch on KEY3 is
//           ignored (debounce).
//   Audio, all the way through (docs/AUDIO_MERGE.md): an INMP441 model on
//           the audio pins (Board A) sends numbered samples; they travel as
//           UDP port 5001 packets over the same wires and come back
//           (loopback); a PCM5102A model on the board's internal DAC
//           signals (on Board A the DAC is not on the pins) checks every
//           sample played: in order, or a concealed lost packet (part 2
//           damages audio frames too). At the end: playing (LED3), no
//           underrun, no mic FIFO overflow, no audio packet lost before part
//           2, and no wrong or silent sample.
//           -DTB_OVERLOAD (the overload run) checks only that audio does not
//           disturb the video checks.
//
// Compiled with -DTB_SDRAM: the same checks on top #(.SDRAM_MODE(1)) (the
// board build), with the received frames kept in sdram_model (HY57V641620
// geometry; it flags any timing or command-order violation) through
// sdram_ctrl. Lines come every SIM_LINE_CLKS = 3 000 clocks there, because
// the controller's close-page accesses (about 15 clk_sdram each) cannot keep
// up with one line every 1 500 clocks; the real rate (7 000) leaves it
// about 90 % idle.
// ============================================================================
`timescale 1ns/1ps
module tb_top_loopback;
    reg clk = 0; always #10 clk = ~clk;
    reg        RESET_N = 1'b0;
    reg [3:0]  KEY_N = 4'b1101;                      // DIP2 ON (loopback), Board A
    wire [3:0] LED_N, DIG; wire [7:0] SEG;
    wire R, G, B, HS, VS;
    wire       TXC, TXEN, RXC, RXDV; wire [3:0] TXD, RXD;
    assign #3 {RXC, RXDV, RXD} = {TXC, TXEN, TXD};   // jumper wires, 3 ns
    wire       AUD_BCK, AUD_WS, AUD_DATA;
    reg        m_sd = 1'b0;
    assign AUD_DATA = m_sd;                          // mic data (the board drives BCK = SCK, WS)

    wire [11:0] DRAM_ADDR; wire [1:0] DRAM_BA; wire [15:0] DRAM_DQ;
    wire DRAM_CAS_N, DRAM_CKE, DRAM_CLK, DRAM_CS_N, DRAM_LDQM, DRAM_RAS_N, DRAM_UDQM, DRAM_WE_N;
`ifdef TB_SDRAM
    localparam SDRAM_MODE = 1;
    localparam NAME = "tb_top_loopback_sdram";
`elsif TB_OVERLOAD
    localparam SDRAM_MODE = 0;
    localparam NAME = "tb_top_loopback_overload";
`else
    localparam SDRAM_MODE = 0;
    localparam NAME = "tb_top_loopback";
`endif
    top #(.SDRAM_MODE(SDRAM_MODE)) dut (.CLK_50(clk), .RESET_N(RESET_N), .KEY_N(KEY_N), .LED_N(LED_N),
        .SEG(SEG), .DIG(DIG), .VGA_R(R), .VGA_G(G), .VGA_B(B), .VGA_HS(HS), .VGA_VS(VS),
        .ETH_TX_CLK(TXC), .ETH_TX_EN(TXEN), .ETH_TXD(TXD), .ETH_RX_CLK(RXC), .ETH_RX_DV(RXDV), .ETH_RXD(RXD),
        .AUD_BCK(AUD_BCK), .AUD_WS(AUD_WS), .AUD_DATA(AUD_DATA),
        .DRAM_ADDR(DRAM_ADDR), .DRAM_BA(DRAM_BA), .DRAM_CAS_N(DRAM_CAS_N), .DRAM_CKE(DRAM_CKE),
        .DRAM_CLK(DRAM_CLK), .DRAM_CS_N(DRAM_CS_N), .DRAM_DQ(DRAM_DQ), .DRAM_LDQM(DRAM_LDQM),
        .DRAM_RAS_N(DRAM_RAS_N), .DRAM_UDQM(DRAM_UDQM), .DRAM_WE_N(DRAM_WE_N));
    // Shorter human times for simulation
    defparam dut.u_board_io.TICK_CLKS  = 4;      // debounce 40 clocks, long press 4000
    defparam dut.u_board_io.DEB_TICKS  = 10;
    defparam dut.u_board_io.LONG_TICKS = 1000;
    defparam dut.u_seg.SCAN_CLKS  = 64;
    defparam dut.u_seg.BLANK_CLKS = 8;
    defparam dut.u_seg.LABEL_CLKS = 3000;

`ifdef TB_SDRAM
    // Ideal-clock model on clk_sdram (see sdram_model.v). Frames use word
    // addresses up to {3, 19199} = 117 503: rows 0..458 of bank 0 with 256
    // columns per row (HY57V641620).
    sdram_model #(.A_BITS(12), .COL_BITS(8), .ROW_BITS(9)) chip (.clk(dut.clk_sdram), .cke(DRAM_CKE), .cs_n(DRAM_CS_N),
        .ras_n(DRAM_RAS_N), .cas_n(DRAM_CAS_N), .we_n(DRAM_WE_N), .ba(DRAM_BA), .addr(DRAM_ADDR),
        .dqm({DRAM_UDQM, DRAM_LDQM}), .dq(DRAM_DQ));
    wire [31:0] model_errors = chip.errors;
`else
    wire [31:0] model_errors = 0;
    always @(posedge clk) if (DRAM_CKE !== 1'b0 || DRAM_CS_N !== 1'b1) begin
        $display("ERROR: SDRAM pins not idle with SDRAM_MODE = 0"); $finish;
    end
`endif
    integer n_ovf = 0;
    always @(posedge clk) if (dut.fb_overflow) begin
        if (n_ovf == 0) $display("ERROR: first pixel dropped at the SDRAM write FIFO at %0t ns", $time / 1000);
        n_ovf = n_ovf + 1;
    end

    integer n_late = 0;
    integer n_ok = 0, n_fcs = 0, n_ip = 0, n_udp = 0, n_miss = 0, n_other = 0, errors = 0;
    always @(posedge clk) begin
        if (dut.frame_ok) n_ok = n_ok + 1;
        if (dut.ev_fcs)   n_fcs = n_fcs + 1;
        if (dut.ip_err)   n_ip = n_ip + 1;
        if (dut.udp_drop) n_udp = n_udp + 1;
        if (dut.line_missing) n_miss = n_miss + 1;
        if (dut.ev_mac || dut.ev_size || dut.ev_rx) n_other = n_other + 1;
        if (dut.late) n_late = n_late + 1;
    end

    // ---- Screen checker: follow the VGA pins with our own counters ----
    reg [11:0] bars [0:15];
    initial begin
        bars[0]=12'hFFF; bars[1]=12'hFF0; bars[2]=12'h0FF; bars[3]=12'h0F0; bars[4]=12'hF0F;
        bars[5]=12'hF00; bars[6]=12'h00F; bars[7]=12'h000; bars[8]=12'h888; bars[9]=12'hF80;
    end
    // vga_rgb12 = vga_timing (h,v) delayed by the frame buffer (3) + top's mux (1)
    reg [9:0] hq [0:3]; reg [9:0] vq [0:3];
    integer i;
    always @(posedge dut.clk_pix) begin
        hq[0] <= dut.h; vq[0] <= dut.v;
        for (i = 1; i < 4; i = i + 1) begin hq[i] <= hq[i-1]; vq[i] <= vq[i-1]; end
    end
    // Independent dithering model: Bayer 4x4, n = L + (L >= 8), lit if n > T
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
    reg checking = 0; integer bad = 0, checked = 0, badpin = 0;
    always @(posedge dut.clk_pix) begin
        pin_exp1 <= dith(dut.vga_rgb12, hq[3][1:0], vq[3][1:0]); pin_exp2 <= pin_exp1;
        hs_e1 <= dut.hs12; hs_e2 <= hs_e1; vs_e1 <= dut.vs12; vs_e2 <= vs_e1;
        if (checking) begin
            if ({R, G, B} !== pin_exp2 || HS !== hs_e2 || VS !== vs_e2) begin
                badpin = badpin + 1;
                if (badpin < 5) $display("ERROR VGA pins RGB=%b HS=%b VS=%b, expected %b %b %b", {R,G,B}, HS, VS, pin_exp2, hs_e2, vs_e2);
            end
        end
        if (checking && hq[3] < 640 && vq[3] < 480) begin
            checked = checked + 1;
            if (dut.vga_rgb12 !== bars[hq[3] >> 6]) begin
                bad = bad + 1;
                if (bad < 5) $display("ERROR screen (%0d,%0d) = %h, expected %h", hq[3], vq[3], dut.vga_rgb12, bars[hq[3] >> 6]);
            end
        end
    end
    task check_one_picture;
        begin
            bad = 0; checked = 0; badpin = 0;
            wait (dut.v == 524); checking = 1;             // just before the picture starts
            wait (dut.v == 481); checking = 0;
            if (bad != 0 || checked != 640*480 || badpin != 0) begin
                errors = errors + 1; $display("ERROR: %0d of %0d screen pixels wrong, %0d pin mismatches", bad, checked, badpin);
            end else $display("  one whole picture = colour bars (%0d pixels), VGA pins = dithered picture", checked);
        end
    endtask

    function integer seg2dig(input [6:0] s);
        case (s)
            7'b1000000: seg2dig = 0; 7'b1111001: seg2dig = 1; 7'b0100100: seg2dig = 2; 7'b0110000: seg2dig = 3;
            7'b0011001: seg2dig = 4; 7'b0010010: seg2dig = 5; 7'b0000010: seg2dig = 6; 7'b1111000: seg2dig = 7;
            7'b0000000: seg2dig = 8; 7'b0010000: seg2dig = 9; default: seg2dig = 0;
        endcase
    endfunction

    integer shown, ok0, fcs0;

    // ---- 4-digit display: SEG while DIG selects digit d = what seg7_mux
    //      took from HEXd (or the letter HEX5 on digit 3 while labelling) one
    //      clock earlier; never two digits on; all off between digits ----
    reg [7:0] hex_d [0:3]; reg [7:0] hex5_d; reg lab_d;
    integer seg_bad = 0, seg_checks = 0;
    always @(posedge clk) begin
        if (!dut.rst_sys && DIG != 4'hF) begin
            seg_checks = seg_checks + 1;
            case (DIG)
                4'b1110: if (SEG !== hex_d[0]) seg_bad = seg_bad + 1;
                4'b1101: if (SEG !== hex_d[1]) seg_bad = seg_bad + 1;
                4'b1011: if (SEG !== hex_d[2]) seg_bad = seg_bad + 1;
                4'b0111: if (SEG !== (lab_d ? hex5_d : hex_d[3])) seg_bad = seg_bad + 1;
                default: begin seg_bad = seg_bad + 1; $display("ERROR: DIG = %b (more than one digit on)", DIG); end
            endcase
        end else if (!dut.rst_sys && SEG !== 8'hFF) begin
            seg_bad = seg_bad + 1; $display("ERROR: segments lit while no digit is on");
        end
        hex_d[0] <= dut.HEX0; hex_d[1] <= dut.HEX1; hex_d[2] <= dut.HEX2; hex_d[3] <= dut.HEX3;
        hex5_d <= dut.HEX5; lab_d <= (dut.u_seg.label != 0);
    end

    // ---- Mic model (INMP441) on the audio pins, BCK = SCK, WS, DATA = SD:
    //      sample n = (n * 9E3779B1)[23:0], as in tb_audio_link ----
    wire       mic_sck = AUD_BCK, mic_ws = AUD_WS;
    reg        m_ws_last = 1'b1;
    integer    m_pos = 99;
    reg [31:0] m_n = 32'd0, m_prod;
    reg [23:0] m_word = 24'd0;
    always @(posedge mic_sck) begin
        if (mic_ws !== m_ws_last) begin
            m_pos = 0;
            if (mic_ws == 1'b0) begin m_n = m_n + 1; m_prod = m_n * 32'h9E3779B1; m_word = m_prod[23:0]; end
        end else m_pos = m_pos + 1;
        m_ws_last = mic_ws;
    end
    always @(negedge mic_sck) begin : mic_out
        integer k;
        k = m_pos + 1;
        if (m_ws_last == 1'b0 && k >= 1 && k <= 24) m_sd <= #30 m_word[24 - k];
        else                                        m_sd <= #30 1'b0;
    end

    // ---- DAC model (PCM5102A) on the internal DAC signals (BCK, LCK, DIN).
    //      Allowed steps: +1, +81 / +161 (1 / 2 packets concealed), -79 (the
    //      real copy of a packet after its stand-in), as in tb_audio_link ----
    wire       dac_bck = dut.dac_bck, dac_lck = dut.dac_lck, dac_din = dut.dac_din;
    reg        d_ws_last = 1'b1;
    integer    d_pos = 99, cur, prev = 0, run_ok = 0, a_locked = 0, a_played = 0;
    integer    a_fill = 0, a_back = 0, a_bad = 0, a_silent = 0;
    reg [23:0] d_shreg = 24'd0;
    reg [47:0] d_prod;
    always @(posedge dac_bck) begin
        if (dac_lck !== d_ws_last) d_pos = 0; else d_pos = d_pos + 1;
        if (d_pos >= 1 && d_pos <= 24) d_shreg = {d_shreg[22:0], dac_din};
        if (d_pos == 24 && dac_lck == 1'b0) begin
            d_prod = d_shreg * 48'h8B2F51;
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
                    else if (cur == prev - 79)   a_back = a_back + 1;
                    else if (cur != prev + 1) begin
                        a_bad = a_bad + 1;
                        if (a_bad <= 3) $display("ERROR audio: played sample %0d right after %0d", cur, prev);
                    end
                    prev = cur;
                end
            end
        end
        d_ws_last = dac_lck;
    end
    integer aud_lost_p1 = 0;
    task check_audio;
        begin
            $display("  audio: %0d packets sent, %0d received, %0d lost (%0d before part 2), %0d samples played after lock, %0d concealed, %0d bad, %0d silent, level %0d, audio LEDs=%b",
                     dut.aud_sent, dut.aud_good, dut.aud_lost, aud_lost_p1, a_played, a_fill, a_bad, a_silent, dut.aud_level, dut.LEDR[9:8]);
`ifndef TB_OVERLOAD
            if (!a_locked || a_played < 1000 || a_bad != 0 || a_silent != 0 || !dut.aud_playing || LED_N[3] !== 1'b0
                || dut.aud_underruns != 0 || dut.aud_tx_ovf || aud_lost_p1 != 0) begin
                errors = errors + 1; $display("ERROR: audio over the link");
            end
`endif
        end
    endtask

    // ---- HMI helpers: the PC's operations, as hmi_bridge.tcl does them:
    //      write the page into source bits 27..24, wait, check the echo ----
    reg [31:0] hwv [0:14];
    function [31:0] hw(input integer n); hw = hwv[n]; endfunction
    task hmi_read_all;
        integer n;
        begin
            for (n = 0; n < 15; n = n + 1) begin
                dut.u_hmi_jtag.sim_source[27:24] = n;
                repeat (8) @(posedge clk);
                if (dut.hmi_probe[35:32] !== n) begin errors = errors + 1; $display("ERROR HMI: page echo %0d for page %0d", dut.hmi_probe[35:32], n); end
                hwv[n] = dut.hmi_probe[31:0];
            end
            dut.u_hmi_jtag.sim_source[27:24] = 0;
        end
    endtask
    reg [7:0] seq0;
    task hmi_snapshot;   // toggle snap, wait, read every page, check the snapshot number moved on
        begin
            hmi_read_all; seq0 = hw(0) & 8'hFF;
            dut.u_hmi_jtag.sim_source[22] = ~dut.u_hmi_jtag.sim_source[22];
            repeat (30) @(posedge clk);
            hmi_read_all;
            if ((hw(0) & 8'hFF) !== ((seq0 + 1) & 8'hFF)) begin
                errors = errors + 1; $display("ERROR HMI: snapshot number %0d after %0d", hw(0) & 8'hFF, seq0);
            end
        end
    endtask
    task hmi_set_sw(input integer bit, input value);   // PC takes over one switch
        begin
            dut.u_hmi_jtag.sim_source[10 + bit] = 1'b1;
            dut.u_hmi_jtag.sim_source[bit]      = value;
        end
    endtask
    task hmi_part3;
        integer d_ok, d_fcs;
        begin
            hmi_snapshot;
            d_ok = n_ok - hw(2); d_fcs = n_fcs - hw(3);
            if (((hw(0) >> 8) & 4'hF) !== 2 || d_ok < 0 || d_ok > 1 || d_fcs < 0 || d_fcs > 1 || hw(1) < hw(2)
                || ((hw(0) >> 12) & 4'hF) !== (SDRAM_MODE ? 4'b1111 : 4'b0111)) begin
                errors = errors + 1;
                $display("ERROR HMI snapshot: w0=%h sent=%0d good=%0d (tb %0d) fcs=%0d (tb %0d)", hw(0), hw(1), hw(2), n_ok, hw(3), n_fcs);
            end
            $display("  part 3: HMI snapshot: sent=%0d good=%0d fcs=%0d tput=%0d.%0d Mbps lat=%0d us, flags=%b",
                     hw(1), hw(2), hw(3), (hw(12) & 16'hFFFF) / 10, (hw(12) & 16'hFFFF) % 10, hw(12) >> 16, (hw(0) >> 12) & 4'hF);
            // PC turns injection off again
            hmi_set_sw(4, 1'b0);
            repeat (2000) @(posedge clk);             // let a frame in flight finish
            ok0 = n_ok; fcs0 = n_fcs;
            wait (n_ok - ok0 >= 100);
            hmi_snapshot;
            if (n_fcs != fcs0 || ((hw(14) >> 4) & 1) !== 0 || ((hw(14) >> 8) & 1) !== 1) begin
                errors = errors + 1;
                $display("ERROR HMI override: %0d FCS errors with SW4 turned off, w14=%h", n_fcs - fcs0, hw(14));
            end else $display("  part 3: PC SW4 = 0 -> 0 FCS errors in %0d lines", n_ok - ok0);
            // PC clears the counters
            dut.u_hmi_jtag.sim_source[20] = 1'b1; repeat (10) @(posedge clk);
            dut.u_hmi_jtag.sim_source[20] = 1'b0; repeat (10) @(posedge clk);
            hmi_snapshot;
            if (hw(2) > 1 || hw(3) != 0 || dut.u_stats.good > 1) begin
                errors = errors + 1; $display("ERROR HMI clear: good=%0d fcs=%0d HEX good=%0d", hw(2), hw(3), dut.u_stats.good);
            end else $display("  part 3: PC clear -> HMI good=%0d, HEX good=%0d", hw(2), dut.u_stats.good);
        end
    endtask

    // ---- Part 4: keys ----
    task press(input integer k, input integer clks);
        begin
            @(negedge clk); KEY_N[k] = 1'b0;
            repeat (clks) @(negedge clk); KEY_N[k] = 1'b1;
            repeat (100) @(negedge clk);
        end
    endtask
    task part4;
        reg [1:0] p0, s0;
        begin
            p0 = dut.disp_sel; s0 = dut.src_sel;
            press(3, 200);                                  // short KEY4
            if (dut.disp_sel !== p0 + 2'd1 || dut.u_seg.label == 0) begin
                errors = errors + 1; $display("ERROR KEY4 short press: page %0d -> %0d, label %0d", p0, dut.disp_sel, dut.u_seg.label);
            end
            wait (DIG == 4'b0111); @(posedge clk); #1;
            if (SEG !== dut.HEX5) begin errors = errors + 1; $display("ERROR: leftmost digit %h, mode letter %h", SEG, dut.HEX5); end
            press(2, 200);                                  // KEY3
            if (dut.src_sel !== s0 + 2'd1) begin errors = errors + 1; $display("ERROR KEY3 press: source %0d -> %0d", s0, dut.src_sel); end
            @(negedge clk); KEY_N[2] = 1'b0; repeat (2) @(negedge clk); KEY_N[2] = 1'b1;   // 2-clock glitch
            repeat (200) @(negedge clk);
            if (dut.src_sel !== s0 + 2'd1) begin errors = errors + 1; $display("ERROR: a 2-clock glitch on KEY3 counted as a press"); end
            wait (n_ok > 5);
            press(3, 6000);                                 // KEY4 held longer than LONG_TICKS: clear
            if (dut.disp_sel !== p0 + 2'd1) begin errors = errors + 1; $display("ERROR: long KEY4 press also changed the page"); end
            if (dut.u_stats.good > 3) begin errors = errors + 1; $display("ERROR: long KEY4 press did not clear (good=%0d)", dut.u_stats.good); end
            $display("  part 4: KEY4 short -> page %0d (letter shown), KEY3 -> source %0d, glitch ignored, KEY4 held -> good=%0d",
                     dut.disp_sel, dut.src_sel, dut.u_stats.good);
        end
    endtask

    initial begin
        #500 RESET_N = 1;
        // Part 1: two video frames (240 lines) plus the display catching up
        wait (n_ok >= 250);
`ifdef TB_OVERLOAD
        // Overload: each audio packet takes a whole line slot, so the sender
        // skips a line (late) and the receiver sees it missing. Allowed only
        // as many times as the sender reported late.
        if (n_fcs || n_ip || n_udp || n_other || n_miss > n_late) begin
`else
        if (n_fcs || n_ip || n_udp || n_other || n_miss) begin
`endif
            errors = errors + 1;
            $display("ERROR part 1: fcs=%0d ip=%0d udp=%0d other=%0d missing=%0d late=%0d", n_fcs, n_ip, n_udp, n_other, n_miss, n_late);
        end
        $display("  part 1: %0d lines received and committed, 0 errors, %0d missing, %0d late, link_up=%b, LED_N=%b", n_ok, n_miss, n_late, dut.link_up, LED_N);
        if (LED_N[0] !== 1'b0) begin errors = errors + 1; $display("ERROR: LED0 (link up) not lit"); end
        wait (dut.v == 500);                           // a picture boundary after frames were committed
        check_one_picture;
        shown = seg2dig(dut.HEX4[6:0])*10000 + seg2dig(dut.HEX3[6:0])*1000 + seg2dig(dut.HEX2[6:0])*100 + seg2dig(dut.HEX1[6:0])*10 + seg2dig(dut.HEX0[6:0]);
        $display("  HEX shows %0d good frames (counter %0d)", shown, dut.u_stats.good);
        if (shown != dut.u_stats.good) begin errors = errors + 1; $display("ERROR HEX readout"); end
        if (seg_bad != 0 || seg_checks < 1000) begin errors = errors + 1; $display("ERROR: 4-digit display %0d bad of %0d", seg_bad, seg_checks); end
        else $display("  4-digit display: %0d scans checked against HEX3..HEX0", seg_checks);

        // Part 2: error injection, 1 frame in 10
        aud_lost_p1 = dut.aud_lost;
        ok0 = n_ok; fcs0 = n_fcs;
        hmi_set_sw(4, 1'b1); hmi_set_sw(5, 1'b1); hmi_set_sw(6, 1'b0);   // PC: injection, 1 in 10
        wait (n_ok - ok0 >= 200);
        if (n_fcs - fcs0 < 20 || n_ip || n_udp) begin
            errors = errors + 1; $display("ERROR part 2: fcs=%0d ip=%0d udp=%0d", n_fcs - fcs0, n_ip, n_udp);
        end
        $display("  part 2: injection on -> %0d FCS errors caught, %0d good frames, line_missing=%0d", n_fcs - fcs0, n_ok - ok0, n_miss);
        check_one_picture;
        if (n_ovf || model_errors) begin
            errors = errors + 1; $display("ERROR: %0d pixels dropped at the SDRAM write FIFO, %0d SDRAM model errors", n_ovf, model_errors);
        end
        // Part 3: HMI
        hmi_part3;
        part4;
        if (seg_bad != 0) begin errors = errors + 1; $display("ERROR: 4-digit display %0d bad", seg_bad); end
        check_audio;
`ifdef TB_SDRAM
        $display("  SDRAM: %0d writes, %0d reads, %0d refreshes, %0d model errors, %0d dropped pixels", chip.writes, chip.reads, chip.refreshes, model_errors, n_ovf);
`endif
        $display("%0s: errors=%0d -> %s", NAME, errors, errors ? "FAIL" : "PASS");
        $finish;
    end
    initial begin #800_000_000; $display("%0s: TIMEOUT ok=%0d fcs=%0d -> FAIL", NAME, n_ok, n_fcs); $finish; end
endmodule
