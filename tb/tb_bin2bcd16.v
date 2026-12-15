// ============================================================================
// tb_bin2bcd16.v  --  The sequential converter against a reference, for
//   every 16-bit value (0 .. 65535): set bin, wait 36 clocks (two full
//   conversions, the worst case), compare bcd with the digits of the value.
//   Also: a value that changes in the middle of a conversion is still
//   converted right afterwards.
// ============================================================================
`timescale 1ns/1ps
module tb_bin2bcd16;
    reg clk = 0; always #5 clk = ~clk;
    reg  [15:0] bin = 16'd0;
    wire [19:0] bcd;
    bin2bcd16 dut (.clk(clk), .bin(bin), .bcd(bcd));

    integer v, errors = 0;
    reg [19:0] exp_bcd;
    initial begin
        for (v = 0; v < 65536; v = v + 1) begin
            @(negedge clk); bin = v[15:0];
            repeat (36) @(negedge clk);
            exp_bcd[19:16] = v / 10000 % 10; exp_bcd[15:12] = v / 1000 % 10; exp_bcd[11:8] = v / 100 % 10;
            exp_bcd[7:4]   = v / 10 % 10;    exp_bcd[3:0]   = v % 10;
            if (bcd !== exp_bcd) begin
                errors = errors + 1;
                if (errors < 10) $display("ERROR %0d -> %h, expected %h", v, bcd, exp_bcd);
            end
        end
        // value changed in the middle of a conversion
        @(negedge clk); bin = 16'd12345; repeat (5) @(negedge clk); bin = 16'd54321;
        repeat (36) @(negedge clk);
        if (bcd !== 20'h54321) begin errors = errors + 1; $display("ERROR mid-conversion change -> %h", bcd); end
        $display("tb_bin2bcd16: errors=%0d -> %s", errors, errors ? "FAIL" : "PASS");
        $finish;
    end
endmodule
