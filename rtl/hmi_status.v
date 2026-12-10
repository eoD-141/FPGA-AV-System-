// ============================================================================
// hmi_status.v  --  Status words and counters for the PC dashboard (HMI).
//
// The PC reads and controls the board through the USB-Blaster cable, using
// one In-System Sources and Probes instance (rtl/ip/hmi_jtag.v):
//   - source (PC -> board, 24 bits, JTAG clock domain):
//       [9:0]   sw_val   switch values the PC wants
//       [19:10] sw_mask  1 = this switch follows the PC, 0 = the board switch
//       [20]    clear    1 = clear the counters (same as holding KEY1)
//       [21]    reset    1 = reset the design   (same as holding KEY0)
//       [22]    snap     toggle to take a new snapshot (see below)
//       [23]    spare
//     top.v applies sw_val/sw_mask, clear and reset in front of the existing
//     switch and key synchronizers, so the rest of the design cannot tell a
//     PC change from a hand on the switch.
//   - probe (board -> PC, PROBE_BITS = 480 bits = 15 words of 32 bits),
//     read through `probe` below. Word n is probe[32n+31 : 32n]:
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
// Snapshot: the probe is captured over JTAG at any time, asynchronous to
// clk_sys, so it must never change while it is being shifted out. Every
// word is therefore copied into `probe` (a register) in one clk_sys cycle,
// only when the snap bit from the PC changes (synchronized here). The PC
// toggles snap, then reads the probe: the copy is finished microseconds
// later, long before the read (milliseconds, through quartus_stp). The
// snapshot number in w0 goes up by one each time, so the PC can tell a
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
    output reg  [479:0] probe = 480'd0
);
    localparam [3:0] HMI_VERSION = 4'd1;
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

    // ---- Counters ----
    reg  fifo_sticky_d = 1'b0;
    always @(posedge clk) fifo_sticky_d <= rst ? 1'b0 : rx_fifo_sticky;
    wire ovf_ev = fb_overflow | (rx_fifo_sticky & ~fifo_sticky_d);

    wire [N_CNT-1:0] ev = {ovf_ev, tx_late, line_missing, udp_drop, ip_err, rx_err,
                           size_err, mac_drop, fcs_err, frame_ok, line_sent};
    reg  [31:0] cnt [0:N_CNT-1];
    integer i;
    initial for (i = 0; i < N_CNT; i = i + 1) cnt[i] = 32'd0;
    always @(posedge clk) begin
        for (i = 0; i < N_CNT; i = i + 1) begin
            if (rst || !clear_n)                   cnt[i] <= 32'd0;
            else if (ev[i] && cnt[i] != 32'hFFFF_FFFF) cnt[i] <= cnt[i] + 32'd1;
        end
    end

    // ---- Snapshot ----
    reg       snap_d = 1'b0;
    reg [7:0] seq    = 8'd0;
    wire      take   = snap_s ^ snap_d;
    wire [3:0] flags = {SDRAM_MODE != 0, pll_locked, link_clk_ok, link_up};
    wire [7:0] seq_n = seq + 8'd1;

    always @(posedge clk) begin
        if (rst) begin
            snap_d <= snap_s;              // no snapshot for a level left over from before reset
            seq    <= 8'd0;
        end else begin
            snap_d <= snap_s;
            if (take) begin
                seq <= seq_n;
                probe <= {
                    {leds, key, sw_phys, sw_used},                       // w14
                    {lat_max_us, lat_min_us},                            // w13
                    {lat_avg_us, tput_x10},                              // w12
                    cnt[10], cnt[9], cnt[8], cnt[7], cnt[6], cnt[5],     // w11 .. w6
                    cnt[4],  cnt[3], cnt[2], cnt[1], cnt[0],             // w5  .. w1
                    {frame_id, flags, HMI_VERSION, seq_n}                // w0
                };
            end
        end
    end
endmodule
