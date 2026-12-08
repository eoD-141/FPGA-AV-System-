// ============================================================================
// tb_vga_timing.v  --  Exactly 800 x 525 clocks per frame; hsync low for 96
//                      clocks starting at h = 656; vsync low for 2 lines
//                      starting at v = 490; 640 x 480 visible pixels.
// ============================================================================
`timescale 1ns/1ps
module tb_vga_timing;
    reg clk = 0;
    always #20 clk = ~clk;
    reg rst = 1;
    wire [9:0] h, v;
    wire hsync, vsync, visible;
    vga_timing dut (.clk_pix(clk), .rst(rst), .h(h), .v(v), .hsync(hsync), .vsync(vsync), .visible(visible));

    integer cyc = 0, frame_start = -1, frames = 0, errors = 0, vis_cnt = 0, hs_low = 0, vs_low_lines = 0;
    always @(posedge clk) if (!rst) begin
        if (h == 0 && v == 0) begin
            if (frame_start >= 0) begin
                if (cyc - frame_start != 800*525) begin errors = errors + 1; $display("ERROR frame length %0d", cyc - frame_start); end
                if (vis_cnt != 640*480) begin errors = errors + 1; $display("ERROR visible %0d", vis_cnt); end
                frames = frames + 1;
            end
            frame_start = cyc; vis_cnt = 0;
        end
        if (visible) vis_cnt = vis_cnt + 1;
        if (hsync !== !(h >= 656 && h <= 751)) begin errors = errors + 1; if (errors < 5) $display("ERROR hsync at h=%0d", h); end
        if (vsync !== !(v >= 490 && v <= 491)) begin errors = errors + 1; if (errors < 5) $display("ERROR vsync at v=%0d", v); end
        cyc = cyc + 1;
    end
    initial begin
        repeat (3) @(posedge clk); rst <= 0;
        wait (frames == 2);
        $display("tb_vga_timing: %0d frames of 800 x 525 clocks, errors=%0d -> %s", frames, errors, errors ? "FAIL" : "PASS");
        $finish;
    end
endmodule
