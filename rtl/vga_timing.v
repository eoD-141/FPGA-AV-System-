// ============================================================================
// vga_timing.v  --  640 x 480 VGA sync signals and pixel counters at 25 MHz
//                   (Adham, Wave 1 row 6). All numbers from project_params.vh.
//
// h counts 0..799, v counts 0..524 and advances when h wraps.
// hsync = 0 when 656 <= h <= 751, vsync = 0 when 490 <= v <= 491,
// visible = 1 when h < 640 and v < 480. The three outputs are decoded from
// the h and v registers, so they belong to the same clock as h and v.
// (Same structure as video_sync_generator in the course's Lorenz-DE10-Lite
// reference design.)
// ============================================================================
module vga_timing (
    input  wire       clk_pix,
    input  wire       rst,
    output reg  [9:0] h = 10'd0,
    output reg  [9:0] v = 10'd0,
    output wire       hsync,
    output wire       vsync,
    output wire       visible
);
    `include "project_params.vh"

    localparam HS_START = VGA_H_VISIBLE + VGA_H_FRONT;   // 656
    localparam HS_END   = HS_START + VGA_H_SYNC;         // 752
    localparam VS_START = VGA_V_VISIBLE + VGA_V_FRONT;   // 490
    localparam VS_END   = VS_START + VGA_V_SYNC;         // 492

    always @(posedge clk_pix) begin
        if (rst) begin
            h <= 10'd0;
            v <= 10'd0;
        end else if (h == VGA_H_TOTAL - 1) begin
            h <= 10'd0;
            v <= (v == VGA_V_TOTAL - 1) ? 10'd0 : v + 10'd1;
        end else begin
            h <= h + 10'd1;
        end
    end

    assign hsync   = !(h >= HS_START && h < HS_END);
    assign vsync   = !(v >= VS_START && v < VS_END);
    assign visible = (h < VGA_H_VISIBLE) && (v < VGA_V_VISIBLE);
endmodule
