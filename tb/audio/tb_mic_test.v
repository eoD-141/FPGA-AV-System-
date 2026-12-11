`timescale 1ns/1ps
// Testbench for mic_test_top: a behavioral INMP441 sends a 1 kHz sine.
// Phase 1: amplitude 100000 -> LEDR[6:0] on, LEDR[8:7] off.
// Phase 2: silence -> the bar must decay back to all off.
// LEDR9 (FIFO overflow) must never light.
module tb_mic_test;
    reg clk = 0, rst_n = 0;
    always #10 clk = ~clk;

    wire bclk, ws, mic_sd;
    wire [9:0] ledr;
    mic_test_top dut (.clk(clk), .rst_n(rst_n), .mic_sd(mic_sd),
                      .bclk(bclk), .ws(ws), .ledr(ledr));

    // INMP441 model, L/R = GND: data out after BCLK falls, MSB one BCLK after WS
    real amp = 100000.0;
    integer n = 0;
    reg ws_last = 1'b1; integer pos = 99; reg [23:0] word = 0; reg sd_r = 0;
    assign mic_sd = sd_r;
    always @(posedge bclk) begin
        if (ws !== ws_last) begin
            pos = 0;
            if (ws == 1'b0) begin
                word = $rtoi(amp * $sin(6.2831853 * 1000.0 * n / 48828.125));
                n = n + 1;
            end
        end else pos = pos + 1;
        ws_last = ws;
    end
    always @(negedge bclk) begin : mic_out
        integer k; k = pos + 1;
        if (ws_last == 1'b0 && k >= 1 && k <= 24) sd_r <= #60 word[24 - k];
        else                                      sd_r <= #60 1'b0;
    end

    integer errors = 0;
    initial begin
        #100 rst_n = 1;
        #20_000_000;                               // 20 ms of 1 kHz tone
        $display("tone   : LEDR = %b (expect 00_0111_1111)", ledr);
        if (ledr[6:0] !== 7'h7F || ledr[8:7] !== 2'b00) errors = errors + 1;
        amp = 0.0;
        #400_000_000;                              // 0.4 s of silence
        $display("silence: LEDR = %b (expect 00_0000_0000)", ledr);
        if (ledr[8:0] !== 9'd0) errors = errors + 1;
        if (ledr[9]) begin $display("ERROR: FIFO overflow"); errors = errors + 1; end
        if (errors == 0) $display("PASS: mic_test_top, loudness bar and FIFO path work");
        else             $display("FAIL: mic_test_top, %0d errors", errors);
        $finish;
    end
endmodule
