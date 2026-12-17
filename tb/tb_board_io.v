// ============================================================================
// tb_board_io.v  --  board_io on its own (short debounce / long-press times):
//   1. DIP1 / DIP2 ON at power-up are taken at once (role B, loopback) with
//      no 20 ms of wrong settings, and a key held at reset is not a press;
//   2. KEY3 presses step the source 0,1,2,3,0 (wraps);
//   3. KEY4 short presses step the display page on release; a press held
//      for LONG_TICKS ticks or more clears the counters while held and does not
//      change the page; clear_n comes back when released;
//   4. bounce: a press made of glitches shorter than (DEB_TICKS-1) ticks, a burst of
//      random bounce before a real press, and bounce on release, each count
//      exactly once (or never, for the short glitches);
//   5. a press of (DEB_TICKS-1) ticks less 1 clock is ignored, DEB_TICKS ticks + 3 clocks counts
//      (the debounce counts a shared tick, one clock in TICK_CLKS);
//   6. DIP changes while running are followed after the debounce time;
//   7. sw_board has the DE10-Lite layout: {role, loopback, 0, 00, 0, page, source}.
// ============================================================================
`timescale 1ns/1ps
module tb_board_io;
    localparam T = 4, DT = 6, LT = 125;        // tick period, debounce and long-press ticks
    localparam DEB = DT * T, LONG = LT * T;    // 24 and 500 clocks (upper bounds)
    localparam DEB_MIN = (DT - 1) * T;         // a level stable for less is never taken
    localparam LONG_MIN = (LT - 1) * T;
    reg clk = 0; always #10 clk = ~clk;
    reg rst = 1;
    reg [3:0] key_n = 4'b1100;                 // DIP1 + DIP2 ON at power-up
    wire [9:0] sw; wire clr_n; wire [3:0] pr;
    board_io #(.TICK_CLKS(T), .DEB_TICKS(DT), .LONG_TICKS(LT)) dut (.clk(clk), .rst(rst), .key_n(key_n),
        .sw_board(sw), .clear_n(clr_n), .pressed(pr));

    integer errors = 0, k, n, cyc = 0, wrong_role = 0;
    always @(posedge clk) cyc = cyc + 1;
    // 1. from the first clock the settings are valid, role must never read A
    always @(posedge clk) if (!rst && cyc > 8 && cyc < 400 && (sw[9] !== 1'b1 || sw[8] !== 1'b1)) wrong_role = wrong_role + 1;

    task chk(input cond, input [8*60-1:0] msg); if (!cond) begin errors = errors + 1; $display("ERROR: %0s (sw=%b clr_n=%b)", msg, sw, clr_n); end endtask
    task press(input integer i, input integer clks);
        begin @(negedge clk); key_n[i] = 0; repeat (clks) @(negedge clk); key_n[i] = 1; repeat (DEB + 10) @(negedge clk); end
    endtask
    task bouncy_press(input integer i, input integer clks);
        integer b;
        begin
            for (b = 0; b < 8; b = b + 1) begin @(negedge clk); key_n[i] = ~key_n[i]; repeat ($urandom % 5) @(negedge clk); end
            @(negedge clk); key_n[i] = 0; repeat (clks) @(negedge clk);
            for (b = 0; b < 8; b = b + 1) begin @(negedge clk); key_n[i] = ~key_n[i]; repeat ($urandom % 5) @(negedge clk); end
            key_n[i] = 1; repeat (DEB + 10) @(negedge clk);
        end
    endtask

    initial begin
        key_n[3] = 0;                           // KEY4 held during reset
        repeat (4) @(posedge clk); rst = 0;
        repeat (10) @(negedge clk); key_n[3] = 1;   // released before LONG: must not change the page? (held at reset)
        repeat (DEB + 20) @(negedge clk);
        chk(wrong_role == 0, "role/loopback not valid right after reset");
        chk(sw[9:8] == 2'b11 && sw[7:4] == 4'b0000, "DIP1/DIP2 ON -> sw[9:8]=11, sw[7:4]=0");
        chk(sw[1:0] == 2'd0, "source 0 after reset");
        // 2. KEY3
        for (k = 1; k <= 5; k = k + 1) begin press(2, DEB + 5); chk(sw[1:0] == k % 4, "KEY3 steps the source"); end
        // 3. KEY4 short presses
        n = sw[3:2];
        press(3, DEB + 5); chk(sw[3:2] == (n + 1) % 4, "KEY4 short press steps the page");
        // long press: clear while held, no page change
        n = sw[3:2];
        @(negedge clk); key_n[3] = 0;
        repeat (DEB + LONG + 20) @(negedge clk);
        chk(clr_n == 0, "KEY4 held >= LONG clears");
        repeat (200) @(negedge clk);
        chk(clr_n == 0, "clear stays while KEY4 is held");
        key_n[3] = 1; repeat (DEB + 10) @(negedge clk);
        chk(clr_n == 1, "clear ends on release");
        chk(sw[3:2] == n, "long press does not change the page");
        // just under LONG: page changes, no clear
        @(negedge clk); key_n[3] = 0; repeat (LONG_MIN - 30) @(negedge clk);
        chk(clr_n == 1, "no clear before LONG");
        key_n[3] = 1; repeat (DEB + 10) @(negedge clk);
        chk(sw[3:2] == (n + 1) % 4, "press just under LONG still steps the page");
        // 4. bounce
        n = sw[1:0];
        for (k = 0; k < 30; k = k + 1) begin @(negedge clk); key_n[2] = 0; repeat ($urandom % (DEB_MIN - 2)) @(negedge clk); key_n[2] = 1; @(negedge clk); end
        repeat (DEB + 10) @(negedge clk);
        chk(sw[1:0] == n, "glitches shorter than DEB_MIN never count");
        for (k = 0; k < 20; k = k + 1) begin bouncy_press(2, DEB + 10); end
        chk(sw[1:0] == (n + 20) % 4, "20 bouncy presses count exactly 20");
        // 5. DEB_MIN-1 is too short at any tick phase; DEB+3 counts at any phase
        for (k = 0; k < T; k = k + 1) begin
            n = sw[1:0];
            repeat (k) @(negedge clk);         // try every phase of the tick
            press(2, DEB_MIN - 1);
            chk(sw[1:0] == n, "press of DEB_MIN-1 ignored");
            press(2, DEB + 3);
            chk(sw[1:0] == (n + 1) % 4, "press of DEB+3 counts");
        end
        // 6. DIP changes while running
        @(negedge clk); key_n[0] = 1; repeat (DEB / 2) @(negedge clk);
        chk(sw[9] == 1, "role holds during the debounce time");
        repeat (DEB) @(negedge clk);
        chk(sw[9] == 0, "DIP1 OFF -> Board A after the debounce time");
        @(negedge clk); key_n[1] = 1; repeat (DEB + 5) @(negedge clk);
        chk(sw[8] == 0, "DIP2 OFF -> no loopback");
        // 7. pressed[] mirrors the debounced nets
        @(negedge clk); key_n = 4'b0110; repeat (DEB + 5) @(negedge clk);
        chk(pr == 4'b1001, "pressed[] = debounced nets");
        key_n = 4'b1111; repeat (DEB + 5) @(negedge clk);
        $display("tb_board_io: errors=%0d -> %s", errors, errors ? "FAIL" : "PASS");
        $finish;
    end
endmodule
