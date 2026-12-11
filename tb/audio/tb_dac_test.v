`timescale 1ns/1ps
// Testbench for dac_test_top: a PCM5102A model decodes the I2S stream and
// checks 200 frames. Both channels must carry the same sample, and the
// samples must step through the 64 point sine table in order.
module tb_dac_test;
    reg clk = 0, rst_n = 0;
    always #10 clk = ~clk;

    wire bclk, ws, dac_sd, led;
    dac_test_top dut (.clk(clk), .rst_n(rst_n), .bclk(bclk), .ws(ws),
                      .dac_sd(dac_sd), .led(led));

    // expected sine table, same as the design: quarter of full scale
    reg [23:0] table_v [0:63];
    integer i;
    real v;
    initial
        for (i = 0; i < 64; i = i + 1) begin
            v = 0.25 * 8388607.0 * $sin(6.283185307179586 * i / 64.0);
            if (v >= 0) table_v[i] = $rtoi(v + 0.5);
            else        table_v[i] = -$rtoi(-v + 0.5);
        end

    // DAC model: MSB one BCK after LCK changes, data latched on BCK rising
    reg        ws_last = 1'b1;
    integer    pos = 99;
    reg [23:0] shreg = 0, left = 0, prev = 0;
    integer    frames = 0, errors = 0, k = -1, j;

    always @(posedge bclk) begin
        if (ws !== ws_last) pos = 0; else pos = pos + 1;
        if (pos >= 1 && pos <= 24) shreg = {shreg[22:0], dac_sd};
        if (pos == 24 && ws == 1'b0) left = shreg;
        if (pos == 24 && ws == 1'b1) begin
            if (shreg !== left) begin
                errors = errors + 1;
                $display("ERROR: frame %0d left %h right %h differ", frames, left, shreg);
            end
            if (frames == 3) begin                  // lock onto the table position
                for (j = 0; j < 64; j = j + 1)
                    if (table_v[j] === prev && table_v[(j + 1) % 64] === left) k = (j + 1) % 64;
                if (k < 0) begin errors = errors + 1; $display("ERROR: %h not in table", left); end
            end else if (frames > 3) begin
                k = (k + 1) % 64;
                if (left !== table_v[k]) begin
                    errors = errors + 1;
                    $display("ERROR: frame %0d got %h expected %h", frames, left, table_v[k]);
                end
            end
            prev = left;
            frames = frames + 1;
        end
        ws_last = ws;
    end

    initial begin
        #100 rst_n = 1;
        wait (frames == 203);
        if (errors == 0) $display("PASS: dac_test_top, 200 frames, tone in order on both channels");
        else             $display("FAIL: dac_test_top, %0d errors", errors);
        $finish;
    end
endmodule
