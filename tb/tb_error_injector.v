// ============================================================================
// tb_error_injector.v  --  1. inject_en = 0: output identical to input.
//                          2. inject_en = 1, N = 10 (rate_sel = 01): out of 50
//                             frames exactly 5 differ, each by exactly one bit
//                             (bit 0 of byte 100 after sop).
//                          3. N = 1: every frame damaged. Ready is passed through.
// ============================================================================
`timescale 1ns/1ps
module tb_error_injector;
    reg clk = 0;
    always #10 clk = ~clk;
    reg rst = 1, inject_en = 0, out_ready = 1;
    reg [1:0] rate_sel = 2'd1;
    reg [7:0] in_data = 0;
    reg in_valid = 0, in_sop = 0, in_eop = 0;
    wire [7:0] out_data;
    wire out_valid, out_sop, out_eop, in_ready;

    error_injector dut (.clk(clk), .rst(rst), .inject_en(inject_en), .rate_sel(rate_sel),
        .in_data(in_data), .in_valid(in_valid), .in_sop(in_sop), .in_eop(in_eop), .in_ready(in_ready),
        .out_data(out_data), .out_valid(out_valid), .out_sop(out_sop), .out_eop(out_eop), .out_ready(out_ready));

    integer errors = 0, seed = 3, diff_bits, diff_frames, bad_frames, f, j;
    reg [7:0] d;

    always @(posedge clk) out_ready <= ($random(seed) % 4 != 0);

    // Combinational checks every clock
    always @(negedge clk) begin
        if (out_valid !== in_valid || out_sop !== in_sop || out_eop !== in_eop || in_ready !== out_ready) begin
            errors = errors + 1; $display("ERROR: control signals not passed through");
        end
    end

    task run(input integer frames, input integer len);
        integer x;
        begin
            diff_frames = 0; bad_frames = 0;
            for (f = 0; f < frames; f = f + 1) begin
                diff_bits = 0;
                for (j = 0; j < len; j = j + 1) begin
                    @(negedge clk);
                    d = $random(seed);
                    in_data = d; in_valid = 1; in_sop = (j == 0); in_eop = (j == len - 1);
                    #1;
                    for (x = 0; x < 8; x = x + 1) if (out_data[x] !== d[x]) begin
                        diff_bits = diff_bits + 1;
                        if (j != 100 || x != 0) begin errors = errors + 1; $display("ERROR: wrong bit flipped (byte %0d bit %0d)", j, x); end
                    end
                    while (!out_ready) begin @(negedge clk); #1; end
                    @(posedge clk); #1;
                end
                in_valid = 0;
                if (diff_bits != 0) diff_frames = diff_frames + 1;
                if (diff_bits > 1) bad_frames = bad_frames + 1;
            end
        end
    endtask

    initial begin
        repeat (3) @(posedge clk);
        rst <= 0;
        inject_en = 0; run(20, 302);
        if (diff_frames != 0) begin errors = errors + 1; $display("ERROR: off, but %0d frames changed", diff_frames); end
        $display("  off:          %0d of 20 frames changed (expected 0)", diff_frames);
        inject_en = 1; rate_sel = 2'd1; run(50, 302);
        if (diff_frames != 5 || bad_frames != 0) begin errors = errors + 1; $display("ERROR: N=10 changed %0d frames", diff_frames); end
        $display("  on, N = 10:   %0d of 50 frames changed by one bit (expected 5)", diff_frames);
        rate_sel = 2'd0; run(7, 302);
        if (diff_frames != 7) begin errors = errors + 1; $display("ERROR: N=1 changed %0d frames", diff_frames); end
        $display("  on, N = 1:    %0d of 7 frames changed (expected 7)", diff_frames);
        rate_sel = 2'd0; run(5, 64);   // short frames: byte 100 never reached, nothing changes
        if (diff_frames != 0) begin errors = errors + 1; $display("ERROR: 64-byte frames changed"); end
        $display("tb_error_injector: errors=%0d -> %s", errors, errors ? "FAIL" : "PASS");
        $finish;
    end
endmodule
