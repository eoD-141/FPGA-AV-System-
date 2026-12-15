// ============================================================================
// bin2bcd16.v  --  16-bit binary to 5 decimal digits, double dabble
//                  (shift-and-add-3), one bit per clock.
//
// Runs all the time: it takes `bin`, shifts it through the five digit
// registers in 16 clocks, publishes the digits on `bcd`, and starts again
// on the next clock. So `bcd` shows the value `bin` had at most 34 clocks
// earlier (17 clocks per conversion; 0.7 us at 50 MHz, invisible on a
// display).
//
// Why sequential: the combinational version (16 unrolled rows of five
// add-3 cells) cost about 130 logic cells per converter, and the design
// had four of them. That did not fit the EP4CE6 (6 272 logic cells). This
// one is a 36-bit shift register, five add-3 cells and a 5-bit counter
// (about 60 logic cells), and stats_display needs only one.
// ============================================================================
module bin2bcd16 (
    input  wire        clk,
    input  wire [15:0] bin,
    output reg  [19:0] bcd = 20'd0  // {ten-thousands, thousands, hundreds, tens, units}
);
    reg [35:0] s    = 36'd0;        // {digits[19:0], bits still to shift[15:0]}
    reg [4:0]  step = 5'd0;         // 0 = load, 16..1 = shifts left

    // One double-dabble row: every digit of 5 or more gets 3 added, then shift
    function [35:0] dabble(input [35:0] x);
        integer d;
        begin
            dabble = x;
            for (d = 0; d < 5; d = d + 1)
                if (dabble[16 + 4*d +: 4] >= 4'd5) dabble[16 + 4*d +: 4] = dabble[16 + 4*d +: 4] + 4'd3;
            dabble = dabble << 1;
        end
    endfunction

    wire [35:0] s_next = dabble(s);
    always @(posedge clk) begin
        if (step == 5'd0) begin
            s    <= {20'd0, bin};
            step <= 5'd16;
        end else begin
            s    <= s_next;
            step <= step - 5'd1;
            if (step == 5'd1) bcd <= s_next[35:16];
        end
    end
endmodule
