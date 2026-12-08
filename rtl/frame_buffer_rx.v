// ============================================================================
// frame_buffer_rx.v  --  Stores three frames, scales 160 x 120 up to 640 x 480
//                        and drives the VGA pins (Adham, Wave 1 row 6).
//
// RAMs: three dpram_2clk, 19 200 x 12 bits, written on clk_sys (the buffer in
// the FILL role), read on clk_pix (the buffer in the SHOW role).
// Read address = (v >> 2) * 160 + (h >> 2), with *160 = (<< 7) + (<< 5).
//
// Buffer roles (all decided in clk_sys, so the writer never waits):
//   frame_commit : FILL becomes READY; the old READY (if there is one) or the
//                  free buffer becomes FILL.
//   v = 480      : clk_pix asks, with a toggle through sync_2ff, for the next
//                  picture. If a READY exists, it becomes SHOW in clk_sys.
//                  The new SHOW number goes back to clk_pix with the
//                  hold-and-toggle pattern (cdc_and_fifo_usage.md, 4) and is
//                  applied when v returns to 0.
//   The buffer that was SHOW until then can be chosen as FILL only after this
//   exchange, which happens during vertical blanking (45 lines = 1.4 ms, the
//   exchange takes well under 1 us), so a buffer is never on screen while it
//   is being written.
//
// Display pipeline (clk_pix), 3 clocks: address -> RAM -> colour. hsync, vsync
// and visible are delayed by the same 3 clocks. Colour = 0 when not visible.
//   link_up = 0 (through sync_2ff): dark blue.
//   test_mode = 1 (SW7, through sync_2ff): R = h[7:4], G = v[7:4] pattern.
// ============================================================================
module frame_buffer_rx (
    // ---- Write side (clk_sys) ----
    input  wire        clk_sys,
    input  wire        rst_sys,
    input  wire        wr_en,
    input  wire [14:0] wr_addr,
    input  wire [11:0] wr_pixel,
    input  wire        frame_commit,
    input  wire        link_up,

    // ---- Display side (clk_pix) ----
    input  wire        clk_pix,
    input  wire        rst_pix,
    input  wire [9:0]  h,
    input  wire [9:0]  v,
    input  wire        hsync,
    input  wire        vsync,
    input  wire        visible,
    input  wire        test_mode,           // SW7 (asynchronous: synchronized here)

    output reg  [3:0]  VGA_R = 4'd0,
    output reg  [3:0]  VGA_G = 4'd0,
    output reg  [3:0]  VGA_B = 4'd0,
    output reg         VGA_HS = 1'b1,
    output reg         VGA_VS = 1'b1
);
    `include "project_params.vh"

    localparam [11:0] DARK_BLUE = 12'h004;

    // ------------------------------------------------------------------------
    // clk_sys: buffer roles
    // ------------------------------------------------------------------------
    reg [1:0] fill = 2'd0, ready = 2'd1, show = 2'd2;
    reg       ready_v  = 1'b0;               // A finished frame is waiting in READY
    reg [1:0] show_pub = 2'd2;               // SHOW number published to clk_pix (held)
    reg       show_tog = 1'b0;               // Flips when show_pub changed

    wire flip_tog_s;                         // clk_pix's request, synchronized
    reg  flip_tog_d = 1'b0;
    wire flip_req = flip_tog_s ^ flip_tog_d;

    reg [1:0] f_n, r_n, s_n;
    reg       rv_n;
    always @(posedge clk_sys) begin
        if (rst_sys) begin
            fill <= 2'd0; ready <= 2'd1; show <= 2'd2; ready_v <= 1'b0;
            show_pub <= 2'd2; show_tog <= 1'b0; flip_tog_d <= 1'b0;
        end else begin
            flip_tog_d <= flip_tog_s;
            f_n = fill; r_n = ready; s_n = show; rv_n = ready_v;
            if (flip_req && rv_n) begin            // vertical blanking: READY -> SHOW
                s_n  = r_n;
                rv_n = 1'b0;
            end
            if (frame_commit) begin                // FILL -> READY
                if (rv_n) begin                    // drop the older READY frame, reuse its buffer
                    r_n = f_n; f_n = ready;
                    if (s_n == ready) f_n = 2'd3 - fill - s_n;   // (cannot happen; safety)
                end else begin
                    r_n = f_n; f_n = 2'd3 - f_n - s_n;            // the free buffer
                end
                rv_n = 1'b1;
            end
            fill <= f_n; ready <= r_n; show <= s_n; ready_v <= rv_n;
            if (s_n != show) begin
                show_pub <= s_n;
                show_tog <= ~show_tog;
            end
        end
    end

    // ---- RAMs ----
    reg  [14:0] rd_addr = 15'd0;
    wire [11:0] q0, q1, q2;
    dpram_2clk u_ram0 (.wr_clk(clk_sys), .wr_en(wr_en && fill == 2'd0), .wr_addr(wr_addr), .wr_data(wr_pixel),
                       .rd_clk(clk_pix), .rd_addr(rd_addr), .q(q0));
    dpram_2clk u_ram1 (.wr_clk(clk_sys), .wr_en(wr_en && fill == 2'd1), .wr_addr(wr_addr), .wr_data(wr_pixel),
                       .rd_clk(clk_pix), .rd_addr(rd_addr), .q(q1));
    dpram_2clk u_ram2 (.wr_clk(clk_sys), .wr_en(wr_en && fill == 2'd2), .wr_addr(wr_addr), .wr_data(wr_pixel),
                       .rd_clk(clk_pix), .rd_addr(rd_addr), .q(q2));

    // ------------------------------------------------------------------------
    // clk_pix: request, apply, display
    // ------------------------------------------------------------------------
    reg flip_tog = 1'b0;
    sync_2ff #(.RESET_VAL(1'b0)) u_sync_flip (.clk(clk_sys), .rst(rst_sys), .d(flip_tog), .q(flip_tog_s));

    wire show_tog_s, link_s, test_s;
    sync_2ff #(.RESET_VAL(1'b0)) u_sync_show (.clk(clk_pix), .rst(rst_pix), .d(show_tog),  .q(show_tog_s));
    sync_2ff #(.RESET_VAL(1'b0)) u_sync_link (.clk(clk_pix), .rst(rst_pix), .d(link_up),   .q(link_s));
    sync_2ff #(.RESET_VAL(1'b0)) u_sync_test (.clk(clk_pix), .rst(rst_pix), .d(test_mode), .q(test_s));

    reg       show_tog_d = 1'b0;
    reg [1:0] show_next  = 2'd2;             // Arrived from clk_sys, waiting for v = 0
    reg [1:0] show_pix   = 2'd2;             // Buffer on screen now

    wire end_of_frame = (h == VGA_H_TOTAL - 1) && (v == VGA_V_TOTAL - 1);

    // Pipeline registers
    reg [2:0] hs_d = 3'b111, vs_d = 3'b111, vis_d = 3'b000;
    reg [9:0] h1 = 10'd0, v1 = 10'd0, h2 = 10'd0, v2 = 10'd0;
    wire [14:0] vline = {7'd0, v[9:2]};

    always @(posedge clk_pix) begin
        if (rst_pix) begin
            flip_tog   <= 1'b0;
            show_tog_d <= 1'b0;
            show_next  <= 2'd2;
            show_pix   <= 2'd2;
        end else begin
            if (h == 10'd0 && v == VGA_V_VISIBLE) flip_tog <= ~flip_tog;   // ask for a new picture
            show_tog_d <= show_tog_s;
            if (show_tog_s != show_tog_d) show_next <= show_pub;             // held stable in clk_sys
            if (end_of_frame) show_pix <= show_next;                          // apply at v = 0
        end

        // Stage 1: address
        rd_addr <= (vline << 7) + (vline << 5) + {7'd0, h[9:2]};
        h1 <= h; v1 <= v;
        // Stage 2: RAM read (inside dpram_2clk)
        h2 <= h1; v2 <= v1;
        // Delays for the sync signals
        hs_d  <= {hs_d[1:0], hsync};
        vs_d  <= {vs_d[1:0], vsync};
        vis_d <= {vis_d[1:0], visible};
        // Stage 3: colour
        VGA_HS <= hs_d[1];
        VGA_VS <= vs_d[1];
        if (!vis_d[1]) begin
            {VGA_R, VGA_G, VGA_B} <= 12'h000;
        end else if (test_s) begin
            {VGA_R, VGA_G, VGA_B} <= {h2[7:4], v2[7:4], 4'h0};
        end else if (!link_s) begin
            {VGA_R, VGA_G, VGA_B} <= DARK_BLUE;
        end else begin
            case (show_pix)
                2'd0:    {VGA_R, VGA_G, VGA_B} <= q0;
                2'd1:    {VGA_R, VGA_G, VGA_B} <= q1;
                default: {VGA_R, VGA_G, VGA_B} <= q2;
            endcase
        end
    end
endmodule
