// ============================================================================
// tb_hmi_status.v  --  The PC dashboard's status block on its own, read the
//                      way the PC reads it: one 32-bit page at a time.
//   1. known pulse counts on every event input appear in the right words;
//      levels, readings, switches, keys and LEDs land in w0/w12/w13/w14;
//      every page number comes back as the page echo (probe[35:32]);
//   2. the snapshot does not move between snapshots; the snapshot number
//      counts up;
//   3. the sticky FIFO flag counts once per rising edge;
//   4. clear empties the counters;
//   5. a counter saturates at 2^32-1, also when a held event and a new one
//      land on the same clock at 2^32-2;
//   6. an event at every clock offset -3 .. +20 around a snapshot request is
//      never lost and the snapshot shows either the old or the new count;
//   7. all 11 event inputs pulsing on the same clock, many times;
//   8. snap toggled again while the copy is running: a second snapshot
//      follows (number +2);
//   9. reset in the middle of a copy; a snap level already toggled before
//      reset gives no snapshot after it;
//  10. random soak: 6,000 clocks of random events on all 11 inputs (half the
//      clocks busy) with a snapshot every 150-300 clocks: every snapshot
//      word lies between the reference count at the request and at the end
//      of the copy, and the final counts equal the reference exactly; no
//      pending count ever wraps.
// ============================================================================
`timescale 1ns/1ps
module tb_hmi_status;
    reg clk = 0; always #10 clk = ~clk;
    reg rst = 1, clear_n = 1, snap = 0;
    reg [11:0] ev = 0;                       // {sticky, fb_ovf, late, miss, udp, ip, rxe, size, mac, fcs, ok, sent}
    reg link = 1, lclk = 1, lock = 1;
    reg [9:0] sw_used = 10'h2A5, sw_phys = 10'h15A, leds = 10'h3C3;
    reg [1:0] key = 2'b10;
    reg [3:0] page = 0;
    wire [35:0] probe;
    hmi_status #(.SDRAM_MODE(1)) dut (
        .clk(clk), .rst(rst), .clear_n(clear_n), .snap_async(snap),
        .line_sent(ev[0]), .frame_ok(ev[1]), .fcs_err(ev[2]), .mac_drop(ev[3]), .size_err(ev[4]),
        .rx_err(ev[5]), .ip_err(ev[6]), .udp_drop(ev[7]), .line_missing(ev[8]), .tx_late(ev[9]),
        .fb_overflow(ev[10]), .rx_fifo_sticky(ev[11]),
        .link_up(link), .link_clk_ok(lclk), .pll_locked(lock), .frame_id(16'hBEEF),
        .tput_x10(16'd90), .lat_avg_us(16'd31), .lat_min_us(16'd29), .lat_max_us(16'd35),
        .sw_used(sw_used), .sw_phys_async(sw_phys), .key_async(key), .leds(leds),
        .page_async(page), .probe(probe));

    integer errors = 0, i, k, off;
    // Read one page as the PC does: set the page, wait (the PC waits ms), read
    function [31:0] dummy(input integer x); dummy = 0; endfunction
    reg [31:0] wv;
    task rd(input integer n);
        begin
            page = n; repeat (6) @(posedge clk);
            if (probe[35:32] !== n[3:0]) begin
                errors = errors + 1; $display("ERROR page echo %0d for page %0d", probe[35:32], n);
            end
            wv = probe[31:0];
        end
    endtask
    task expect(input integer n, input [31:0] v);
        begin rd(n); if (wv !== v) begin errors = errors + 1; $display("ERROR w%0d = %h, expected %h", n, wv, v); end end
    endtask
    task take; begin snap = ~snap; repeat (24) @(posedge clk); end endtask
    task pulses(input integer bit, input integer n);
        for (k = 0; k < n; k = k + 1) begin @(negedge clk); ev[bit] = 1; @(negedge clk); ev[bit] = 0; end
    endtask
    // The counters live in a RAM inside hmi_status, brought up to date one
    // per clock in turn: the true count is the RAM word (0 if stale after a
    // clear) plus the events still pending. Valid outside a copy.
    function [31:0] live(input integer n);
        live = (dut.stale[n] ? 32'd0 : dut.cnt[n]) + dut.pend[n];
    endfunction
    // Set a counter, at a clock where the RAM is not reading or writing it
    task poke(input integer n, input [31:0] v);
        begin
            @(negedge clk);
            while ((dut.b_v && dut.b_i == n) || (dut.rd_go && dut.rd_addr == n)) @(negedge clk);
            dut.cnt[n] = v; dut.stale[n] = 1'b0;
        end
    endtask
    reg [7:0] seq;
    task get_seq; begin rd(0); seq = wv[7:0]; end endtask

    integer before, after, fails6 = 0, fails10 = 0, wraps = 0, n2;
    reg soak = 0;
    reg [31:0] refc [0:10], lo [0:10], hi [0:10];
    // Soak driver: random events on the 11 pulse inputs, half the clocks
    always @(negedge clk) if (soak) ev[10:0] <= ($urandom % 2) ? $urandom : 11'd0;
    // Reference: count every event the DUT sees on a rising edge
    always @(posedge clk) if (soak) for (n2 = 0; n2 < 11; n2 = n2 + 1) if (ev[n2]) refc[n2] = refc[n2] + 1;
    // A pending count must never wrap
    always @(posedge clk) for (n2 = 0; n2 < 11; n2 = n2 + 1)
        if (dut.pend[n2] == 5'd31 && dut.ev[n2]) begin wraps = wraps + 1; $display("ERROR: pending count %0d would wrap", n2); end
    initial begin
        snap = 1;                            // a level left over from before reset
        repeat (3) @(posedge clk); rst <= 0; repeat (30) @(posedge clk);
        get_seq;
        if (seq !== 0) begin errors = errors + 1; $display("ERROR: snapshot %0d taken for the level present at reset", seq); end

        // 1. counts 3, 5, 7, ... per event input w1..w10; fb_overflow 2 pulses
        for (i = 0; i < 10; i = i + 1) pulses(i, 3 + 2*i);
        pulses(10, 2);
        @(negedge clk); ev[11] = 1; repeat (20) @(negedge clk);   // sticky: one event
        take;
        expect(0, {16'hBEEF, 4'b1111, 4'd2, 8'd1});
        for (i = 0; i < 10; i = i + 1) expect(i + 1, 3 + 2*i);
        expect(11, 3);
        expect(12, {16'd31, 16'd90});
        expect(13, {16'd35, 16'd29});
        expect(14, {leds, key, sw_phys, sw_used});
        rd(15);                              // unused page: echo must still be right

        // 2. frozen between snapshots
        pulses(1, 4); link = 0;
        expect(2, 5);
        take;
        expect(2, 9); expect(0, {16'hBEEF, 4'b1110, 4'd2, 8'd2});

        // 3. sticky flag: falls and rises twice more -> two more events
        @(negedge clk); ev[11] = 0; repeat (3) @(negedge clk); ev[11] = 1; repeat (3) @(negedge clk);
        ev[11] = 0; repeat (3) @(negedge clk); ev[11] = 1; repeat (3) @(negedge clk);
        take; expect(11, 5);

        // 4. clear
        @(negedge clk); clear_n = 0; @(negedge clk); clear_n = 1;
        take;
        for (i = 1; i < 12; i = i + 1) expect(i, 0);
        expect(0, {16'hBEEF, 4'b1110, 4'd2, 8'd4});

        // 5. saturation, plain and with a held event + a new event together
        poke(0, 32'hFFFF_FFFE);
        pulses(0, 3); take; expect(1, 32'hFFFF_FFFF);
        poke(2, 32'hFFFF_FFFD);
        snap = ~snap;                         // copy starts ~3 clocks later
        repeat (5) @(negedge clk); ev[2] = 1; @(negedge clk); ev[2] = 0;   // held (during the copy)
        wait (!dut.copying); @(negedge clk);
        ev[2] = 1; @(negedge clk); ev[2] = 0;                 // a new one right after
        repeat (14) @(negedge clk);                           // one full round of the adder
        if (live(2) !== 32'hFFFF_FFFF) begin errors = errors + 1; $display("ERROR: saturation with held event: %h", live(2)); end
        poke(2, 32'hFFFF_FFFC);           // held + new on the very same clock
        snap = ~snap;
        wait (dut.copying); repeat (2) @(negedge clk); ev[2] = 1; @(negedge clk); ev[2] = 0;
        wait (!dut.copying); #1 ev[2] = 1; @(posedge clk); #1 ev[2] = 0;   // high on the first clock after the copy
        repeat (14) @(negedge clk);
        if (live(2) !== 32'hFFFF_FFFE) begin errors = errors + 1; $display("ERROR: held + new on one clock: %h, expected fffffffe", live(2)); end
        repeat (30) @(posedge clk);

        // 6. one event at every clock offset around a snapshot request
        @(negedge clk); clear_n = 0; @(negedge clk); clear_n = 1;
        for (off = -3; off <= 20; off = off + 1) begin
            before = live(1);
            if (off < 0) begin
                @(negedge clk); ev[1] = 1; @(negedge clk); ev[1] = 0;
                repeat (-off - 1) @(negedge clk);
                snap = ~snap;
            end else begin
                @(negedge clk); snap = ~snap;
                repeat (off) @(negedge clk);
                ev[1] = 1; @(negedge clk); ev[1] = 0;
            end
            repeat (30) @(negedge clk);
            after = live(1);
            rd(2);
            if (after != before + 1 || (wv != before && wv != before + 1)) begin
                fails6 = fails6 + 1;
                if (fails6 < 4) $display("ERROR offset %0d: count %0d -> %0d, snapshot %0d", off, before, after, wv);
            end
        end
        if (fails6) errors = errors + 1;
        else $display("  part 6: events at offsets -3..+20 around a snapshot: none lost, snapshot always old or new");

        // 7. all 11 inputs on the same clock, 50 times, across 3 snapshots
        @(negedge clk); clear_n = 0; @(negedge clk); clear_n = 1;
        for (k = 0; k < 50; k = k + 1) begin
            @(negedge clk); ev[10:0] = 11'h7FF; @(negedge clk); ev[10:0] = 0;
            if (k == 10 || k == 25 || k == 40) snap = ~snap;
            repeat (k % 7) @(negedge clk);
        end
        repeat (30) @(negedge clk);
        take;
        for (i = 1; i <= 11; i = i + 1) if (i != 11) expect(i, 50);
        expect(11, 50);                      // fb_overflow alone (sticky stays high: no new edge)

        // 8. snap toggled again during the copy -> two snapshots
        get_seq; before = seq;
        @(negedge clk); snap = ~snap; repeat (6) @(negedge clk); snap = ~snap;
        repeat (60) @(posedge clk);
        get_seq;
        if (seq !== ((before + 2) & 8'hFF)) begin errors = errors + 1; $display("ERROR: double snap gave number %0d after %0d", seq, before); end

        // 9. reset in the middle of a copy, then the design works again
        @(negedge clk); snap = ~snap; repeat (8) @(negedge clk);
        rst = 1; repeat (3) @(negedge clk); rst = 0; repeat (10) @(negedge clk);
        if (dut.copying) begin errors = errors + 1; $display("ERROR: still copying after reset"); end
        pulses(3, 7); take;
        expect(4, 7); get_seq;
        if (seq !== 8'd1) begin errors = errors + 1; $display("ERROR: snapshot number %0d after reset, expected 1", seq); end

        // 10. random soak against a reference count
        @(negedge clk); clear_n = 0; @(negedge clk); clear_n = 1;
        for (i = 0; i < 11; i = i + 1) refc[i] = 0;
        soak = 1; fails10 = 0;
        for (k = 0; k < 30; k = k + 1) begin
            repeat (150 + ($urandom % 150)) @(negedge clk);
            for (i = 0; i < 11; i = i + 1) lo[i] = refc[i];
            snap = ~snap;
            @(negedge clk); wait (dut.copying); wait (!dut.copying); @(negedge clk);
            for (i = 0; i < 11; i = i + 1) hi[i] = refc[i];
            for (i = 0; i < 11; i = i + 1) begin
                rd(i + 1);
                if (wv < lo[i] || wv > hi[i]) begin
                    fails10 = fails10 + 1;
                    if (fails10 < 4) $display("ERROR soak: w%0d = %0d, reference %0d .. %0d", i + 1, wv, lo[i], hi[i]);
                end
            end
        end
        soak = 0; @(negedge clk); ev[10:0] = 0; repeat (20) @(negedge clk);
        for (i = 0; i < 11; i = i + 1) if (live(i) !== refc[i]) begin
            fails10 = fails10 + 1; $display("ERROR soak: counter %0d = %0d, reference %0d", i, live(i), refc[i]);
        end
        if (fails10 || wraps) errors = errors + 1;
        else $display("  part 10: random soak, 30 snapshots, counts exact (reference %0d events on w2)", refc[1]);

        $display("tb_hmi_status: errors=%0d -> %s", errors, errors ? "FAIL" : "PASS");
        $finish;
    end
    initial begin #5_000_000; $display("tb_hmi_status: TIMEOUT -> FAIL"); $finish; end
endmodule
