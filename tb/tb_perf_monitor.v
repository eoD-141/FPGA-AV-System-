// ============================================================================
// tb_perf_monitor.v  --  Known inputs, expected readings:
//   rx_byte every 4 clocks (100 Mbps)  -> tput_x10 = 1000
//   rx_byte every 9 clocks             -> 1024000/9 = 113777 bytes >> 8 = 444 (44.4 Mbps = 50 MHz / 9 x 8 bits)
//   256 latency samples of 1000..1255 ticks -> avg 1127.5 -> (1127*1311)>>16 = 22 us,
//                                              min 20 us, max 25 us
//   timestamp counts one per clock.
// ============================================================================
`timescale 1ns/1ps
module tb_perf_monitor;
    reg clk = 0; always #10 clk = ~clk;
    reg rst = 1, rx_byte = 0, lv = 0;
    reg [31:0] lat = 0;
    wire [31:0] ts; wire [15:0] tput, lavg, lmin, lmax;
    perf_monitor dut (.clk(clk), .rst(rst), .rx_byte(rx_byte), .latency(lat), .latency_valid(lv),
        .timestamp(ts), .tput_x10(tput), .lat_avg_us(lavg), .lat_min_us(lmin), .lat_max_us(lmax));
    integer errors = 0, period = 4, c = 0, i;
    reg [31:0] t0;
    always @(posedge clk) begin c = (c + 1) % period; rx_byte <= (c == 0); end
    initial begin
        repeat (3) @(posedge clk); rst <= 0;
        @(posedge clk); t0 = ts; repeat (100) @(posedge clk);
        if (ts - t0 != 100) begin errors = errors + 1; $display("ERROR timestamp"); end
        // latency samples
        for (i = 0; i < 256; i = i + 1) begin @(negedge clk); lv = 1; lat = 1000 + i; end
        @(negedge clk); lv = 0;
        repeat (4) @(posedge clk);                  // store, convert (perf_monitor pipeline)
        if (lavg != 22 || lmin != 20 || lmax != 25 ) begin
            errors = errors + 1; $display("ERROR latency avg %0d min %0d max %0d", lavg, lmin, lmax);
        end
        $display("  latency: avg %0d us, min %0d us, max %0d us", lavg, lmin, lmax);
        // Near and past the top of the range (latency is kept in 22 bits):
        // 254 samples of 3 000 000 ticks (60 012 us), one of 4 194 303 (the
        // largest kept, 83 902 us -> 65535) and one of 2^32-1
        // -> min 60012, max 65535, average "over range" 65535
        for (i = 0; i < 256; i = i + 1) begin
            @(negedge clk); lv = 1;
            lat = (i == 7) ? 32'hFFFF_FFFF : (i == 100) ? 32'd4_194_303 : 32'd3_000_000;
        end
        @(negedge clk); lv = 0; repeat (4) @(posedge clk);
        if (lavg != 65535 || lmin != 60012 || lmax != 65535) begin
            errors = errors + 1; $display("ERROR range top: avg %0d min %0d max %0d", lavg, lmin, lmax);
        end
        // All 256 at 3 276 000 ticks, just below the top of the range: 65533
        for (i = 0; i < 256; i = i + 1) begin @(negedge clk); lv = 1; lat = 32'd3_276_000; end
        @(negedge clk); lv = 0; repeat (4) @(posedge clk);
        if (lavg != 65533 || lmin != 65533 || lmax != 65533) begin
            errors = errors + 1; $display("ERROR just below the top: avg %0d min %0d max %0d", lavg, lmin, lmax);
        end
        $display("  latency range top: over-range sample -> avg/max 65535, min 60012; 3276000 ticks -> 65533 us");
        repeat (2 * 1024000) @(posedge clk);
        if (tput != 1000) begin errors = errors + 1; $display("ERROR tput %0d", tput); end
        $display("  one byte per 4 clocks -> %0d (Mbps x 10)", tput);
        period = 9;
        repeat (2 * 1024000) @(posedge clk);
        if (tput != 444) begin errors = errors + 1; $display("ERROR tput %0d", tput); end
        $display("  one byte per 9 clocks -> %0d (Mbps x 10)", tput);
        $display("tb_perf_monitor: errors=%0d -> %s", errors, errors ? "FAIL" : "PASS");
        $finish;
    end
endmodule
