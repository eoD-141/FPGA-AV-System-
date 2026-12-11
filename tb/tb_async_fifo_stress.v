// ============================================================================
// tb_async_fifo_stress.v  --  Soak test of async_fifo in every size and clock
//                             pair the design uses (tb_async_fifo covers only
//                             32 x 10 bits).
//
// One fifo_check instance per use of async_fifo in rtl/:
//   mii_rx        10 bits x  32, link clock (~24.6 MHz) -> clk_sys (50 MHz)
//   sdram_wr      29 bits x 256, clk_sys (50 MHz)        -> clk_sdram (100 MHz)
//                 (frame_buffer_sdram sets WR_FIFO_BITS = 8)
//   sdram_rd      12 bits x  64, clk_sdram (100 MHz)     -> clk_sys (50 MHz)
//   tx_dcfifo     10 bits x 512, clk_sys (50 MHz)        -> clk_eth_tx (25 MHz)
//                 (simulation model of rtl/ip/tx_dcfifo.v)
//   min_depth      8 bits x   4, 50 MHz -> 37 MHz (smallest legal ADDR_BITS)
// Every clock has a little random jitter (+/-0.1 ns), so the edges drift.
// Resets come from one arst_n through a reset_sync per clock, as in top.v.
//
// Each instance runs these phases and checks every word:
//   1. After reset: empty = 1, full = 0.
//   2. Fill with the reader stopped: exactly DEPTH words are accepted, then
//      full stays 1. Drain with the writer stopped: exactly DEPTH words in
//      order, then empty stays 1.
//   3. Random traffic at 8 pairs of write/read rates (the FIFO spends time
//      nearly empty, nearly full and in between). Now and then the writer
//      writes while full on purpose: overflow must be 1 and the word dropped.
//   4. 6 times: reset in the middle of traffic, then traffic again.
// Checked all the time:
//   - every word read equals the word written with the same sequence number;
//   - empty = 0 only when a written word is really there (no stale reads);
//   - the number of words inside never exceeds DEPTH;
//   - overflow = wr_en & full on every write clock;
//   - flags are pessimistic by at most 4 clocks: full is not still 1 more
//     than 4 write clocks after a word was removed, and empty is not still
//     1 more than 4 read clocks after a word was added.
// Last line: tb_async_fifo_stress: <n> configs, <words> words, errors=0 -> PASS
// ============================================================================
`timescale 1ns/1ps

module fifo_check #(
    parameter      NAME      = "fifo",
    parameter      WIDTH     = 10,
    parameter      ADDR_BITS = 5,
    parameter real W_HALF    = 10.0,           // write clock half period, ns
    parameter real R_HALF    = 20.0,           // read clock half period, ns
    parameter      SEED      = 1,
    parameter      WORDS     = 3000            // words read per random-traffic phase
) (
    output reg         done   = 1'b0,
    output integer     errors,
    output integer     total_words
);
    localparam DEPTH      = 1 << ADDR_BITS;
    localparam FLAG_SLACK = 4;                 // allowed pessimism of full/empty, in clocks

    integer seed_w = SEED * 7 + 1;
    integer seed_r = SEED * 13 + 5;
    integer seed_c = SEED * 31 + 11;
    integer seed_j = SEED * 17 + 3;

    // ---- Clocks with jitter ----
    reg wclk = 1'b0, rclk = 1'b0;
    always begin #(W_HALF + 0.005 * ($random(seed_j) % 21)); wclk = ~wclk; end
    always begin #(R_HALF + 0.005 * ($random(seed_j) % 21)); rclk = ~rclk; end

    // ---- Resets as in top.v ----
    reg  arst_n = 1'b0;
    wire wrst, rrst;
    reset_sync u_rs_w (.clk(wclk), .arst_n(arst_n), .rst(wrst));
    reset_sync u_rs_r (.clk(rclk), .arst_n(arst_n), .rst(rrst));

    // ---- DUT ----
    reg              wen   = 1'b0;
    reg  [WIDTH-1:0] wdata = {WIDTH{1'b0}};
    reg              ren   = 1'b0;
    wire             full, overflow, empty;
    wire [WIDTH-1:0] rdata;

    async_fifo #(.WIDTH(WIDTH), .ADDR_BITS(ADDR_BITS)) dut (
        .wr_clk(wclk), .wr_rst(wrst), .wr_en(wen), .wr_data(wdata), .full(full), .overflow(overflow),
        .rd_clk(rclk), .rd_rst(rrst), .rd_en(ren), .rd_data(rdata), .empty(empty));

    // Word number n: a mix of its bits, so every data bit toggles.
    function [WIDTH-1:0] word(input integer n);
        reg [63:0] x;
        begin
            x    = n * 64'h9E3779B97F4A7C15;
            word = x[63:64-WIDTH] ^ n[WIDTH-1:0];
        end
    endfunction

    // ---- Scoreboard (test bench only, so it may look at both clocks) ----
    integer wr_done = 0;                       // words stored (counted at the write edge)
    integer rd_done = 0;                       // words removed (counted at the read edge)
    integer wr_p = 0;                          // write probability, percent
    integer rd_p = 0;                          // read probability, percent
    integer abuse_p = 0;                       // percent of full cycles with a write anyway
    integer full_stale = 0, empty_stale = 0;
    integer max_full_stale = 0, max_empty_stale = 0;
    reg     will_write = 1'b0, will_read = 1'b0;

    initial begin errors = 0; total_words = 0; end

    task err(input [8*80-1:0] msg);
        begin
            if (errors < 10) $display("ERROR %0s t=%0t: %0s", NAME, $time, msg);
            errors = errors + 1;
        end
    endtask

    // Writer: drive at the falling edge, the FIFO samples at the rising edge.
    always @(negedge wclk) begin
        if (wrst) begin
            wen = 1'b0;
        end else begin
            if (!full) wen = (($random(seed_w) & 32'h7FFFFFFF) % 100) < wr_p;
            else       wen = (($random(seed_w) & 32'h7FFFFFFF) % 100) < abuse_p;
            wdata = full ? ~word(wr_done) : word(wr_done);   // a dropped word must never appear
        end
    end

    always @(posedge wclk) begin
        // Values seen here are the ones from before this edge (all DUT updates are <=).
        if (!wrst) begin
            if (overflow !== (wen & full)) err("overflow is not wr_en & full");
            if (wen && !full) wr_done = wr_done + 1;
            if (wr_done - rd_done > DEPTH) err("more than DEPTH words inside");
            if (full && (wr_done - rd_done) < DEPTH) full_stale = full_stale + 1;
            else                                     full_stale = 0;
            if (full_stale > max_full_stale) max_full_stale = full_stale;
            if (full_stale > FLAG_SLACK) begin err("full still 1 long after space was made"); full_stale = 0; end
        end
    end

    // Reader: decide at the falling edge, check the FWFT word before popping it.
    always @(negedge rclk) begin
        if (rrst) begin
            ren = 1'b0;
        end else begin
            ren = (($random(seed_r) & 32'h7FFFFFFF) % 100) < rd_p;
            if (!empty) begin
                if (rd_done >= wr_done) err("empty = 0 but nothing was written (stale word)");
                else if (rdata !== word(rd_done)) err("wrong word");
            end
        end
    end

    always @(posedge rclk) begin
        if (!rrst) begin
            if (ren && !empty) begin
                rd_done     = rd_done + 1;
                total_words = total_words + 1;
            end
            if (empty && wr_done > rd_done) empty_stale = empty_stale + 1;
            else                            empty_stale = 0;
            if (empty_stale > max_empty_stale) max_empty_stale = empty_stale;
            if (empty_stale > FLAG_SLACK) begin err("empty still 1 long after a word arrived"); empty_stale = 0; end
        end
    end

    // ---- Phases ----
    task do_reset;
        begin
            arst_n = 1'b0;
            wr_p = 0; rd_p = 0; abuse_p = 0;
            repeat (3) @(posedge wclk);
            repeat (3) @(posedge rclk);
            wr_done = 0; rd_done = 0; full_stale = 0; empty_stale = 0;
            @(negedge wclk) arst_n = 1'b1;     // released between edges: reset_sync re-times it
            repeat (4) @(posedge wclk);
            repeat (4) @(posedge rclk);
        end
    endtask

    task wait_quiet(input integer clocks);     // until wr_done and rd_done stop changing
        integer last_w, last_r, still, guard;
        begin
            still = 0; guard = 0;
            last_w = -1; last_r = -1;
            while (still < clocks && guard < 20 * DEPTH + 1000) begin
                @(posedge wclk); @(posedge rclk);
                if (wr_done == last_w && rd_done == last_r) still = still + 1;
                else still = 0;
                last_w = wr_done; last_r = rd_done;
                guard = guard + 1;
            end
            if (still < clocks) err("flags never settled (writer or reader never stopped)");
        end
    endtask

    task traffic(input integer wp, input integer rp, input integer ap, input integer n);
        integer target, guard;
        begin
            wr_p = wp; rd_p = rp; abuse_p = ap;
            target = rd_done + n;
            guard  = 0;
            while (rd_done < target && guard < n * 60) begin
                @(posedge rclk);
                guard = guard + 1;
            end
            if (rd_done < target) err("traffic stalled");
        end
    endtask

    integer k, cut;
    initial begin
        do_reset;
        if (empty !== 1'b1 || full !== 1'b0) err("flags wrong after reset");

        // 2. Fill to the top, then drain to the bottom.
        wr_p = 100; rd_p = 0;
        wait_quiet(DEPTH + 10);
        if (wr_done != DEPTH) err("fill: accepted word count is not DEPTH");
        if (full !== 1'b1)    err("fill: full is not 1");
        wr_p = 0; rd_p = 100;
        wait_quiet(DEPTH + 10);
        if (rd_done != DEPTH) err("drain: read word count is not DEPTH");
        if (empty !== 1'b1)   err("drain: empty is not 1");
        rd_p = 0;

        // 3. Random traffic.
        traffic( 50,  50, 0, WORDS);
        traffic(100,  30, 20, WORDS);          // mostly full, with writes while full
        traffic( 30, 100, 0, WORDS);           // mostly empty
        traffic( 90,  90, 10, WORDS);
        traffic(100, 100, 0, WORDS);
        traffic( 10,  10, 0, WORDS / 4);
        traffic( 70,  20, 50, WORDS / 2);
        traffic( 20,  70, 0, WORDS / 2);

        // 4. Resets in the middle of traffic.
        for (k = 0; k < 6; k = k + 1) begin
            wr_p = 60 + 8 * k; rd_p = 40 + 10 * k; abuse_p = 5;
            cut = 50 + (($random(seed_c) & 32'h7FFFFFFF) % (4 * DEPTH + 50));
            repeat (cut) @(posedge wclk);
            do_reset;
            if (empty !== 1'b1 || full !== 1'b0) err("flags wrong after a reset during traffic");
            traffic(60, 60, 5, WORDS / 4);
        end

        // Let it drain so every written word is checked.
        wr_p = 0; rd_p = 100; abuse_p = 0;
        wait_quiet(DEPTH + 10);
        if (rd_done != wr_done) err("words left inside at the end");

        $display("  %-10s %2d bits x %3d  %6d words  max flag lag full=%0d empty=%0d clocks  errors=%0d",
                 NAME, WIDTH, DEPTH, total_words, max_full_stale, max_empty_stale, errors);
        done = 1'b1;
    end
endmodule

module tb_async_fifo_stress;
    wire [4:0] done;
    wire [31:0] e0, e1, e2, e3, e4;
    wire [31:0] w0, w1, w2, w3, w4;

    //                    name          width addr  write half   read half   seed
    fifo_check #(.NAME("mii_rx"),    .WIDTH(10), .ADDR_BITS(5), .W_HALF(20.3), .R_HALF(10.0), .SEED(1))
        c0 (.done(done[0]), .errors(e0), .total_words(w0));
    fifo_check #(.NAME("sdram_wr"),  .WIDTH(29), .ADDR_BITS(8), .W_HALF(10.0), .R_HALF( 5.0), .SEED(2))
        c1 (.done(done[1]), .errors(e1), .total_words(w1));
    fifo_check #(.NAME("sdram_rd"),  .WIDTH(12), .ADDR_BITS(6), .W_HALF( 5.0), .R_HALF(10.0), .SEED(3))
        c2 (.done(done[2]), .errors(e2), .total_words(w2));
    fifo_check #(.NAME("tx_dcfifo"), .WIDTH(10), .ADDR_BITS(9), .W_HALF(10.0), .R_HALF(20.0), .SEED(4))
        c3 (.done(done[3]), .errors(e3), .total_words(w3));
    fifo_check #(.NAME("min_depth"), .WIDTH( 8), .ADDR_BITS(2), .W_HALF(10.0), .R_HALF(13.5), .SEED(5))
        c4 (.done(done[4]), .errors(e4), .total_words(w4));

    initial begin
        fork : wait_all
            begin wait (&done); disable wait_all; end
            begin #10_000_000; $display("ERROR: timeout, done=%b", done); disable wait_all; end
        join
        $display("tb_async_fifo_stress: 5 configs, %0d words, errors=%0d -> %s",
                 w0 + w1 + w2 + w3 + w4, e0 + e1 + e2 + e3 + e4 + (&done ? 0 : 1),
                 (e0 + e1 + e2 + e3 + e4 == 0 && &done) ? "PASS" : "FAIL");
        $finish;
    end
endmodule
