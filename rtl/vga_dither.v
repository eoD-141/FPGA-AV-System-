// ============================================================================
// vga_dither.v  --  12-bit RGB (4 bits per colour) to the RZ-EasyFPGA A2.2's
//                   1-bit-per-colour VGA output, by 4x4 ordered (Bayer)
//                   dithering.
//
// The board's VGA connector has one pin per colour through a 1 kOhm
// resistor (R16/R15/R14), so it shows 8 colours (schematic, VGA section).
// The picture is 160 x 120 shown 4x on 640 x 480, so every received pixel
// is a 4 x 4 block of screen pixels: a 4 x 4 Bayer pattern spreads each
// 4-bit level over that block, giving 17 levels per colour (0/16 .. 16/16
// of the block lit) instead of 2.
//
// Level L (0..15) is first stretched to n = L + (L >= 8) (0..7 -> 0..7,
// 8..15 -> 9..16) so that 0 is always dark and 15 always fully lit; a screen
// pixel is lit when n > T(x mod 4, y mod 4), T = the Bayer threshold 0..15.
// Each colour of a 4 x 4 block then has exactly n lit pixels.
//
// One clock of latency: rgb, x and y in; the bits come out on the next clock.
// ============================================================================
module vga_dither (
    input  wire        clk,
    input  wire [11:0] rgb,            // {R[3:0], G[3:0], B[3:0]}
    input  wire [1:0]  x,              // screen column mod 4
    input  wire [1:0]  y,              // screen line mod 4
    output reg         r = 1'b0,
    output reg         g = 1'b0,
    output reg         b = 1'b0
);
    // 4 x 4 Bayer matrix, row y, column x
    function [3:0] bayer(input [1:0] yy, input [1:0] xx);
        case ({yy, xx})
            4'h0: bayer = 4'd0;  4'h1: bayer = 4'd8;  4'h2: bayer = 4'd2;  4'h3: bayer = 4'd10;
            4'h4: bayer = 4'd12; 4'h5: bayer = 4'd4;  4'h6: bayer = 4'd14; 4'h7: bayer = 4'd6;
            4'h8: bayer = 4'd3;  4'h9: bayer = 4'd11; 4'hA: bayer = 4'd1;  4'hB: bayer = 4'd9;
            4'hC: bayer = 4'd15; 4'hD: bayer = 4'd7;  4'hE: bayer = 4'd13; default: bayer = 4'd5;
        endcase
    endfunction
    function [4:0] stretch(input [3:0] l);
        stretch = {1'b0, l} + {4'd0, l[3]};
    endfunction

    wire [4:0] t = {1'b0, bayer(y, x)};
    always @(posedge clk) begin
        r <= stretch(rgb[11:8]) > t;
        g <= stretch(rgb[7:4])  > t;
        b <= stretch(rgb[3:0])  > t;
    end
endmodule
