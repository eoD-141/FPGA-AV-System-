// ============================================================================
// project_params.vh  --  Single source of truth for shared design constants
//                        across the entire FPGA video streaming project.
//
// Why this file exists (Team Handbook Section 8.10):
//   In hardware design, scattering numbers like "294", "5000", or "020000000001"
//   across ten different files is a classic bug factory: if one file changes and
//   another doesn't, blocks silently disagree. Putting constants here as
//   `localparam`s lets every module share exact values with zero "magic numbers".
//
// How to use it:
//   Do NOT put `include "project_params.vh" at the top of a file outside a
//   module unless you only have global defines. Instead, put:
//       `include "project_params.vh"
//   INSIDE your module body, right after the port declarations. That way the
//   localparams belong cleanly to that module instance.
//
// Rule:
//   Only update this after team agreement and updating Section 8 of the handbook.
// ============================================================================

// ---- Board Addresses & UDP Port (Handbook Section 8.3) ----
// Each DE10-Lite board has a locally administered MAC (first byte 0x02) and an
// IPv4 address. SW[9] selects Board A (0) vs Board B (1); SW[8] enables
// loopback so a board sends to its own MAC/IP and receives its own frames.
localparam [47:0] MAC_A         = 48'h02_00_00_00_00_01; // Board A MAC (SW[9]=0)
localparam [47:0] MAC_B         = 48'h02_00_00_00_00_02; // Board B MAC (SW[9]=1)
localparam [47:0] MAC_BROADCAST = 48'hFF_FF_FF_FF_FF_FF; // Ethernet broadcast ("all stations")
localparam [31:0] IP_A          = 32'h0A_00_00_01;        // Board A IP: 10.0.0.1
localparam [31:0] IP_B          = 32'h0A_00_00_02;        // Board B IP: 10.0.0.2
localparam [15:0] UDP_PORT      = 16'd5000;               // Source & destination UDP port: video
localparam [15:0] UDP_PORT_AUDIO = 16'd5001;              // Source & destination UDP port: audio (docs/AUDIO_MERGE.md)

// ---- Ethernet Framing Constants (Handbook Section 8.2) ----
// On the wire (after 7B preamble 0x55 + 1B SFD 0xD5):
//   [0..5]   Dest MAC (6B)
//   [6..11]  Src MAC  (6B)
//   [12..13] EtherType (2B: 0x0800 = IPv4)
//   [14..33] IPv4 header (20B)
//   [34..41] UDP header (8B)
//   [42..49] Video header: frame_id (2B), line_num (2B), timestamp (4B) = 8B
//   [50..289] Pixel payload: 160 pixels * 12 bits / 8 bits per byte = 240B
//   [290..293] Ethernet FCS / CRC-32 (4B, sent least-significant byte first)
// Total MAC frame = 294 bytes; mac_rx strips preamble, SFD, and 4B FCS,
// handing offsets 0..289 (290 bytes) to udp_ip_rx.
localparam [7:0]  PREAMBLE_BYTE  = 8'h55;      // Alternating 0101_0101 for clock/nibble lock
localparam [7:0]  SFD_BYTE       = 8'hD5;      // Start Frame Delimiter: next byte is Dest MAC[0]
localparam [15:0] ETHERTYPE_IPV4 = 16'h0800;    // 0x0800 identifies an IPv4 packet
localparam        MIN_FRAME      = 64;          // IEEE 802.3 minimum frame size (Dest MAC..FCS)
localparam        MAX_FRAME      = 1518;        // Standard Ethernet II maximum frame size (no VLAN)
localparam        FRAME_BYTES    = 294;         // Exact size of our frame from Dest MAC through FCS
localparam        DATA_BYTES     = 290;         // Bytes passed from mac_rx to udp_ip_rx (0..289)
localparam        IFG_NIBBLES    = 24;          // Inter-Frame Gap: 12 bytes = 96 bits = 24 nibbles

// ---- IPv4 & UDP Header Length Fields (Handbook Section 8.2) ----
localparam [15:0] IP_TOTAL_LEN = 16'd276;       // 20 (IP) + 8 (UDP) + 8 (video hdr) + 240 (pixels)
localparam [15:0] UDP_LEN      = 16'd256;       // 8 (UDP) + 8 (video hdr) + 240 (pixels)

// ---- Video Resolution & Frame Rate (Handbook Sections 4.1-4.3) ----
localparam H_PIXELS   = 160;                    // Active video width sent over link
localparam V_LINES    = 120;                    // Active video height (lines per frame)
localparam COLOR_BITS = 12;                     // 4 bits Red + 4 bits Green + 4 bits Blue (RGB444)
localparam STREAM_FPS = 60;                     // Nominal sent frame rate: exactly 59.52 fps, the VGA refresh rate (LINE_PERIOD_CLKS)

// ---- VGA 640x480 @ ~60 Hz Timing (Handbook Section 4.6) ----
// Standard VESA 640x480 timing using a 25.000 MHz pixel clock (800 * 525 * 25 = 59.52 Hz).
// Each line has 800 pixel clocks; each frame has 525 lines. HSYNC and VSYNC are active-low.
localparam VGA_H_VISIBLE = 640;
localparam VGA_H_FRONT   = 16;
localparam VGA_H_SYNC    = 96;
localparam VGA_H_BACK    = 48;
localparam VGA_H_TOTAL   = 800;

