// ============================================================================
// udp_ip_rx.v  --  Checks the IPv4/UDP headers of each received frame and
//                  writes the line's pixels into the frame buffer (Eyad,
//                  Wave 2 row 11; handbook Section 8.2).
//
// While a frame arrives (offsets 0..289 from mac_rx):
//   - every header field is compared as its byte goes past:
//       EtherType 0x0800, version/IHL 0x45, IP total length 276, protocol 17,
//       IP header checksum (ones' complement sum of the 10 words = 16'hFFFF),
//       destination IP = my_ip, destination port 5000 (video) or 5001
//       (audio), UDP length 256, line number < 120 (video only);
//   - the 240 pixel bytes are unpacked ({Ra,Ga} {Ba,Rb} {Gb,Bb}) into one half
//     of a 2 x 160-pixel line buffer.
// At out_eop the line is committed only if every check passed, frame_good = 1
// and exactly 290 bytes arrived. Committing copies the 160 pixels to the frame
// buffer (wr_en, wr_addr = line*160 + x, wr_pixel), while the next frame fills
// the other half of the line buffer.
//
// frame_commit: one pulse when a line with a NEW frame ID is about to be
// written, before its first write (the previous frame is then complete). The
// very first frame after reset gives no pulse, because nothing came before it.
//
// Event pulses (to stats_display):
//   frame_ok      a line was committed
//   ip_err        Ethernet/IPv4 problem: EtherType, version, length, protocol,
//                 checksum, or not exactly 290 bytes (frame_good = 1)
//   udp_drop      the frame was not for us: destination IP, port, UDP length,
//                 or line number out of range
//   line_missing  a committed line is not the one after the previous line
// Frames with frame_good = 0 are dropped silently here: mac_rx has already
// counted them (fcs_err, size_err, mac_drop, rx_err).
//
// Audio (docs/AUDIO_MERGE.md): a good frame on port 5001 is an audio packet.
// Its 160 halves are copied the same way, but to the audio outputs
// (aud_wr_en, aud_wr_idx = x, aud_wr_half) instead of the frame buffer, with
// aud_seq = the frame's frame_id, held from the commit until the next audio
// commit. Audio frames pulse none of frame_ok, frame_commit, line_missing or
// latency_valid, and leave the video bookkeeping (cur_frame, have_frame,
// exp_line) alone. Audio frames that fail a check are dropped and counted
// exactly like video frames.
//
// latency = timestamp - the frame's timestamp, with latency_valid, on commit.
// Only meaningful in loopback (one clock); between two boards the counters are
// unrelated.
// ============================================================================
module udp_ip_rx (
    input  wire        clk,                 // clk_sys
    input  wire        rst,

    // ---- From mac_rx ----
    input  wire [7:0]  in_data,
    input  wire        in_valid,
    input  wire        in_sop,
    input  wire        in_eop,
    input  wire        frame_good,          // With in_eop

    input  wire [31:0] my_ip,
    input  wire [31:0] timestamp,           // perf_monitor

    // ---- To frame_buffer_rx (Adham) ----
    output reg         wr_en        = 1'b0,
    output reg  [14:0] wr_addr      = 15'd0,
    output reg  [11:0] wr_pixel     = 12'd0,
    output reg         frame_commit = 1'b0,

    // ---- To audio_rx (UDP port 5001) ----
    output reg         aud_wr_en    = 1'b0,
    output reg  [7:0]  aud_wr_idx   = 8'd0,
    output reg  [11:0] aud_wr_half  = 12'd0,
    output reg  [15:0] aud_seq      = 16'd0,

    // ---- To stats_display / perf_monitor (Mahmoud) ----
    output reg         frame_ok      = 1'b0,
    output reg         ip_err        = 1'b0,
    output reg         udp_drop      = 1'b0,
    output reg         line_missing  = 1'b0,
    output reg  [31:0] latency       = 32'd0,
    output reg         latency_valid = 1'b0
);
    `include "project_params.vh"

    // ------------------------------------------------------------------------
    // Receive side: header checks and unpacking
    // ------------------------------------------------------------------------
    reg  [8:0]  off      = 9'd0;            // Offset of the byte arriving now
    reg         in_frame = 1'b0;            // Between sop and eop
    reg         ip_ok    = 1'b1;
    reg         udp_ok   = 1'b1;
    reg  [15:0] csum     = 16'd0;           // Ones' complement sum of the IP header words
    reg  [7:0]  hi       = 8'd0;            // First byte of a 16-bit word / of a pixel triple
    reg  [7:0]  mid      = 8'd0;            // Second byte of a pixel triple
    reg  [15:0] r_frame  = 16'd0;
    reg  [6:0]  r_line   = 7'd0;
    reg  [31:0] r_ts     = 32'd0;
    reg         r_aud    = 1'b0;            // Destination port was 5001 (audio)
    reg  [1:0]  psub     = 2'd0;            // Byte 0/1/2 of the current pixel triple
    reg  [7:0]  px       = 8'd0;            // Pixel x being written into the line buffer
    reg         wbank    = 1'b0;            // Line-buffer half being filled

    reg  [11:0] linebuf [0:2*H_PIXELS-1];   // Two line buffers (block RAM)
    reg         lb_we    = 1'b0;
    reg  [8:0]  lb_waddr = 9'd0;
    reg  [11:0] lb_wdata = 12'd0;
    always @(posedge clk) if (lb_we) linebuf[lb_waddr] <= lb_wdata;

    wire [8:0]  o        = in_sop ? 9'd0 : off;      // Offset of this byte
    wire [16:0] cs_raw   = {1'b0, csum} + {1'b0, hi, in_data};
    wire [15:0] cs_next  = cs_raw[15:0] + {15'd0, cs_raw[16]};
    wire [8:0]  bank_base = wbank ? H_PIXELS[8:0] : 9'd0;

    // Expected value of fixed header bytes (offsets 12..41), and whether to check
    reg  [7:0] exp_b;
    reg        chk_ip, chk_udp;
    always @(*) begin
        chk_ip = 1'b1; chk_udp = 1'b0; exp_b = 8'h00;
        case (o)
            9'd12: exp_b = ETHERTYPE_IPV4[15:8];
            9'd13: exp_b = ETHERTYPE_IPV4[7:0];
            9'd14: exp_b = IP_VER_IHL;
            9'd16: exp_b = IP_TOTAL_LEN[15:8];
            9'd17: exp_b = IP_TOTAL_LEN[7:0];
            9'd23: exp_b = IP_PROTO_UDP;
            9'd30: begin exp_b = my_ip[31:24]; chk_ip = 1'b0; chk_udp = 1'b1; end
            9'd31: begin exp_b = my_ip[23:16]; chk_ip = 1'b0; chk_udp = 1'b1; end
            9'd32: begin exp_b = my_ip[15:8];  chk_ip = 1'b0; chk_udp = 1'b1; end
            9'd33: begin exp_b = my_ip[7:0];   chk_ip = 1'b0; chk_udp = 1'b1; end
            // Destination port: 5000 and 5001 share the high byte; the low
            // byte is checked against both below.
            9'd36: begin exp_b = UDP_PORT[15:8]; chk_ip = 1'b0; chk_udp = 1'b1; end
            9'd37: begin chk_ip = 1'b0; end
            9'd38: begin exp_b = UDP_LEN[15:8];  chk_ip = 1'b0; chk_udp = 1'b1; end
            9'd39: begin exp_b = UDP_LEN[7:0];   chk_ip = 1'b0; chk_udp = 1'b1; end
            default: chk_ip = 1'b0;
        endcase
    end

    // Handshake to the copy engine
    reg        cp_start = 1'b0;
    reg        cp_bank  = 1'b0;
    reg [6:0]  cp_line  = 7'd0;
    reg [15:0] cp_frame = 16'd0;
    reg [31:0] cp_ts    = 32'd0;
    reg        cp_aud   = 1'b0;
    reg        cp_busy  = 1'b0;

    always @(posedge clk) begin
        lb_we    <= 1'b0;
        cp_start <= 1'b0;
        ip_err   <= 1'b0;
        udp_drop <= 1'b0;

        if (rst) begin
            in_frame <= 1'b0;
            off      <= 9'd0;
            wbank    <= 1'b0;
        end else if (in_valid) begin
            if (in_sop) begin
                in_frame <= 1'b1;
                ip_ok    <= 1'b1;
                udp_ok   <= 1'b1;
                csum     <= 16'd0;
                psub     <= 2'd0;
                px       <= 8'd0;
            end
            if (in_sop || in_frame) begin
                if (o != 9'h1FF) off <= o + 9'd1;

                // Fixed fields
                if (chk_ip  && in_data != exp_b) ip_ok  <= 1'b0;
                if (chk_udp && in_data != exp_b) udp_ok <= 1'b0;
                if (o == OFF_UDP + 3) begin                      // destination port, low byte
                    r_aud <= (in_data == UDP_PORT_AUDIO[7:0]);
                    if (in_data != UDP_PORT[7:0] && in_data != UDP_PORT_AUDIO[7:0]) udp_ok <= 1'b0;
                end

                // IP header checksum over offsets 14..33 (big-endian words)
                if (o >= OFF_IP && o < OFF_UDP) begin
                    if (o[0] == 1'b0) hi <= in_data;            // even offset: high byte
                    else              csum <= cs_next;          // odd offset: add the word
                end
                if (o == OFF_UDP && csum != 16'hFFFF) ip_ok <= 1'b0;

                // Video header
                if (o == OFF_VID_HDR)     r_frame[15:8] <= in_data;
                if (o == OFF_VID_HDR + 1) r_frame[7:0]  <= in_data;
                // Line number: checked for video only (audio sends 0, not used)
                if (o == OFF_VID_HDR + 2 && in_data != 8'd0 && !r_aud) udp_ok <= 1'b0;   // line < 256
                if (o == OFF_VID_HDR + 3) begin
                    r_line <= in_data[6:0];
                    if (in_data >= V_LINES && !r_aud) udp_ok <= 1'b0;
                end
                if (o >= OFF_VID_HDR + 4 && o < OFF_PIXELS) r_ts <= {r_ts[23:0], in_data};

                // Pixels: 3 bytes -> 2 pixels
                if (o >= OFF_PIXELS && o < DATA_BYTES) begin
                    case (psub)
                        2'd0: begin hi <= in_data; psub <= 2'd1; end
                        2'd1: begin
                            mid      <= in_data;
                            lb_we    <= 1'b1;
                            lb_waddr <= bank_base + {1'b0, px};
                            lb_wdata <= {hi, in_data[7:4]};           // pixel a
                            px       <= px + 8'd1;
                            psub     <= 2'd2;
                        end
                        default: begin
                            lb_we    <= 1'b1;
                            lb_waddr <= bank_base + {1'b0, px};
                            lb_wdata <= {mid[3:0], in_data};          // pixel b
                            px       <= px + 8'd1;
                            psub     <= 2'd0;
                        end
                    endcase
                end

                // End of frame: decide
                if (in_eop) begin
                    in_frame <= 1'b0;
                    if (frame_good) begin
                        if (!ip_ok || o != DATA_BYTES - 1)
                            ip_err <= 1'b1;
                        else if (!udp_ok)
                            udp_drop <= 1'b1;
                        else if (!cp_busy) begin
                            cp_start <= 1'b1;
                            cp_bank  <= wbank;
                            cp_line  <= r_line;
                            cp_frame <= r_frame;
                            cp_ts    <= r_ts;
                            cp_aud   <= r_aud;
                            wbank    <= ~wbank;               // next frame fills the other half
                        end
                    end
                end
            end
        end
    end

    // ------------------------------------------------------------------------
    // Copy engine: line buffer -> frame buffer, 160 writes
    // ------------------------------------------------------------------------
    reg  [7:0]  cx       = 8'd0;            // Pixel being read from the line buffer
    reg         rd_v     = 1'b0;            // A read was issued last clock
    reg  [7:0]  rd_x     = 8'd0;
    reg  [11:0] lb_q     = 12'd0;
    reg  [14:0] line_base = 15'd0;
    reg  [15:0] cur_frame = 16'd0;
    reg         have_frame = 1'b0;          // A frame ID has been seen since reset
    reg  [6:0]  exp_line   = 7'd0;

    always @(posedge clk) lb_q <= linebuf[(cp_bank ? H_PIXELS[8:0] : 9'd0) + {1'b0, cx}];

    always @(posedge clk) begin
        wr_en         <= 1'b0;
        aud_wr_en     <= 1'b0;
        frame_commit  <= 1'b0;
        frame_ok      <= 1'b0;
        line_missing  <= 1'b0;
        latency_valid <= 1'b0;

        if (rst) begin
            cp_busy    <= 1'b0;
            have_frame <= 1'b0;
            rd_v       <= 1'b0;
        end else begin
            if (cp_start) begin
                cp_busy   <= 1'b1;
                cx        <= 8'd0;
                rd_v      <= 1'b0;
                line_base <= ({8'd0, cp_line} << 7) + ({8'd0, cp_line} << 5);
                if (cp_aud) begin
                    aud_seq <= cp_frame;                // held for the whole copy
                end else begin
                    if (have_frame && cp_frame != cur_frame) frame_commit <= 1'b1;
                    if (have_frame && cp_line != exp_line)   line_missing <= 1'b1;
                    cur_frame  <= cp_frame;
                    have_frame <= 1'b1;
                    exp_line   <= (cp_line == V_LINES - 1) ? 7'd0 : cp_line + 7'd1;
                    frame_ok      <= 1'b1;
                    latency       <= timestamp - cp_ts;
                    latency_valid <= 1'b1;
                end
            end else if (cp_busy) begin
                // Read pixel cx (data next clock), write the pixel read last clock
                rd_v <= (cx < H_PIXELS);
                rd_x <= cx;
                if (cx < H_PIXELS) cx <= cx + 8'd1;
                if (rd_v && cp_aud) begin
                    aud_wr_en   <= 1'b1;
                    aud_wr_idx  <= rd_x;
                    aud_wr_half <= lb_q;
                end else if (rd_v) begin
                    wr_en    <= 1'b1;
                    wr_addr  <= line_base + {7'd0, rd_x};
                    wr_pixel <= lb_q;
                end
                if (!rd_v && cx == H_PIXELS) cp_busy <= 1'b0;
            end
        end
    end
endmodule
