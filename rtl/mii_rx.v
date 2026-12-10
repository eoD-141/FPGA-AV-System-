// ============================================================================
// mii_rx.v  --  MII receiver: captures 4-bit nibbles from the cable on the
//               forwarded link clock and delivers whole bytes in clk_sys.
//
// VERILOG SYNTAX PRIMER FOR THIS FILE:
//   - `always @(negedge eth_rx_clk)` : Reacts to the FALLING edge (1 -> 0) of
//       the link clock. We sample the cable here because the sender changes its
//       data on the RISING edge, so the falling edge is half a period (20 ns)
//       away from every change.
//   - `{d_q, low_nib}` : Concatenation. The second nibble of a byte (high) goes
//       on the left/MSB side, the first nibble (low) on the right/LSB side.
//   - `reg [9:0] wr_data;  // {last, first, byte}` : One 10-bit FIFO word packs
//       two flag bits on top of the 8 data bits, so the flags travel through the
//       clock crossing in the same word as their byte.
//   - `async_fifo #(.WIDTH(10), .ADDR_BITS(5)) u_fifo (...)` : Instantiates the
//       shared dual-clock FIFO with its parameters overridden by name.
//   - `x != y` : Inequality (1 if the two values differ).
//
// Why this circuit exists (Handbook Sections 3.9, 8.2 and 8.8):
//   The other board sends 4 data wires + ETH_TX_EN + its own 25 MHz clock. That
//   clock is NOT our clock: it drifts against clk_sys. mii_rx therefore works in
//   two clock domains:
//     1. Link domain (eth_rx_clk): sample the pins, join two nibbles into a byte
//        (LOW nibble arrives first), mark the first and last byte of the frame.
//     2. System domain (clk): bytes leave through async_fifo, which is the only
//        safe way to move a multi-bit value between unrelated clocks.
//   It also reports whether the link clock is running at all (link_clk_ok).
//
// Output timing (to mac_rx):
//   - out_valid = 1 for exactly one clk cycle per byte, about every 4 cycles
//     (12.5 Mbyte/s into a 50 MHz clock). There is no ready input: the FIFO is
//     emptied every cycle, so mac_rx must take every valid byte.
//   - out_first = 1 on the first byte after ETH_RX_DV rose (the first 0x55).
//   - out_last  = 1 on the last byte before ETH_RX_DV fell (the last FCS byte).
//
// Rule:
//   Do not add logic in the link domain that depends on clk_sys, and do not read
//   any link-domain register from clk_sys except through async_fifo or sync_2ff.
// ============================================================================
module mii_rx (
    // ---- Link side (eth_rx_clk domain: the clock forwarded by the other board) ----
    input  wire       eth_rx_clk,             // Forwarded 25 MHz link clock (GPIO[20])
    input  wire       eth_rx_dv,              // Data valid = the sender's ETH_TX_EN (GPIO[21])
    input  wire [3:0] eth_rxd,                // Data nibble, low nibble of each byte first (GPIO[25:22])
    input  wire       rst_link,               // Active-high reset from a reset_sync on eth_rx_clk

    // ---- System side (clk domain: clk_sys, 50 MHz) ----
    input  wire       clk,                    // System clock
    input  wire       rst,                    // Active-high reset from a reset_sync on clk
    output wire [7:0] out_byte,               // Received byte
    output wire       out_valid,              // 1 = out_byte/out_first/out_last are valid this cycle
    output wire       out_first,              // 1 = first byte of a frame (first preamble byte)
    output wire       out_last,               // 1 = last byte of a frame (last FCS byte)
    output wire       link_clk_ok,            // 1 = the forwarded link clock is running
    output wire       fifo_overflow           // Sticky: a byte was lost in the FIFO (should never happen)
);
    // ------------------------------------------------------------------------
    // 1. Capture the pins on the FALLING edge of the link clock.
    //    Power-up values matter in this file: the link clock may start long
    //    after our own reset has been released, and without them the FIFO would
    //    see unknown (X) values in simulation.
    // ------------------------------------------------------------------------
    reg       dv_q = 1'b0;                    // eth_rx_dv sampled on the falling edge
    reg [3:0] d_q  = 4'd0;                    // eth_rxd sampled on the falling edge

    always @(negedge eth_rx_clk) begin
        dv_q <= eth_rx_dv;
        d_q  <= eth_rxd;
    end

    // ------------------------------------------------------------------------
    // 2. Join nibbles into bytes on the RISING edge (half a period after capture).
    //    Each finished byte is HELD for one more byte time. Only when the next
    //    byte arrives (or RX_DV falls) do we know whether the held byte was the
    //    last one of the frame, so the "last" flag can travel with it.
    // ------------------------------------------------------------------------
    reg       dv_prev       = 1'b0;           // dv_q one link clock ago (detects rising/falling RX_DV)
    reg       have_low      = 1'b0;           // 1 = low_nib holds the first half of a byte
    reg       first_pending = 1'b0;           // 1 = the next completed byte is the first of the frame
    reg [3:0] low_nib       = 4'd0;           // Low nibble waiting for its high nibble
    reg [7:0] hold_byte     = 8'd0;           // Completed byte waiting to be written into the FIFO
    reg       hold_first    = 1'b0;           // "first" flag of hold_byte
    reg       hold_full     = 1'b0;           // 1 = hold_byte contains a byte
    reg       wr_en         = 1'b0;           // FIFO write strobe (one link clock)
    reg [9:0] wr_data       = 10'd0;          // FIFO word: {last, first, byte}
    reg       ovf_link      = 1'b0;           // Sticky overflow flag, link clock domain
    wire      fifo_full;                      // From async_fifo (link clock domain)

    always @(posedge eth_rx_clk) begin
        if (rst_link) begin
            dv_prev       <= 1'b0;
            have_low      <= 1'b0;
            first_pending <= 1'b0;
            hold_full     <= 1'b0;
            wr_en         <= 1'b0;
            ovf_link      <= 1'b0;
        end else begin
            wr_en   <= 1'b0;                  // Default: no write this cycle
            dv_prev <= dv_q;

            if (dv_q) begin
                if (!dv_prev || !have_low) begin
                    // A LOW nibble: always the first nibble after RX_DV rises.
                    low_nib  <= d_q;
                    have_low <= 1'b1;
                    if (!dv_prev) first_pending <= 1'b1;
                end else begin
                    // A HIGH nibble completes a byte.
                    have_low <= 1'b0;
                    if (hold_full) begin
                        // The byte held from before was not the last one: write it.
                        wr_data <= {1'b0, hold_first, hold_byte};
                        wr_en   <= 1'b1;
                    end
                    hold_byte     <= {d_q, low_nib};
                    hold_first    <= first_pending;
                    first_pending <= 1'b0;
                    hold_full     <= 1'b1;
                end
            end else begin
                // RX_DV is low. A stray half byte is dropped; mac_rx's FCS check catches it.
                have_low <= 1'b0;
                if (dv_prev && hold_full) begin
                    // RX_DV has just fallen: the held byte was the last of the frame.
                    wr_data   <= {1'b1, hold_first, hold_byte};
                    wr_en     <= 1'b1;
                    hold_full <= 1'b0;
                end
            end

            if (wr_en && fifo_full) ovf_link <= 1'b1;
        end
    end

    // ------------------------------------------------------------------------
    // 3. Cross into the system clock through the shared async_fifo.
    //    rd_en = ~empty: every byte is popped the cycle it appears (FWFT).
    // ------------------------------------------------------------------------
    wire [9:0] rd_data;                       // {last, first, byte} on the clk side
    wire       fifo_empty;

    // The read side stays in reset for as long as the write side does.
    // rst_link is released only by link clock edges, so if this board is reset
    // while the other board is off (no link clock), the write pointer cannot be
    // cleared until that clock comes back. Without this, the read side would
    // restart at 0 against the old write pointer and hand stale bytes to
    // mac_rx, once after the reset and again when the link clock returns
    // (found by tb_rx_stress part 3).
    wire rst_link_s;                          // rst_link seen in the clk domain
    sync_2ff #(.RESET_VAL(1'b1)) u_sync_rst (
        .clk (clk),
        .rst (rst),
        .d   (rst_link),
        .q   (rst_link_s)
    );

    async_fifo #(
        .WIDTH     (10),
        .ADDR_BITS (5)                        // 32 words: far more than needed (clk reads 4x faster)
    ) u_fifo (
        .wr_clk   (eth_rx_clk),
        .wr_rst   (rst_link),
        .wr_en    (wr_en),
        .wr_data  (wr_data),
        .full     (fifo_full),
        .overflow (),                         // Unused: ovf_link above is the sticky version
        .rd_clk   (clk),
        .rd_rst   (rst | rst_link_s),
        .rd_en    (~fifo_empty),
        .rd_data  (rd_data),
        .empty    (fifo_empty)
    );

    assign out_valid = ~fifo_empty;
    assign out_byte  = rd_data[7:0];
    assign out_first = rd_data[8];
    assign out_last  = rd_data[9];

    // The sticky overflow flag is a single bit: sync_2ff is enough.
    sync_2ff #(.RESET_VAL(1'b0)) u_sync_ovf (
        .clk (clk),
        .rst (rst),
        .d   (ovf_link),
        .q   (fifo_overflow)
    );

    // ------------------------------------------------------------------------
    // 4. Is the forwarded clock running?
    //    In the link domain, `tog` flips every 16 link clocks. In the system
    //    domain, we watch the synchronized copy: if it has not changed for 200
    //    clk_sys cycles (4 us; it normally changes every ~32), the clock is gone.
    // ------------------------------------------------------------------------
    reg [3:0] div = 4'd0;                     // Counts link clocks 0..15
    reg       tog = 1'b0;                     // Flips every 16 link clocks

    always @(posedge eth_rx_clk) begin
        div <= div + 4'd1;
        if (div == 4'd15) tog <= ~tog;
    end

    wire tog_s;                               // tog synchronized into clk
    sync_2ff #(.RESET_VAL(1'b0)) u_sync_tog (
        .clk (clk),
        .rst (rst),
        .d   (tog),
        .q   (tog_s)
    );

    reg       tog_s_prev = 1'b0;              // tog_s one clk ago
    reg [7:0] since_edge = 8'hFF;             // clk cycles since tog_s last changed (saturates at 255)

    always @(posedge clk) begin
        if (rst) begin
            tog_s_prev <= 1'b0;
            since_edge <= 8'hFF;
        end else begin
            tog_s_prev <= tog_s;
            if (tog_s != tog_s_prev)      since_edge <= 8'd0;
            else if (since_edge != 8'hFF) since_edge <= since_edge + 8'd1;
        end
    end

    assign link_clk_ok = (since_edge < 8'd200);
endmodule
