// ============================================================================
// sdram_frame_store.v  --  Optional frame storage in the 64 MB SDRAM
//                          (Andrew, Wave 3 row 16; used in Wave 5 row 21).
//
// The SDRAM itself is driven by rtl/sdram_ctrl.v (clocked by clk_sdram,
// Avalon-MM slave; Quartus 25.1 no longer has Intel's SDRAM Controller IP);
// this module is the Avalon-MM master in front of it. One pixel per 16-bit word,
// word address = {buffer[1:0], line*160 + x}.
//
// Write port (clk_sys): wr_en, wr_buf, wr_addr, wr_pixel; wr_ready = 0 means
//   "hold the write" (64-word async_fifo to clk_sdram is full).
// Read port (clk_sys): a one-clock line_req with line_buf and line_num (held
//   until line_done) returns the 160 pixels of that line in order on
//   line_pixel / line_pixel_valid, then a one-clock line_done.
//
// Clock crossings (cdc_and_fifo_usage.md): writes and read data through
// async_fifo; the request is a toggle through sync_2ff with its line_buf and
// line_num held stable (pattern 4). Reads are issued at most one every
// READ_GAP clk_sdram cycles (25 M words/s at 100 MHz), slower than clk_sys
// empties the read FIFO (one word per clock), so that FIFO never overflows.
// Writes use every other Avalon slot. A line takes 160 x 4 = 640 clk_sdram
// cycles (6.4 us), far less than the 4 VGA lines (128 us) it is shown on.
// ============================================================================
module sdram_frame_store #(
    parameter READ_GAP     = 4,
    parameter WR_FIFO_BITS = 6          // Write FIFO depth = 2^WR_FIFO_BITS words
) (
    input  wire        clk_sys,
    input  wire        rst_sys,
    input  wire        clk_sdram,
    input  wire        rst_sdram,

    // ---- Write port (clk_sys) ----
    input  wire        wr_en,
    input  wire [1:0]  wr_buf,
    input  wire [14:0] wr_addr,
    input  wire [11:0] wr_pixel,
    output wire        wr_ready,

    // ---- Read port (clk_sys) ----
    input  wire        line_req,
    input  wire [1:0]  line_buf,
    input  wire [6:0]  line_num,
    output wire [11:0] line_pixel,
    output wire        line_pixel_valid,
    output reg         line_done = 1'b0,

    // ---- Avalon-MM master to the SDRAM controller (clk_sdram) ----
    output reg  [24:0] avm_address    = 25'd0,
    output reg         avm_write      = 1'b0,
    output reg  [15:0] avm_writedata  = 16'd0,
    output wire [1:0]  avm_byteenable,
    output reg         avm_read       = 1'b0,
    input  wire [15:0] avm_readdata,
    input  wire        avm_readdatavalid,
    input  wire        avm_waitrequest
);
    `include "project_params.vh"

    assign avm_byteenable = 2'b11;

    // ---------------- Write FIFO: clk_sys -> clk_sdram ----------------
    wire        wf_full, wf_empty;
    wire [28:0] wf_q;                         // {buf, addr, pixel}
    reg         wf_pop;
    assign wr_ready = !wf_full;
    async_fifo #(.WIDTH(29), .ADDR_BITS(WR_FIFO_BITS)) u_wf (
        .wr_clk(clk_sys), .wr_rst(rst_sys), .wr_en(wr_en && !wf_full), .wr_data({wr_buf, wr_addr, wr_pixel}),
        .full(wf_full), .overflow(),
        .rd_clk(clk_sdram), .rd_rst(rst_sdram), .rd_en(wf_pop), .rd_data(wf_q), .empty(wf_empty));

    // ---------------- Read request: clk_sys -> clk_sdram ----------------
    reg       req_tog = 1'b0;
    reg [1:0] req_buf = 2'd0;
    reg [6:0] req_line = 7'd0;
    always @(posedge clk_sys) begin
        if (rst_sys) req_tog <= 1'b0;
        else if (line_req) begin
            req_tog  <= ~req_tog;
            req_buf  <= line_buf;
            req_line <= line_num;
        end
    end
    wire req_tog_s;
    sync_2ff #(.RESET_VAL(1'b0)) u_sync_req (.clk(clk_sdram), .rst(rst_sdram), .d(req_tog), .q(req_tog_s));

    // ---------------- Avalon side (clk_sdram) ----------------
    reg        req_tog_d = 1'b0;
    reg        rd_active = 1'b0;
    reg [16:0] rd_word   = 17'd0;             // {buf, line*160 + x} of the next read
    reg [7:0]  rd_left   = 8'd0;              // Reads still to issue
    reg [3:0]  gap       = 4'd0;

    always @(*) wf_pop = avm_write && !avm_waitrequest;

    always @(posedge clk_sdram) begin
        if (rst_sdram) begin
            req_tog_d <= 1'b0; rd_active <= 1'b0; avm_read <= 1'b0; avm_write <= 1'b0; gap <= 4'd0;
        end else begin
            req_tog_d <= req_tog_s;
            if (gap != 4'd0) gap <= gap - 4'd1;
            if (req_tog_s != req_tog_d) begin     // req_buf/req_line are stable by now
                rd_active <= 1'b1;
                rd_left   <= H_PIXELS[7:0];
                rd_word   <= {req_buf, ({8'd0, req_line} << 7) + ({8'd0, req_line} << 5)};
            end

            if ((avm_read || avm_write) && avm_waitrequest) begin
                // Hold the command until the controller takes it
            end else begin
                avm_read  <= 1'b0;
                avm_write <= 1'b0;
                if (rd_active && gap == 4'd0) begin
                    avm_read    <= 1'b1;
                    avm_address <= {8'd0, rd_word};
                    rd_word     <= rd_word + 17'd1;
                    rd_left     <= rd_left - 8'd1;
                    if (rd_left == 8'd1) rd_active <= 1'b0;
                    gap         <= READ_GAP - 1;
                end else if (!wf_empty && !avm_write) begin
                    avm_write     <= 1'b1;
                    avm_address   <= {8'd0, wf_q[28:12]};
                    avm_writedata <= {4'd0, wf_q[11:0]};
                end
            end
        end
    end

    // ---------------- Read data FIFO: clk_sdram -> clk_sys ----------------
    wire        rf_empty;
    wire [11:0] rf_q;
    async_fifo #(.WIDTH(12), .ADDR_BITS(6)) u_rf (
        .wr_clk(clk_sdram), .wr_rst(rst_sdram), .wr_en(avm_readdatavalid), .wr_data(avm_readdata[11:0]),
        .full(), .overflow(),
        .rd_clk(clk_sys), .rd_rst(rst_sys), .rd_en(!rf_empty), .rd_data(rf_q), .empty(rf_empty));

    assign line_pixel       = rf_q;
    assign line_pixel_valid = !rf_empty;

    reg [7:0] got = 8'd0;
    always @(posedge clk_sys) begin
        line_done <= 1'b0;
        if (rst_sys || line_req) got <= 8'd0;
        else if (!rf_empty) begin
            if (got == H_PIXELS - 1) begin got <= 8'd0; line_done <= 1'b1; end
            else got <= got + 8'd1;
        end
    end
endmodule
