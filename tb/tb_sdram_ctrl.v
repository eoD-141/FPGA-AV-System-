// ============================================================================
// tb_sdram_ctrl.v  --  sdram_ctrl against the checking SDRAM model:
//   1. power-up sequence (checked inside sdram_model),
//   2. directed writes/reads in every bank, first/last column, byte enables,
//   3. 3 000 random reads and writes with a scoreboard,
//   4. a 40 us idle period (refresh must keep running),
//   5. sdram_mem_test on its own controller + model for 3 passes over 8 K
//      words: pass_led must come on and fail_led must stay off.
// The model reports every timing or sequencing violation.
// ============================================================================
`timescale 1ns/1ps
module tb_sdram_ctrl;
    reg clk = 0;  always #5 clk = ~clk;          // 100 MHz
    reg rst = 1;

    // ---------------- Controller 1: driven by this testbench ----------------
    reg  [24:0] a = 0; reg rd = 0, wr = 0; reg [15:0] wd = 0; reg [1:0] be = 2'b11;
    wire [15:0] q; wire qv, wt, done1;
    wire [12:0] sa; wire [1:0] sba, sdqm; wire scs, sras, scas, swe, scke; wire [15:0] sdq;
    sdram_ctrl #(.INIT_CLKS(12000)) dut (
        .clk(clk), .rst(rst),
        .avs_address(a), .avs_read(rd), .avs_write(wr), .avs_writedata(wd), .avs_byteenable(be),
        .avs_waitrequest(wt), .avs_readdata(q), .avs_readdatavalid(qv), .init_done(done1),
        .sdram_addr(sa), .sdram_ba(sba), .sdram_cs_n(scs), .sdram_ras_n(sras), .sdram_cas_n(scas),
        .sdram_we_n(swe), .sdram_cke(scke), .sdram_dqm(sdqm), .sdram_dq(sdq));
    sdram_model chip (.clk(clk), .cke(scke), .cs_n(scs), .ras_n(sras), .cas_n(scas), .we_n(swe),
        .ba(sba), .addr(sa), .dqm(sdqm), .dq(sdq));

    // ---------------- Controller 2: sdram_mem_test ----------------
    wire [24:0] ma; wire mw, mr, mrv, mwt; wire [15:0] mwd, mrd; wire [1:0] mbe;
    wire pass_led, fail_led; wire [15:0] passes;
    wire [12:0] ta; wire [1:0] tba, tdqm; wire tcs, tras, tcas, twe, tcke; wire [15:0] tdq;
    sdram_mem_test #(.WORDS(8192)) mt (.clk(clk), .rst(rst),
        .avm_address(ma), .avm_write(mw), .avm_writedata(mwd), .avm_byteenable(mbe),
        .avm_read(mr), .avm_readdata(mrd), .avm_readdatavalid(mrv), .avm_waitrequest(mwt),
        .pass_led(pass_led), .fail_led(fail_led), .passes(passes));
    sdram_ctrl #(.INIT_CLKS(12000)) ctl2 (
        .clk(clk), .rst(rst),
        .avs_address(ma), .avs_read(mr), .avs_write(mw), .avs_writedata(mwd), .avs_byteenable(mbe),
        .avs_waitrequest(mwt), .avs_readdata(mrd), .avs_readdatavalid(mrv), .init_done(),
        .sdram_addr(ta), .sdram_ba(tba), .sdram_cs_n(tcs), .sdram_ras_n(tras), .sdram_cas_n(tcas),
        .sdram_we_n(twe), .sdram_cke(tcke), .sdram_dqm(tdqm), .sdram_dq(tdq));
    sdram_model chip2 (.clk(clk), .cke(tcke), .cs_n(tcs), .ras_n(tras), .cas_n(tcas), .we_n(twe),
        .ba(tba), .addr(ta), .dqm(tdqm), .dq(tdq));

    // ---------------- Scoreboard ----------------
    integer errors = 0;
    reg [15:0] ref_mem [0:65535];
    reg        ref_ok  [0:65535];
    integer i;
    initial for (i = 0; i < 65536; i = i + 1) ref_ok[i] = 0;
    function [15:0] key(input [24:0] ad);       // {bank, row[3:0], col}
        key = {ad[24:23], ad[13:10], ad[9:0]};
    endfunction

    // Expected read results, in order
    reg [15:0] exp_q [0:4095]; reg exp_known [0:4095];
    integer exp_wr = 0, exp_rd = 0;
    always @(posedge clk) if (qv) begin
        if (exp_rd >= exp_wr) begin errors = errors + 1; $display("ERROR: unexpected readdatavalid"); end
        else begin
            if (exp_known[exp_rd % 4096] && q !== exp_q[exp_rd % 4096]) begin
                errors = errors + 1;
                if (errors < 10) $display("ERROR: read %0d got %h expected %h", exp_rd, q, exp_q[exp_rd % 4096]);
            end
            exp_rd = exp_rd + 1;
        end
    end

    task do_write(input [24:0] ad, input [15:0] d, input [1:0] b);
        begin
            @(negedge clk); a = ad; wd = d; be = b; wr = 1;
            @(posedge clk); while (wt) @(posedge clk);
            #1 wr = 0;
            if (b[0]) ref_mem[key(ad)][7:0]  = d[7:0];
            if (b[1]) ref_mem[key(ad)][15:8] = d[15:8];
            if (b == 2'b11) ref_ok[key(ad)] = 1;
        end
    endtask
    task do_read(input [24:0] ad);
        begin
            @(negedge clk); a = ad; rd = 1;
            exp_q[exp_wr % 4096] = ref_mem[key(ad)]; exp_known[exp_wr % 4096] = ref_ok[key(ad)];
            exp_wr = exp_wr + 1;
            @(posedge clk); while (wt) @(posedge clk);
            #1 rd = 0;
        end
    endtask
    function [24:0] mkaddr(input [1:0] b, input [3:0] r, input [9:0] c);
        mkaddr = {b, 9'd0, r, c};
    endfunction

    integer n, k; reg [24:0] ad; reg [15:0] d;
    initial begin
        repeat (5) @(posedge clk); rst = 0;
        wait (done1);
        // Directed: each bank, first and last column, two rows
        for (n = 0; n < 4; n = n + 1)
            for (k = 0; k < 4; k = k + 1) begin
                ad = mkaddr(n, k[0] ? 4'd15 : 4'd0, k[1] ? 10'd1023 : 10'd0);
                do_write(ad, {n[3:0], k[3:0], 8'h5A} ^ 16'h1234, 2'b11);
            end
        for (n = 0; n < 4; n = n + 1)
            for (k = 0; k < 4; k = k + 1) do_read(mkaddr(n, k[0] ? 4'd15 : 4'd0, k[1] ? 10'd1023 : 10'd0));
        // Byte enables
        do_write(mkaddr(1, 3, 77), 16'hAAAA, 2'b11);
        do_write(mkaddr(1, 3, 77), 16'h1155, 2'b01);
        do_write(mkaddr(1, 3, 77), 16'h66FF, 2'b10);
        ref_ok[key(mkaddr(1, 3, 77))] = 1;
        do_read(mkaddr(1, 3, 77));               // expect 6655
        // Random traffic
        for (n = 0; n < 3000; n = n + 1) begin
            ad = mkaddr($random, $random, $random % 64);   // 64 columns: many re-reads
            d = $random;
            if ($random & 1) do_write(ad, d, 2'b11); else do_read(ad);
            if (($random & 15) == 0) repeat ($random & 31) @(posedge clk);
        end
        repeat (20) @(posedge clk);
        // Idle for 40 us: refresh must keep running (model checks the interval)
        repeat (4000) @(posedge clk);
        do_read(mkaddr(1, 3, 77));
        repeat (20) @(posedge clk);
        if (exp_rd != exp_wr) begin errors = errors + 1; $display("ERROR: %0d reads, %0d responses", exp_wr, exp_rd); end

        // Memory test: 3 passes
        wait (passes >= 3);
        if (!pass_led || fail_led) begin errors = errors + 1; $display("ERROR: mem test pass_led=%b fail_led=%b", pass_led, fail_led); end

        $display("tb_sdram_ctrl: %0d reads + %0d writes + %0d refreshes on chip 1, mem test %0d passes, model errors %0d + %0d",
                 chip.reads, chip.writes, chip.refreshes, passes, chip.errors, chip2.errors);
        errors = errors + chip.errors + chip2.errors;
        if (errors == 0) $display("tb_sdram_ctrl: errors=0 -> PASS");
        else             $display("tb_sdram_ctrl: errors=%0d -> FAIL", errors);
        $finish;
    end
    initial begin #20_000_000; $display("tb_sdram_ctrl: TIMEOUT -> FAIL"); $finish; end
endmodule
