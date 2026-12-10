// ============================================================================
// tb_fb_stress.v  --  Random-timing soak of frame_buffer_rx (triple buffer).
//
// tb_frame_buffer_rx commits each test frame only after the previous one has
// reached the screen. Real video does not wait: frames arrive at their own
// rate, faster or slower than the 59.52 Hz screen, and frame_commit can land
// on any line. Here 60 solid-colour frames are written pixel by pixel with a
// random speed each (a whole frame in 0.4 ms up to about 30 ms, so some
// frames arrive several times per screen refresh and some take two refreshes),
// and each is committed as soon as it is written. Checks:
//   1. Every picture on the screen is ONE colour (never torn, never a frame
//      that is still being written).
//   2. The colours on screen never go backwards (frames shown in order;
//      skipping a frame is allowed when two arrive within one refresh).
//   3. The last frame committed is on the screen within 2 refreshes.
//   4. With frames arriving slower than the screen, no frame is skipped.
// ============================================================================
`timescale 1ns/1ps
module tb_fb_stress;
    reg clk_sys = 0; always #10    clk_sys = ~clk_sys;
    reg clk_pix = 0; always #19.97 clk_pix = ~clk_pix;
    reg arst_n = 0;
    wire rst_sys, rst_pix;
    reset_sync r0 (.clk(clk_sys), .arst_n(arst_n), .rst(rst_sys));
    reset_sync r1 (.clk(clk_pix), .arst_n(arst_n), .rst(rst_pix));

    wire [9:0] h, v; wire hs, vs, vis;
    vga_timing u_t (.clk_pix(clk_pix), .rst(rst_pix), .h(h), .v(v), .hsync(hs), .vsync(vs), .visible(vis));

    reg wr_en = 0, frame_commit = 0;
    reg [14:0] wr_addr = 0; reg [11:0] wr_pixel = 0;
    wire [3:0] R, G, B; wire HS, VS;
    frame_buffer_rx dut (.clk_sys(clk_sys), .rst_sys(rst_sys), .wr_en(wr_en), .wr_addr(wr_addr), .wr_pixel(wr_pixel),
        .frame_commit(frame_commit), .link_up(1'b1), .clk_pix(clk_pix), .rst_pix(rst_pix),
        .h(h), .v(v), .hsync(hs), .vsync(vs), .visible(vis), .test_mode(1'b0),
        .VGA_R(R), .VGA_G(G), .VGA_B(B), .VGA_HS(HS), .VGA_VS(VS));

    // Screen position of the pixel leaving the pins (3-clock pipeline)
    reg [9:0] hq [0:2]; reg [9:0] vq [0:2];
    always @(posedge clk_pix) begin hq[0] <= h; vq[0] <= v; hq[1] <= hq[0]; vq[1] <= vq[0]; hq[2] <= hq[1]; vq[2] <= vq[1]; end
    wire [9:0] hp = hq[2], vp = vq[2];

    integer errors = 0, seed = 11;
    integer pictures = 0, last_shown = 0, distinct = 0;
    reg [11:0] first_col; reg mixed = 0;
    always @(posedge clk_pix) if (!rst_pix && vp < 480 && hp < 640) begin
        if (hp == 0 && vp == 0) begin mixed = 0; first_col = {R,G,B}; end
        else if ({R,G,B} !== first_col) mixed = 1;
        if (hp == 639 && vp == 479) begin
            pictures = pictures + 1;
            if (mixed) begin
                errors = errors + 1;
                if (errors < 10) $display("  ERROR: torn or half-written picture %0d (starts with %h) at %0t", pictures, first_col, $time);
            end else if (first_col != 0) begin
                if (first_col < last_shown) begin
                    errors = errors + 1;
                    $display("  ERROR: frame %0d shown after frame %0d", first_col, last_shown);
                end
                if (first_col != last_shown) distinct = distinct + 1;
                last_shown = first_col;
            end
        end
    end

    // Write one solid-colour frame, with up to `gap` idle clocks between pixels
    task write_frame(input [11:0] col, input integer gap);
        integer a, g;
        begin
        for (a = 0; a < 19200; a = a + 1) begin
            @(posedge clk_sys); wr_en <= 1; wr_addr <= a; wr_pixel <= col;
            if (gap > 0) begin
                g = {$random(seed)} % (gap + 1);
                if (g > 0) begin @(posedge clk_sys); wr_en <= 0; repeat (g - 1) @(posedge clk_sys); end
            end
        end
        @(posedge clk_sys); wr_en <= 0;
        end
    endtask
    task commit; begin @(posedge clk_sys); frame_commit <= 1; @(posedge clk_sys); frame_commit <= 0; end endtask

    integer k, gap, shown_before, slow_start;
    initial begin
        #100 arst_n = 1;
        // Phase A: 40 frames, random speed each (gap 0 = 0.4 ms per frame, 60 = 12 ms average)
        for (k = 1; k <= 40; k = k + 1) begin
            case ({$random(seed)} % 4)
                0: gap = 0;
                1: gap = 4;
                2: gap = 20;
                default: gap = 60;
            endcase
            write_frame(k, gap);
            commit;
        end
        repeat (2) begin wait (v == 490); wait (v != 490); end
        if (last_shown != 40) begin errors = errors + 1; $display("  ERROR: last frame (40) not on screen 2 refreshes later (showing %0d)", last_shown); end
        $display("  phase A: 40 frames at random speeds, %0d different frames shown in order, %0d pictures", distinct, pictures);
        // Phase B: 20 frames slower than the screen (about 25 ms each): none may be skipped
        shown_before = distinct;
        for (k = 41; k <= 60; k = k + 1) begin
            write_frame(k, 100);
            commit;
        end
        repeat (2) begin wait (v == 490); wait (v != 490); end
        if (distinct - shown_before != 20) begin
            errors = errors + 1; $display("  ERROR: phase B showed %0d of 20 slow frames", distinct - shown_before);
        end
        if (last_shown != 60) begin errors = errors + 1; $display("  ERROR: last frame (60) not on screen (showing %0d)", last_shown); end
        $display("  phase B: 20 slow frames, %0d shown", distinct - shown_before);
        $display("tb_fb_stress: 60 frames, %0d pictures checked, errors=%0d -> %s", pictures, errors, errors ? "FAIL" : "PASS");
        $finish;
    end
endmodule
