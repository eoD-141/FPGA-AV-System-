// ============================================================================
// tb_frame_buffer_rx.v  --  vga_timing + frame_buffer_rx.
//   1. Four test frames (each one solid colour, written pixel by pixel on
//      clk_sys) are committed with frame_commit near vertical blanking
//      (v = 478..482) and in the middle of the picture. Every displayed
//      picture must be ONE colour (a buffer is never shown while it is being
//      written, and never torn), and the colours must appear in order 1,2,3,4.
//   2. link_up = 0 -> dark blue (004). 3. test_mode = 1 -> R = h[7:4], G = v[7:4].
//   4. The 4x scaling: frame 5 has a different colour on every 160x120 pixel;
//      screen pixel (h,v) must show source pixel (v>>2)*160 + (h>>2).
// ============================================================================
`timescale 1ns/1ps
module tb_frame_buffer_rx;
    reg clk_sys = 0; always #10    clk_sys = ~clk_sys;
    reg clk_pix = 0; always #19.97 clk_pix = ~clk_pix;
    reg arst_n = 0;
    wire rst_sys, rst_pix;
    reset_sync r0 (.clk(clk_sys), .arst_n(arst_n), .rst(rst_sys));
    reset_sync r1 (.clk(clk_pix), .arst_n(arst_n), .rst(rst_pix));

    wire [9:0] h, v; wire hs, vs, vis;
    vga_timing u_t (.clk_pix(clk_pix), .rst(rst_pix), .h(h), .v(v), .hsync(hs), .vsync(vs), .visible(vis));

    reg wr_en = 0, frame_commit = 0, link_up = 1, test_mode = 0;
    reg [14:0] wr_addr = 0; reg [11:0] wr_pixel = 0;
    wire [3:0] R, G, B; wire HS, VS;
    frame_buffer_rx dut (.clk_sys(clk_sys), .rst_sys(rst_sys), .wr_en(wr_en), .wr_addr(wr_addr), .wr_pixel(wr_pixel),
        .frame_commit(frame_commit), .link_up(link_up), .clk_pix(clk_pix), .rst_pix(rst_pix),
        .h(h), .v(v), .hsync(hs), .vsync(vs), .visible(vis), .test_mode(test_mode),
        .VGA_R(R), .VGA_G(G), .VGA_B(B), .VGA_HS(HS), .VGA_VS(VS));

    // ---- Screen position of the pixel leaving the pins (3-clock pipeline) ----
    reg [9:0] hq [0:2]; reg [9:0] vq [0:2];
    always @(posedge clk_pix) begin hq[0] <= h; vq[0] <= v; hq[1] <= hq[0]; vq[1] <= vq[0]; hq[2] <= hq[1]; vq[2] <= vq[1]; end
    wire [9:0] hp = hq[2], vp = vq[2];

    integer errors = 0, mode = 0;        // mode 0: solid-colour frames, 1: scaling check
    reg [11:0] first_col; reg mixed = 0, have = 0;
    integer seq [0:63]; integer nseq = 0, i;

    always @(posedge clk_pix) if (!rst_pix && vp < 480 && hp < 640) begin
        if (mode == 0 && !test_mode && link_up) begin   // solid-colour frames
            if (hp == 0 && vp == 0) begin mixed = 0; first_col = {R,G,B}; have = 1; end
            else if (have && {R,G,B} !== first_col) mixed = 1;
            if (hp == 639 && vp == 479 && have) begin
                if (mixed) begin errors = errors + 1; $display("ERROR: torn or half-written picture on screen at %0t", $time); end
                if (nseq == 0 || seq[nseq-1] != first_col) begin seq[nseq] = first_col; nseq = nseq + 1; end
            end
        end
        if (mode == 1 && {R,G,B} !== ((vp >> 2) * 160 + (hp >> 2)) % 4096) begin
            errors = errors + 1;
            if (errors < 8) $display("ERROR scaling: screen (%0d,%0d) shows %h", hp, vp, {R,G,B});
        end
        if (mode == 2 && {R,G,B} !== 12'h004) begin errors = errors + 1; if (errors < 8) $display("ERROR: link down but colour %h", {R,G,B}); end
        if (mode == 3 && {R,G,B} !== {hp[7:4], vp[7:4], 4'h0}) begin errors = errors + 1; if (errors < 8) $display("ERROR test pattern at (%0d,%0d)", hp, vp); end
    end

    task write_frame(input integer kind, input [11:0] col);
        integer a;
        for (a = 0; a < 19200; a = a + 1) begin
            @(posedge clk_sys); wr_en <= 1; wr_addr <= a; wr_pixel <= (kind == 0) ? col : a % 4096;
        end
    endtask
    task commit; begin @(posedge clk_sys); wr_en <= 0; frame_commit <= 1; @(posedge clk_sys); frame_commit <= 0; end endtask
    task wait_v(input integer vv); begin wait (v == vv); wait (v != vv); end endtask

    initial begin
        #100 arst_n = 1;
        // Frame 1 written slowly across the visible picture, committed at v = 479
        // (A commit replaces a READY frame that has not been shown yet, so each
        //  test frame waits until the previous one has reached the screen.)
        write_frame(0, 12'h100); wait_v(478); commit; wait_v(490); wait_v(490);
        write_frame(0, 12'h200); wait_v(480); commit; wait_v(490); wait_v(490);
        write_frame(0, 12'h300); wait_v(200); commit; wait_v(490); wait_v(490);   // mid-picture
        write_frame(0, 12'h400); wait_v(481); commit; wait_v(490); wait_v(490);
        repeat (2) wait_v(10);
        $write("  pictures shown in order:");
        for (i = 0; i < nseq; i = i + 1) $write(" %h", seq[i]);
        $display("");
        if (!(nseq >= 4 && seq[nseq-4] == 12'h100 && seq[nseq-3] == 12'h200 && seq[nseq-2] == 12'h300 && seq[nseq-1] == 12'h400)) begin
            errors = errors + 1; $display("ERROR: frames not shown in order 100 200 300 400");
        end
        // Scaling
        mode = 9;                                   // no checks while the next frame arrives
        write_frame(1, 0); commit; wait_v(5); wait_v(5); mode = 1; wait_v(479); mode = 0;
        $display("  4x scaling checked over one picture");
        link_up = 0; wait_v(5); mode = 2; wait_v(479); mode = 0; link_up = 1;
        $display("  link down -> dark blue checked");
        test_mode = 1; wait_v(5); mode = 3; wait_v(479); mode = 0; test_mode = 0;
        $display("  test pattern checked");
        $display("tb_frame_buffer_rx: errors=%0d -> %s", errors, errors ? "FAIL" : "PASS");
        $finish;
    end
endmodule
