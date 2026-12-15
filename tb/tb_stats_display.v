// ============================================================================
// tb_stats_display.v  --  Known pulse counts appear on the displays:
//   1234 frame_ok, then 7 errors (3 fcs_err, 2 ip_err, 1 udp_drop, and one
//   clock with mac_drop + size_err together = 2) -> 8 errors... counted below.
//   Decodes HEX4..HEX0 back to a number and checks every mode, the decimal
//   point in mode 10, saturation at 65535, clear, the LED hold, and the
//   diagnostic LEDs 7-4.
// ============================================================================
`timescale 1ns/1ps
module tb_stats_display;
    reg clk = 0; always #10 clk = ~clk;
    reg rst = 1, frame_ok = 0, fcs = 0, mac = 0, size = 0, rxe = 0, ipe = 0, udp = 0, link = 1, txa = 0, clear = 1,
        lclk = 1, miss = 0, late = 0, ovf = 0;
    reg [1:0] sel = 0;
    wire [7:0] H0, H1, H2, H3, H4, H5; wire [9:0] LEDR;
    stats_display dut (.clk(clk), .rst(rst), .frame_ok(frame_ok), .fcs_err(fcs), .mac_drop(mac), .size_err(size),
        .rx_err(rxe), .ip_err(ipe), .udp_drop(udp), .link_up(link), .tx_active(txa),
        .link_clk_ok(lclk), .line_missing(miss), .tx_late(late), .rx_overflow(ovf),
        .tput_x10(16'd90), .lat_avg_us(16'd31), .disp_sel(sel), .clear(clear),
        .HEX0(H0), .HEX1(H1), .HEX2(H2), .HEX3(H3), .HEX4(H4), .HEX5(H5), .LEDR(LEDR));

    function integer dig(input [6:0] s);
        case (s)
            7'b1000000: dig = 0; 7'b1111001: dig = 1; 7'b0100100: dig = 2; 7'b0110000: dig = 3;
            7'b0011001: dig = 4; 7'b0010010: dig = 5; 7'b0000010: dig = 6; 7'b1111000: dig = 7;
            7'b0000000: dig = 8; 7'b0010000: dig = 9; 7'b1111111: dig = 0;   // blank
            default: dig = -1000000;
        endcase
    endfunction
    function integer shown(input dummy);
        shown = dig(H4[6:0])*10000 + dig(H3[6:0])*1000 + dig(H2[6:0])*100 + dig(H1[6:0])*10 + dig(H0[6:0]);
    endfunction

    integer errors = 0, i;
    task pulse_ok(input integer n); for (i = 0; i < n; i = i + 1) begin @(negedge clk); frame_ok = 1; @(negedge clk); frame_ok = 0; end endtask
    task check(input [1:0] s, input integer exp_v);
        begin
            @(negedge clk); sel = s; repeat (40) @(negedge clk);   // sequential converter: <= 36 clocks
            if (shown(0) !== exp_v) begin errors = errors + 1; $display("ERROR mode %0d shows %0d, expected %0d", s, shown(0), exp_v); end
            else $display("  mode %0d shows %0d", s, exp_v);
        end
    endtask

    initial begin
        repeat (3) @(posedge clk); rst <= 0;
        pulse_ok(1234);
        @(negedge clk); fcs = 1; @(negedge clk); fcs = 0;
        @(negedge clk); fcs = 1; @(negedge clk); fcs = 0;
        @(negedge clk); fcs = 1; ipe = 1; @(negedge clk); fcs = 0; ipe = 0;
        @(negedge clk); ipe = 1; @(negedge clk); ipe = 0;
        @(negedge clk); udp = 1; rxe = 1; @(negedge clk); udp = 0; rxe = 0;
        @(negedge clk); mac = 1; size = 1; @(negedge clk); mac = 0; size = 0;   // total 9
        check(0, 1234);
        check(1, 9);
        check(2, 90);
        if (H1[7] !== 1'b0) begin errors = errors + 1; $display("ERROR: no decimal point in throughput mode"); end
        if (H2[6:0] !== 7'h7F) begin errors = errors + 1; $display("ERROR: leading zero not blanked"); end
        check(3, 31);
        if (LEDR[3] !== 1 || LEDR[2] !== 1 || LEDR[0] !== 1) begin errors = errors + 1; $display("ERROR LEDs %b", LEDR); end
        // Diagnostic LEDs 7-4: link clock level, then one pulse each, held
        if (LEDR[7:4] !== 4'b0001) begin errors = errors + 1; $display("ERROR diag LEDs at rest %b", LEDR[7:4]); end
        @(negedge clk); miss = 1; late = 1; ovf = 1; lclk = 0; @(negedge clk); miss = 0; late = 0; ovf = 0;
        @(negedge clk);
        if (LEDR[7:4] !== 4'b1110) begin errors = errors + 1; $display("ERROR diag LEDs after pulses %b", LEDR[7:4]); end
        lclk = 1;
        repeat (2400000) @(posedge clk);              // 48 ms: still held (hold is 48.5 to 49.8 ms)
        if (LEDR[3] !== 1 || LEDR[2] !== 1 || LEDR[7:5] !== 3'b111) begin errors = errors + 1; $display("ERROR LEDs released too early %b", LEDR); end
        repeat (100010) @(posedge clk);
        if (LEDR[3] !== 0 || LEDR[2] !== 0) begin errors = errors + 1; $display("ERROR LEDs not released after hold"); end
        if (LEDR[7:4] !== 4'b0001) begin errors = errors + 1; $display("ERROR diag LEDs not released after hold %b", LEDR[7:4]); end
        @(negedge clk); clear = 0; @(negedge clk); clear = 1;
        check(0, 0);
        pulse_ok(1); check(0, 1);
        // saturation
        force dut.good = 16'hFFFE; @(negedge clk); release dut.good;
        pulse_ok(3); check(0, 65535);
        $display("tb_stats_display: errors=%0d -> %s", errors, errors ? "FAIL" : "PASS");
        $finish;
    end
endmodule
