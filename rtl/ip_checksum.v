// ============================================================================
// ip_checksum.v  --  16-bit ones' complement accumulator for the IPv4 header
//                    checksum (Eyad, Wave 1 row 5; handbook Section 8.4).
//
// How it works:
//   clr = 1 : sum <= 0 (start a new header).
//   en  = 1 : sum <= sum + word, and any carry out of bit 15 is added back in
//             at bit 0 ("end-around carry"). One 16-bit word per clock.
//   To make the checksum field, add the 10 header words with the checksum
//   field set to 0, then send ~sum. To check a received header, add all 10
//   words including the checksum: a correct header gives sum = 16'hFFFF.
//   If clr and en are both 1, the sum restarts with this word.
// ============================================================================
module ip_checksum (
    input  wire        clk,
    input  wire        rst,          // Synchronous active-high reset
    input  wire        clr,          // Restart the sum
    input  wire        en,           // Add word this clock
    input  wire [15:0] word,         // Next 16-bit header word
    output reg  [15:0] sum = 16'd0   // Running ones' complement sum
);
    wire [15:0] base = clr ? 16'd0 : sum;
    wire [16:0] raw  = {1'b0, base} + {1'b0, word};
    wire [15:0] fold = raw[15:0] + {15'd0, raw[16]};   // end-around carry (cannot carry again)

    always @(posedge clk) begin
        if (rst)      sum <= 16'd0;
        else if (en)  sum <= fold;
        else if (clr) sum <= 16'd0;
    end
endmodule
