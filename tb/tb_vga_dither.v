// ============================================================================
// tb_vga_dither.v  --  vga_dither on its own, exhaustively:
//   1. every colour level 0..15 on every channel at every position of the
//      4x4 pattern (16 x 16 x 3 cases) against an independent model;
//   2. for every level, the number of lit pixels in a 4x4 block is exactly
//      n = L + (L >= 8): 0 for level 0 (always dark), 16 for level 15
//      (always fully lit), and it never goes down as the level goes up;
//   3. the three channels are independent (random colours, 2 000 cases);
//   4. exactly one clock of latency.
// ============================================================================
`timescale 1ns/1ps
module tb_vga_dither;
    reg clk = 0; always #20 clk = ~clk;
    reg [11:0] rgb = 0; reg [1:0] x = 0, y = 0;
    wire r, g, b;
    vga_dither dut (.clk(clk), .rgb(rgb), .x(x), .y(y), .r(r), .g(g), .b(b));

    // Independent model: the Bayer matrix written out row by row
    integer M [0:15];
    initial begin
        M[0]=0;  M[1]=8;  M[2]=2;  M[3]=10;
        M[4]=12; M[5]=4;  M[6]=14; M[7]=6;
        M[8]=3;  M[9]=11; M[10]=1; M[11]=9;
        M[12]=15;M[13]=7; M[14]=13;M[15]=5;
    end
    function lit(input integer l, input integer xx, input integer yy);
        integer n; begin n = l + ((l >= 8) ? 1 : 0); lit = (n > M[yy*4 + xx]); end
    endfunction

    integer errors = 0, l, xx, yy, cnt, prev, k, ch;
    reg [2:0] e;
    initial begin
        // 1 + 2: exhaustive, one channel at a time, others at the same level
        prev = -1;
        for (l = 0; l < 16; l = l + 1) begin
            cnt = 0;
            for (yy = 0; yy < 4; yy = yy + 1)
                for (xx = 0; xx < 4; xx = xx + 1) begin
                    @(negedge clk); rgb = {l[3:0], l[3:0], l[3:0]}; x = xx; y = yy;
                    @(posedge clk); #1;                          // 4. one clock later
                    e = {3{lit(l, xx, yy)}};
                    if ({r, g, b} !== e) begin
                        errors = errors + 1;
                        if (errors < 6) $display("ERROR level %0d at (%0d,%0d): %b, expected %b", l, xx, yy, {r,g,b}, e);
                    end
                    cnt = cnt + r;
                end
            if (cnt != l + ((l >= 8) ? 1 : 0) || cnt <= prev) begin
                errors = errors + 1; $display("ERROR level %0d: %0d of 16 lit (previous level %0d)", l, cnt, prev);
            end
            prev = cnt;
        end
        // 3. random colours: channels independent
        for (k = 0; k < 2000; k = k + 1) begin
            @(negedge clk); rgb = $random; x = $random; y = $random;
            @(posedge clk); #1;
            for (ch = 0; ch < 3; ch = ch + 1) e[2-ch] = lit((rgb >> (4*(2-ch))) & 15, x, y);
            if ({r, g, b} !== e) begin
                errors = errors + 1;
                if (errors < 10) $display("ERROR rgb %h at (%0d,%0d): %b, expected %b", rgb, x, y, {r,g,b}, e);
            end
        end
        // 4. latency: change the input and check the output has not moved yet
        @(negedge clk); rgb = 12'h000; @(posedge clk); #1;
        @(negedge clk); rgb = 12'hFFF; #1;
        if ({r, g, b} !== 3'b000) begin errors = errors + 1; $display("ERROR: output changed before the clock"); end
        @(posedge clk); #1;
        if ({r, g, b} !== 3'b111) begin errors = errors + 1; $display("ERROR: 0xFFF not fully lit"); end
        $display("tb_vga_dither: 768 + 2000 cases, errors=%0d -> %s", errors, errors ? "FAIL" : "PASS");
        $finish;
    end
endmodule
