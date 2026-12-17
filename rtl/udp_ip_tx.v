// ============================================================================
// udp_ip_tx.v  --  Wraps one video line in Ethernet, IPv4, UDP and video
//                  headers (Eyad, Wave 2 row 10; handbook Section 8.2).
//
// States:
//   IDLE     wait for line_ready. On it: pulse line_taken, latch line number,
//            frame ID, timestamp and the four addresses, add 1 to the IP
//            identification, and start reading pixels.
//   PREPARE  10 clocks: the IPv4 header words go through ip_checksum.
//            1 clock: the checksum field = ~sum.
//   SEND     offsets 0..289. Offsets 0..49 come from a case on the byte
//            counter. Offsets 50..289 are pixels: every 2 pixels become 3
//            bytes {Ra,Ga} {Ba,Rb} {Gb,Bb} (pixel = {R,G,B}, 4 bits each).
//
// Pixel reads (rd_addr -> rd_pixel one clock later): a small queue (6 pixels)
// is filled ahead of the output, so the read latency is hidden and the bytes
// leave back to back.
//
// Output handshake (same as mac_tx's input): a byte moves when out_valid and
// out_ready are both 1. While out_ready = 0 the output holds still. out_sop is
// on offset 0, out_eop on offset 289.
//
// Audio (docs/AUDIO_MERGE.md): is_audio is latched with the line. A latched 1
// puts UDP_PORT_AUDIO (5001) in both UDP ports instead of UDP_PORT (5000).
// Nothing else differs: an audio packet is a normal line of 160 12-bit halves.
//
// The IP identification starts at 0 after reset and is incremented before each
// line, so the first line sent carries identification 1 (as ref_model.py).
// ============================================================================
module udp_ip_tx (
    input  wire        clk,                 // clk_sys
    input  wire        rst,                 // Synchronous active-high reset

    // ---- From line_scheduler (Andrew) ----
    input  wire        line_ready,          // A line is waiting to be sent
    input  wire [6:0]  line_num,            // 0..119
    input  wire [15:0] frame_id,
    input  wire        is_audio,            // 1: this line is an audio packet (UDP port 5001)
    output reg         line_taken = 1'b0,   // One-clock pulse: the line was latched

    // ---- Pixel read port of video_source (Andrew) ----
    output reg  [14:0] rd_addr = 15'd0,     // line*160 + x
    output wire [6:0]  rd_line,             // Line that rd_addr belongs to (the line being sent)
    input  wire [11:0] rd_pixel,            // Pixel at rd_addr, one clock later

    // ---- From perf_monitor (Mahmoud) ----
    input  wire [31:0] timestamp,

    // ---- Addresses (top.v, from SW9/SW8) ----
    input  wire [47:0] my_mac,
    input  wire [47:0] dest_mac,
    input  wire [31:0] my_ip,
    input  wire [31:0] dest_ip,

    // ---- Byte stream to mac_tx (Zeyad) ----
    output reg  [7:0]  out_data  = 8'd0,
    output reg         out_valid = 1'b0,
    output reg         out_sop   = 1'b0,
    output reg         out_eop   = 1'b0,
    input  wire        out_ready
);
    `include "project_params.vh"

    localparam S_IDLE = 2'd0, S_PREP = 2'd1, S_SEND = 2'd2;
    localparam QDEPTH = 6;

    reg [1:0]  state = S_IDLE;

    // ---- Latched line description ----
    reg [6:0]  l_line   = 7'd0;
    reg [15:0] l_frame  = 16'd0;
    reg        l_aud    = 1'b0;
    wire [15:0] l_port  = l_aud ? UDP_PORT_AUDIO : UDP_PORT;
    reg [31:0] l_ts     = 32'd0;
    reg [47:0] l_srcmac = 48'd0, l_dstmac = 48'd0;
    reg [31:0] l_srcip  = 32'd0, l_dstip  = 32'd0;
    reg [15:0] ip_id    = 16'd0;
    reg [15:0] ip_csum  = 16'd0;            // Checksum field (already inverted)
    reg [14:0] base     = 15'd0;            // l_line * 160
    // video_source needs the line of rd_addr. line_scheduler's line_num moves on
    // at every slot, even while this line's pixels are still being fetched (the
    // link is slower than the slots), so it must not be used for that.
    assign rd_line = l_line;

    // ---- IPv4 header checksum ----
    reg  [3:0]  ps = 4'd0;                  // PREPARE step 0..10
    reg  [15:0] cs_word;
    wire [15:0] cs_sum;
    always @(*) begin
        case (ps)
            4'd0:    cs_word = {IP_VER_IHL, IP_TOS};
            4'd1:    cs_word = IP_TOTAL_LEN;
            4'd2:    cs_word = ip_id;
            4'd3:    cs_word = IP_FLAGS;
            4'd4:    cs_word = {IP_TTL, IP_PROTO_UDP};
            4'd5:    cs_word = 16'h0000;    // Checksum field counts as 0
            4'd6:    cs_word = l_srcip[31:16];
            4'd7:    cs_word = l_srcip[15:0];
            4'd8:    cs_word = l_dstip[31:16];
            4'd9:    cs_word = l_dstip[15:0];
            default: cs_word = 16'h0000;
        endcase
    end

    ip_checksum u_csum (
        .clk  (clk),
        .rst  (rst),
        .clr  (state == S_PREP && ps == 4'd0),
        .en   (state == S_PREP && ps <= 4'd9),
        .word (cs_word),
        .sum  (cs_sum)
    );

    // ---- Header bytes, offsets 0..49 ----
    reg [8:0] cnt = 9'd0;                   // Offset of the next byte to send
    reg [7:0] hdr_byte;
    always @(*) begin
        case (cnt[5:0])
            6'd0:  hdr_byte = l_dstmac[47:40];
            6'd1:  hdr_byte = l_dstmac[39:32];
            6'd2:  hdr_byte = l_dstmac[31:24];
            6'd3:  hdr_byte = l_dstmac[23:16];
            6'd4:  hdr_byte = l_dstmac[15:8];
            6'd5:  hdr_byte = l_dstmac[7:0];
            6'd6:  hdr_byte = l_srcmac[47:40];
            6'd7:  hdr_byte = l_srcmac[39:32];
            6'd8:  hdr_byte = l_srcmac[31:24];
            6'd9:  hdr_byte = l_srcmac[23:16];
            6'd10: hdr_byte = l_srcmac[15:8];
            6'd11: hdr_byte = l_srcmac[7:0];
            6'd12: hdr_byte = ETHERTYPE_IPV4[15:8];
            6'd13: hdr_byte = ETHERTYPE_IPV4[7:0];
            6'd14: hdr_byte = IP_VER_IHL;
            6'd15: hdr_byte = IP_TOS;
            6'd16: hdr_byte = IP_TOTAL_LEN[15:8];
            6'd17: hdr_byte = IP_TOTAL_LEN[7:0];
            6'd18: hdr_byte = ip_id[15:8];
            6'd19: hdr_byte = ip_id[7:0];
            6'd20: hdr_byte = IP_FLAGS[15:8];
            6'd21: hdr_byte = IP_FLAGS[7:0];
            6'd22: hdr_byte = IP_TTL;
            6'd23: hdr_byte = IP_PROTO_UDP;
            6'd24: hdr_byte = ip_csum[15:8];
            6'd25: hdr_byte = ip_csum[7:0];
            6'd26: hdr_byte = l_srcip[31:24];
            6'd27: hdr_byte = l_srcip[23:16];
            6'd28: hdr_byte = l_srcip[15:8];
            6'd29: hdr_byte = l_srcip[7:0];
            6'd30: hdr_byte = l_dstip[31:24];
            6'd31: hdr_byte = l_dstip[23:16];
            6'd32: hdr_byte = l_dstip[15:8];
            6'd33: hdr_byte = l_dstip[7:0];
            6'd34: hdr_byte = l_port[15:8];        // Source port
            6'd35: hdr_byte = l_port[7:0];
            6'd36: hdr_byte = l_port[15:8];        // Destination port
            6'd37: hdr_byte = l_port[7:0];
            6'd38: hdr_byte = UDP_LEN[15:8];
            6'd39: hdr_byte = UDP_LEN[7:0];
            6'd40: hdr_byte = UDP_CHECKSUM[15:8];
            6'd41: hdr_byte = UDP_CHECKSUM[7:0];
            6'd42: hdr_byte = l_frame[15:8];       // Video header
            6'd43: hdr_byte = l_frame[7:0];
            6'd44: hdr_byte = 8'd0;                // line_num, high byte
            6'd45: hdr_byte = {1'b0, l_line};
            6'd46: hdr_byte = l_ts[31:24];
            6'd47: hdr_byte = l_ts[23:16];
            6'd48: hdr_byte = l_ts[15:8];
            6'd49: hdr_byte = l_ts[7:0];
            default: hdr_byte = 8'd0;
        endcase
    end

    // ---- Pixel queue: q0 is the oldest pixel ----
    reg [11:0] q0 = 0, q1 = 0, q2 = 0, q3 = 0, q4 = 0, q5 = 0;
    reg [2:0]  qcount  = 3'd0;
    reg [7:0]  f_idx   = 8'd0;              // Next pixel x to request (0..160)
    reg        rd_d1   = 1'b0;              // A read address is on rd_addr this clock
    reg        rd_d2   = 1'b0;              // rd_pixel holds a requested pixel this clock
    reg [1:0]  sub     = 2'd0;              // Byte within the 3-byte pixel pair

    wire       fetching = (state != S_IDLE);
    wire       can_issue = fetching && (f_idx < H_PIXELS) &&
                           ({1'b0, qcount} + {3'd0, rd_d1} + {3'd0, rd_d2} < QDEPTH);

    // ---- Output byte for this clock ----
    wire       in_pix   = (cnt >= OFF_PIXELS);
    wire       have_pix = (sub == 2'd0) ? (qcount >= 3'd1) : (qcount >= 3'd2);
    wire       can_emit = (state == S_SEND) && (!in_pix || have_pix);
    reg  [7:0] next_byte;
    always @(*) begin
        if (!in_pix)              next_byte = hdr_byte;
        else if (sub == 2'd0)     next_byte = q0[11:4];
        else if (sub == 2'd1)     next_byte = {q0[3:0], q1[11:8]};
        else                      next_byte = q1[7:0];
    end
    wire adv  = !out_valid || out_ready;    // The output register may take a new byte
    wire emit = adv && can_emit;
    wire pop2 = emit && in_pix && (sub == 2'd2);

    // Queue update (pop two at the head, push one at the tail) with blocking temporaries.
    reg [11:0] t0, t1, t2, t3, t4, t5;
    reg [2:0]  tc;

    always @(posedge clk) begin
        line_taken <= 1'b0;

        if (rst) begin
            state     <= S_IDLE;
            out_valid <= 1'b0;
            out_sop   <= 1'b0;
            out_eop   <= 1'b0;
            ip_id     <= 16'd0;
            qcount    <= 3'd0;
            rd_d1     <= 1'b0;
            rd_d2     <= 1'b0;
            f_idx     <= 8'd0;
            sub       <= 2'd0;
            cnt       <= 9'd0;
        end else begin
            // ---- Output register ----
            if (emit) begin
                out_data  <= next_byte;
                out_valid <= 1'b1;
                out_sop   <= (cnt == 9'd0);
                out_eop   <= (cnt == DATA_BYTES - 1);
                cnt       <= cnt + 9'd1;
                if (in_pix) sub <= (sub == 2'd2) ? 2'd0 : sub + 2'd1;
            end else if (adv) begin
                out_valid <= 1'b0;
                out_sop   <= 1'b0;
                out_eop   <= 1'b0;
            end

            // ---- Pixel read pipeline ----
            rd_d1 <= can_issue;
            rd_d2 <= rd_d1;
            if (can_issue) begin
                rd_addr <= base + {7'd0, f_idx};
                f_idx   <= f_idx + 8'd1;
            end

            t0 = q0; t1 = q1; t2 = q2; t3 = q3; t4 = q4; t5 = q5; tc = qcount;
            if (pop2) begin
                t0 = t2; t1 = t3; t2 = t4; t3 = t5; tc = tc - 3'd2;
            end
            if (rd_d2) begin
                case (tc)
                    3'd0: t0 = rd_pixel;
                    3'd1: t1 = rd_pixel;
                    3'd2: t2 = rd_pixel;
                    3'd3: t3 = rd_pixel;
                    3'd4: t4 = rd_pixel;
                    default: t5 = rd_pixel;
                endcase
                tc = tc + 3'd1;
            end
            q0 <= t0; q1 <= t1; q2 <= t2; q3 <= t3; q4 <= t4; q5 <= t5; qcount <= tc;

            // ---- Main state machine ----
            case (state)
                S_IDLE: begin
                    if (line_ready) begin
                        line_taken <= 1'b1;
                        l_line     <= line_num;
                        l_frame    <= frame_id;
                        l_aud      <= is_audio;
                        l_ts       <= timestamp;
                        l_srcmac   <= my_mac;
                        l_dstmac   <= dest_mac;
                        l_srcip    <= my_ip;
                        l_dstip    <= dest_ip;
                        ip_id      <= ip_id + 16'd1;
                        base       <= ({8'd0, line_num} << 7) + ({8'd0, line_num} << 5);
                        f_idx      <= 8'd0;
                        qcount     <= 3'd0;
                        rd_d1      <= 1'b0;
                        rd_d2      <= 1'b0;
                        sub        <= 2'd0;
                        ps         <= 4'd0;
                        state      <= S_PREP;
                    end
                end

                S_PREP: begin
                    ps <= ps + 4'd1;
                    if (ps == 4'd10) begin
                        ip_csum <= ~cs_sum;
                        cnt     <= 9'd0;
                        state   <= S_SEND;
                    end
                end

                S_SEND: begin
                    if (emit && cnt == DATA_BYTES - 1) state <= S_IDLE;
                end

                default: state <= S_IDLE;
            endcase
        end
    end
endmodule
