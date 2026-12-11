// ============================================================================
// top.v  --  The complete design. Both boards run this same bitstream.
//            (Omar/Eyad; Figure 1 and handbook Section 8.6.)
//
// Sending path (every board):
//   line_scheduler -+-> link_arbiter -> udp_ip_tx <-> video_source / audio_tx
//   audio_tx -------+   -> mac_tx -> error_injector -> mii_tx -> GPIO[0..5]
// Receiving path (every board):
//   GPIO[20..25] -> mii_rx -> mac_rx -> udp_ip_rx -> frame_buffer_rx -> VGA
//                                                 -> audio_rx -> DAC
// Audio (docs/AUDIO_MERGE.md): same MAC and IP, UDP port 5000 = video,
//   5001 = audio. audio_tx (mic on GPIO[26,28,30]) and audio_rx (DAC on
//   GPIO[27,29,31]) are on both boards; each board has the mic or the DAC
//   plugged in. Both run on clk_sys / rst_sys.
// Monitoring: perf_monitor (timestamp, throughput, latency), stats_display.
// PC dashboard (HMI): hmi_jtag (In-System Sources and Probes over the
//   USB-Blaster) + hmi_status; the PC side is in hmi/ (hmi/README.md).
//
// LEDs: 0 link up, 1 sending, 2 receiving, 3 any error, 4 link clock present,
//   5 line missing, 6 sender late, 7 receive FIFO overflow,
//   8 audio playing, 9 audio error (lost packet, buffer ran dry or
//   overflowed, or mic samples lost).
// Controls
//   KEY0   reset                          KEY1   clear the counters
//   SW1-0  video source (bars, gradient, square, image)
//   SW3-2  HEX readout: good frames / errors / Mbps / latency (us)
//   SW4    error injection on             SW6-5  1 in 1, 10, 100, 1000 frames
//   SW7    VGA test pattern (received view)
//   SW8    loopback: send to my own MAC/IP (jumper GPIO[0..5] -> GPIO[20..25])
//   SW9    board role: 0 = Board A, 1 = Board B
//   VGA    received video when SW9 or SW8 is up, otherwise the preview of
//          the video being sent.
//
// Clocks: clk_sys 50 MHz (pin), clk_eth_tx 25 MHz (PLL c0), clk_pix 25 MHz
// (PLL c1), clk_eth_rx (GPIO[20], from the other board). Every crossing uses
// the shared modules (cdc_and_fifo_usage.md). clk_sdram 100 MHz (PLL c2) and
// DRAM_CLK (PLL c3, -3000 ps) are used in SDRAM mode.
//
// SDRAM mode (Wave 5 row 21): parameter SDRAM_MODE = 1 (Quartus revision
// video_stream_sdram) keeps the three received frames in the SDRAM
// (frame_buffer_sdram + sdram_ctrl) instead of M9K blocks (frame_buffer_rx).
// Everything else, including every switch, works the same. With
// SDRAM_MODE = 0 the SDRAM pins are held idle (CKE low, no commands).
// ============================================================================
module top #(
    parameter SDRAM_MODE = 0
) (
    input  wire        MAX10_CLK1_50,
    input  wire [1:0]  KEY,
    input  wire [9:0]  SW,
    output wire [9:0]  LEDR,
    output wire [7:0]  HEX0, HEX1, HEX2, HEX3, HEX4, HEX5,
    output reg  [3:0]  VGA_R = 4'd0,
    output reg  [3:0]  VGA_G = 4'd0,
    output reg  [3:0]  VGA_B = 4'd0,
    output reg         VGA_HS = 1'b1,
    output reg         VGA_VS = 1'b1,
    inout  wire [35:0] GPIO,
    // SDRAM (used only when SDRAM_MODE = 1)
    output wire [12:0] DRAM_ADDR,
    output wire [1:0]  DRAM_BA,
    output wire        DRAM_CAS_N,
    output wire        DRAM_CKE,
    output wire        DRAM_CLK,
    output wire        DRAM_CS_N,
    inout  wire [15:0] DRAM_DQ,
    output wire        DRAM_LDQM,
    output wire        DRAM_RAS_N,
    output wire        DRAM_UDQM,
    output wire        DRAM_WE_N
);
    `include "project_params.vh"

    // ------------------------------------------------------------------------
    // Clocks and resets
    // ------------------------------------------------------------------------
    wire clk_sys = MAX10_CLK1_50;
    wire clk_eth_tx, clk_pix, clk_sdram, clk_dram_pin, pll_locked;

    pll u_pll (
        .inclk0 (clk_sys), .areset (1'b0),
        .c0 (clk_eth_tx), .c1 (clk_pix), .c2 (clk_sdram), .c3 (clk_dram_pin),
        .locked (pll_locked)
    );

    // ------------------------------------------------------------------------
    // PC dashboard (HMI) over the USB-Blaster cable: hmi_jtag + hmi_status.
    // The PC can take over any switch (sw_mask), clear the counters and reset
    // the design. Its bits are applied here, in front of the existing
    // synchronizers, exactly like a hand on the board.
    // ------------------------------------------------------------------------
    wire [23:0]  hmi_src;
    wire [479:0] hmi_probe;
    wire [9:0]   led_stats;                 // stats_display's LEDs; 9-8 replaced by audio
    wire [9:0]   hmi_sw_val  = hmi_src[9:0];
    wire [9:0]   hmi_sw_mask = hmi_src[19:10];
    wire         hmi_clear   = hmi_src[20];
    wire         hmi_reset   = hmi_src[21];
    wire         hmi_snap    = hmi_src[22];
    wire [9:0]   sw_eff      = (hmi_sw_mask & hmi_sw_val) | (~hmi_sw_mask & SW);
    hmi_jtag u_hmi_jtag (.probe(hmi_probe), .source(hmi_src));

    wire eth_rx_clk = GPIO[20];
    wire arst_n     = KEY[0] & pll_locked & ~hmi_reset;
    wire rst_sys, rst_tx, rst_pix, rst_link, rst_sdram;
    reset_sync u_rst_sys  (.clk(clk_sys),    .arst_n(arst_n), .rst(rst_sys));
    reset_sync u_rst_tx   (.clk(clk_eth_tx), .arst_n(arst_n), .rst(rst_tx));
    reset_sync u_rst_pix  (.clk(clk_pix),    .arst_n(arst_n), .rst(rst_pix));
    reset_sync u_rst_link (.clk(eth_rx_clk), .arst_n(arst_n), .rst(rst_link));
    reset_sync u_rst_sdram(.clk(clk_sdram),  .arst_n(arst_n), .rst(rst_sdram));

    // ------------------------------------------------------------------------
    // Buttons and switches (asynchronous): one sync_2ff per bit and clock
    // ------------------------------------------------------------------------
    wire clear_n, role_b, loopback, inject_en;
    wire [1:0] rate_sel, disp_sel, src_sel;
    sync_2ff #(.RESET_VAL(1'b1)) u_s_key1 (.clk(clk_sys), .rst(rst_sys), .d(KEY[1] & ~hmi_clear), .q(clear_n));
    sync_2ff u_s_sw0 (.clk(clk_sys), .rst(rst_sys), .d(sw_eff[0]), .q(src_sel[0]));
    sync_2ff u_s_sw1 (.clk(clk_sys), .rst(rst_sys), .d(sw_eff[1]), .q(src_sel[1]));
    sync_2ff u_s_sw2 (.clk(clk_sys), .rst(rst_sys), .d(sw_eff[2]), .q(disp_sel[0]));
    sync_2ff u_s_sw3 (.clk(clk_sys), .rst(rst_sys), .d(sw_eff[3]), .q(disp_sel[1]));
    sync_2ff u_s_sw4 (.clk(clk_sys), .rst(rst_sys), .d(sw_eff[4]), .q(inject_en));
    sync_2ff u_s_sw5 (.clk(clk_sys), .rst(rst_sys), .d(sw_eff[5]), .q(rate_sel[0]));
    sync_2ff u_s_sw6 (.clk(clk_sys), .rst(rst_sys), .d(sw_eff[6]), .q(rate_sel[1]));
    wire test_pat;   // SW7, only for the HMI report (frame buffers sync it themselves)
    sync_2ff u_s_sw7 (.clk(clk_sys), .rst(rst_sys), .d(sw_eff[7]), .q(test_pat));
    sync_2ff u_s_sw8 (.clk(clk_sys), .rst(rst_sys), .d(sw_eff[8]), .q(loopback));
    sync_2ff u_s_sw9 (.clk(clk_sys), .rst(rst_sys), .d(sw_eff[9]), .q(role_b));

    wire pix_rx_view0, pix_rx_view1, pix_src0, pix_src1;
    sync_2ff u_p_sw8 (.clk(clk_pix), .rst(rst_pix), .d(sw_eff[8]), .q(pix_rx_view0));
    sync_2ff u_p_sw9 (.clk(clk_pix), .rst(rst_pix), .d(sw_eff[9]), .q(pix_rx_view1));
    sync_2ff u_p_sw0 (.clk(clk_pix), .rst(rst_pix), .d(sw_eff[0]), .q(pix_src0));
    sync_2ff u_p_sw1 (.clk(clk_pix), .rst(rst_pix), .d(sw_eff[1]), .q(pix_src1));

    // ------------------------------------------------------------------------
    // Addresses (handbook 8.3): SW9 picks the board, SW8 sends to myself
    // ------------------------------------------------------------------------
    wire [47:0] my_mac   = role_b ? MAC_B : MAC_A;
    wire [47:0] peer_mac = role_b ? MAC_A : MAC_B;
    wire [31:0] my_ip    = role_b ? IP_B  : IP_A;
    wire [31:0] peer_ip  = role_b ? IP_A  : IP_B;
    wire [47:0] dest_mac = loopback ? my_mac : peer_mac;
    wire [31:0] dest_ip  = loopback ? my_ip  : peer_ip;

    // ------------------------------------------------------------------------
    // Monitoring
    // ------------------------------------------------------------------------
    wire [31:0] timestamp, latency;
    wire        latency_valid;
    wire [15:0] tput_x10, lat_avg_us, lat_min_us, lat_max_us;
    wire [19:0] tput_bcd, lat_bcd;
    wire        ev_byte, ev_fcs, ev_mac, ev_size, ev_rx, link_up;
    wire        frame_ok, ip_err, udp_drop, line_missing, tx_active;
    wire        late, link_clk_ok, fifo_overflow, fb_overflow;   // diagnostics, LEDR7-4
    wire        line_ready, line_taken, new_frame;
    wire [6:0]  line_num;
    wire [15:0] frame_id;
    wire        vid_taken;                   // line_taken for a video line (to line_scheduler)

    perf_monitor u_perf (
        .clk(clk_sys), .rst(rst_sys), .rx_byte(ev_byte), .latency(latency), .latency_valid(latency_valid),
        .timestamp(timestamp), .tput_x10(tput_x10), .lat_avg_us(lat_avg_us), .lat_min_us(lat_min_us),
        .lat_max_us(lat_max_us), .tput_bcd(tput_bcd), .lat_bcd(lat_bcd));

    stats_display u_stats (
        .clk(clk_sys), .rst(rst_sys), .frame_ok(frame_ok), .fcs_err(ev_fcs), .mac_drop(ev_mac),
        .size_err(ev_size), .rx_err(ev_rx), .ip_err(ip_err), .udp_drop(udp_drop),
        .link_up(link_up), .tx_active(tx_active),
        .link_clk_ok(link_clk_ok), .line_missing(line_missing), .tx_late(late),
        .rx_overflow(fifo_overflow | fb_overflow),
        .tput_bcd(tput_bcd), .lat_bcd(lat_bcd),
        .disp_sel(disp_sel), .clear(clear_n),
        .HEX0(HEX0), .HEX1(HEX1), .HEX2(HEX2), .HEX3(HEX3), .HEX4(HEX4), .HEX5(HEX5), .LEDR(led_stats));

    hmi_status #(.SDRAM_MODE(SDRAM_MODE)) u_hmi (
        .clk(clk_sys), .rst(rst_sys), .clear_n(clear_n), .snap_async(hmi_snap),
        .line_sent(vid_taken), .frame_ok(frame_ok), .fcs_err(ev_fcs), .mac_drop(ev_mac),
        .size_err(ev_size), .rx_err(ev_rx), .ip_err(ip_err), .udp_drop(udp_drop),
        .line_missing(line_missing), .tx_late(late), .fb_overflow(fb_overflow), .rx_fifo_sticky(fifo_overflow),
        .link_up(link_up), .link_clk_ok(link_clk_ok), .pll_locked(pll_locked), .frame_id(frame_id),
        .tput_x10(tput_x10), .lat_avg_us(lat_avg_us), .lat_min_us(lat_min_us), .lat_max_us(lat_max_us),
        .sw_used({role_b, loopback, test_pat, rate_sel, inject_en, disp_sel, src_sel}),
        .sw_phys_async(SW), .key_async(KEY), .leds(LEDR), .probe(hmi_probe));

    // ------------------------------------------------------------------------
    // Sending path
    // ------------------------------------------------------------------------
    // (line_ready, line_taken, new_frame, line_num, frame_id: declared above)
    line_scheduler u_sched (
        .clk_sys(clk_sys), .rst(rst_sys), .line_taken(vid_taken), .line_ready(line_ready),
        .line_num(line_num), .frame_id(frame_id), .new_frame(new_frame), .late(late));

    wire [14:0] rd_addr;
    wire [11:0] vid_rd_pixel, rd_pixel;
    wire [6:0]  rd_line;                     // line of rd_addr (from udp_ip_tx, not line_scheduler)
    video_source #(.HAS_IMAGE(1)) u_src (
        .clk(clk_sys), .rst(rst_sys), .src_sel(src_sel), .new_frame(new_frame),
        .line_num(rd_line), .rd_addr(rd_addr), .rd_pixel(vid_rd_pixel));

    // ---- Audio, sending side (mic on GPIO[26], [28], [30]) ----
    wire        aud_ready, aud_taken, aud_tx_ovf;
    wire [15:0] aud_seq, aud_sent;
    wire [11:0] aud_rd_half;
    audio_tx u_audio_tx (.clk(clk_sys), .rst(rst_sys),
        .mic_sck(GPIO[26]), .mic_ws(GPIO[28]), .mic_sd(GPIO[30]),
        .aud_ready(aud_ready), .aud_seq(aud_seq), .aud_taken(aud_taken),
        .aud_rd_addr(rd_addr[7:0]), .aud_rd_half(aud_rd_half),
        .fifo_overflow(aud_tx_ovf), .cnt_sent(aud_sent));

    // ---- Video first, audio in the gaps ----
    wire        tx_line_ready, tx_is_audio;
    wire [6:0]  tx_line_num;
    wire [15:0] tx_frame_id;
    link_arbiter u_arb (
        .clk(clk_sys), .rst(rst_sys),
        .vid_ready(line_ready), .vid_line_num(line_num), .vid_frame_id(frame_id), .vid_taken(vid_taken),
        .aud_ready(aud_ready), .aud_seq(aud_seq), .aud_taken(aud_taken),
        .line_ready(tx_line_ready), .line_num(tx_line_num), .frame_id(tx_frame_id), .is_audio(tx_is_audio),
        .line_taken(line_taken),
        .vid_rd_pixel(vid_rd_pixel), .aud_rd_half(aud_rd_half), .rd_pixel(rd_pixel));

    wire [7:0] u_d, m_d, e_d;
    wire       u_v, u_s, u_e, u_r, m_v, m_s, m_e, m_r, e_v, e_s, e_e, e_r;

    udp_ip_tx u_udp_tx (
        .clk(clk_sys), .rst(rst_sys), .line_ready(tx_line_ready), .line_num(tx_line_num), .frame_id(tx_frame_id),
        .is_audio(tx_is_audio),
        .line_taken(line_taken), .rd_addr(rd_addr), .rd_line(rd_line), .rd_pixel(rd_pixel), .timestamp(timestamp),
        .my_mac(my_mac), .dest_mac(dest_mac), .my_ip(my_ip), .dest_ip(dest_ip),
        .out_data(u_d), .out_valid(u_v), .out_sop(u_s), .out_eop(u_e), .out_ready(u_r));

    mac_tx u_mac_tx (
        .clk(clk_sys), .rst(rst_sys),
        .in_data(u_d), .in_valid(u_v), .in_sop(u_s), .in_eop(u_e), .in_ready(u_r),
        .out_data(m_d), .out_valid(m_v), .out_sop(m_s), .out_eop(m_e), .out_ready(m_r));

    error_injector u_inj (
        .clk(clk_sys), .rst(rst_sys), .inject_en(inject_en), .rate_sel(rate_sel),
        .in_data(m_d), .in_valid(m_v), .in_sop(m_s), .in_eop(m_e), .in_ready(m_r),
        .out_data(e_d), .out_valid(e_v), .out_sop(e_s), .out_eop(e_e), .out_ready(e_r));

    wire       eth_tx_clk, eth_tx_en;
    wire [3:0] eth_txd;
    mii_tx u_mii_tx (
        .clk_sys(clk_sys), .rst(rst_sys), .clk_eth_tx(clk_eth_tx), .rst_tx(rst_tx),
        .in_data(e_d), .in_valid(e_v), .in_sop(e_s), .in_eop(e_e), .in_ready(e_r),
        .eth_tx_clk(eth_tx_clk), .eth_tx_en(eth_tx_en), .eth_txd(eth_txd), .tx_active(tx_active));

    // ---- Header pins (handbook 8.8) ----
    assign GPIO[0]     = eth_tx_clk;
    assign GPIO[1]     = eth_tx_en;
    assign GPIO[5:2]   = eth_txd;
    assign GPIO[19:6]  = {14{1'bz}};
    assign GPIO[25:20] = {6{1'bz}};            // receive pins: inputs only
    // GPIO[31:26] are the audio pins (mic SCK/WS out, SD in; DAC BCK/LCK/DIN
    // out), connected to audio_tx and audio_rx.
    assign GPIO[35:32] = {4{1'bz}};

    // ------------------------------------------------------------------------
    // Receiving path
    // ------------------------------------------------------------------------
    wire [7:0] mii_byte;
    wire       mii_valid, mii_first, mii_last;
    mii_rx u_mii_rx (
        .eth_rx_clk(eth_rx_clk), .eth_rx_dv(GPIO[21]), .eth_rxd(GPIO[25:22]), .rst_link(rst_link),
        .clk(clk_sys), .rst(rst_sys), .out_byte(mii_byte), .out_valid(mii_valid),
        .out_first(mii_first), .out_last(mii_last), .link_clk_ok(link_clk_ok), .fifo_overflow(fifo_overflow));

    wire [7:0] rx_data;
    wire       rx_valid, rx_sop, rx_eop, frame_good;
    mac_rx u_mac_rx (
        .clk(clk_sys), .rst(rst_sys), .my_mac(my_mac),
        .in_byte(mii_byte), .in_valid(mii_valid), .in_first(mii_first), .in_last(mii_last),
        .out_data(rx_data), .out_valid(rx_valid), .out_sop(rx_sop), .out_eop(rx_eop),
        .frame_good(frame_good), .out_ready(1'b1),
        .rx_byte(ev_byte), .fcs_err(ev_fcs), .mac_drop(ev_mac), .size_err(ev_size), .rx_err(ev_rx),
        .link_up(link_up));

    wire        fb_wr_en, frame_commit;
    wire        aud_wr_en;
    wire [7:0]  aud_wr_idx;
    wire [11:0] aud_wr_half;
    wire [15:0] aud_rx_seq;
    wire [14:0] fb_wr_addr;
    wire [11:0] fb_wr_pixel;
    udp_ip_rx u_udp_rx (
        .clk(clk_sys), .rst(rst_sys),
        .in_data(rx_data), .in_valid(rx_valid), .in_sop(rx_sop), .in_eop(rx_eop), .frame_good(frame_good),
        .my_ip(my_ip), .timestamp(timestamp),
        .wr_en(fb_wr_en), .wr_addr(fb_wr_addr), .wr_pixel(fb_wr_pixel), .frame_commit(frame_commit),
        .frame_ok(frame_ok), .ip_err(ip_err), .udp_drop(udp_drop), .line_missing(line_missing),
        .aud_wr_en(aud_wr_en), .aud_wr_idx(aud_wr_idx), .aud_wr_half(aud_wr_half), .aud_seq(aud_rx_seq),
        .latency(latency), .latency_valid(latency_valid));

    // ---- Audio, receiving side (DAC on GPIO[27], [29], [31]) ----
    wire        aud_playing, aud_error;
    wire [15:0] aud_good, aud_lost, aud_filled, aud_underruns;
    wire [10:0] aud_level;
    audio_rx u_audio_rx (.clk(clk_sys), .rst(rst_sys),
        .aud_wr_en(aud_wr_en), .aud_wr_idx(aud_wr_idx),
        .aud_wr_half(aud_wr_half), .aud_seq(aud_rx_seq),
        .dac_bck(GPIO[27]), .dac_lck(GPIO[29]), .dac_din(GPIO[31]),
        .playing(aud_playing), .error(aud_error),
        .cnt_good(aud_good), .cnt_lost(aud_lost), .cnt_filled(aud_filled),
        .underruns(aud_underruns), .level(aud_level));

    assign LEDR = {aud_error | aud_tx_ovf, aud_playing, led_stats[7:0]};

    // ------------------------------------------------------------------------
    // Display
    // ------------------------------------------------------------------------
    wire [9:0] h, v;
    wire       hsync, vsync, visible;
    vga_timing u_vga (.clk_pix(clk_pix), .rst(rst_pix), .h(h), .v(v), .hsync(hsync), .vsync(vsync), .visible(visible));

    wire [3:0] fb_r, fb_g, fb_b, pv_r, pv_g, pv_b;
    wire       fb_hs, fb_vs, pv_hs, pv_vs;
    // fb_overflow (declared above): SDRAM mode, a pixel found the write FIFO full

    generate if (SDRAM_MODE != 0) begin : g_sdram
        wire [24:0] avm_address;
        wire        avm_write, avm_read, avm_readdatavalid, avm_waitrequest;
        wire [15:0] avm_writedata, avm_readdata;
        wire [1:0]  avm_byteenable, dqm;
        wire        sdram_ready;

        frame_buffer_sdram u_fb (
            .clk_sys(clk_sys), .rst_sys(rst_sys), .wr_en(fb_wr_en), .wr_addr(fb_wr_addr), .wr_pixel(fb_wr_pixel),
            .frame_commit(frame_commit), .link_up(link_up), .sdram_ready(sdram_ready), .wr_overflow(fb_overflow),
            .clk_sdram(clk_sdram), .rst_sdram(rst_sdram),
            .avm_address(avm_address), .avm_write(avm_write), .avm_writedata(avm_writedata),
            .avm_byteenable(avm_byteenable), .avm_read(avm_read), .avm_readdata(avm_readdata),
            .avm_readdatavalid(avm_readdatavalid), .avm_waitrequest(avm_waitrequest),
            .clk_pix(clk_pix), .rst_pix(rst_pix), .h(h), .v(v), .hsync(hsync), .vsync(vsync), .visible(visible),
            .test_mode(sw_eff[7]),
            .VGA_R(fb_r), .VGA_G(fb_g), .VGA_B(fb_b), .VGA_HS(fb_hs), .VGA_VS(fb_vs));

        sdram_ctrl u_sdram (
            .clk(clk_sdram), .rst(rst_sdram),
            .avs_address(avm_address), .avs_read(avm_read), .avs_write(avm_write),
            .avs_writedata(avm_writedata), .avs_byteenable(avm_byteenable),
            .avs_waitrequest(avm_waitrequest), .avs_readdata(avm_readdata),
            .avs_readdatavalid(avm_readdatavalid), .init_done(sdram_ready),
            .sdram_addr(DRAM_ADDR), .sdram_ba(DRAM_BA), .sdram_cs_n(DRAM_CS_N),
            .sdram_ras_n(DRAM_RAS_N), .sdram_cas_n(DRAM_CAS_N), .sdram_we_n(DRAM_WE_N),
            .sdram_cke(DRAM_CKE), .sdram_dqm(dqm), .sdram_dq(DRAM_DQ));
        assign DRAM_LDQM = dqm[0];
        assign DRAM_UDQM = dqm[1];
        assign DRAM_CLK  = clk_dram_pin;
    end else begin : g_m9k
        frame_buffer_rx u_fb (
            .clk_sys(clk_sys), .rst_sys(rst_sys), .wr_en(fb_wr_en), .wr_addr(fb_wr_addr), .wr_pixel(fb_wr_pixel),
            .frame_commit(frame_commit), .link_up(link_up),
            .clk_pix(clk_pix), .rst_pix(rst_pix), .h(h), .v(v), .hsync(hsync), .vsync(vsync), .visible(visible),
            .test_mode(sw_eff[7]),
            .VGA_R(fb_r), .VGA_G(fb_g), .VGA_B(fb_b), .VGA_HS(fb_hs), .VGA_VS(fb_vs));
        assign fb_overflow = 1'b0;
        // SDRAM idle: CKE low, command inhibit, no clock, data bus not driven
        assign DRAM_ADDR = 13'd0;  assign DRAM_BA = 2'd0;
        assign DRAM_CS_N = 1'b1;   assign DRAM_RAS_N = 1'b1; assign DRAM_CAS_N = 1'b1; assign DRAM_WE_N = 1'b1;
        assign DRAM_CKE  = 1'b0;   assign DRAM_CLK = 1'b0;
        assign DRAM_LDQM = 1'b1;   assign DRAM_UDQM = 1'b1;
        assign DRAM_DQ   = 16'bz;
    end endgenerate

    preview u_preview (
        .clk_pix(clk_pix), .rst(rst_pix), .src_sel({pix_src1, pix_src0}),
        .VGA_R(pv_r), .VGA_G(pv_g), .VGA_B(pv_b), .VGA_HS(pv_hs), .VGA_VS(pv_vs));

    wire rx_view = pix_rx_view0 | pix_rx_view1;
    always @(posedge clk_pix) begin
        if (rx_view) begin
            {VGA_R, VGA_G, VGA_B} <= {fb_r, fb_g, fb_b};
            VGA_HS <= fb_hs; VGA_VS <= fb_vs;
        end else begin
            {VGA_R, VGA_G, VGA_B} <= {pv_r, pv_g, pv_b};
            VGA_HS <= pv_hs; VGA_VS <= pv_vs;
        end
    end
endmodule
