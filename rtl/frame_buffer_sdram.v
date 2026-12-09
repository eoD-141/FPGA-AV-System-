// ============================================================================
// frame_buffer_sdram.v  --  SDRAM mode of the receiver's frame buffer
//                           (Adham and Andrew, Wave 5 row 21).
//
// Same job and same ports as frame_buffer_rx.v (three frames, 160 x 120
// scaled 4x to 640 x 480, same 3-clock display pipeline), but the three
// frames live in the 64 MB SDRAM through sdram_frame_store instead of in
// M9K blocks. Selected in top.v with SDRAM_MODE = 1.
//
// Buffer roles: exactly the rules of frame_buffer_rx (FILL / READY / SHOW in
// clk_sys; clk_pix asks for a new picture at v = 480 with a toggle; the new
// SHOW number comes back with hold-and-toggle). The one difference: clk_pix
// applies the new SHOW at the start of line v = 522 (still vertical blanking)
// instead of at the end of line 524, because line 0 of the picture has to be
// fetched from the SDRAM before v = 0.
//
// Writes (clk_sys): every pixel from udp_ip_rx goes into sdram_frame_store's
//   write FIFO with wr_buf = FILL. udp_ip_rx cannot wait, so a pixel that
//   finds the FIFO full is dropped and counted on wr_overflow (one-clock
//   pulse). With WR_FIFO_BITS = 8 (256 words) this does not happen: a line
//   brings 160 pixels every 278 us, and the SDRAM takes them in about 24 us.
//
// Reads: a two-line buffer (dpram_2clk, 512 x 12, written in clk_sys, read in
//   clk_pix). Source line y is shown on VGA lines 4y .. 4y+3 from half y[0].
//   At the start of VGA line 4y (y = 0 .. 118) clk_pix asks for line y + 1;
//   at the start of line 522 it asks for line 0 of the new SHOW buffer. The
//   request (line, buffer) is a toggle through sync_2ff with its data held
//   for at least 3 VGA lines (pattern 4 of cdc_and_fifo_usage.md). Fetching a
//   line takes about 24 us; it is needed 96 us (line 0) or 128 us later.
//
// Start-up: sdram_ctrl needs 250 us to initialise the chip, while lines may
//   already be arriving. Until its init_done arrives (sync_2ff) pixels and
//   commits are ignored, and the first frame_commit after it is ignored too,
//   because that frame was partly written before the SDRAM was ready.
//
// Ordering: frame_commit can happen while the last pixels of that frame are
//   still in the write FIFO (at most 256 words, about 40 us). The earliest a
//   committed frame is read is line 522 after the next v = 480 request,
//   about 1.3 ms later, so every pixel is in the SDRAM by then.
// ============================================================================
module frame_buffer_sdram #(
    parameter WR_FIFO_BITS = 8
) (
    // ---- Write side (clk_sys) ----
    input  wire        clk_sys,
    input  wire        rst_sys,
    input  wire        wr_en,
    input  wire [14:0] wr_addr,
    input  wire [11:0] wr_pixel,
    input  wire        frame_commit,
    input  wire        link_up,
    input  wire        sdram_ready,         // sdram_ctrl's init_done (clk_sdram): synchronized here
    output reg         wr_overflow = 1'b0,

    // ---- SDRAM side (clk_sdram): Avalon-MM master to sdram_ctrl ----
    input  wire        clk_sdram,
    input  wire        rst_sdram,
    output wire [24:0] avm_address,
    output wire        avm_write,
    output wire [15:0] avm_writedata,
    output wire [1:0]  avm_byteenable,
    output wire        avm_read,
    input  wire [15:0] avm_readdata,
    input  wire        avm_readdatavalid,
    input  wire        avm_waitrequest,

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
    localparam [9:0]  V_LINE0_REQ = VGA_V_TOTAL - 3;    // 522

    // ------------------------------------------------------------------------
    // clk_sys: buffer roles (same rules as frame_buffer_rx)
    // ------------------------------------------------------------------------
    reg [1:0] fill = 2'd0, ready = 2'd1, show = 2'd2;
    reg       ready_v  = 1'b0;
    reg [1:0] show_pub = 2'd2;
    reg       show_tog = 1'b0;

    wire flip_tog_s;
    reg  flip_tog_d = 1'b0;
    wire flip_req = flip_tog_s ^ flip_tog_d;

    wire sdram_ready_s;
    sync_2ff #(.RESET_VAL(1'b0)) u_sync_rdy (.clk(clk_sys), .rst(rst_sys), .d(sdram_ready), .q(sdram_ready_s));
    reg  skip_commit = 1'b1;                 // First frame after start-up is incomplete
    wire wr_ok     = wr_en && sdram_ready_s;
    wire commit_ok = frame_commit && sdram_ready_s && !skip_commit;

    reg [1:0] f_n, r_n, s_n;
    reg       rv_n;
    always @(posedge clk_sys) begin
        if (rst_sys) begin
            fill <= 2'd0; ready <= 2'd1; show <= 2'd2; ready_v <= 1'b0;
            show_pub <= 2'd2; show_tog <= 1'b0; flip_tog_d <= 1'b0; skip_commit <= 1'b1;
        end else begin
            flip_tog_d <= flip_tog_s;
            if (frame_commit && sdram_ready_s) skip_commit <= 1'b0;
            f_n = fill; r_n = ready; s_n = show; rv_n = ready_v;
            if (flip_req && rv_n) begin            // vertical blanking: READY -> SHOW
                s_n  = r_n;
                rv_n = 1'b0;
            end
            if (commit_ok) begin                   // FILL -> READY
                if (rv_n) begin                    // drop the older READY frame, reuse its buffer
                    r_n = f_n; f_n = ready;
                end else begin
                    r_n = f_n; f_n = 2'd3 - f_n - s_n;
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

    // ------------------------------------------------------------------------
    // SDRAM frame store
    // ------------------------------------------------------------------------
    wire        st_wr_ready;
    reg         st_line_req = 1'b0;
    reg  [1:0]  st_line_buf = 2'd0;
    reg  [6:0]  st_line_num = 7'd0;
    wire [11:0] st_pixel;
    wire        st_pixel_valid, st_line_done;

    sdram_frame_store #(.WR_FIFO_BITS(WR_FIFO_BITS)) u_store (
        .clk_sys(clk_sys), .rst_sys(rst_sys), .clk_sdram(clk_sdram), .rst_sdram(rst_sdram),
        .wr_en(wr_ok), .wr_buf(fill), .wr_addr(wr_addr), .wr_pixel(wr_pixel), .wr_ready(st_wr_ready),
        .line_req(st_line_req), .line_buf(st_line_buf), .line_num(st_line_num),
        .line_pixel(st_pixel), .line_pixel_valid(st_pixel_valid), .line_done(st_line_done),
        .avm_address(avm_address), .avm_write(avm_write), .avm_writedata(avm_writedata),
        .avm_byteenable(avm_byteenable), .avm_read(avm_read), .avm_readdata(avm_readdata),
        .avm_readdatavalid(avm_readdatavalid), .avm_waitrequest(avm_waitrequest));

    always @(posedge clk_sys) wr_overflow <= wr_ok && !st_wr_ready && !rst_sys;

    // ------------------------------------------------------------------------
    // Line requests: clk_pix -> clk_sys (toggle, data held >= 3 VGA lines)
    // ------------------------------------------------------------------------
    reg       lr_tog  = 1'b0;                // clk_pix
    reg [6:0] lr_line = 7'd0;                // clk_pix, held
    reg [1:0] lr_buf  = 2'd2;                // clk_pix, held
    wire      lr_tog_s;
    reg       lr_tog_d = 1'b0;
    sync_2ff #(.RESET_VAL(1'b0)) u_sync_lr (.clk(clk_sys), .rst(rst_sys), .d(lr_tog), .q(lr_tog_s));

    // Line buffer: half = line[0], word = {half, x}
    reg        lb_half = 1'b0;
    reg  [7:0] lb_x    = 8'd0;
    reg  [8:0] lb_rd_addr = 9'd0;
    wire [11:0] lb_q;
    dpram_2clk #(.WIDTH(12), .DEPTH(512), .AW(9)) u_lb (
        .wr_clk(clk_sys), .wr_en(st_pixel_valid), .wr_addr({lb_half, lb_x}), .wr_data(st_pixel),
        .rd_clk(clk_pix), .rd_addr(lb_rd_addr), .q(lb_q));

    always @(posedge clk_sys) begin
        st_line_req <= 1'b0;
        if (rst_sys) begin
            lr_tog_d <= 1'b0; lb_x <= 8'd0; lb_half <= 1'b0;
        end else begin
            lr_tog_d <= lr_tog_s;
            if (lr_tog_s != lr_tog_d) begin       // lr_line / lr_buf are stable by now
                st_line_req <= 1'b1;
                st_line_buf <= lr_buf;
                st_line_num <= lr_line;
                lb_half     <= lr_line[0];
                lb_x        <= 8'd0;
            end else if (st_pixel_valid) begin
                lb_x <= lb_x + 8'd1;
            end
        end
    end

    // ------------------------------------------------------------------------
    // clk_pix: picture request, SHOW update, line requests, display
    // ------------------------------------------------------------------------
    reg flip_tog = 1'b0;
    sync_2ff #(.RESET_VAL(1'b0)) u_sync_flip (.clk(clk_sys), .rst(rst_sys), .d(flip_tog), .q(flip_tog_s));

    wire show_tog_s, link_s, test_s;
    sync_2ff #(.RESET_VAL(1'b0)) u_sync_show (.clk(clk_pix), .rst(rst_pix), .d(show_tog),  .q(show_tog_s));
    sync_2ff #(.RESET_VAL(1'b0)) u_sync_link (.clk(clk_pix), .rst(rst_pix), .d(link_up),   .q(link_s));
    sync_2ff #(.RESET_VAL(1'b0)) u_sync_test (.clk(clk_pix), .rst(rst_pix), .d(test_mode), .q(test_s));

    reg       show_tog_d = 1'b0;
    reg [1:0] show_next  = 2'd2;
    reg [1:0] show_pix   = 2'd2;

    wire [7:0] y_now = v[9:2];               // source line shown on this VGA line

    reg [2:0] hs_d = 3'b111, vs_d = 3'b111, vis_d = 3'b000;
    reg [9:0] h1 = 10'd0, v1 = 10'd0, h2 = 10'd0, v2 = 10'd0;

    always @(posedge clk_pix) begin
        if (rst_pix) begin
            flip_tog   <= 1'b0;
            show_tog_d <= 1'b0;
            show_next  <= 2'd2;
            show_pix   <= 2'd2;
            lr_tog     <= 1'b0;
        end else begin
            if (h == 10'd0 && v == VGA_V_VISIBLE) flip_tog <= ~flip_tog;    // ask for a new picture
            show_tog_d <= show_tog_s;
            if (show_tog_s != show_tog_d) show_next <= show_pub;
            if (h == 10'd0 && v == V_LINE0_REQ) begin                         // new SHOW, fetch line 0
                show_pix <= show_next;
                lr_buf   <= show_next;
                lr_line  <= 7'd0;
                lr_tog   <= ~lr_tog;
            end else if (h == 10'd0 && v < VGA_V_VISIBLE && v[1:0] == 2'b00 &&
                         y_now < V_LINES - 1) begin                           // fetch line y + 1
                lr_buf   <= show_pix;
                lr_line  <= y_now[6:0] + 7'd1;
                lr_tog   <= ~lr_tog;
            end
        end

        // Stage 1: address in the line buffer
        lb_rd_addr <= {y_now[0], h[9:2]};
        h1 <= h; v1 <= v;
        // Stage 2: RAM read
        h2 <= h1; v2 <= v1;
        hs_d  <= {hs_d[1:0], hsync};
        vs_d  <= {vs_d[1:0], vsync};
        vis_d <= {vis_d[1:0], visible};
        // Stage 3: colour
        VGA_HS <= hs_d[1];
        VGA_VS <= vs_d[1];
        if (!vis_d[1])        {VGA_R, VGA_G, VGA_B} <= 12'h000;
        else if (test_s)      {VGA_R, VGA_G, VGA_B} <= {h2[7:4], v2[7:4], 4'h0};
        else if (!link_s)     {VGA_R, VGA_G, VGA_B} <= DARK_BLUE;
        else                  {VGA_R, VGA_G, VGA_B} <= lb_q;
    end
endmodule
