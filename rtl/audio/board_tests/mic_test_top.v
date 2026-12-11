`timescale 1ns/1ps
// FPGA-1 input-side test (Yusuf's part only, no link needed).
// INMP441 mic -> i2s_clkgen + i2s_rx -> sync_fifo -> LED loudness meter.
// The FIFO is read here the same way the link's packet builder will read it,
// so the whole input path is exercised on the real board.
//   LEDR[8:0] : loudness bar (more LEDs = louder), peak-hold with slow decay
//   LEDR9     : FIFO overflow (must stay OFF)
module mic_test_top (
    input  wire       clk,      // 50 MHz (MAX10_CLK1_50)
    input  wire       rst_n,    // KEY0
    input  wire       mic_sd,   // INMP441 SD
    output wire       bclk,     // INMP441 SCK
    output wire       ws,       // INMP441 WS
    output wire [9:0] ledr
);
    wire srst_n;
    reset_sync_n u_rs (.clk(clk), .arst_n(rst_n), .rst_n(srst_n));

    // ---------- capture (same as tx_board_spi.v) ----------
    wire       bclk_rise, bclk_fall;
    wire [5:0] bit_idx;
    i2s_clkgen u_clk (.clk(clk), .rst_n(srst_n), .bclk(bclk), .ws(ws),
                      .bclk_rise(bclk_rise), .bclk_fall(bclk_fall), .bit_idx(bit_idx));

    wire [23:0] rx_sample;
    wire        rx_right, rx_valid;
    i2s_rx u_rx (.clk(clk), .rst_n(srst_n), .bclk_rise(bclk_rise), .bit_idx(bit_idx),
                 .sd(mic_sd), .sample(rx_sample), .sample_right(rx_right),
                 .sample_valid(rx_valid));

    wire        wr = rx_valid & ~rx_right;   // left channel only (L/R pin to GND)
    wire        fifo_full, fifo_empty, smp_rvalid;
    wire [23:0] smp_rdata;
    wire [8:0]  smp_avail;
    sync_fifo #(.DW(24), .AW(8)) u_fifo (
        .clk(clk), .rst_n(srst_n),
        .winc(wr), .wdata(rx_sample), .wfull(fifo_full),
        .rinc(~fifo_empty), .rdata(smp_rdata), .rvalid(smp_rvalid),
        .rempty(fifo_empty), .count(smp_avail));

    reg fifo_overflow;
    always @(posedge clk or negedge srst_n)
        if (!srst_n)              fifo_overflow <= 1'b0;
        else if (wr && fifo_full) fifo_overflow <= 1'b1;

    // ---------- loudness meter ----------
    wire [22:0] mag = smp_rdata[23] ? ~smp_rdata[22:0] : smp_rdata[22:0]; // |sample|
    reg  [22:0] peak;
    reg  [18:0] tdecay;                      // decay step every 2^19 clocks (~10 ms)
    always @(posedge clk or negedge srst_n) begin
        if (!srst_n) begin
            peak <= 23'd0; tdecay <= 19'd0;
        end else begin
            tdecay <= tdecay + 1'b1;
            if (smp_rvalid && mag > peak) peak <= mag;
            else if (tdecay == 19'd0)     peak <= peak - (peak >> 2);
        end
    end

    // LED k lights when the peak is at least 2^(10+k): about 6 dB per LED
    genvar k;
    generate for (k = 0; k < 9; k = k + 1) begin : bar
        assign ledr[k] = (peak >= (23'd1 << (10 + k)));
    end endgenerate
    assign ledr[9] = fifo_overflow;
endmodule
