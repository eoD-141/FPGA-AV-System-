// ============================================================================
// rx_test_top.v  --  TEST ONLY top level: frame_blaster -> jumper wires ->
//                    mii_rx -> mac_rx, with the results on LEDs and HEX displays.
//
// VERILOG SYNTAX PRIMER FOR THIS FILE:
//   - `inout wire [35:0] GPIO` : Pins that can be inputs or outputs. A pin we
//       only read must be driven with `1'bz` (high impedance = "not driving").
//   - `assign GPIO[0] = tx_clk;` : Drives a pin from inside the FPGA.
//   - `function [6:0] hex7(input [3:0] v);` : Combinational look-up that turns
//       a 4-bit value into the 7 segments of one display digit.
//   - `{1'b1, hex7(x)}` : The 8th bit is the decimal point; the DE10-Lite
//       segments are ACTIVE LOW, so 1 = off.
//   - `wire x = ...;` : Declare and assign a wire in one line.
//
// Why this design exists (Omar's handbook, Step 10; integration.md, Part B):
//   It proves the whole receive path on real hardware with nothing but six
//   jumper wires, before Zeyad's transmitter exists:
//       GPIO[0] -> GPIO[20]   clock
//       GPIO[1] -> GPIO[21]   enable
//       GPIO[2] -> GPIO[22]   data 0      ... GPIO[5] -> GPIO[25]   data 3
//
// Board controls and displays:
//   KEY0      reset (hold to reset)          KEY1   clear the counters and LEDR[3]
//   SW4       corrupt one bit in every frame -> every frame must become an FCS error
//   LEDR0     link_up (good frames are arriving)
//   LEDR1     link_clk_ok (the clock on GPIO[20] is running)
//   LEDR2     fifo_overflow (must stay off)
//   LEDR3     an FCS error has been seen since the last KEY1 (sticky)
//   LEDR9..4  bits 21..16 of the good-frame counter (counts visibly, ~1.6 s per step)
//   HEX3..0   FCS error count (hex)          HEX5..4  other errors: size/rx/mac_drop (hex)
//
// Rule:
//   Test tool only. The final design is top.v; nothing here is copied into it
//   except the mii_rx/mac_rx instance blocks.
// ============================================================================
module rx_test_top (
    input  wire        MAX10_CLK1_50,          // 50 MHz board oscillator
    input  wire [1:0]  KEY,                    // Push buttons, active low
    input  wire [9:0]  SW,                     // Slide switches
    output wire [9:0]  LEDR,                   // Red LEDs, active high
    output wire [7:0]  HEX0, HEX1, HEX2, HEX3, HEX4, HEX5, // 7-segment displays, active low
    inout  wire [35:0] GPIO                    // 2x20 expansion header
);
    `include "project_params.vh"

    wire clk = MAX10_CLK1_50;                  // clk_sys

    // ---- Link pins (Handbook Section 8.8) ----
    wire       tx_clk, tx_en;
    wire [3:0] txd;
    assign GPIO[0]     = tx_clk;
    assign GPIO[1]     = tx_en;
    assign GPIO[5:2]   = txd;
    assign GPIO[19:6]  = {14{1'bz}};
    assign GPIO[25:20] = {6{1'bz}};             // Receive pins: inputs, never drive them
    assign GPIO[35:26] = {10{1'bz}};

    wire       eth_rx_clk = GPIO[20];
    wire       eth_rx_dv  = GPIO[21];
    wire [3:0] eth_rxd    = GPIO[25:22];

    // ---- Resets: one reset_sync per clock domain ----
    wire rst, rst_link;
    reset_sync u_rst_sys  (.clk(clk),        .arst_n(KEY[0]), .rst(rst));
    reset_sync u_rst_link (.clk(eth_rx_clk), .arst_n(KEY[0]), .rst(rst_link));

    // ---- Buttons and switches are asynchronous: synchronize them ----
    wire clear_n, corrupt;
    sync_2ff #(.RESET_VAL(1'b1)) u_sync_key1 (.clk(clk), .rst(rst), .d(KEY[1]), .q(clear_n));
    sync_2ff #(.RESET_VAL(1'b0)) u_sync_sw4  (.clk(clk), .rst(rst), .d(SW[4]),  .q(corrupt));

    // ---- Transmitter (test only) ----
    frame_blaster #(.HEX_FILE("test_frame.hex")) u_blaster (
        .clk     (clk),
        .rst     (rst),
        .corrupt (corrupt),
        .tx_clk  (tx_clk),
        .tx_en   (tx_en),
        .txd     (txd)
    );

    // ---- Receive path: exactly the blocks that go into top.v ----
    wire [7:0] mii_byte;
    wire       mii_valid, mii_first, mii_last, link_clk_ok, fifo_overflow;

    mii_rx u_mii_rx (
        .eth_rx_clk    (eth_rx_clk),
        .eth_rx_dv     (eth_rx_dv),
        .eth_rxd       (eth_rxd),
        .rst_link      (rst_link),
        .clk           (clk),
        .rst           (rst),
        .out_byte      (mii_byte),
        .out_valid     (mii_valid),
        .out_first     (mii_first),
        .out_last      (mii_last),
        .link_clk_ok   (link_clk_ok),
        .fifo_overflow (fifo_overflow)
    );

    wire [7:0] rx_data;
    wire       rx_valid, rx_sop, rx_eop, frame_good;
    wire       ev_byte, ev_fcs, ev_mac, ev_size, ev_rx, link_up;

    mac_rx u_mac_rx (
        .clk        (clk),
        .rst        (rst),
        .my_mac     (MAC_B),                   // test_frame.hex is addressed to Board B
        .in_byte    (mii_byte),
        .in_valid   (mii_valid),
        .in_first   (mii_first),
        .in_last    (mii_last),
        .out_data   (rx_data),
        .out_valid  (rx_valid),
        .out_sop    (rx_sop),
        .out_eop    (rx_eop),
        .frame_good (frame_good),
        .out_ready  (1'b1),                    // Nothing downstream yet: always ready
        .rx_byte    (ev_byte),
        .fcs_err    (ev_fcs),
        .mac_drop   (ev_mac),
        .size_err   (ev_size),
        .rx_err     (ev_rx),
        .link_up    (link_up)
    );

    // ---- Counters (cleared by KEY1) ----
    reg [21:0] good_cnt  = 22'd0;               // Good frames
    reg [15:0] fcs_cnt   = 16'd0;               // FCS errors
    reg [7:0]  other_cnt = 8'd0;                // size_err + rx_err + mac_drop
    reg        fcs_seen  = 1'b0;                // Sticky "an FCS error happened"

    always @(posedge clk) begin
        if (rst || !clear_n) begin
            good_cnt  <= 22'd0;
            fcs_cnt   <= 16'd0;
            other_cnt <= 8'd0;
            fcs_seen  <= 1'b0;
        end else begin
            if (frame_good)                                  good_cnt  <= good_cnt + 22'd1;
            if (ev_fcs && fcs_cnt != 16'hFFFF)               fcs_cnt   <= fcs_cnt + 16'd1;
            if ((ev_size || ev_rx || ev_mac) && other_cnt != 8'hFF) other_cnt <= other_cnt + 8'd1;
            if (ev_fcs)                                      fcs_seen  <= 1'b1;
        end
    end

    // ---- LEDs ----
    assign LEDR[0]   = link_up;
    assign LEDR[1]   = link_clk_ok;
    assign LEDR[2]   = fifo_overflow;
    assign LEDR[3]   = fcs_seen;
    assign LEDR[9:4] = good_cnt[21:16];

    // ---- 7-segment displays (segments a..g = bits 0..6, active low) ----
    function [6:0] hex7(input [3:0] v);
        case (v)
            4'h0: hex7 = 7'b1000000;  4'h1: hex7 = 7'b1111001;
            4'h2: hex7 = 7'b0100100;  4'h3: hex7 = 7'b0110000;
            4'h4: hex7 = 7'b0011001;  4'h5: hex7 = 7'b0010010;
            4'h6: hex7 = 7'b0000010;  4'h7: hex7 = 7'b1111000;
            4'h8: hex7 = 7'b0000000;  4'h9: hex7 = 7'b0010000;
            4'hA: hex7 = 7'b0001000;  4'hB: hex7 = 7'b0000011;
            4'hC: hex7 = 7'b1000110;  4'hD: hex7 = 7'b0100001;
            4'hE: hex7 = 7'b0000110;  default: hex7 = 7'b0001110; // F
        endcase
    endfunction

    assign HEX0 = {1'b1, hex7(fcs_cnt[3:0])};
    assign HEX1 = {1'b1, hex7(fcs_cnt[7:4])};
    assign HEX2 = {1'b1, hex7(fcs_cnt[11:8])};
    assign HEX3 = {1'b1, hex7(fcs_cnt[15:12])};
    assign HEX4 = {1'b1, hex7(other_cnt[3:0])};
    assign HEX5 = {1'b1, hex7(other_cnt[7:4])};
endmodule
