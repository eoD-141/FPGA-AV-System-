// ============================================================================
// bin2bcd16.v  --  16-bit binary to 5 decimal digits with the double-dabble
//                  (shift-and-add-3) algorithm. Pure combinational logic; the
//                  loops unroll into a fixed network of adders.
// ============================================================================
module bin2bcd16 (
    input  wire [15:0] bin,
    output reg  [19:0] bcd          // {ten-thousands, thousands, hundreds, tens, units}
);
    integer i, d;
    reg [35:0] s;                    // {bcd[19:0], bin[15:0]}
    always @(*) begin
        s = {20'd0, bin};
        for (i = 0; i < 16; i = i + 1) begin
            for (d = 0; d < 5; d = d + 1)
                if (s[16 + 4*d +: 4] >= 4'd5) s[16 + 4*d +: 4] = s[16 + 4*d +: 4] + 4'd3;
            s = s << 1;
        end
        bcd = s[35:16];
    end
endmodule
