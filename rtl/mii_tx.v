// ============================================================================
// mii_tx.v  --  Sends finished frames on the cable as 4-bit nibbles at 25 MHz,
//               with a forwarded clock (Zeyad, Wave 2 row 9; handbook 8.8).
//
// 1. Bytes from error_injector (clk_sys) enter a 512 x 10 DCFIFO as
//    {eop, sop, byte}. in_ready = !wrfull.
// 2. Cut-through: a frame starts as soon as its first byte (sop) is in the
//    FIFO. Every sop written flips a toggle, which crosses to clk_eth_tx
//    through sync_2ff (cdc_and_fifo_usage.md, pattern 3) and adds 1 to
//    "frames waiting". This is safe because the writer is much faster than
//    the cable: udp_ip_tx and mac_tx give one byte per clk_sys (50 MB/s) with
//    no pauses inside a frame, and the cable takes one byte every 80 ns
//    (12.5 MB/s). Until 17 Dec 2026 a frame waited for its eop (store and
//    forward), which added about 6 us to every line (docs/DESIGN_RATIONALE.md,
//    ADR 6). In simulation, a byte that is missing mid-frame stops the run
//    with a FAIL line.
// 3. Each byte: low nibble on one clk_eth_tx cycle, high nibble on the next,
//    eth_tx_en = 1. After the last byte: eth_tx_en = 0, data = 0 for
//    IFG_NIBBLES (24) cycles.
// 4. eth_tx_clk leaves through a DDR output register (ddr_clk_out), so it rises
//    together with the data. The receiver samples on the falling edge, half a
//    period (20 ns) after the data changed.
// tx_active (clk_sys) = 1 while a frame or its gap is on the cable.
// ============================================================================
module mii_tx (
    input  wire       clk_sys,
    input  wire       rst,                    // reset_sync on clk_sys
    input  wire       clk_eth_tx,             // PLL c0, 25 MHz
    input  wire       rst_tx,                 // reset_sync on clk_eth_tx

    // ---- From error_injector (clk_sys) ----
    input  wire [7:0] in_data,
    input  wire       in_valid,
    input  wire       in_sop,
    input  wire       in_eop,
    output wire       in_ready,

    // ---- Cable (GPIO[0], GPIO[1], GPIO[5:2]) ----
    output wire       eth_tx_clk,
    output reg        eth_tx_en = 1'b0,
    output reg  [3:0] eth_txd   = 4'd0,

    output wire       tx_active               // clk_sys domain
);
    `include "project_params.vh"

    // ---------------- Write side (clk_sys) ----------------
    wire       wrfull;
    wire       wr = in_valid && !wrfull;
    assign in_ready = !wrfull;

    reg sop_tog = 1'b0;                       // Flips once per frame started in the FIFO
    always @(posedge clk_sys) begin
        if (rst)               sop_tog <= 1'b0;
        else if (wr && in_sop) sop_tog <= ~sop_tog;
    end

    // ---------------- FIFO ----------------
    wire [9:0] q;
    wire       rdempty;
    reg        rdreq;
    tx_dcfifo u_fifo (
        .wrclk (clk_sys),    .wrrst (rst),    .wrreq (wr),    .data ({in_eop, in_sop, in_data}),
        .wrfull (wrfull),
        .rdclk (clk_eth_tx), .rdrst (rst_tx), .rdreq (rdreq), .q (q), .rdempty (rdempty)
    );

    // ---------------- Read side (clk_eth_tx) ----------------
    wire sop_tog_s;
    sync_2ff #(.RESET_VAL(1'b0)) u_sync_sop (.clk(clk_eth_tx), .rst(rst_tx), .d(sop_tog), .q(sop_tog_s));
    reg  sop_tog_d = 1'b0;
    wire frame_in = sop_tog_s ^ sop_tog_d;    // One pulse per frame whose first byte is stored

    localparam S_IDLE = 2'd0, S_LOW = 2'd1, S_HIGH = 2'd2, S_GAP = 2'd3;
    reg [1:0] state  = S_IDLE;
    reg [4:0] waiting = 5'd0;                 // Frames begun in the FIFO, not yet started on the cable
    reg [5:0] gap    = 6'd0;
    reg       active = 1'b0;                  // Registered copy of (state != S_IDLE) for tx_active
    wire      start  = (state == S_IDLE) && (waiting != 5'd0) && !rdempty;

    always @(*) rdreq = (state == S_HIGH) && !rdempty;   // Pop after the high nibble

    always @(posedge clk_eth_tx) begin
        if (rst_tx) begin
            state     <= S_IDLE;
            waiting   <= 5'd0;
            sop_tog_d <= 1'b0;
            eth_tx_en <= 1'b0;
            eth_txd   <= 4'd0;
            active    <= 1'b0;
        end else begin
            sop_tog_d <= sop_tog_s;
            active    <= (state != S_IDLE) || start;
            waiting   <= waiting + {4'd0, frame_in} - {4'd0, start};

            case (state)
                S_IDLE: begin
                    eth_tx_en <= 1'b0;
                    eth_txd   <= 4'd0;
                    if (start) state <= S_LOW;
                end
                S_LOW: begin                      // Low nibble of the byte at the FIFO head
                    eth_tx_en <= 1'b1;
                    eth_txd   <= q[3:0];
                    state     <= S_HIGH;
                end
                S_HIGH: begin                     // High nibble, then pop
                    eth_tx_en <= 1'b1;
                    eth_txd   <= q[7:4];
                    if (q[9]) begin
                        gap   <= IFG_NIBBLES[5:0];
                        state <= S_GAP;
                    end else begin
                        state <= S_LOW;
                    end
                end
                S_GAP: begin
                    eth_tx_en <= 1'b0;
                    eth_txd   <= 4'd0;
                    gap       <= gap - 6'd1;
                    if (gap == 6'd1) state <= S_IDLE;
                end
            endcase
        end
    end

`ifdef SIMULATION
    // Cut-through check: the byte at the FIFO head must be there whenever a
    // nibble of it is sent.
    always @(posedge clk_eth_tx)
        if (!rst_tx && (state == S_LOW || state == S_HIGH) && rdempty) begin
            $display("FAIL: mii_tx underrun (FIFO empty in the middle of a frame) at %0t", $time);
            $finish;
        end
`endif

    ddr_clk_out u_clk_out (.clk(clk_eth_tx), .pad(eth_tx_clk));

    // tx_active back to clk_sys: a level that lasts a whole frame, so sync_2ff.
    sync_2ff #(.RESET_VAL(1'b0)) u_sync_act (.clk(clk_sys), .rst(rst), .d(active), .q(tx_active));
endmodule
