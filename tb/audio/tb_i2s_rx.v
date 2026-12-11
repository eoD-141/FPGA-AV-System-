`timescale 1ns/1ps
// Testbench for i2s_rx with a behavioral INMP441 mic model.
// The mic sends known 24-bit samples on the left channel; the checker
// compares every received left sample and expects silence on the right.
module tb_i2s_rx;
    reg clk   = 0;
    reg rst_n = 0;
    always #10 clk = ~clk;  // 50 MHz

    wire        bclk, ws, bclk_rise, bclk_fall;
    wire [5:0]  bit_idx;
    wire        mic_sd;
    wire [23:0] sample;
    wire        sample_right, sample_valid;

    i2s_clkgen u_clk (
        .clk(clk), .rst_n(rst_n), .bclk(bclk), .ws(ws),
        .bclk_rise(bclk_rise), .bclk_fall(bclk_fall), .bit_idx(bit_idx)
    );

    i2s_rx u_rx (
        .clk(clk), .rst_n(rst_n), .bclk_rise(bclk_rise), .bit_idx(bit_idx),
        .sd(mic_sd), .sample(sample), .sample_right(sample_right),
        .sample_valid(sample_valid)
    );

    // ---------------- Test samples ----------------
    localparam N = 20;
    reg [23:0] exp_mem [0:N-1];
    integer i, seed;
    initial begin
        seed       = 1234;
        exp_mem[0] = 24'h800000;  // most negative
        exp_mem[1] = 24'h7FFFFF;  // most positive
        exp_mem[2] = 24'h000000;  // zero
        exp_mem[3] = 24'hFFFFFF;  // minus one
        for (i = 4; i < N; i = i + 1)
            exp_mem[i] = $random(seed);
    end

    // ---------------- INMP441 mic model (L/R pin = GND) ----------------
    // Reads WS on BCLK rising edges, drives data after BCLK falling edges.
    reg        ws_last = 1'b1;
    integer    pos     = 99;
    integer    mic_idx = 0;
    reg [23:0] word    = 24'd0;
    reg        sd_r    = 1'b0;
    assign mic_sd = sd_r;

    always @(posedge bclk) begin
        if (ws !== ws_last) begin
            pos = 0;                      // channel boundary
            if (ws == 1'b0) begin         // left word starts: load next sample
                word    = (mic_idx < N) ? exp_mem[mic_idx] : 24'd0;
                mic_idx = mic_idx + 1;
            end
        end else begin
            pos = pos + 1;
        end
        ws_last = ws;
    end

    always @(negedge bclk) begin : mic_out
        integer k;
        k = pos + 1;                      // slot that starts at this falling edge
        if (ws_last == 1'b0 && k >= 1 && k <= 24)
            sd_r <= #30 word[24 - k];     // MSB in slot 1, LSB in slot 24
        else
            sd_r <= #30 1'b0;             // silent outside the left word
    end

    // ---------------- Checker ----------------
    integer chk    = 0;
    integer errors = 0;
    always @(posedge clk) begin
        if (sample_valid && !sample_right) begin
            if (chk < N) begin
                if (sample !== exp_mem[chk]) begin
                    $display("ERROR: sample %0d got %h, expected %h",
                             chk, sample, exp_mem[chk]);
                    errors = errors + 1;
                end else begin
                    $display("ok   : sample %0d = %h (%0d)",
                             chk, sample, $signed(sample));
                end
            end
            chk = chk + 1;
        end
        if (sample_valid && sample_right && sample !== 24'd0) begin
            $display("ERROR: right channel not silent, got %h", sample);
            errors = errors + 1;
        end
    end

    initial begin
        #100 rst_n = 1;
        #((N + 2) * 20480);
        if (chk < N) begin
            $display("ERROR: only %0d samples received", chk);
            errors = errors + 1;
        end
        if (errors == 0) $display("PASS: i2s_rx, %0d samples matched", N);
        else             $display("FAIL: i2s_rx, %0d errors", errors);
        $finish;
    end
endmodule