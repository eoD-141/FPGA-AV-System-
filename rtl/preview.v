// ============================================================================
// preview.v  --  Shows the video being sent on Board A's own monitor
//                (Andrew, Wave 2 row 12).
//
// One vga_timing and one video_source (HAS_IMAGE = 0), both on clk_pix.
// line_num = v >> 2, rd_addr = (v >> 2) * 160 + (h >> 2), new_frame = one
// pulse when v wraps to 0. rd_pixel comes one clock after rd_addr, so the sync
// signals are delayed by one clock to match. Colour = 0 outside the picture.
// src_sel must be synchronized to clk_pix by top.v.
// ============================================================================
module preview (
    input  wire       clk_pix,
    input  wire       rst,
    input  wire [1:0] src_sel,
    output wire [3:0] VGA_R,
    output wire [3:0] VGA_G,
    output wire [3:0] VGA_B,
    output reg        VGA_HS = 1'b1,
    output reg        VGA_VS = 1'b1
);
    wire [9:0] h, v;
    wire       hs, vs, vis;
    vga_timing u_timing (.clk_pix(clk_pix), .rst(rst), .h(h), .v(v), .hsync(hs), .vsync(vs), .visible(vis));

    wire [6:0]  line_num = v[8:2];
    wire [14:0] lw       = {8'd0, line_num};
    wire [14:0] rd_addr  = (lw << 7) + (lw << 5) + {7'd0, h[9:2]};
    wire        new_frame = (h == 10'd0) && (v == 10'd0);
    wire [11:0] rd_pixel;

    video_source #(.HAS_IMAGE(0)) u_src (
        .clk(clk_pix), .rst(rst), .src_sel(src_sel), .new_frame(new_frame),
        .line_num(line_num), .rd_addr(rd_addr), .rd_pixel(rd_pixel));

    reg vis_d = 1'b0;
    always @(posedge clk_pix) begin
        VGA_HS <= hs;
        VGA_VS <= vs;
        vis_d  <= vis;
    end
    assign {VGA_R, VGA_G, VGA_B} = vis_d ? rd_pixel : 12'h000;
endmodule
