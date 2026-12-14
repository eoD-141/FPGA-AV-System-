// ============================================================================
// seg7_mux.v  --  Drives the RZ-EasyFPGA A2.2's 4-digit multiplexed
//                 seven-segment display from stats_display's HEX outputs.
//
// The board's display is common-anode: a digit is on while its DIG pin is 0
// (it drives a PNP transistor), a segment is lit while its SEG pin is 0;
// SEG[0..6] = a..g, SEG[7] = decimal point; DIG[0] is the rightmost digit,
// DIG[3] the leftmost (RZ-EasyFPGA schematic, display section; community
// board spec github.com/KILLER3UG/CycloneIVSimulations board/board_spec.md
// sections 0h and 5). stats_display's HEXn bytes use the same encoding
// (bit k = segment, active low, bit 7 = dot), so a byte goes to SEG as is.
//
// Shown: HEX3..HEX0 (the four lowest decimal digits). For LABEL_CLKS after
// disp_sel changes (and after reset), the leftmost digit shows the mode
// letter (HEX5: G, E, t, L) instead of HEX3, so the user sees which reading
// the display switched to.
//
// Scanning: each digit is on for SCAN_CLKS - BLANK_CLKS clocks, then every
// digit is off for BLANK_CLKS clocks before the next one (the PNP drivers
// turn off slowly; without the gap the previous digit's segments glow
// faintly on the next digit). 50 000 clocks = 1 ms per digit at 50 MHz:
// 250 Hz per digit, no visible flicker.
// ============================================================================
module seg7_mux #(
    parameter SCAN_CLKS  = 50_000,
    parameter BLANK_CLKS = 1_000,
    parameter LABEL_CLKS = 75_000_000          // 1.5 s at 50 MHz
) (
    input  wire       clk,
    input  wire       rst,
    input  wire [7:0] hex0, hex1, hex2, hex3, hex5,
    input  wire [1:0] disp_sel,
    output reg  [7:0] SEG = 8'hFF,
    output reg  [3:0] DIG = 4'hF
);
    localparam SW = (SCAN_CLKS  > 1) ? $clog2(SCAN_CLKS)  : 1;
    localparam LW = (LABEL_CLKS > 1) ? $clog2(LABEL_CLKS + 1) : 1;

    reg [SW-1:0] t     = {SW{1'b0}};
    reg [1:0]    digit = 2'd0;
    reg [LW-1:0] label = LABEL_CLKS[LW-1:0];
    reg [1:0]    sel_d = 2'd0;

    reg [7:0] pat;
    always @* begin
        case (digit)
            2'd0:    pat = hex0;
            2'd1:    pat = hex1;
            2'd2:    pat = hex2;
            default: pat = (label != 0) ? hex5 : hex3;
        endcase
    end

    always @(posedge clk) begin
        if (rst) begin
            t <= {SW{1'b0}}; digit <= 2'd0;
            label <= LABEL_CLKS[LW-1:0]; sel_d <= disp_sel;
            SEG <= 8'hFF; DIG <= 4'hF;
        end else begin
            sel_d <= disp_sel;
            if (disp_sel != sel_d)  label <= LABEL_CLKS[LW-1:0];
            else if (label != 0)    label <= label - 1'b1;

            if (t == SCAN_CLKS - 1) begin
                t     <= {SW{1'b0}};
                digit <= digit + 2'd1;
            end else begin
                t <= t + 1'b1;
            end

            if (t < SCAN_CLKS - BLANK_CLKS) begin
                SEG <= pat;
                DIG <= ~(4'b0001 << digit);
            end else begin
                SEG <= 8'hFF;
                DIG <= 4'hF;
            end
        end
    end
endmodule
