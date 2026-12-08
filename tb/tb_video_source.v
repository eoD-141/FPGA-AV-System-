// ============================================================================
// tb_video_source.v  --  Writes one whole 160 x 120 frame per pattern to
//                        vs_<n>.hex (read back one clock after rd_addr).
//                        scripts/frames_to_png.py turns them into PNG files,
//                        and checks bars and gradient pixel by pixel; the
//                        square's position is checked here after 3 frames.
// ============================================================================
`timescale 1ns/1ps
module tb_video_source;
    reg clk = 0;
    always #10 clk = ~clk;
    reg rst = 1, new_frame = 0;
    reg [1:0] src_sel = 0;
    reg [6:0] line_num = 0;
    reg [14:0] rd_addr = 0;
    wire [11:0] rd_pixel;
    video_source #(.HAS_IMAGE(1)) dut (.clk(clk), .rst(rst), .src_sel(src_sel), .new_frame(new_frame),
        .line_num(line_num), .rd_addr(rd_addr), .rd_pixel(rd_pixel));

    integer s, y, x, fd, errors = 0, f;
    reg [8*16-1:0] name;
    initial begin
        repeat (3) @(posedge clk); rst <= 0;
        // Three new_frame pulses: square at (6,3); frame counter = 3
        for (f = 0; f < 3; f = f + 1) begin @(negedge clk); new_frame = 1; @(negedge clk); new_frame = 0; end
        if (dut.sx !== 8'd6 || dut.sy !== 7'd3) begin errors = errors + 1; $display("ERROR square at %0d,%0d", dut.sx, dut.sy); end
        for (s = 0; s < 4; s = s + 1) begin
            $sformat(name, "vs_%0d.hex", s);
            fd = $fopen(name, "w");
            @(negedge clk); src_sel = s;
            for (y = 0; y < 120; y = y + 1)
                for (x = 0; x < 160; x = x + 1) begin
                    @(negedge clk); line_num = y; rd_addr = y*160 + x;
                    @(posedge clk); #1; $fwrite(fd, "%03h\n", rd_pixel);
                end
            $fclose(fd);
        end
        // Bounce: after many frames the square stays inside x 0..144, y 0..104
        for (f = 0; f < 400; f = f + 1) begin
            @(negedge clk); new_frame = 1; @(negedge clk); new_frame = 0;
            if (dut.sx > 144 || dut.sy > 104) begin errors = errors + 1; $display("ERROR square out of range %0d,%0d", dut.sx, dut.sy); end
        end
        $display("tb_video_source: 4 frames written (vs_0..3.hex), errors=%0d -> %s", errors, errors ? "FAIL" : "PASS");
        $finish;
    end
endmodule
