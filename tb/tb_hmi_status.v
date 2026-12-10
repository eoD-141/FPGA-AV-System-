// ============================================================================
// tb_hmi_status.v  --  The PC dashboard's status block on its own:
//   known pulse counts on every event input appear in the right probe words
//   after a snapshot; the probe does not move between snapshots; the
//   snapshot number counts up; the sticky FIFO flag counts once; clear
//   empties the counters; a counter saturates at 2^32-1; levels, readings,
//   switches, keys and LEDs land in w0/w12/w13/w14.
// ============================================================================
`timescale 1ns/1ps
module tb_hmi_status;
    reg clk = 0; always #10 clk = ~clk;
    reg rst = 1, clear_n = 1, snap = 0;
    reg [11:0] ev = 0;                       // {sticky, fb_ovf, late, miss, udp, ip, rxe, size, mac, fcs, ok, sent}
    reg link = 1, lclk = 1, lock = 1;
    reg [9:0] sw_used = 10'h2A5, sw_phys = 10'h15A, leds = 10'h3C3;
    reg [1:0] key = 2'b10;
    wire [479:0] probe;
    hmi_status #(.SDRAM_MODE(1)) dut (
        .clk(clk), .rst(rst), .clear_n(clear_n), .snap_async(snap),
        .line_sent(ev[0]), .frame_ok(ev[1]), .fcs_err(ev[2]), .mac_drop(ev[3]), .size_err(ev[4]),
        .rx_err(ev[5]), .ip_err(ev[6]), .udp_drop(ev[7]), .line_missing(ev[8]), .tx_late(ev[9]),
        .fb_overflow(ev[10]), .rx_fifo_sticky(ev[11]),
        .link_up(link), .link_clk_ok(lclk), .pll_locked(lock), .frame_id(16'hBEEF),
        .tput_x10(16'd90), .lat_avg_us(16'd31), .lat_min_us(16'd29), .lat_max_us(16'd35),
        .sw_used(sw_used), .sw_phys_async(sw_phys), .key_async(key), .leds(leds), .probe(probe));

    function [31:0] w(input integer n); w = probe[32*n +: 32]; endfunction
    integer errors = 0, i, k;
    task expect(input integer n, input [31:0] v);
        if (w(n) !== v) begin errors = errors + 1; $display("ERROR w%0d = %h, expected %h", n, w(n), v); end
    endtask
    task take; begin snap = ~snap; repeat (6) @(posedge clk); end endtask
    task pulses(input integer bit, input integer n);
        for (k = 0; k < n; k = k + 1) begin @(negedge clk); ev[bit] = 1; @(negedge clk); ev[bit] = 0; end
    endtask

    initial begin
        repeat (3) @(posedge clk); rst <= 0; repeat (3) @(posedge clk);
        // counts 3, 5, 7, ... per event input w1..w10; fb_overflow 2 pulses
        for (i = 0; i < 10; i = i + 1) pulses(i, 3 + 2*i);
        pulses(10, 2);
        @(negedge clk); ev[11] = 1; repeat (20) @(negedge clk);   // sticky: one event
        take;
        expect(0, {16'hBEEF, 4'b1111, 4'd1, 8'd1});
        for (i = 0; i < 10; i = i + 1) expect(i + 1, 3 + 2*i);
        expect(11, 3);
        expect(12, {16'd31, 16'd90});
        expect(13, {16'd35, 16'd29});
        expect(14, {leds, key, sw_phys, sw_used});
        // frozen between snapshots
        pulses(1, 4); link = 0;
        expect(2, 5);
        take;
        expect(2, 9); expect(0, {16'hBEEF, 4'b1110, 4'd1, 8'd2});
        // clear
        @(negedge clk); clear_n = 0; @(negedge clk); clear_n = 1;
        take;
        for (i = 1; i < 12; i = i + 1) expect(i, 0);
        expect(0, {16'hBEEF, 4'b1110, 4'd1, 8'd3});
        // saturation
        @(negedge clk); dut.cnt[0] = 32'hFFFF_FFFE;
        pulses(0, 3); take; expect(1, 32'hFFFF_FFFF);
        $display("tb_hmi_status: errors=%0d -> %s", errors, errors ? "FAIL" : "PASS");
        $finish;
    end
endmodule
