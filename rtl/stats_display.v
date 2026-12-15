// ============================================================================
// stats_display.v  --  Counters, seven-segment displays and status LEDs
//                      (Mahmoud, Wave 1 row 2).
//
// 16-bit saturating counters, cleared by clear (KEY1, active low):
//   good  = frame_ok pulses
//   error = fcs_err + mac_drop + size_err + rx_err + ip_err + udp_drop
// disp_sel (SW3-2) chooses what HEX4..HEX0 show, in decimal with leading zeros
// blanked; HEX5 shows the mode letter:
//   00  "G" good frames          01  "E" all errors added
//   10  "t" throughput, Mbps with one decimal (e.g. 9.0)
//   11  "L" average latency in microseconds
// LEDs: 0 link up, 1 sending, 2 receiving, 3 any error; 1-3 are held for
// about LED_HOLD_CLKS (2 500 000 clocks = 50 ms) after each event so they
// are visible: one shared 2^16-clock tick (1.31 ms) and a 6-bit count per
// LED, loaded with LED_HOLD_CLKS >> 16 = 38 ticks, so the hold is 48.5 to
// 49.8 ms. (Six 22-bit counters, one per LED, did not fit the EP4CE6.) LEDR9-8 repeat disp_sel. Segments are active low (bit 7 = dot).
// Diagnostic LEDs (the card leaves LEDR7-4 free; added for board bring-up):
//   4 link clock present (mii_rx), 5 a line went missing (udp_ip_rx),
//   6 the sender skipped a line slot (line_scheduler late),
//   7 a receive FIFO overflowed (mii_rx or the SDRAM write FIFO).
// 5-7 are held like 1-3. 4, 6 and 7 should stay off/on as named in normal
// use; 5 flickers only when frames are lost (for example with SW4 up).
// Digits: the binary value of the chosen mode goes through ONE sequential
// converter (bin2bcd16, 17 clocks per conversion), so a new value or mode
// reaches the HEX outputs within about 36 clocks (under 1 us).
// All inputs must be in clk_sys (disp_sel and clear synchronized by top.v).
// ============================================================================
module stats_display (
    input  wire        clk,
    input  wire        rst,
    input  wire        frame_ok,
    input  wire        fcs_err,
    input  wire        mac_drop,
    input  wire        size_err,
    input  wire        rx_err,
    input  wire        ip_err,
    input  wire        udp_drop,
    input  wire        link_up,
    input  wire        tx_active,
    input  wire        link_clk_ok,               // Diagnostics (LEDR7-4), all in clk
    input  wire        line_missing,
    input  wire        tx_late,
    input  wire        rx_overflow,
    input  wire [15:0] tput_x10,                  // perf_monitor: Mbps x 10
    input  wire [15:0] lat_avg_us,                // perf_monitor: average latency in us
    input  wire [1:0]  disp_sel,
    input  wire        clear,                     // KEY1, active low
    output wire [7:0]  HEX0, HEX1, HEX2, HEX3, HEX4, HEX5,
    output wire [9:0]  LEDR
);
    `include "project_params.vh"

    // ---- Counters ----
    reg  [15:0] good = 16'd0, errs = 16'd0;
    wire [2:0]  n_err = {2'd0, fcs_err} + {2'd0, mac_drop} + {2'd0, size_err} + {2'd0, rx_err} + {2'd0, ip_err} + {2'd0, udp_drop};
    wire [16:0] errs_n = {1'b0, errs} + {14'd0, n_err};
    always @(posedge clk) begin
        if (rst || !clear) begin
            good <= 16'd0; errs <= 16'd0;
        end else begin
            if (frame_ok && good != 16'hFFFF) good <= good + 16'd1;
            errs <= errs_n[16] ? 16'hFFFF : errs_n[15:0];
        end
    end

    // ---- LED stretchers (shared tick, see the header) ----
    localparam [5:0] HOLD_TICKS = LED_HOLD_CLKS >> 16;
    reg  [15:0] pre = 16'd0;
    reg         tick = 1'b0;
    reg  [5:0]  hold_tx = 0, hold_rx = 0, hold_err = 0, hold_miss = 0, hold_late = 0, hold_ovf = 0;
    function [5:0] stretch(input ev, input [5:0] h, input tk);
        stretch = ev ? HOLD_TICKS : ((tk && h != 0) ? h - 6'd1 : h);
    endfunction
    always @(posedge clk) begin
        if (rst) begin
            pre <= 16'd0; tick <= 1'b0;
            hold_tx <= 0; hold_rx <= 0; hold_err <= 0; hold_miss <= 0; hold_late <= 0; hold_ovf <= 0;
        end else begin
            pre  <= pre + 16'd1;
            tick <= (pre == 16'hFFFF);
            hold_miss <= stretch(line_missing, hold_miss, tick);
            hold_late <= stretch(tx_late,      hold_late, tick);
            hold_ovf  <= stretch(rx_overflow,  hold_ovf,  tick);
            hold_tx   <= stretch(tx_active,    hold_tx,   tick);
            hold_rx   <= stretch(frame_ok,     hold_rx,   tick);
            hold_err  <= stretch(n_err != 0,   hold_err,  tick);
        end
    end
    assign LEDR[0]   = link_up;
    assign LEDR[1]   = hold_tx  != 0;
    assign LEDR[2]   = hold_rx  != 0;
    assign LEDR[3]   = hold_err != 0;
    assign LEDR[4]   = link_clk_ok;
    assign LEDR[5]   = hold_miss != 0;
    assign LEDR[6]   = hold_late != 0;
    assign LEDR[7]   = hold_ovf  != 0;
    assign LEDR[9:8] = disp_sel;

    // ---- Digits ----
    // Only the chosen reading is converted (one bin2bcd16 instead of four).
    reg  [15:0] bin = 16'd0;
    wire [19:0] d;          // 5 digits to show
    always @(posedge clk) begin
        case (disp_sel)
            2'd0:    bin <= good;
            2'd1:    bin <= errs;
            2'd2:    bin <= tput_x10;
            default: bin <= lat_avg_us;
        endcase
    end
    bin2bcd16 u_bcd (.clk(clk), .bin(bin), .bcd(d));

    reg [4:0]  min_digits;  // digits never blanked (2 for "x.y")
    reg [6:0]  letter;
    always @(*) begin
        case (disp_sel)
            2'd0:    begin min_digits = 5'b00001; letter = 7'b1000010; end // G
            2'd1:    begin min_digits = 5'b00001; letter = 7'b0000110; end // E
            2'd2:    begin min_digits = 5'b00011; letter = 7'b0000111; end // t
            default: begin min_digits = 5'b00001; letter = 7'b1000111; end // L
        endcase
    end

    function [6:0] seg(input [3:0] v);
        case (v)
            4'd0: seg = 7'b1000000; 4'd1: seg = 7'b1111001; 4'd2: seg = 7'b0100100;
            4'd3: seg = 7'b0110000; 4'd4: seg = 7'b0011001; 4'd5: seg = 7'b0010010;
            4'd6: seg = 7'b0000010; 4'd7: seg = 7'b1111000; 4'd8: seg = 7'b0000000;
            4'd9: seg = 7'b0010000; default: seg = 7'b1111111;
        endcase
    endfunction

    // Leading-zero blanking: digit k is shown if it or any higher digit is non-zero
    wire [4:0] nz = {d[19:16] != 0, d[15:12] != 0, d[11:8] != 0, d[7:4] != 0, d[3:0] != 0};
    wire       show4 = nz[4] | min_digits[4];
    wire       show3 = show4 | nz[3] | min_digits[3];
    wire       show2 = show3 | nz[2] | min_digits[2];
    wire       show1 = show2 | nz[1] | min_digits[1];   // digit 0 is always shown

    wire dot1 = (disp_sel == 2'd2);             // decimal point after the tens digit
    reg [7:0] h0, h1, h2, h3, h4, h5;
    always @(posedge clk) begin
        h0 <= {1'b1, seg(d[3:0])};
        h1 <= {~dot1, show1 ? seg(d[7:4])   : 7'h7F};
        h2 <= {1'b1,  show2 ? seg(d[11:8])  : 7'h7F};
        h3 <= {1'b1,  show3 ? seg(d[15:12]) : 7'h7F};
        h4 <= {1'b1,  show4 ? seg(d[19:16]) : 7'h7F};
        h5 <= {1'b1, letter};
    end
    assign HEX0 = h0; assign HEX1 = h1; assign HEX2 = h2;
    assign HEX3 = h3; assign HEX4 = h4; assign HEX5 = h5;
endmodule
