// ============================================================================
// hmi_status.v  --  Status words and counters for the PC dashboard (HMI).
//
// The PC reads and controls the board through the USB-Blaster cable, using
// one In-System Sources and Probes instance (rtl/ip/hmi_jtag.v):
//   - source (PC -> board, 28 bits, JTAG clock domain):
//       [9:0]   sw_val   switch values the PC wants
//       [19:10] sw_mask  1 = this switch follows the PC, 0 = the board switch
//       [20]    clear    1 = clear the counters (same as holding KEY1)
//       [21]    reset    1 = reset the design   (same as holding KEY0)
//       [22]    snap     toggle to take a new snapshot (see below)
//       [23]    spare
//       [27:24] page     which snapshot word the probe shows (see below)
//     top.v applies sw_val/sw_mask, clear and reset in front of the existing
//     switch and key synchronizers, so the rest of the design cannot tell a
//     PC change from a hand on the switch.
//   - probe (board -> PC, 36 bits): [31:0] snapshot word number `page`,
//     [35:32] the page it belongs to (so the PC can tell that its page
//     change has arrived). The PC reads the 15 words one page at a time
//     (hmi/hmi_bridge.tcl does this and hands hmi_app.py the same 480-bit
//     value as before). Paging replaces the 480-bit probe of the DE10-Lite
//     build: a 480-bit altsource_probe plus a 480-bit snapshot register cost
//     about 1 000 logic elements, too many for the EP4CE6's 6 272.
//     Word n of the snapshot:
//       w0   [7:0] snapshot number, [11:8] HMI_VERSION,
//            [15:12] {sdram_mode, pll_locked, link_clk_ok, link_up},
//            [31:16] frame number being sent
//       w1   lines sent (line_scheduler line_taken)
//       w2   good lines received (frame_ok)
//       w3   FCS errors            w4  MAC address drops
//       w5   size errors           w6  MII receive errors
//       w7   IP header errors      w8  UDP drops
//       w9   lines missing         w10 sender late (slot skipped)
//       w11  receive FIFO overflows (mii_rx sticky flag rising, or SDRAM
//            write FIFO full)
//       w12  [15:0] throughput Mbps x 10, [31:16] average latency us
//       w13  [15:0] minimum latency us,   [31:16] maximum latency us
//       w14  [9:0] switches in use (after the PC override),
//            [19:10] physical switches, [21:20] KEY1-0 (1 = released),
//            [31:22] LEDR9-0
//     Counters are 32 bits (the HEX ones are 16 bits and saturate after
//     18 s of good lines) and saturate at 2^32-1. Cleared by reset and by
//     clear (KEY1 or the PC), like the HEX counters.
//
// Counters in block RAM (EP4CE6 trim, Dec 2026): the 11 counters live in
// one M9K block (`cnt`), not in logic. Each counter has a 5-bit pending
// count of events not yet added (`pend`). One adder visits the counters in
// turn, one per clock (read, add the pending events, saturate, write back),
// so each counter is brought up to date every 11 clocks. After a clear, a
// counter whose `stale` bit is set reads as 0 until it is next written.
// Eleven 32-bit counters, adders and saturation in logic used to cost about
// 1 000 logic elements, a sixth of the EP4CE6.
//
// Snapshot: the PC toggles snap. On the clock the copy starts, every
// pending count moves into a frozen copy (`frz`), so the snapshot holds the
// counters exactly as they were at that clock edge. Then, one word per
// clock, the 15 words go into a small RAM (a second M9K block); for a
// counter word the adder adds its frozen events, and the result is written
// back to the counter too. Events that arrive during the copy (16 clocks)
// wait in `pend` and are added afterwards, so no event is lost. The levels
// and readings (w0, w12-w14) are taken during the same 16 clocks (320 ns).
// The RAM is read with the synchronized page number; the probe register
// {page, word} changes only after a page change or a snapshot, both
// requested by the PC, which then waits milliseconds before reading.
// The snapshot number in w0 goes up by one each time, so the PC can tell a
// fresh snapshot from a stale one.
//
// All event inputs are one-clock pulses in clk_sys, except rx_fifo_sticky
// (level, counted on its rising edge) and the levels in w0/w14.
// ============================================================================
module hmi_status #(
    parameter SDRAM_MODE = 0
) (
    input  wire        clk,                 // clk_sys
    input  wire        rst,
    input  wire        clear_n,             // synchronized KEY1 & PC clear, active low
    input  wire        snap_async,          // PC snap bit (JTAG domain)
    // Events (one-clock pulses)
    input  wire        line_sent,
    input  wire        frame_ok,
    input  wire        fcs_err,
    input  wire        mac_drop,
    input  wire        size_err,
    input  wire        rx_err,
    input  wire        ip_err,
    input  wire        udp_drop,
    input  wire        line_missing,
    input  wire        tx_late,
    input  wire        fb_overflow,         // pulse (SDRAM write FIFO)
    input  wire        rx_fifo_sticky,      // level (mii_rx fifo_overflow)
    // Levels and readings, all in clk
    input  wire        link_up,
    input  wire        link_clk_ok,
    input  wire        pll_locked,
    input  wire [15:0] frame_id,
    input  wire [15:0] tput_x10,
    input  wire [15:0] lat_avg_us,
    input  wire [15:0] lat_min_us,
    input  wire [15:0] lat_max_us,
    input  wire [9:0]  sw_used,             // synchronized switches after the override
    input  wire [9:0]  sw_phys_async,       // board switches (asynchronous)
    input  wire [1:0]  key_async,           // board keys (asynchronous)
    input  wire [9:0]  leds,
    input  wire [3:0]  page_async,          // PC page select (JTAG domain)
    output reg  [35:0] probe = 36'd0
);
    localparam [3:0] HMI_VERSION = 4'd2;      // 2: paged probe (RZ-EasyFPGA build)
    localparam       N_CNT       = 11;      // w1 .. w11

    // ---- Synchronizers: snap bit, plus the board switches and keys for display
    wire       snap_s;
    wire [9:0] sw_phys;
    wire [1:0] key;
    sync_2ff u_s_snap (.clk(clk), .rst(rst), .d(snap_async), .q(snap_s));
    genvar g;
    generate
        for (g = 0; g < 10; g = g + 1) begin : g_sw
            sync_2ff u_s (.clk(clk), .rst(rst), .d(sw_phys_async[g]), .q(sw_phys[g]));
        end
        for (g = 0; g < 2; g = g + 1) begin : g_key
            sync_2ff #(.RESET_VAL(1'b1)) u_s (.clk(clk), .rst(rst), .d(key_async[g]), .q(key[g]));
        end
    endgenerate

    // ---- Page select (quasi-static, from the PC) ----
    wire [3:0] page;
    generate
        for (g = 0; g < 4; g = g + 1) begin : g_pg
            sync_2ff u_s (.clk(clk), .rst(rst), .d(page_async[g]), .q(page[g]));
        end
    endgenerate

    // ---- Events ----
    reg  fifo_sticky_d = 1'b0;
    always @(posedge clk) fifo_sticky_d <= rst ? 1'b0 : rx_fifo_sticky;
    wire ovf_ev = fb_overflow | (rx_fifo_sticky & ~fifo_sticky_d);

    wire [N_CNT-1:0] ev = {ovf_ev, tx_late, line_missing, udp_drop, ip_err, rx_err,
                           size_err, mac_drop, fcs_err, frame_ok, line_sent};
    wire clearing = rst || !clear_n;

    // ---- Counter RAM (one M9K) and its one adder ----
    reg  [31:0] cnt [0:15];                  // words 0..10 used
    reg  [4:0]  pend [0:N_CNT-1];            // events not yet in cnt (<= 11 + 17: fits 5 bits)
    reg  [4:0]  frz  [0:N_CNT-1];            // pending events at the snapshot edge
    reg  [N_CNT-1:0] stale = {N_CNT{1'b1}};  // 1 = cleared, the RAM word is old
    integer i;
    initial for (i = 0; i < 16; i = i + 1) cnt[i] = 32'd0;
    initial for (i = 0; i < N_CNT; i = i + 1) begin pend[i] = 5'd0; frz[i] = 5'd0; end

    reg  [31:0] q  = 32'd0;                  // read data, one clock after the address
    reg         b_v = 1'b0;                  // a counter word is in q this clock
    reg         b_cp = 1'b0;                 // ... for the copy (else for the turn-by-turn service)
    reg  [3:0]  b_i = 4'd0;                  // ... which counter
    reg  [3:0]  sv  = 4'd0;                  // next counter to service

    // Snapshot control (below) drives these
    reg        copying = 1'b0;
    reg  [3:0] cpy     = 4'd0;               // word being read (0 .. 14), one clock ahead of the write
    reg        w_v     = 1'b0;               // a snapshot word is written this clock
    reg  [3:0] w_n     = 4'd0;               // ... which word

    wire [4:0]  add_n = b_cp ? frz[b_i] : (pend[b_i] + {4'd0, ev[b_i]});
    wire [31:0] base  = stale[b_i] ? 32'd0 : q;
    wire [32:0] sum   = {1'b0, base} + {28'd0, add_n};
    wire [31:0] wd    = clearing ? 32'd0 : (sum[32] ? 32'hFFFF_FFFF : sum[31:0]);

    // Start of a copy (decided below); service stops issuing the clock before
    wire start;
    wire svc_issue = !copying && !start;

    // Read issue: the copy reads counter (cpy - 1) for words 1..11,
    // otherwise the service reads the next counter in turn
    wire       cp_rd   = copying && cpy >= 4'd1 && cpy <= 4'd11;
    wire       rd_go   = !rst && (cp_rd || svc_issue);
    wire [3:0] rd_addr = cp_rd ? cpy - 4'd1 : sv;

    always @(posedge clk) begin
        if (b_v) cnt[b_i] <= wd;
        q <= cnt[rd_addr];
    end

    integer j2;
    always @(posedge clk) begin
        b_v  <= rd_go;
        b_cp <= cp_rd;
        b_i  <= rd_addr;
        if (rd_go && !cp_rd) sv <= (sv == N_CNT - 1) ? 4'd0 : sv + 4'd1;
        if (b_v) stale[b_i] <= 1'b0;

        for (j2 = 0; j2 < N_CNT; j2 = j2 + 1) begin
            if (clearing) begin
                pend[j2] <= 5'd0;
                frz[j2]  <= 5'd0;
            end else if (start) begin
                // Everything up to this edge goes into the snapshot
                frz[j2]  <= (b_v && !b_cp && b_i == j2) ? 5'd0 : pend[j2] + {4'd0, ev[j2]};
                pend[j2] <= 5'd0;
            end else if (b_v && !b_cp && b_i == j2) begin
                pend[j2] <= 5'd0;                  // added by this clock's write (with ev)
            end else begin
                pend[j2] <= pend[j2] + {4'd0, ev[j2]};
            end
        end
        if (clearing) stale <= {N_CNT{1'b1}};
        if (rst) sv <= 4'd0;
    end

    // ---- Snapshot copy into the RAM ----
    reg       snap_d = 1'b0;
    reg       again  = 1'b0;               // snap toggled again during a copy
    reg [1:0] settle = 2'd0;               // after reset: let snap_s settle, take nothing
    reg [7:0] seq    = 8'd0;
    wire      take   = (snap_s ^ snap_d) && (settle == 2'd3);
    assign    start  = !rst && !copying && (take || again);
    wire [3:0] flags = {SDRAM_MODE != 0, pll_locked, link_clk_ok, link_up};

    reg [31:0] word;
    always @* begin
        case (w_n)
            4'd0:    word = {frame_id, flags, HMI_VERSION, seq};
            4'd12:   word = {lat_avg_us, tput_x10};
            4'd13:   word = {lat_max_us, lat_min_us};
            4'd14:   word = {leds, key, sw_phys, sw_used};
            default: word = wd;                // counter w_n - 1, just added up (same as written back)
        endcase
    end

    reg [31:0] snap_mem [0:15];
    integer j;
    initial for (j = 0; j < 16; j = j + 1) snap_mem[j] = 32'd0;
    always @(posedge clk) if (w_v) snap_mem[w_n] <= word;

    reg [31:0] rd_word = 32'd0;
    reg [3:0]  rd_page = 4'd0;
    always @(posedge clk) begin
        rd_word <= snap_mem[page];
        rd_page <= page;
        probe   <= {rd_page, rd_word};
    end

    always @(posedge clk) begin
        w_v <= 1'b0;
        if (rst) begin
            snap_d  <= snap_s;             // no snapshot for a level left over from before reset
            seq     <= 8'd0;
            copying <= 1'b0;
            cpy     <= 4'd0;
            again   <= 1'b0;
            settle  <= 2'd0;
        end else begin
            snap_d <= snap_s;
            // The snap bit passes 2 flip-flops that were just reset: a level
            // the PC left toggled before the reset is not a new request.
            if (settle != 2'd3) settle <= settle + 2'd1;
            if (copying) begin
                if (take) again <= 1'b1;
                w_v <= 1'b1; w_n <= cpy;           // word cpy is written next clock
                if (cpy == 4'd14) copying <= 1'b0;
                else              cpy <= cpy + 4'd1;
            end else if (start) begin
                again   <= 1'b0;
                seq     <= seq + 8'd1;     // w0 (copied first) carries the new number
                cpy     <= 4'd0;
                copying <= 1'b1;
            end
        end
    end
endmodule
