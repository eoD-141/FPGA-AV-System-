// ============================================================================
// tb_seg7_mux.v  --  seg7_mux on its own (short scan times):
//   1. at most one digit is ever on; while no digit is on every segment is
//      off; each digit's gap (all off) is exactly BLANK_CLKS long;
//   2. digit d shows HEXd (d = 0..2) and HEX3 on digit 3, with DIG[0] the
//      rightmost; every byte value 0..255 goes through unchanged (dot too);
//   3. the digits come in order 0,1,2,3,0,... each on for SCAN-BLANK clocks;
//   4. after reset and after every disp_sel change, digit 3 shows HEX5 (the
//      mode letter) for LABEL_CLKS clocks, then HEX3 again; a change during
//      the label restarts it;
//   5. reset in the middle of a scan blanks the display at once.
// ============================================================================
`timescale 1ns/1ps
module tb_seg7_mux;
    localparam SCAN = 20, BLANK = 4, LABEL = 300;
    reg clk = 0; always #10 clk = ~clk;
    reg rst = 1;
    reg [7:0] h0 = 8'h11, h1 = 8'h22, h2 = 8'h33, h3 = 8'h44, h5 = 8'h55;
    reg [1:0] sel = 0;
    wire [7:0] SEG; wire [3:0] DIG;
    seg7_mux #(.SCAN_CLKS(SCAN), .BLANK_CLKS(BLANK), .LABEL_CLKS(LABEL)) dut (
        .clk(clk), .rst(rst), .hex0(h0), .hex1(h1), .hex2(h2), .hex3(h3), .hex5(h5),
        .disp_sel(sel), .SEG(SEG), .DIG(DIG));

    integer errors = 0, on_run = 0, off_run = 0, last_d = 3, cyc = 0, label_seen = 0, hex3_seen = 0;
    integer label_start = 0, first_hex3 = -1;
    function integer which(input [3:0] dg);
        case (dg) 4'b1110: which = 0; 4'b1101: which = 1; 4'b1011: which = 2; 4'b0111: which = 3; default: which = -1; endcase
    endfunction
    always @(posedge clk) if (rst) begin
        on_run = 0; off_run = 0; last_d = 3; cyc = 0;     // a reset cuts the scan short: start counting again
    end else begin
        cyc = cyc + 1;
        if (DIG == 4'hF) begin
            if (SEG !== 8'hFF) begin errors = errors + 1; $display("ERROR: segments %h lit with no digit on", SEG); end
            if (on_run) begin
                if (on_run != SCAN - BLANK && cyc > SCAN + 2) begin errors = errors + 1; $display("ERROR: digit on for %0d clocks", on_run); end
                on_run = 0;
            end
            off_run = off_run + 1;
        end else begin
            if (which(DIG) < 0) begin errors = errors + 1; $display("ERROR: DIG = %b", DIG); end
            if (off_run) begin
                if (off_run != BLANK && cyc > SCAN + 2) begin errors = errors + 1; $display("ERROR: gap of %0d clocks", off_run); end
                if (which(DIG) != (last_d + 1) % 4) begin errors = errors + 1; $display("ERROR: digit %0d after %0d", which(DIG), last_d); end
                off_run = 0;
            end
            last_d = which(DIG);
            on_run = on_run + 1;
        end
    end

    integer v, k, t0;
    task wait_digit(input integer d); begin
        while (which(DIG) != d) @(posedge clk);
    end endtask
    initial begin
        repeat (3) @(posedge clk); rst = 0;
        // 4. label after reset
        wait_digit(3); #1;
        if (SEG !== h5) begin errors = errors + 1; $display("ERROR: no label after reset (%h)", SEG); end
        repeat (LABEL + 2*SCAN*4) @(posedge clk);
        wait_digit(3); #1;
        if (SEG !== h3) begin errors = errors + 1; $display("ERROR: label still shown after LABEL_CLKS (%h)", SEG); end
        // 2. every byte value through every digit
        for (v = 0; v < 256; v = v + 1) begin
            h0 = v; h1 = v ^ 8'hFF; h2 = {v[3:0], v[7:4]}; h3 = v + 1;
            for (k = 0; k < 4; k = k + 1) begin
                wait_digit(k); @(posedge clk); #1;           // SEG follows its digit one clock later at most
                if (which(DIG) == k) begin
                    if (SEG !== ((k == 0) ? h0 : (k == 1) ? h1 : (k == 2) ? h2 : h3)) begin
                        errors = errors + 1;
                        if (errors < 8) $display("ERROR value %h digit %0d: SEG %h", v, k, SEG);
                    end
                end
                while (which(DIG) == k) @(posedge clk);
            end
        end
        // 4. disp_sel change -> label; change again during the label restarts it
        @(negedge clk); sel = 2;
        repeat (LABEL - 50) @(posedge clk);
        @(negedge clk); sel = 3; t0 = cyc;
        repeat (LABEL - 50) @(posedge clk);
        wait_digit(3); #1;
        if (SEG !== h5) begin errors = errors + 1; $display("ERROR: label not restarted by a second change"); end
        repeat (LABEL + 2*SCAN*4) @(posedge clk);
        wait_digit(3); #1;
        if (SEG !== h3) begin errors = errors + 1; $display("ERROR: label not over"); end
        // 5. reset mid-scan
        wait_digit(1); repeat (3) @(posedge clk);
        @(negedge clk); rst = 1; @(posedge clk); #1;
        if (DIG !== 4'hF || SEG !== 8'hFF) begin errors = errors + 1; $display("ERROR: display not blank in reset"); end
        @(negedge clk); rst = 0;
        repeat (200) @(posedge clk);
        $display("tb_seg7_mux: errors=%0d -> %s", errors, errors ? "FAIL" : "PASS");
        $finish;
    end
    initial begin #20_000_000; $display("tb_seg7_mux: TIMEOUT -> FAIL"); $finish; end
endmodule