localparam VGA_V_VISIBLE = 480;
localparam VGA_V_FRONT   = 10;
localparam VGA_V_SYNC    = 2;
localparam VGA_V_BACK    = 33;
localparam VGA_V_TOTAL   = 525;

// ---- System Clocks & Link Timeout ----
localparam SYS_CLK_HZ     = 50_000_000;         // DE10-Lite MAX10_CLK1_50 oscillator (50 MHz)
localparam ETH_CLK_HZ     = 25_000_000;         // Fast Ethernet MII nibble clock (25 MHz -> 100 Mbps)
localparam PIX_CLK_HZ     = 25_000_000;         // VGA pixel clock (25 MHz)
localparam LINK_DOWN_CLKS = 500_000;            // 10 ms at 50 MHz: drop link_up if no good frame
// ---- Bytes on the wire (Handbook Section 8.2) ----
// The cable carries: 7 x 0x55 preamble, 1 x 0xD5 SFD, then the 294-byte frame.
localparam        PREAMBLE_LEN = 7;             // Number of 0x55 bytes before the SFD
localparam        FCS_BYTES    = 4;             // CRC-32 at the end of every frame
localparam        WIRE_BYTES   = 302;           // 7 + 1 + 294: one whole frame as it travels on the cable

// ---- Byte offsets inside the frame (offset 0 = first byte of Dest MAC) ----
// Use these in `case` statements instead of typing 12, 14, 42 ... by hand.
localparam        OFF_DST_MAC   = 0;            // 6 bytes
localparam        OFF_SRC_MAC   = 6;            // 6 bytes
localparam        OFF_ETHERTYPE = 12;           // 2 bytes
localparam        OFF_IP        = 14;           // 20-byte IPv4 header starts here
localparam        OFF_UDP       = 34;           // 8-byte UDP header starts here
localparam        OFF_VID_HDR   = 42;           // frame_id (2), line_num (2), timestamp (4)
localparam        OFF_PIXELS    = 50;           // 240 pixel bytes start here
localparam        OFF_FCS       = 290;          // 4 FCS bytes (removed by mac_rx)
localparam        VID_HDR_BYTES = 8;            // Video header length
localparam        PIXEL_BYTES   = 240;          // 160 pixels * 12 bits / 8

// ---- Fixed IPv4 / UDP header values (Handbook Section 8.2) ----
localparam [7:0]  IP_VER_IHL   = 8'h45;         // IPv4, 5 x 32-bit words = 20-byte header
localparam [7:0]  IP_TOS       = 8'h00;         // Type of service: normal
localparam [15:0] IP_FLAGS     = 16'h4000;      // "Don't fragment", fragment offset 0
localparam [7:0]  IP_TTL       = 8'd64;         // Time to live
localparam [7:0]  IP_PROTO_UDP = 8'd17;         // Protocol number of UDP
localparam [15:0] UDP_CHECKSUM = 16'h0000;      // 0 = "not used" (allowed in IPv4)

// ---- CRC-32 (Handbook Section 8.4) ----
// Reflected Ethernet CRC: shift right, XOR with CRC_POLY when the bit falling out is 1.
localparam [31:0] CRC_POLY     = 32'hEDB88320;  // Reflected form of 0x04C11DB7
localparam [31:0] CRC_INIT     = 32'hFFFFFFFF;  // Register value before the first byte
localparam [31:0] CRC_CHECK    = 32'hCBF43926;  // CRC of ASCII "123456789": use it in tb_crc32
localparam [31:0] CRC_RESIDUE  = 32'hDEBB20E3;  // Register value after data + correct FCS (not inverted)

// ---- Video sending rate ----
// One line every 7,000 clk_sys cycles (140 us): 120 x 7,000 = 840,000 cycles
// = 16.8 ms = one VGA frame (800 x 525 pixel clocks at 25 MHz). So the sender
// makes exactly 59.52 frames/s, the display's own refresh rate, and every VGA
// refresh can show a new picture. Until 17 Dec 2026 this was 13,889 (30 fps,
// each picture shown twice). Video then uses about 17.9 Mbps of the cable.
`ifdef SIM_LINE_CLKS
localparam        LINE_PERIOD_CLKS = `SIM_LINE_CLKS;   // System simulation only (tb_top_loopback in SDRAM mode)
`elsif SIM_FAST_LINES
localparam        LINE_PERIOD_CLKS = 1_500;     // System simulation only: 9x faster frames (a frame needs ~1 260 clocks)
`else
localparam        LINE_PERIOD_CLKS = 7_000;     // Used by Andrew's line_scheduler
`endif
localparam        NUM_FRAME_BUFS   = 3;         // Triple buffering in frame_buffer_rx
localparam        SDRAM_CLK_HZ     = 100_000_000; // SDRAM controller clock (PLL output c2)

// ---- Monitoring (Mahmoud's perf_monitor and stats_display; added with Eyad) ----
localparam        PERF_WINDOW_CLKS = 1_024_000;   // Throughput window: bytes >> 8 = Mbps x 10
localparam        LAT_SAMPLES_LOG2 = 8;           // Latency average over 2^8 = 256 frames
localparam [10:0] TICKS_TO_US_MUL  = 11'd1311;    // us = (ticks * 1311) >> 16 at 50 MHz
localparam        LED_HOLD_CLKS    = 2_500_000;   // 50 ms: a one-clock event stays visible on an LED
