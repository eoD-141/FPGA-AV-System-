// ============================================================================
// tb_sync_2ff.v  --  Self-checking Questa testbench for reset_sync and sync_2ff.
//
// VERILOG TESTBENCH SYNTAX PRIMER FOR THIS FILE:
//   - `timescale 1ns/1ps : Sets simulation time unit to 1 nanosecond (ns) with
//       1 picosecond (ps) precision. `#10.0` means "wait 10.0 ns".
//   - Testbenches have NO ports (`module tb_sync_2ff;`) because they are the
//       top-level simulation wrapper that instantiates the Design Under Test (DUT).
//   - `always #21.7 clk_src = ~clk_src;` : Free-running clock generator; every
//       21.7 ns it flips `clk_src` (`~` is bitwise NOT), making a full period
//       of 43.4 ns (~23.04 MHz).
//   - `initial begin ... end` : Runs once from t = 0 in simulation (NOT
//       synthesizable into FPGA hardware; only for testbenches).
//   - `#28;`, `@(posedge clk_dst);` : Simulation timing controls—wait 28 ns, or
//       pause until the next rising edge of `clk_dst`.
//   - `!==` vs `!=` : Case/X-inequality (`!==` treats `x` [unknown] and `z`
//       [high-impedance] as distinct values so uninitialized signals are caught
//       immediately as errors).
//   - `$display(...)` and `$finish;` : Print diagnostic messages in Questa's
//       transcript console and end the simulation cleanly.
// ============================================================================
`timescale 1ns/1ps

module tb_sync_2ff;
    // Two unrelated clocks so source transitions drift across destination edges.
    reg clk_src = 1'b0;
    reg clk_dst = 1'b0;
    always #21.7 clk_src = ~clk_src; // ~23.04 MHz (43.4 ns period)
    always #10.0 clk_dst = ~clk_dst; //  50.00 MHz (20.0 ns period)

    // Instantiate reset_sync to generate a clean reset for clk_dst.
    reg  arst_n = 1'b0;
    wire rst_dst;

    reset_sync u_rst_sync (
        .clk    (clk_dst),
        .arst_n (arst_n),
        .rst    (rst_dst)
    );

    // Instantiate two sync_2ff blocks: one resets to 0, the other resets to 1.
    reg  d_src = 1'b0;
    wire q_dst;
    wire q_dst_hi;

    sync_2ff #(.RESET_VAL(1'b0)) u_sync0 (
        .clk (clk_dst),
        .rst (rst_dst),
        .d   (d_src),
        .q   (q_dst)
    );

    sync_2ff #(.RESET_VAL(1'b1)) u_sync1 (
        .clk (clk_dst),
        .rst (rst_dst),
        .d   (d_src),
        .q   (q_dst_hi)
    );

    // `integer` is a 32-bit signed simulation variable used for loop counters & error tallies.
    integer errors = 0;
    integer i;
    reg     expected_val;

    initial begin
        // ---- Step 1: Verify reset is active at power-up ----
        #5; // t = 5 ns
        if (rst_dst !== 1'b1) begin
            $display("ERROR at %0t: rst_dst should be 1 during initial reset", $time);
            errors = errors + 1;
        end

        // ---- Step 2: Release arst_n asynchronously; verify synchronous release on clk_dst ----
        #28; // t = 33 ns (between posedge clk_dst at 10, 30, and 50 ns)
        arst_n = 1'b1;
        #1;  // t = 34 ns: still before posedge clk_dst at t = 50 ns
        if (rst_dst !== 1'b1) begin
            $display("ERROR at %0t: rst_dst released before a clk_dst rising edge", $time);
            errors = errors + 1;
        end

        // Wait 3 rising edges of clk_dst so 0 shifts through both flip-flops and settles.
        repeat (3) @(posedge clk_dst);
        #1;
        if (rst_dst !== 1'b0) begin
            $display("ERROR at %0t: rst_dst still high after 3 clk_dst edges", $time);
            errors = errors + 1;
        end

        // Confirm each sync_2ff holds its configured RESET_VAL after reset clears.
        if (q_dst !== 1'b0 || q_dst_hi !== 1'b1) begin
            $display("ERROR at %0t: post-reset values wrong (q_dst=%b, q_dst_hi=%b)",
                     $time, q_dst, q_dst_hi);
            errors = errors + 1;
        end

        // ---- Step 3: Drive 20 toggles on clk_src and verify propagation into clk_dst ----
        expected_val = 1'b0;
        for (i = 0; i < 20; i = i + 1) begin
            @(posedge clk_src);
            expected_val = ~expected_val;
            d_src <= expected_val;

            // Wait 3 destination clock edges to cover 2-FF latency plus clock phase offset.
            repeat (3) @(posedge clk_dst);
            #1;
            if (q_dst !== expected_val || q_dst_hi !== expected_val) begin
                $display("ERROR at %0t (iter %0d): expected %b, got q_dst=%b q_dst_hi=%b",
                         $time, i, expected_val, q_dst, q_dst_hi);
                errors = errors + 1;
            end
        end

        // ---- Step 4: Assert arst_n low mid-run; verify immediate asynchronous assertion ----
        #7;
        arst_n = 1'b0;
        #1;
        if (rst_dst !== 1'b1) begin
            $display("ERROR at %0t: rst_dst did not assert immediately on negedge arst_n", $time);
            errors = errors + 1;
        end

        // On the next clk_dst edge with rst_dst == 1, sync_2ff outputs return to RESET_VAL.
        @(posedge clk_dst);
        #1;
        if (q_dst !== 1'b0 || q_dst_hi !== 1'b1) begin
            $display("ERROR at %0t: outputs did not reset to RESET_VAL (q_dst=%b, q_dst_hi=%b)",
                     $time, q_dst, q_dst_hi);
            errors = errors + 1;
        end

        $display("tb_sync_2ff: errors=%0d -> %s", errors, (errors == 0) ? "PASS" : "FAIL");
        $finish;
    end
endmodule