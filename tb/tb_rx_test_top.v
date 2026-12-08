// ============================================================================
// tb_rx_test_top.v  --  Self-checking Questa testbench for rx_test_top
//                       (frame_blaster -> jumpers -> mii_rx -> mac_rx).
//
// VERILOG TESTBENCH SYNTAX PRIMER FOR THIS FILE:
//   - `wire [35:0] GPIO;` + `assign GPIO[25:20] = GPIO[5:0];` : Models the six
//       jumper wires: whatever the design drives on GPIO[0..5] appears on
//       GPIO[20..25]. The design drives GPIO[20..25] with 1'bz, so there is no
//       conflict.
//   - `u_dut.good_cnt` : Hierarchical reference. A testbench may peek inside
//       the design under test by instance path (never do this in real RTL).
//   - `#300_000;` : Underscores in numbers are only for readability (300 us).
//
// Tests run:
//   1. After reset: frames counted as good, no FCS or other errors,
//      LEDR[0] (link_up) and LEDR[1] (link_clk_ok) on, LEDR[2] (overflow) off.
//   2. SW4 up (corrupt): every new frame is an FCS error, LEDR[3] lights,
//      the good-frame counter stops.
//   3. KEY1 pressed: counters and LEDR[3] clear. SW4 down: good frames again.
//
// Needs test_frame.hex in the simulation working folder.
// ============================================================================
`timescale 1ns/1ps

module tb_rx_test_top;
    reg        clk = 1'b0;
    always #10 clk = ~clk;                     // MAX10_CLK1_50

    reg  [1:0] KEY = 2'b10;                    // KEY0 pressed (reset), KEY1 released
    reg  [9:0] SW  = 10'd0;
    wire [9:0] LEDR;
    wire [7:0] HEX0, HEX1, HEX2, HEX3, HEX4, HEX5;
    wire [35:0] GPIO;

    assign GPIO[25:20] = GPIO[5:0];            // The six jumper wires

    rx_test_top u_dut (
        .MAX10_CLK1_50 (clk),
        .KEY           (KEY),
        .SW            (SW),
        .LEDR          (LEDR),
        .HEX0 (HEX0), .HEX1 (HEX1), .HEX2 (HEX2), .HEX3 (HEX3), .HEX4 (HEX4), .HEX5 (HEX5),
        .GPIO          (GPIO)
    );

    integer errors = 0;
    integer good_before, fcs_before;

    initial begin
        #200;
        KEY[0] = 1'b1;                         // Release reset

        // ---- Test 1: good frames ----
        #300_000;                              // ~11 frames
        if (u_dut.good_cnt < 8) begin
            $display("ERROR: only %0d good frames in 300 us", u_dut.good_cnt); errors = errors + 1;
        end
        if (u_dut.fcs_cnt != 0 || u_dut.other_cnt != 0) begin
            $display("ERROR: errors counted with a clean link (fcs=%0d other=%0d)", u_dut.fcs_cnt, u_dut.other_cnt);
            errors = errors + 1;
        end
        if (LEDR[1:0] !== 2'b11 || LEDR[2] !== 1'b0 || LEDR[3] !== 1'b0) begin
            $display("ERROR: LEDR[3:0] = %b, expected 0011", LEDR[3:0]); errors = errors + 1;
        end
        $display("  ok  1  %0d good frames, no errors, LEDR[3:0]=%b", u_dut.good_cnt, LEDR[3:0]);

        // ---- Test 2: corruption switch ----
        SW[4] = 1'b1;
        #30_000;                               // Let the frame in flight finish
        good_before = u_dut.good_cnt;
        fcs_before  = u_dut.fcs_cnt;
        #200_000;
        if (u_dut.good_cnt != good_before) begin
            $display("ERROR: good frames still counted with SW4 up"); errors = errors + 1;
        end
        if (u_dut.fcs_cnt - fcs_before < 6) begin
            $display("ERROR: only %0d FCS errors in 200 us with SW4 up", u_dut.fcs_cnt - fcs_before); errors = errors + 1;
        end
        if (LEDR[3] !== 1'b1) begin
            $display("ERROR: LEDR[3] did not light"); errors = errors + 1;
        end
        $display("  ok  2  SW4 up: %0d FCS errors, good counter frozen, LEDR[3]=%b",
                 u_dut.fcs_cnt - fcs_before, LEDR[3]);

        // ---- Test 3: KEY1 clears, SW4 down recovers ----
        SW[4]  = 1'b0;
        KEY[1] = 1'b0; #1_000; KEY[1] = 1'b1;
        #30_000;
        if (LEDR[3] !== 1'b0) begin
            $display("ERROR: LEDR[3] not cleared by KEY1"); errors = errors + 1;
        end
        good_before = u_dut.good_cnt;
        #100_000;
        if (u_dut.good_cnt - good_before < 3) begin
            $display("ERROR: good frames did not resume"); errors = errors + 1;
        end
        $display("  ok  3  KEY1 cleared, %0d good frames after SW4 down", u_dut.good_cnt - good_before);

        $display("==========================================================");
        $display("tb_rx_test_top: errors=%0d -> %s", errors, (errors == 0) ? "PASS" : "FAIL");
        $display("==========================================================");
        $finish;
    end
endmodule
