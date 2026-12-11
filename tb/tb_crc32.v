// ============================================================================
// tb_crc32.v  --  crc32 against Python's zlib.crc32 (crc_vectors.hex):
//                 "123456789" must give CRC_CHECK = 0xCBF43926, then 100 random
//                 frames of 1..299 bytes. en is dropped at random between bytes.
// ============================================================================
`timescale 1ns/1ps
module tb_crc32;
    reg clk = 0;
    always #10 clk = ~clk;
    reg rst = 1, init = 0, en = 0;
    reg [7:0] data = 0;
    wire [31:0] crc;
    crc32 dut (.clk(clk), .rst(rst), .init(init), .en(en), .data(data), .crc(crc));

    reg [15:0] v [0:40000];
    integer nf, f, n, i, p, errors = 0, seed = 7;
    reg [31:0] expv;

    initial begin
        $readmemh("crc_vectors.hex", v);
        repeat (3) @(posedge clk);
        rst <= 0;
        nf = v[0]; p = 1;
        for (f = 0; f < nf; f = f + 1) begin
            n = v[p]; p = p + 1;
            @(negedge clk); init = 1; en = 0;
            @(negedge clk); init = 0;
            for (i = 0; i < n; i = i + 1) begin
                while ($random(seed) % 4 == 0) begin @(negedge clk); en = 0; end
                en = 1; data = v[p + i][7:0];
                @(negedge clk); en = 0;
            end
            p = p + n;
            expv = {v[p], v[p+1]}; p = p + 2;
            if (crc !== expv) begin
                errors = errors + 1;
                $display("ERROR frame %0d (%0d bytes): crc %h expected %h", f, n, crc, expv);
            end
            if (f == 0) $display("  \"123456789\" -> %h (expected cbf43926)", crc);
        end
        $display("tb_crc32: %0d frames, errors=%0d -> %s", nf, errors, errors ? "FAIL" : "PASS");
        $finish;
    end
endmodule
