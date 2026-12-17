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
    // Latencies are kept in 22 bits (EP4CE6 trim): 2^22-1 ticks = 83.9 ms,
    // more than the 65 535 us the readings can show (3 276 100 ticks), so a
    // longer latency is held at 2^22-1 and still reads 65535 us. Min and max
    // come out the same as with 32 bits. If any sample in a block of 256 was
    // longer than 83.9 ms, the average reads 65535 us too ("over range").
    localparam LW = 22;
    localparam SW = LW + LAT_SAMPLES_LOG2;
    wire [LW-1:0] lat_c = (|latency[31:LW]) ? {LW{1'b1}} : latency[LW-1:0];

    function [15:0] to_us(input [LW-1:0] ticks);
        reg [LW+10:0] p;
        begin
            p = ticks * TICKS_TO_US_MUL;
            to_us = (p[LW+10:16] > 65535) ? 16'hFFFF : p[31:16];
        end
    endfunction

    reg [SW-1:0] sum = {SW{1'b0}};
    reg [LW-1:0] mn  = {LW{1'b1}}, mx = {LW{1'b0}};
    reg [LAT_SAMPLES_LOG2-1:0] n = 0;
    reg          over = 1'b0, end_over = 1'b0;     // a sample in this block was held at 2^22-1
    wire         over_n = over | (|latency[31:LW]);
    wire [SW-1:0] sum_n = sum + {{LAT_SAMPLES_LOG2{1'b0}}, lat_c};
    wire [LW-1:0] mn_n  = (lat_c < mn) ? lat_c : mn;
    wire [LW-1:0] mx_n  = (lat_c > mx) ? lat_c : mx;
    // On the 256th sample the sum, min and max are stored (end_*). Then one
    // shared multiplier converts them to us, one per clock: avg, then min,
    // then max (the end_* words move up one place each clock). Each output
    // changes on its own clock, 2 clocks apart at most. One converter instead
    // of three (17 Dec 2026 trim): 4 multiplier elements instead of 12.
    reg [LW-1:0] end_avg = {LW{1'b0}}, end_min = {LW{1'b0}}, end_max = {LW{1'b0}};
    reg [2:0]  cv = 3'd0;                         // one-hot: converting avg / min / max
    wire [15:0] us = to_us(end_avg);
    always @(posedge clk) begin
        if (rst) begin
            sum <= {SW{1'b0}}; mn <= {LW{1'b1}}; mx <= {LW{1'b0}}; n <= 0; over <= 1'b0;
            lat_avg_us <= 16'd0; lat_min_us <= 16'd0; lat_max_us <= 16'd0;
            cv <= 3'd0;
        end else begin
            cv <= {cv[1:0], 1'b0};
            if (cv[0]) lat_avg_us <= end_over ? 16'hFFFF : us;
            if (cv[1]) lat_min_us <= us;
            if (cv[2]) lat_max_us <= us;
            if (cv[0] | cv[1]) begin end_avg <= end_min; end_min <= end_max; end
            if (latency_valid) begin
                n <= n + 1'b1;
                if (&n) begin                     // 256th sample: publish and restart
                    end_avg <= sum_n[SW-1:LAT_SAMPLES_LOG2];
                    end_min <= mn_n;
                    end_max <= mx_n;
                    end_over <= over_n;
                    cv      <= 3'd1;
                    sum <= {SW{1'b0}}; mn <= {LW{1'b1}}; mx <= {LW{1'b0}}; over <= 1'b0;
                end else begin
                    sum <= sum_n; mn <= mn_n; mx <= mx_n; over <= over_n;
                end
            end
        end
    end

endmodule
