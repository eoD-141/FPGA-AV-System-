`timescale 1ns/1ps
// Self-checking testbench for i2s_clkgen.
// Checks: BCLK period = 320 ns, WS period = 20480 ns,
// 64 BCLK rises per frame, and strobes line up with the real BCLK edges.
module tb_i2s_clkgen;
    reg clk   = 0;
    reg rst_n = 0;
    always #10 clk = ~clk;  // 50 MHz

    wire       bclk, ws, bclk_rise, bclk_fall;
    wire [5:0] bit_idx;

    i2s_clkgen dut (
        .clk(clk), .rst_n(rst_n), .bclk(bclk), .ws(ws),
        .bclk_rise(bclk_rise), .bclk_fall(bclk_fall), .bit_idx(bit_idx)
    );

    integer  errors = 0;
    integer  rises  = 0;
    integer  frames = 0;
    reg      first_bclk = 1;
    realtime t_bclk_prev;
    realtime t_ws_prev;

    // BCLK period check
    always @(posedge bclk) begin
        if (!first_bclk && ($realtime - t_bclk_prev) != 320.0) begin
            $display("ERROR: BCLK period %0.1f ns at %0.1f ns",
                     $realtime - t_bclk_prev, $realtime);
            errors = errors + 1;
        end
        first_bclk  = 0;
        t_bclk_prev = $realtime;
    end

    // WS period and BCLK-per-frame check
    always @(posedge ws) begin
        if (frames > 0) begin
            if (($realtime - t_ws_prev) != 20480.0) begin
                $display("ERROR: WS period %0.1f ns", $realtime - t_ws_prev);
                errors = errors + 1;
            end
            if (rises != 64) begin
                $display("ERROR: %0d BCLK rises in frame %0d, expected 64",
                         rises, frames);
                errors = errors + 1;
            end
        end
        frames    = frames + 1;
        rises     = 0;
        t_ws_prev = $realtime;
    end

    // Strobe checks, sampled on the falling edge of clk to avoid races
    always @(negedge clk) begin
        if (rst_n) begin
            if (bclk_rise) begin
                rises = rises + 1;
                if (bclk !== 1'b1) begin
                    $display("ERROR: bclk_rise while BCLK low at %0.1f ns", $realtime);
                    errors = errors + 1;
                end
            end
            if (bclk_fall && bclk !== 1'b0) begin
                $display("ERROR: bclk_fall while BCLK high at %0.1f ns", $realtime);
                errors = errors + 1;
            end
        end
    end

    initial begin
        $dumpfile("tb_i2s_clkgen.vcd");
        $dumpvars(0, tb_i2s_clkgen);
        #100 rst_n = 1;
        #(5 * 20480);
        if (frames < 4) begin
            $display("ERROR: only %0d frames seen", frames);
            errors = errors + 1;
        end
        if (errors == 0) $display("PASS: i2s_clkgen, %0d frames checked", frames);
        else             $display("FAIL: i2s_clkgen, %0d errors", errors);
        $finish;
    end
endmodule