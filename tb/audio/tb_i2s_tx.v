`timescale 1ns/1ps
// Testbench for i2s_tx with a behavioral I2S DAC model.
// Feeds known samples through the sample_taken handshake and checks that
// the DAC model receives the same values, in order, on both channels.
module tb_i2s_tx;
    reg clk   = 0;
    reg rst_n = 0;
    always #10 clk = ~clk;  // 50 MHz

    wire        bclk, ws, bclk_rise, bclk_fall;
    wire [5:0]  bit_idx;
    wire        dac_sd, sample_taken;

    // ---------------- Test samples ----------------
    localparam N = 16;
    reg [23:0] exp_mem [0:N-1];
    integer i, seed;
    initial begin
        seed       = 99;
        exp_mem[0] = 24'h800000;
        exp_mem[1] = 24'h7FFFFF;
        exp_mem[2] = 24'h000000;
        exp_mem[3] = 24'hFFFFFF;
        for (i = 4; i < N; i = i + 1)
            exp_mem[i] = $random(seed);
    end

    // Feeder: present exp_mem[feed_idx], advance on each sample_taken
    integer    feed_idx = 0;
    wire [23:0] sample_in = (feed_idx < N) ? exp_mem[feed_idx] : 24'd0;
    always @(posedge clk) begin
        if (sample_taken) feed_idx <= feed_idx + 1;
    end

    i2s_clkgen u_clk (
        .clk(clk), .rst_n(rst_n), .bclk(bclk), .ws(ws),
        .bclk_rise(bclk_rise), .bclk_fall(bclk_fall), .bit_idx(bit_idx)
    );

    i2s_tx u_tx (
        .clk(clk), .rst_n(rst_n), .bclk_fall(bclk_fall), .bit_idx(bit_idx),
        .sample_in(sample_in), .sample_taken(sample_taken), .sd(dac_sd)
    );

    // ---------------- I2S DAC model ----------------
    // Reads WS and data on BCLK rising edges, rebuilds each 24-bit word.
    reg        ws_last = 1'b1;
    integer    pos     = 99;
    reg [23:0] dshreg  = 24'd0;
    integer    got_l = 0, got_r = 0, errors = 0;

    always @(posedge bclk) begin
        if (ws !== ws_last) pos = 0;
        else                pos = pos + 1;

        if (pos >= 1 && pos <= 24)
            dshreg = {dshreg[22:0], dac_sd};

        if (pos == 24) begin
            if (ws == 1'b0) begin                       // left word complete
                if (got_l < N) begin
                    if (dshreg !== exp_mem[got_l]) begin
                        $display("ERROR: left %0d got %h, expected %h",
                                 got_l, dshreg, exp_mem[got_l]);
                        errors = errors + 1;
                    end else
                        $display("ok   : left %0d = %h (%0d)",
                                 got_l, dshreg, $signed(dshreg));
                end
                got_l = got_l + 1;
            end else begin                              // right word complete
                if (got_r < N && dshreg !== exp_mem[got_r]) begin
                    $display("ERROR: right %0d got %h, expected %h",
                             got_r, dshreg, exp_mem[got_r]);
                    errors = errors + 1;
                end
                got_r = got_r + 1;
            end
        end
        ws_last = ws;
    end

    initial begin
        #100 rst_n = 1;
        #((N + 2) * 20480);
        if (got_l < N || got_r < N) begin
            $display("ERROR: only %0d left and %0d right words received", got_l, got_r);
            errors = errors + 1;
        end
        if (errors == 0) $display("PASS: i2s_tx, %0d samples on both channels", N);
        else             $display("FAIL: i2s_tx, %0d errors", errors);
        $finish;
    end
endmodule