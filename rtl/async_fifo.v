// ============================================================================
// async_fifo.v  --  Dual-clock asynchronous FIFO using Gray-coded pointers
//                   and First-Word Fall-Through (FWFT) read behavior.
//
// VERILOG SYNTAX PRIMER FOR THIS FILE:
//   - `localparam DEPTH = 1 << ADDR_BITS;` : `<<` is the logical/arithmetic
//       left-shift operator. Shifting `1` left by `5` (`1 << 5`) computes `2^5 = 32`.
//   - `reg [WIDTH-1:0] mem [0:DEPTH-1];` : Declares a 2D memory array of `DEPTH`
//       rows (addresses `0` through `DEPTH-1`), where each row is `WIDTH` bits
//       wide (`[WIDTH-1:0]`). Indexed as `mem[addr]`.
//   - `{(ADDR_BITS+1){1'b0}}` : Replication operator `{N{expr}}` repeats `expr`
//       `N` times. Here it builds an `(ADDR_BITS+1)`-bit bus full of `0`s.
//   - `~` vs `!` : `~` is bitwise NOT (flips every bit in a vector, e.g., `~4'b1010`
//       is `4'b0101`). `!` is logical boolean NOT (returns 1-bit `1` if operand
//       is 0, or `0` if non-zero).
//   - `&` vs `&&` : `&` is bitwise AND (or unary reduction AND if placed in front
//       of a vector); `&&` is logical AND used in conditions.
//   - `{a, b}` : Concatenation operator—joins bit vectors side by side (`a` on
//       the left/MSB side, `b` on the right/LSB side).
//   - `(expr >> 1) ^ expr` : Binary-to-Gray code conversion. `>> 1` shifts right
//       by 1 bit (filling 0 at the top); `^` is bitwise XOR (1 when bits differ).
//
// Architecture notes:
//   - First-Word Fall-Through (FWFT): `rd_data` always reflects `mem[rd_bin]`
//     immediately without needing a read strobe first; `rd_en` pops the current
//     word on `posedge rd_clk` when `!empty`.
//   - Overflow: `overflow` asserts on `wr_clk` whenever `wr_en && full_r`, and
//     the write is ignored so existing words are never overwritten.
//   - Depth scope: Flip-flop array is intended for small FIFOs (depth <= ~64).
//     For deep FIFOs (like Zeyad's 512-entry TX FIFO), use Intel's DCFIFO IP.
//     ADDR_BITS must be at least 2 (4 words): the full test below uses the
//     top two pointer bits. A smaller value stops the build with an error
//     naming this rule.
//   - Resets: wr_rst and rd_rst must be asserted together (both come from the
//     same arst_n through one reset_sync per clock). Resetting only one side
//     makes the other side see a pointer jump and read or write stale slots.
//     If the write clock can stop (a forwarded link clock), its reset cannot
//     take effect until the clock returns: hold rd_rst for as long as wr_rst
//     is asserted, as mii_rx does with rst_link passed through sync_2ff.
//   - Checked by tb_async_fifo (32 x 10) and tb_async_fifo_stress (every
//     depth, width and clock pair used in the design).
// ============================================================================
module async_fifo #(
    parameter WIDTH     = 10,                   // Bits per word (10 bits: {last, first, byte})
    parameter ADDR_BITS = 5                     // Pointer address width (2^5 = 32 words deep)
) (
    // ---- Write port (wr_clk domain) ----
    input  wire             wr_clk,             // Write clock
    input  wire             wr_rst,             // Synchronous active-high reset for wr_clk
    input  wire             wr_en,              // Write request
    input  wire [WIDTH-1:0] wr_data,            // Word to write into FIFO
    output wire             full,               // 1 = FIFO full (no more writes accepted)
    output wire             overflow,           // 1 = write attempted while FIFO was full

    // ---- Read port (rd_clk domain) ----
    input  wire             rd_clk,             // Read clock
    input  wire             rd_rst,             // Synchronous active-high reset for rd_clk
    input  wire             rd_en,              // Pop current word on posedge rd_clk
    output wire [WIDTH-1:0] rd_data,            // FWFT output: oldest unread word when !empty
    output wire             empty               // 1 = FIFO has no unread words
);
    localparam DEPTH = 1 << ADDR_BITS;          // Total number of FIFO slots (32 when ADDR_BITS=5)

    // Build-time check: instantiating a module that does not exist stops
    // Quartus, Icarus and Verilator with an error that names the rule.
    generate
        if (ADDR_BITS < 2) begin : g_bad_param
            async_fifo_ADDR_BITS_must_be_at_least_2 u_param_error ();
        end
    endgenerate

    // Memory array holding up to DEPTH words of WIDTH bits each.
    reg [WIDTH-1:0] mem [0:DEPTH-1];

    // ---- Write-side pointers & synchronizer (wr_clk domain) ----
    // Extra MSB ([ADDR_BITS]) is the wrap bit used to tell full from empty.
    reg  [ADDR_BITS:0] wr_bin  = {(ADDR_BITS+1){1'b0}};
    reg  [ADDR_BITS:0] wr_gray = {(ADDR_BITS+1){1'b0}};

    // Two-stage synchronizer bringing read-side Gray pointer into wr_clk domain.
    (* altera_attribute = "-name SYNCHRONIZER_IDENTIFICATION FORCED_IF_ASYNCHRONOUS" *)
    reg  [ADDR_BITS:0] rd_gray_s1 = {(ADDR_BITS+1){1'b0}};
    (* altera_attribute = "-name SYNCHRONIZER_IDENTIFICATION FORCED_IF_ASYNCHRONOUS" *)
    reg  [ADDR_BITS:0] rd_gray_s2 = {(ADDR_BITS+1){1'b0}};

    reg                full_r = 1'b0;

    // A write actually happens only when wr_en is high AND full_r is low.
    wire               do_write     = wr_en & ~full_r;
    wire [ADDR_BITS:0] wr_bin_next  = wr_bin + {{ADDR_BITS{1'b0}}, do_write};
    wire [ADDR_BITS:0] wr_gray_next = (wr_bin_next >> 1) ^ wr_bin_next;

    // Read-side pointer registers declared before the wr_clk block so wr_clk can read rd_gray.
    reg  [ADDR_BITS:0] rd_bin  = {(ADDR_BITS+1){1'b0}};
    reg  [ADDR_BITS:0] rd_gray = {(ADDR_BITS+1){1'b0}};

    // Write `wr_data` into memory slot `wr_bin[ADDR_BITS-1:0]` when `do_write` is 1.
    always @(posedge wr_clk) begin
        if (do_write) begin
            mem[wr_bin[ADDR_BITS-1:0]] <= wr_data;
        end
    end

    // Advance write pointers, synchronize `rd_gray`, and update `full_r` on posedge wr_clk.
    always @(posedge wr_clk) begin
        if (wr_rst) begin
            wr_bin     <= {(ADDR_BITS+1){1'b0}};
            wr_gray    <= {(ADDR_BITS+1){1'b0}};
            rd_gray_s1 <= {(ADDR_BITS+1){1'b0}};
            rd_gray_s2 <= {(ADDR_BITS+1){1'b0}};
            full_r     <= 1'b0;
        end else begin
            wr_bin     <= wr_bin_next;
            wr_gray    <= wr_gray_next;
            rd_gray_s1 <= rd_gray;
            rd_gray_s2 <= rd_gray_s1;

            // Gray-code full condition: `wr_gray_next` matches `rd_gray_s2` with
            // the top two bits inverted (meaning writer has wrapped 1 full cycle ahead).
            full_r <= (wr_gray_next == {~rd_gray_s2[ADDR_BITS:ADDR_BITS-1],
                                        rd_gray_s2[ADDR_BITS-2:0]});
        end
    end

    assign full     = full_r;
    // Assert `overflow` whenever caller tries to write while `full_r` is already 1.
    assign overflow = wr_en & full_r;

    // ---- Read-side pointers & synchronizer (rd_clk domain) ----
    // Two-stage synchronizer bringing write-side Gray pointer into rd_clk domain.
    (* altera_attribute = "-name SYNCHRONIZER_IDENTIFICATION FORCED_IF_ASYNCHRONOUS" *)
    reg  [ADDR_BITS:0] wr_gray_s1 = {(ADDR_BITS+1){1'b0}};
    (* altera_attribute = "-name SYNCHRONIZER_IDENTIFICATION FORCED_IF_ASYNCHRONOUS" *)
    reg  [ADDR_BITS:0] wr_gray_s2 = {(ADDR_BITS+1){1'b0}};

    reg                empty_r = 1'b1;

    // A pop happens only when rd_en is high AND empty_r is low.
    wire               do_read      = rd_en & ~empty_r;
    wire [ADDR_BITS:0] rd_bin_next  = rd_bin + {{ADDR_BITS{1'b0}}, do_read};
    wire [ADDR_BITS:0] rd_gray_next = (rd_bin_next >> 1) ^ rd_bin_next;

    // Advance read pointers, synchronize `wr_gray`, and update `empty_r` on posedge rd_clk.
    always @(posedge rd_clk) begin
        if (rd_rst) begin
            rd_bin     <= {(ADDR_BITS+1){1'b0}};
            rd_gray    <= {(ADDR_BITS+1){1'b0}};
            wr_gray_s1 <= {(ADDR_BITS+1){1'b0}};
            wr_gray_s2 <= {(ADDR_BITS+1){1'b0}};
            empty_r    <= 1'b1;
        end else begin
            rd_bin     <= rd_bin_next;
            rd_gray    <= rd_gray_next;
            wr_gray_s1 <= wr_gray;
            wr_gray_s2 <= wr_gray_s1;

            // Gray-code empty condition: next read pointer equals synchronized write pointer.
            empty_r <= (rd_gray_next == wr_gray_s2);
        end
    end

    assign empty   = empty_r;
    // FWFT read port: continuously outputs the word at the current read address.
    assign rd_data = mem[rd_bin[ADDR_BITS-1:0]];
endmodule

