// ============================================================================
// tb_async_fifo.v  --  Self-checking Questa testbench for async_fifo.
//
// VERILOG TESTBENCH SYNTAX PRIMER FOR THIS FILE:
//   - `real` : Floating-point simulation variable (used here so we can set
//       non-integer half-clock periods like `21.7` ns for ~23 MHz).
//   - `task <name>; ... endtask` : A reusable test procedure inside the
//       testbench that can contain delays (`#`, `@`) and assertions.
//   - `@(negedge wclk)` : Waits for the falling edge of `wclk` to drive stimulus
//       cleanly away from the rising edge (`posedge wclk`) where the DUT samples.
//   - `fork ... join` : Runs multiple blocks concurrently in simulation (here, a
//       writer process and a reader process running at the same time).
//   - `disable <block_name>;` : Exits a named `begin : block_name` early if a
//       watchdog timeout triggers so the testbench doesn't hang forever.
//   - `$random & 1` : Calls Verilog's built-in pseudo-random integer generator
//       and masks bit 0 (`& 1`) to get a random `0` or `1`.
//
// Tests run:
//   1. Fill 32 slots -> verify `full == 1`; attempt 33rd write -> verify
//      `overflow == 1` and stored data is intact; drain all 32 words in order.
//   2. Random concurrent writes & reads across slower, faster, and much-slower
//      reader clock rates (~23 MHz, 50 MHz, ~7.1 MHz vs. 50 MHz / ~23 MHz).
// ============================================================================
`timescale 1ns/1ps

module tb_async_fifo;
    localparam WIDTH     = 10;
    localparam ADDR_BITS = 5;
    localparam DEPTH     = 1 << ADDR_BITS; // 32 entries

    // Half-periods in ns; updated dynamically between random-traffic runs.
    real w_half_period = 10.0; // 50.0 MHz default (20.0 ns period)
    real r_half_period = 21.7; // ~23.0 MHz default (43.4 ns period)

    reg wclk = 1'b0;
    reg rclk = 1'b0;
    always #(w_half_period) wclk = ~wclk;
    always #(r_half_period) rclk = ~rclk;

    // Signals connected to async_fifo instance `dut` (Design Under Test).
    reg              wrst  = 1'b1;
    reg              rrst  = 1'b1;
    reg              wen   = 1'b0;
    reg  [WIDTH-1:0] wdata = {WIDTH{1'b0}};
    wire             full;
    wire             overflow;

    reg              ren   = 1'b0;
    wire [WIDTH-1:0] rdata;
    wire             empty;

    // Instantiate `async_fifo` with named port connections (`.port_name(signal_name)`).
    // Named connections are safer than positional ones because port order changes won't break wiring.
    async_fifo #(
        .WIDTH     (WIDTH),
        .ADDR_BITS (ADDR_BITS)
    ) dut (
        .wr_clk   (wclk),
        .wr_rst   (wrst),
        .wr_en    (wen),
        .wr_data  (wdata),
        .full     (full),
        .overflow (overflow),
        .rd_clk   (rclk),
        .rd_rst   (rrst),
        .rd_en    (ren),
        .rd_data  (rdata),
        .empty    (empty)
    );

    integer errors = 0;

    // Reset both clock domains cleanly before starting a test case.
    task reset_fifo;
        begin
            wrst  = 1'b1;
            rrst  = 1'b1;
            wen   = 1'b0;
            ren   = 1'b0;
            wdata = {WIDTH{1'b0}};
            repeat (4) @(posedge wclk);
            repeat (4) @(posedge rclk);
            wrst = 1'b0;
            rrst = 1'b0;
            repeat (4) @(posedge wclk);
            repeat (4) @(posedge rclk);
        end
    endtask

    // Test 1: Fill FIFO to 32 words, test 33rd-write overflow, and verify drain order.
    task test_full_and_overflow;
        integer idx;
        begin
            $display("[Test 1] Full (32 writes), 33rd-write overflow, and ordered readback...");
            reset_fifo();

            // Write 32 words (10'h100 .. 10'h11F) while reader stays idle.
            for (idx = 0; idx < DEPTH; idx = idx + 1) begin
                @(negedge wclk);
                if (full !== 1'b0) begin
                    $display("ERROR: 'full' asserted early at write #%0d", idx);
                    errors = errors + 1;
                end
                wen   = 1'b1;
                wdata = 10'h100 + idx[9:0]; // idx[9:0] selects the lower 10 bits of integer `idx`
                #1;
                if (overflow !== 1'b0) begin
                    $display("ERROR: 'overflow' asserted on valid write #%0d", idx);
                    errors = errors + 1;
                end
                @(posedge wclk);
            end

            // Stop writing and confirm `full` is now asserted.
            @(negedge wclk);
            wen = 1'b0;
            #1;
            if (full !== 1'b1) begin
                $display("ERROR: 'full' was not 1 after %0d writes", DEPTH);
                errors = errors + 1;
            end

            // Attempt a 33rd write (10'h3FF): `overflow` must assert and FIFO must reject it.
            @(negedge wclk);
            wen   = 1'b1;
            wdata = 10'h3FF;
            #1;
            if (overflow !== 1'b1) begin
                $display("ERROR: 'overflow' did not assert on 33rd write while full");
                errors = errors + 1;
            end
            @(posedge wclk);
            @(negedge wclk);
            wen = 1'b0;

            // Allow write pointer to cross into rd_clk domain via the 2-FF synchronizer.
            repeat (5) @(posedge rclk);
            if (empty !== 1'b0) begin
                $display("ERROR: 'empty' is still 1 after writing %0d words", DEPTH);
                errors = errors + 1;
            end

            // Read all 32 words back in FWFT mode: check `rdata`, then assert `ren` to pop.
            for (idx = 0; idx < DEPTH; idx = idx + 1) begin
                @(negedge rclk);
                if (empty !== 1'b0) begin
                    $display("ERROR: 'empty' asserted early at read #%0d", idx);
                    errors = errors + 1;
                end
                if (rdata !== (10'h100 + idx[9:0])) begin
                    $display("ERROR: read #%0d got %h, expected %h", idx, rdata, 10'h100 + idx[9:0]);
                    errors = errors + 1;
                end
                ren = 1'b1;
                @(posedge rclk);
            end

            // Deassert `ren` and verify FIFO reports `empty == 1` after draining all 32 words.
            @(negedge rclk);
            ren = 1'b0;
            #1;
            if (empty !== 1'b1) begin
                $display("ERROR: 'empty' did not assert after draining all %0d words", DEPTH);
                errors = errors + 1;
            end
        end
    endtask

    // Test 2: Simultaneous random writes and reads across different clock speeds.
    task test_random_traffic(
        input real    whp,
        input real    rhp,
        input integer target_words,
        input [8*24-1:0] tag // up to 24 characters
    );
        reg [WIDTH-1:0] wr_val;
        reg [WIDTH-1:0] exp_val;
        integer         popped;
        integer         watchdog;
        reg             accepted;
        begin
            $display("[Test %0s] w_half=%0.2f ns, r_half=%0.2f ns, words=%0d",
                     tag, whp, rhp, target_words);
            w_half_period = whp;
            r_half_period = rhp;
            reset_fifo();

            wr_val   = {WIDTH{1'b0}};
            exp_val  = {WIDTH{1'b0}};
            popped   = 0;
            watchdog = 0;

            fork
                // Writer process: toggles `wen` randomly; advances `wr_val` only when
                // a write actually occurs (`wen && !full`).
                begin : wr_thread
                    while (popped < target_words) begin
                        @(negedge wclk);
                        wen   = ($random & 1) ? 1'b1 : 1'b0; // ternary `cond ? if_true : if_false`
                        wdata = wr_val;
                        #1;
                        accepted = wen && !full;   // the FIFO decides on the value BEFORE the edge
                        @(posedge wclk);
                        if (accepted) begin
                            wr_val = wr_val + {{(WIDTH-1){1'b0}}, 1'b1};
                        end
                    end
                    @(negedge wclk);
                    wen = 1'b0;
                end

                // Reader process: toggles `ren` randomly; when `ren && !empty`, checks
                // FWFT `rd_data` against `exp_val` and increments `popped`.
                begin : rd_thread
                    while (popped < target_words) begin
                        @(negedge rclk);
                        ren = ($random & 1) ? 1'b1 : 1'b0;
                        if (ren && !empty) begin
                            if (rdata !== exp_val) begin
                                $display("ERROR (%0s) at t=%0t: got %h, expected %h",
                                         tag, $time, rdata, exp_val);
                                errors = errors + 1;
                            end
                            exp_val = exp_val + {{(WIDTH-1){1'b0}}, 1'b1};
                            popped  = popped + 1;
                        end
                        @(posedge rclk);
                        watchdog = watchdog + 1;
                        if (watchdog > target_words * 50) begin
                            $display("ERROR (%0s): watchdog timeout at %0d words", tag, popped);
                            errors = errors + 1;
                            disable wr_thread;
                            disable rd_thread;
                        end
                    end
                    @(negedge rclk);
                    ren = 1'b0;
                end
            join
        end
    endtask

    initial begin
        test_full_and_overflow();
        test_random_traffic(10.0, 21.7, 1500, "50MHz_W_vs_23MHz_R");
        test_random_traffic(21.7, 10.0, 1500, "23MHz_W_vs_50MHz_R");
        test_random_traffic(10.0, 70.0, 1000, "50MHz_W_vs_7.1MHz_R");

        $display("==========================================================");
        $display("tb_async_fifo complete: errors=%0d -> %s", errors, (errors == 0) ? "PASS" : "FAIL");
        $display("==========================================================");
        $finish;
    end
endmodule