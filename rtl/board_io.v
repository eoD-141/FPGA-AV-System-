// ============================================================================
// board_io.v  --  The RZ-EasyFPGA A2.2's four key/DIP nets turned into the
//                 settings the design used to take from the DE10-Lite's ten
//                 slide switches and KEY1.
//
// The board has four push buttons KEY1-KEY4 (pins 88-91) and a 4-position
// DIP switch wired onto the SAME four nets: a pressed key or a DIP switch in
// the ON position pulls the net to 0; each net has a pull-up (RZ-EasyFPGA
// schematic; community board spec github.com/KILLER3UG/CycloneIVSimulations,
// board/board_spec.md section 4). A DIP switch that is ON therefore holds
// its key "pressed". The design uses them like this:
//
//   net 1  DIP1 ON = Board B (role)           (was SW9)
//   net 2  DIP2 ON = loopback                 (was SW8)
//   net 3  KEY3 press: next video source      (was SW1-0)
//          (bars, gradient, square, flat grey: the stored image no longer
//          fits in the EP4CE6's memory)
//   net 4  KEY4 short press (released within LONG_CLKS): next display page
//          (G good frames, E errors, t Mbps, L latency; was SW3-2)
//          KEY4 held LONG_CLKS (1 s) or longer: clear the counters while it
//          stays down (was KEY1), and no page change on release.
//   Keep DIP3 and DIP4 OFF: ON would hold KEY3/KEY4 down (KEY4 would then
//   clear the counters all the time).
// Error injection (SW4, SW6-5) and the VGA test pattern (SW7) have no key:
// the PC dashboard sets them (its switch override, rtl/hmi_status.v).
//
// Every net is synchronized (sync_2ff) and debounced: a new level is taken
// only after it has been stable for DEB_CLKS clocks (20 ms), so contact
// bounce and short glitches never count as a press.
//
// sw_board = {role_b, loopback, 1'b0 (SW7), 2'b00 (SW6-5), 1'b0 (SW4),
//             disp_sel, src_sel}: the same bit positions as the DE10-Lite's
// SW[9:0], so top.v applies the PC override exactly as before.
// ============================================================================
module board_io #(
    parameter DEB_CLKS  = 1_000_000,          // 20 ms at 50 MHz
    parameter LONG_CLKS = 50_000_000          // 1 s at 50 MHz
) (
    input  wire       clk,
    input  wire       rst,
    input  wire [3:0] key_n,                  // pins, asynchronous, 0 = pressed / ON
    output wire [9:0] sw_board,
    output wire       clear_n,                // 0 while KEY4 has been held >= LONG_CLKS
    output wire [3:0] pressed                 // debounced, 1 = pressed / ON (for the PC dashboard)
);
    localparam DW = (DEB_CLKS  > 1) ? $clog2(DEB_CLKS + 1)  : 1;
    localparam LW = (LONG_CLKS > 1) ? $clog2(LONG_CLKS + 1) : 1;

    // ---- Synchronize and debounce each net ----
    // Right after reset the synchronized level is taken as it is (after the
    // two sync flip-flops have filled), so a DIP switch that is ON counts
    // from the start: otherwise the board would run for 20 ms with the
    // wrong role and send to the wrong address.
    wire [3:0] k_s;
    wire [3:0] db;                            // debounced, 1 = pressed
    reg  [1:0] boot = 2'd0;
    always @(posedge clk) boot <= rst ? 2'd0 : (boot == 2'd3 ? boot : boot + 2'd1);
    genvar g;
    generate
        for (g = 0; g < 4; g = g + 1) begin : g_key
            sync_2ff #(.RESET_VAL(1'b1)) u_s (.clk(clk), .rst(rst), .d(key_n[g]), .q(k_s[g]));
            reg [DW-1:0] cnt = {DW{1'b0}};
            reg          d   = 1'b0;
            always @(posedge clk) begin
                if (rst) begin
                    cnt <= {DW{1'b0}};
                    d   <= 1'b0;
                end else if (boot == 2'd2) begin
                    cnt <= {DW{1'b0}};
                    d   <= ~k_s[g];                            // first real sample after reset
                end else if (~k_s[g] == d) begin
                    cnt <= {DW{1'b0}};                         // no change pending
                end else if (cnt == DEB_CLKS - 1) begin
                    cnt <= {DW{1'b0}};
                    d   <= ~k_s[g];                            // stable long enough: take it
                end else begin
                    cnt <= cnt + 1'b1;
                end
            end
            assign db[g] = d;
        end
    endgenerate
    assign pressed = db;

    // ---- Key 3: next source; key 4: next page / long press clears ----
    reg  [3:0]    db_d    = 4'b0000;
    reg  [1:0]    src_sel = 2'd0, disp_sel = 2'd0;
    reg  [LW-1:0] held    = {LW{1'b0}};
    reg           long_k4 = 1'b0;
    always @(posedge clk) begin
        if (rst) begin
            db_d <= 4'b0000; src_sel <= 2'd0; disp_sel <= 2'd0;
            held <= {LW{1'b0}}; long_k4 <= 1'b0;
        end else begin
            db_d <= db;
            if (boot == 2'd3) begin              // a key already down at reset is not a press
                if (db[2] && !db_d[2]) src_sel <= src_sel + 2'd1;           // KEY3 press
                if (db[3]) begin
                    if (held == LONG_CLKS - 1) long_k4 <= 1'b1;
                    else if (!long_k4)         held <= held + 1'b1;
                end else begin
                    if (db_d[3] && !long_k4) disp_sel <= disp_sel + 2'd1;   // KEY4 short press, on release
                    held    <= {LW{1'b0}};
                    long_k4 <= 1'b0;
                end
            end
        end
    end
    assign clear_n  = ~long_k4;
    assign sw_board = {db[0], db[1], 1'b0, 2'b00, 1'b0, disp_sel, src_sel};
endmodule
