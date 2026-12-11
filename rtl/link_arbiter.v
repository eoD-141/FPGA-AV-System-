// ============================================================================
// link_arbiter.v  --  Shares udp_ip_tx between video lines (line_scheduler)
//                     and audio packets (audio_tx). docs/AUDIO_MERGE.md, task 3.
//
// Video first, audio in the gaps:
//   while not offering: if the scheduler has a line ready, offer video;
//   else if audio_tx has a packet ready, offer audio. The choice (off_aud) is
//   registered and held until udp_ip_tx's line_taken.
// To udp_ip_tx: line_ready = offering; an audio packet is sent as line 0 with
//   frame_id = the audio sequence number and is_audio = 1 (UDP port 5001).
// line_taken goes back to whichever side was offered.
//
// Read data: udp_ip_tx's rd_pixel is expected one clock after rd_addr. The
// packet being read is the one taken last (cur_aud), or, on the take clock
// itself, the one being taken (off_aud). That choice is delayed one clock to
// line up with the data, then selects audio_tx's half or video_source's pixel.
// video_source keeps getting rd_addr and rd_line; its output is simply not
// used while an audio packet is read.
//
// A video line never waits behind more than one audio packet (about 25 us of
// its 278 us slot), so line_scheduler's late never fires because of audio.
// Synchronous active-high reset, clk_sys domain only.
// ============================================================================
module link_arbiter (
    input  wire        clk,                 // clk_sys
    input  wire        rst,                 // Synchronous active-high reset

    // ---- From / to line_scheduler (video) ----
    input  wire        vid_ready,
    input  wire [6:0]  vid_line_num,
    input  wire [15:0] vid_frame_id,
    output wire        vid_taken,

    // ---- From / to audio_tx ----
    input  wire        aud_ready,
    input  wire [15:0] aud_seq,
    output wire        aud_taken,

    // ---- To / from udp_ip_tx ----
    output wire        line_ready,
    output wire [6:0]  line_num,
    output wire [15:0] frame_id,
    output wire        is_audio,
    input  wire        line_taken,

    // ---- Read data for udp_ip_tx's rd_pixel ----
    input  wire [11:0] vid_rd_pixel,        // video_source, one clock after rd_addr
    input  wire [11:0] aud_rd_half,         // audio_tx, one clock after rd_addr
    output wire [11:0] rd_pixel
);
    reg offering = 1'b0;                    // A line or packet is offered to udp_ip_tx
    reg off_aud  = 1'b0;                    // The offer is audio
    reg cur_aud  = 1'b0;                    // The packet udp_ip_tx is sending is audio
    reg rd_is_aud_d = 1'b0;

    always @(posedge clk) begin
        if (rst) begin
            offering <= 1'b0;
            off_aud  <= 1'b0;
            cur_aud  <= 1'b0;
        end else if (offering) begin
            if (line_taken) begin
                offering <= 1'b0;
                cur_aud  <= off_aud;
            end
        end else if (vid_ready) begin
            offering <= 1'b1;
            off_aud  <= 1'b0;
        end else if (aud_ready) begin
            offering <= 1'b1;
            off_aud  <= 1'b1;
        end
    end

    assign line_ready = offering;
    assign line_num   = off_aud ? 7'd0    : vid_line_num;
    assign frame_id   = off_aud ? aud_seq : vid_frame_id;
    assign is_audio   = off_aud;
    assign aud_taken  = line_taken &  off_aud;
    assign vid_taken  = line_taken & ~off_aud;

    wire rd_is_aud = line_taken ? off_aud : cur_aud;
    always @(posedge clk) begin
        if (rst) rd_is_aud_d <= 1'b0;
        else     rd_is_aud_d <= rd_is_aud;
    end
    assign rd_pixel = rd_is_aud_d ? aud_rd_half : vid_rd_pixel;
endmodule
