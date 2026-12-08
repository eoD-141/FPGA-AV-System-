// ============================================================================
// tb_ip_checksum.v  --  ip_checksum against ref_model.py on 300 random IPv4
//                       headers (ipcsum_vectors.hex). For each header:
//                       1. the sum of the 10 words equals the model's sum;
//                       2. with the model's checksum inserted, the sum is FFFF.
// ============================================================================
`timescale 1ns/1ps
module tb_ip_checksum;
    reg clk = 0;
    always #10 clk = ~clk;
    reg rst = 1, clr = 0, en = 0;
    reg [15:0] word = 0;
    wire [15:0] sum;
    ip_checksum dut (.clk(clk), .rst(rst), .clr(clr), .en(en), .word(word), .sum(sum));

    reg [15:0] v [0:300*12-1];
    integer h, i, errors = 0;
    reg [15:0] exp_sum, csum;

    initial begin
        $readmemh("ipcsum_vectors.hex", v);
        repeat (3) @(posedge clk);
        rst <= 0;
        for (h = 0; h < 300; h = h + 1) begin
            // Pass 1: checksum field = 0
            for (i = 0; i < 10; i = i + 1) begin
                @(negedge clk); clr = (i == 0); en = 1; word = v[h*12 + i];
            end
            @(negedge clk); clr = 0; en = 0;
            exp_sum = v[h*12 + 10]; csum = v[h*12 + 11];
            if (sum !== exp_sum) begin
                errors = errors + 1;
                $display("ERROR header %0d: sum %h expected %h", h, sum, exp_sum);
            end
            // Pass 2: insert the checksum (word 5): the total must be FFFF
            for (i = 0; i < 10; i = i + 1) begin
                @(negedge clk); clr = (i == 0); en = 1; word = (i == 5) ? csum : v[h*12 + i];
            end
            @(negedge clk); clr = 0; en = 0;
            if (sum !== 16'hFFFF) begin
                errors = errors + 1;
                $display("ERROR header %0d: valid header sums to %h, not FFFF", h, sum);
            end
        end
        $display("tb_ip_checksum: 300 headers, errors=%0d -> %s", errors, errors ? "FAIL" : "PASS");
        $finish;
    end
endmodule
