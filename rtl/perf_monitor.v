// ============================================================================
// perf_monitor.v  --  Timestamp, throughput and latency (Mahmoud, Wave 1 row 2).
//
// 1. timestamp: free-running 32-bit counter on clk_sys, sent to udp_ip_tx
//    (and to udp_ip_rx, which subtracts it to get the latency).
// 2. Throughput: rx_byte pulses (mac_rx, one per byte from the cable) are
//    counted over PERF_WINDOW_CLKS = 1 024 000 clocks (20.48 ms), then shifted
//    right by 8: the result is Mbps x 10 (about 90 = 9.0 Mbps), no divider.
//    (bytes * 8 bits / 20.48 ms / 1e6 * 10 = bytes / 256.)
// 3. Latency (udp_ip_rx, in clk_sys ticks): min, max and the average of 256
//    samples (sum >> 8) per block of 256 frames; microseconds =
//    (ticks * 1311) >> 16 (1311 / 65536 = 0.020004 ~ 1/50).
// The decimal digits for the display are made in stats_display (one shared
// converter, bin2bcd16), not here: four converters did not fit the EP4CE6.
// ============================================================================
module perf_monitor (
    input  wire        clk,                       // clk_sys
    input  wire        rst,
    input  wire        rx_byte,                   // mac_rx event
    input  wire [31:0] latency,                   // udp_ip_rx, ticks
    input  wire        latency_valid,

    output reg  [31:0] timestamp   = 32'd0,
    output reg  [15:0] tput_x10    = 16'd0,       // Mbps x 10
    output reg  [15:0] lat_avg_us  = 16'd0,
    output reg  [15:0] lat_min_us  = 16'd0,
    output reg  [15:0] lat_max_us  = 16'd0
);
    `include "project_params.vh"

    // ---- 1. Timestamp ----
    always @(posedge clk) timestamp <= rst ? 32'd0 : timestamp + 32'd1;

    // ---- 2. Throughput ----
    reg [20:0] win   = 21'd0;                     // 0 .. PERF_WINDOW_CLKS-1
    reg  [23:0] bytes = 24'd0;
    wire [23:0] bytes_end = (bytes + {23'd0, rx_byte}) >> 8;
    always @(posedge clk) begin
        if (rst) begin
            win <= 21'd0; bytes <= 24'd0; tput_x10 <= 16'd0;
        end else if (win == PERF_WINDOW_CLKS - 1) begin
            win      <= 21'd0;
            tput_x10 <= bytes_end[15:0];
            bytes    <= 24'd0;
        end else begin
            win <= win + 21'd1;
            if (rx_byte) bytes <= bytes + 24'd1;
        end
    end

    // ---- 3. Latency ----
    function [15:0] to_us(input [31:0] ticks);
        reg [42:0] p;
        begin
            p = ticks * TICKS_TO_US_MUL;
            to_us = (p[42:16] > 27'd65535) ? 16'hFFFF : p[31:16];
        end
    endfunction

    reg [39:0] sum  = 40'd0;
    reg [31:0] mn   = 32'hFFFFFFFF, mx = 32'd0;
    reg [LAT_SAMPLES_LOG2-1:0] n = 0;
    wire [39:0] sum_n = sum + {8'd0, latency};
    wire [31:0] mn_n  = (latency < mn) ? latency : mn;
    wire [31:0] mx_n  = (latency > mx) ? latency : mx;
    // Two steps, for timing: on the 256th sample the 40-bit sum, min and max
    // are stored (end_*), and on the next clock they are converted to us. The
    // add, the multiply and the compare in one clock were among the longest
    // clk_sys paths in Quartus.
    reg [31:0] end_avg = 32'd0, end_min = 32'd0, end_max = 32'd0;
    reg        end_v   = 1'b0;
    always @(posedge clk) begin
        end_v <= 1'b0;
        if (rst) begin
            sum <= 40'd0; mn <= 32'hFFFFFFFF; mx <= 32'd0; n <= 0;
            lat_avg_us <= 16'd0; lat_min_us <= 16'd0; lat_max_us <= 16'd0;
        end else begin
            if (latency_valid) begin
                n <= n + 1'b1;
                if (&n) begin                     // 256th sample: publish and restart
                    end_avg <= sum_n[39:LAT_SAMPLES_LOG2];
                    end_min <= mn_n;
                    end_max <= mx_n;
                    end_v   <= 1'b1;
                    sum <= 40'd0; mn <= 32'hFFFFFFFF; mx <= 32'd0;
                end else begin
                    sum <= sum_n; mn <= mn_n; mx <= mx_n;
                end
            end
            if (end_v) begin
                lat_avg_us <= to_us(end_avg);
                lat_min_us <= to_us(end_min);
                lat_max_us <= to_us(end_max);
            end
        end
    end

endmodule
