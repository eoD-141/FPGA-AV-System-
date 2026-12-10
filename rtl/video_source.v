// ============================================================================
// video_source.v  --  Returns the colour of any pixel of the 160 x 120 picture
//                     (Andrew, Wave 1 row 7). Used by udp_ip_tx on Board A and
//                     by preview on clk_pix.
//
// y = line_num (the line being sent, udp_ip_tx rd_line), x = rd_addr - y*160. rd_pixel = {R,G,B} (4 bits each),
// registered: valid one clock after rd_addr.
//   src_sel 00  colour bars: bar = x >> 4, colours FFF FF0 0FF 0F0 F0F F00 00F 000 888 F80
//   src_sel 01  gradient: R = x[7:4], G = y[6:3], B = frame[5:2]
//   src_sel 10  moving square: 16 x 16, F80 on background 112; on every
//               new_frame it moves by (+2, +1) and bounces at x 0..144, y 0..104
//   src_sel 11  stored image from image_rom (grey 888 when HAS_IMAGE = 0)
// The frame number for the gradient counts new_frame pulses.
// src_sel must already be synchronized to clk.
// ============================================================================
module video_source #(
    parameter HAS_IMAGE = 1
) (
    input  wire        clk,
    input  wire        rst,
    input  wire [1:0]  src_sel,
    input  wire        new_frame,
    input  wire [6:0]  line_num,
    input  wire [14:0] rd_addr,
    output wire [11:0] rd_pixel
);
    `include "project_params.vh"

    localparam [7:0] SQ_SIZE  = 8'd16;
    localparam [7:0] SQ_X_MAX = H_PIXELS - 16;   // 144
    localparam [6:0] SQ_Y_MAX = V_LINES - 16;    // 104

    wire [14:0] y160 = ({8'd0, line_num} << 7) + ({8'd0, line_num} << 5);
    wire [14:0] xw   = rd_addr - y160;
    wire [7:0]  x    = xw[7:0];
    wire [6:0]  y    = line_num;

    // ---- Frame counter and moving square ----
    reg [15:0] frame = 16'd0;
    reg [7:0]  sx = 8'd0;
    reg [6:0]  sy = 7'd0;
    reg        dx = 1'b0, dy = 1'b0;        // 0 = increasing, 1 = decreasing
    always @(posedge clk) begin
        if (rst) begin
            frame <= 16'd0; sx <= 8'd0; sy <= 7'd0; dx <= 1'b0; dy <= 1'b0;
        end else if (new_frame) begin
            frame <= frame + 16'd1;
            if (!dx) begin
                if (sx + 8'd2 >= SQ_X_MAX) begin sx <= SQ_X_MAX; dx <= 1'b1; end
                else sx <= sx + 8'd2;
            end else begin
                if (sx <= 8'd2) begin sx <= 8'd0; dx <= 1'b0; end
                else sx <= sx - 8'd2;
            end
            if (!dy) begin
                if (sy + 7'd1 >= SQ_Y_MAX) begin sy <= SQ_Y_MAX; dy <= 1'b1; end
                else sy <= sy + 7'd1;
            end else begin
                if (sy <= 7'd1) begin sy <= 7'd0; dy <= 1'b0; end
                else sy <= sy - 7'd1;
            end
        end
    end

    // ---- Patterns ----
    reg [11:0] bars;
    always @(*) begin
        case (x[7:4])
            4'd0: bars = 12'hFFF;  4'd1: bars = 12'hFF0;  4'd2: bars = 12'h0FF;
            4'd3: bars = 12'h0F0;  4'd4: bars = 12'hF0F;  4'd5: bars = 12'hF00;
            4'd6: bars = 12'h00F;  4'd7: bars = 12'h000;  4'd8: bars = 12'h888;
            4'd9: bars = 12'hF80;  default: bars = 12'h000;
        endcase
    end
    wire [11:0] grad   = {x[7:4], y[6:3], frame[5:2]};
    wire        in_sq  = (x >= sx) && (x < sx + SQ_SIZE) && (y >= sy) && (y < sy + SQ_SIZE[6:0]);
    wire [11:0] square = in_sq ? 12'hF80 : 12'h112;

    reg [11:0] pat_q = 12'd0;
    reg [1:0]  sel_q = 2'd0;
    always @(posedge clk) begin
        sel_q <= src_sel;
        case (src_sel)
            2'd0:    pat_q <= bars;
            2'd1:    pat_q <= grad;
            2'd2:    pat_q <= square;
            default: pat_q <= 12'h888;
        endcase
    end

    generate
        if (HAS_IMAGE) begin : g_img
            wire [11:0] img_q;
            image_rom u_rom (.clk(clk), .addr(rd_addr), .q(img_q));
            assign rd_pixel = (sel_q == 2'd3) ? img_q : pat_q;
        end else begin : g_noimg
            assign rd_pixel = pat_q;
        end
    endgenerate
endmodule
