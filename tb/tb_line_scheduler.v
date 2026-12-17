// ============================================================================
// tb_line_scheduler.v  --  1. udp_ip_tx is modelled by taking every line 30
//                             clocks after line_ready: exactly 120 lines per
//                             frame, LINE_PERIOD_CLKS clocks apart, line numbers 0..119
//                             in order, frame_id + 1 with one new_frame per frame.
//                          2. line_taken never comes: late pulses every slot.
// ============================================================================
`timescale 1ns/1ps
module tb_line_scheduler;
    `include "project_params.vh"
    reg clk = 0;
    always #10 clk = ~clk;
    reg rst = 1, line_taken = 0, take_on = 1;
    wire line_ready, new_frame, late;
    wire [6:0] line_num;
    wire [15:0] frame_id;
    line_scheduler dut (.clk_sys(clk), .rst(rst), .line_taken(line_taken), .line_ready(line_ready),
        .line_num(line_num), .frame_id(frame_id), .new_frame(new_frame), .late(late));

    integer cyc = 0, last_rise = -1, n_lines = 0, n_new = 0, n_late = 0, errors = 0, wait_cnt = 0;
    integer exp_line = 0, exp_frame = 0;
    reg ready_d = 0;

    always @(posedge clk) begin
        cyc = cyc + 1;
        line_taken <= 0;
        if (line_ready && !ready_d) begin
            if (last_rise >= 0 && cyc - last_rise != LINE_PERIOD_CLKS) begin
                errors = errors + 1; $display("ERROR: lines %0d clocks apart", cyc - last_rise);
            end
            if (line_num !== exp_line[6:0] || frame_id !== exp_frame[15:0]) begin
                errors = errors + 1; $display("ERROR: line %0d frame %0d, expected %0d %0d", line_num, frame_id, exp_line, exp_frame);
            end
            last_rise = cyc; n_lines = n_lines + 1; wait_cnt = 30;
            exp_line = (exp_line == 119) ? 0 : exp_line + 1;
            if (exp_line == 0) exp_frame = exp_frame + 1;
        end
        if (wait_cnt > 0) begin
            wait_cnt = wait_cnt - 1;
            if (wait_cnt == 0 && take_on) line_taken <= 1;
        end
        if (new_frame) n_new = n_new + 1;
        if (late) n_late = n_late + 1;
        ready_d <= line_ready && !(line_taken);
        if (line_taken) ready_d <= 0;
    end

    initial begin
        repeat (3) @(posedge clk); rst <= 0;
        while (n_lines < 241) @(posedge clk);     // two whole frames + line 0 of the third
        if (n_new != 3 || n_late != 0 || frame_id != 2) begin
            errors = errors + 1; $display("ERROR: new_frame=%0d late=%0d frame_id=%0d", n_new, n_late, frame_id);
        end
        $display("  %0d lines, %0d frames started, %0d clocks apart, late=%0d", n_lines, n_new, LINE_PERIOD_CLKS, n_late);
        take_on = 0; n_late = 0;
        repeat (LINE_PERIOD_CLKS * 5 + 10) @(posedge clk);
        if (n_late < 4) begin errors = errors + 1; $display("ERROR: late pulsed %0d times without line_taken", n_late); end
        $display("  no line_taken for 5 slots -> late pulsed %0d times", n_late);
        $display("tb_line_scheduler: errors=%0d -> %s", errors, errors ? "FAIL" : "PASS");
        $finish;
    end
endmodule
