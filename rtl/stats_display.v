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
// LED_HOLD_CLKS (2 500 000 clocks = 50 ms) after each event so they are
// visible. LEDR9-8 repeat disp_sel. Segments are active low (bit 7 = dot).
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
    input  wire [19:0] tput_bcd,                  // perf_monitor: Mbps x 10, 5 digits
    input  wire [19:0] lat_bcd,                   // perf_monitor: average latency in us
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

    // ---- LED stretchers ----
    reg [21:0] hold_tx = 0, hold_rx = 0, hold_err = 0;
    always @(posedge clk) begin
        if (rst) begin
            hold_tx <= 0; hold_rx <= 0; hold_err <= 0;
        end else begin
            hold_tx  <= tx_active    ? LED_HOLD_CLKS[21:0] : (hold_tx  != 0 ? hold_tx  - 1'b1 : 22'd0);
            hold_rx  <= frame_ok     ? LED_HOLD_CLKS[21:0] : (hold_rx  != 0 ? hold_rx  - 1'b1 : 22'd0);
            hold_err <= (n_err != 0) ? LED_HOLD_CLKS[21:0] : (hold_err != 0 ? hold_err - 1'b1 : 22'd0);
        end
    end
    assign LEDR[0]   = link_up;
    assign LEDR[1]   = hold_tx  != 0;
    assign LEDR[2]   = hold_rx  != 0;
    assign LEDR[3]   = hold_err != 0;
    assign LEDR[7:4] = 4'd0;
    assign LEDR[9:8] = disp_sel;

    // ---- Digits ----
    wire [19:0] good_bcd, errs_bcd;
    bin2bcd16 u_bg (.bin(good), .bcd(good_bcd));
    bin2bcd16 u_be (.bin(errs), .bcd(errs_bcd));

    reg [19:0] d;           // 5 digits to show
    reg [4:0]  min_digits;  // digits never blanked (2 for "x.y")
    reg [6:0]  letter;
    always @(*) begin
        case (disp_sel)
            2'd0:    begin d = good_bcd; min_digits = 5'b00001; letter = 7'b1000010; end // G
            2'd1:    begin d = errs_bcd; min_digits = 5'b00001; letter = 7'b0000110; end // E
            2'd2:    begin d = tput_bcd; min_digits = 5'b00011; letter = 7'b0000111; end // t
            default: begin d = lat_bcd;  min_digits = 5'b00001; letter = 7'b1000111; end // L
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
    wire [4:0] show;
    assign show[4] = nz[4] | min_digits[4];
    assign show[3] = show[4] | nz[3] | min_digits[3];
    assign show[2] = show[3] | nz[2] | min_digits[2];
    assign show[1] = show[2] | nz[1] | min_digits[1];
    assign show[0] = 1'b1;

    wire dot1 = (disp_sel == 2'd2);             // decimal point after the tens digit
    reg [7:0] h0, h1, h2, h3, h4, h5;
    always @(posedge clk) begin
        h0 <= {1'b1, seg(d[3:0])};
        h1 <= {~dot1, show[1] ? seg(d[7:4])   : 7'h7F};
        h2 <= {1'b1,  show[2] ? seg(d[11:8])  : 7'h7F};
        h3 <= {1'b1,  show[3] ? seg(d[15:12]) : 7'h7F};
        h4 <= {1'b1,  show[4] ? seg(d[19:16]) : 7'h7F};
        h5 <= {1'b1, letter};
    end
    assign HEX0 = h0; assign HEX1 = h1; assign HEX2 = h2;
    assign HEX3 = h3; assign HEX4 = h4; assign HEX5 = h5;
endmodule
