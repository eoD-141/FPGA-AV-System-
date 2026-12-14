// ============================================================================
// tb_sdram_ctrl.v  --  sdram_ctrl against the checking SDRAM model, with the
//                      RZ-EasyFPGA A2.2's HY57V641620 geometry (12 row bits,
//                      8 column bits, 4 banks):
//   1. power-up: waitrequest stays high and no command other than NOP
//      reaches the pins during the 250 us wait (the model checks the order);
//      a request held since reset is served only after init_done,
//   2. directed writes/reads in every bank, first/last column, first/last
//      modelled row, and a row address with every row bit set (A11..A0),
//   3. all four byte-enable patterns, including 00 (a write that changes
//      nothing), and write -> read of the same word back to back,
//   4. 4 000 random reads and writes with a scoreboard, random gaps,
//   5. a 60 us saturation run (a new request every clock the controller
//      allows): refresh must still win (the model checks the interval) and
//      the longest gap between two REFRESH commands is measured,
//   6. a 40 us idle period (refresh must keep running),
//   7. reset in the middle of an access: the controller starts again from
//      the power-up sequence (the model is re-armed for a second power-up),
//      and serves reads and writes afterwards,
//   8. sdram_mem_test on its own controller + model for 3 passes over 8 K
//      words: pass_led must come on and fail_led must stay off.
// The model reports every timing or sequencing violation (tb/sdram_model.v).
// ============================================================================
`timescale 1ns/1ps
module tb_sdram_ctrl;
    localparam ROWB = 12, COLB = 8;               // HY57V641620
    localparam MROW = 4;                          // rows modelled per bank
    localparam REF_CLKS = 700;

    reg clk = 0;  always #5 clk = ~clk;          // 100 MHz
    reg rst = 1;                                  // both controllers
    reg rst1x = 0;                                // controller 1 only (part 7)
    wire rst1 = rst | rst1x;

    // ---------------- Controller 1: driven by this testbench ----------------
    reg  [24:0] a = 0; reg rd = 0, wr = 0; reg [15:0] wd = 0; reg [1:0] be = 2'b11;
    wire [15:0] q; wire qv, wt, done1;
    wire [ROWB-1:0] sa; wire [1:0] sba, sdqm; wire scs, sras, scas, swe, scke; wire [15:0] sdq;
    sdram_ctrl #(.ROW_BITS(ROWB), .COL_BITS(COLB), .REFRESH_CLKS(REF_CLKS)) dut (
        .clk(clk), .rst(rst1),
        .avs_address(a), .avs_read(rd), .avs_write(wr), .avs_writedata(wd), .avs_byteenable(be),
        .avs_waitrequest(wt), .avs_readdata(q), .avs_readdatavalid(qv), .init_done(done1),
        .sdram_addr(sa), .sdram_ba(sba), .sdram_cs_n(scs), .sdram_ras_n(sras), .sdram_cas_n(scas),
        .sdram_we_n(swe), .sdram_cke(scke), .sdram_dqm(sdqm), .sdram_dq(sdq));
    sdram_model #(.A_BITS(ROWB), .COL_BITS(COLB), .ROW_BITS(MROW)) chip (.clk(clk), .cke(scke), .cs_n(scs),
        .ras_n(sras), .cas_n(scas), .we_n(swe), .ba(sba), .addr(sa), .dqm(sdqm), .dq(sdq));

    // ---------------- Controller 2: sdram_mem_test ----------------
    wire [24:0] ma; wire mw, mr, mrv, mwt; wire [15:0] mwd, mrd; wire [1:0] mbe;
    wire pass_led, fail_led; wire [15:0] passes;
    wire [ROWB-1:0] ta; wire [1:0] tba, tdqm; wire tcs, tras, tcas, twe, tcke; wire [15:0] tdq;
    sdram_mem_test #(.WORDS(8192)) mt (.clk(clk), .rst(rst),
        .avm_address(ma), .avm_write(mw), .avm_writedata(mwd), .avm_byteenable(mbe),
        .avm_read(mr), .avm_readdata(mrd), .avm_readdatavalid(mrv), .avm_waitrequest(mwt),
        .pass_led(pass_led), .fail_led(fail_led), .passes(passes));
    sdram_ctrl #(.ROW_BITS(ROWB), .COL_BITS(COLB)) ctl2 (
        .clk(clk), .rst(rst),
        .avs_address(ma), .avs_read(mr), .avs_write(mw), .avs_writedata(mwd), .avs_byteenable(mbe),
        .avs_waitrequest(mwt), .avs_readdata(mrd), .avs_readdatavalid(mrv), .init_done(),
        .sdram_addr(ta), .sdram_ba(tba), .sdram_cs_n(tcs), .sdram_ras_n(tras), .sdram_cas_n(tcas),
        .sdram_we_n(twe), .sdram_cke(tcke), .sdram_dqm(tdqm), .sdram_dq(tdq));
    // 8 K words = 32 rows of 256: model 32 rows per bank
    sdram_model #(.A_BITS(ROWB), .COL_BITS(COLB), .ROW_BITS(5)) chip2 (.clk(clk), .cke(tcke), .cs_n(tcs),
        .ras_n(tras), .cas_n(tcas), .we_n(twe), .ba(tba), .addr(ta), .dqm(tdqm), .dq(tdq));

    // ---------------- Scoreboard ----------------
    integer errors = 0;
    localparam KEYB = 2 + MROW + COLB;
    reg [15:0] ref_mem [0:(1<<KEYB)-1];
    reg        ref_ok  [0:(1<<KEYB)-1];
    integer i;
    task forget_all; for (i = 0; i < (1<<KEYB); i = i + 1) ref_ok[i] = 0; endtask
    initial forget_all;
    function [KEYB-1:0] key(input [24:0] ad);    // {bank, row[MROW-1:0], col}
        key = {ad[ROWB+COLB +: 2], ad[COLB +: MROW], ad[COLB-1:0]};
    endfunction
    function [24:0] mkaddr(input [1:0] b, input [ROWB-1:0] r, input [COLB-1:0] c);
        mkaddr = {b, r, c};
    endfunction

    // Expected read results, in order
    reg [15:0] exp_q [0:4095]; reg exp_known [0:4095];
    integer exp_wr = 0, exp_rd = 0;
    always @(posedge clk) if (qv) begin
        if (exp_rd >= exp_wr) begin errors = errors + 1; $display("ERROR: unexpected readdatavalid"); end
        else begin
            if (exp_known[exp_rd % 4096] && ^q === 1'bx) begin
                errors = errors + 1; $display("ERROR: readdata has X while readdatavalid");
            end else if (exp_known[exp_rd % 4096] && q !== exp_q[exp_rd % 4096]) begin
                errors = errors + 1;
                if (errors < 10) $display("ERROR: read %0d got %h expected %h", exp_rd, q, exp_q[exp_rd % 4096]);
            end
            exp_rd = exp_rd + 1;
        end
    end

    // Avalon rule checks: while waitrequest is high the master holds its
    // request (checked by construction in the tasks); the slave must never
    // return more read data than reads accepted (above), and readdata must
    // not be X when valid.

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
    task drain; begin repeat (40) @(posedge clk);
        if (exp_rd != exp_wr) begin errors = errors + 1; $display("ERROR: %0d reads, %0d responses", exp_wr, exp_rd); end
    end endtask

    // ---- Refresh interval monitor (controller 1) ----
    integer last_ref = -1, max_gap = 0, cyc = 0;
    reg     mon_on = 0;
    always @(posedge clk) begin
        cyc = cyc + 1;
        if (!rst1 && done1 && {scs, sras, scas, swe} == 4'b0001) begin
            if (mon_on && last_ref >= 0 && cyc - last_ref > max_gap) max_gap = cyc - last_ref;
            last_ref = cyc;
        end
    end

    // ---- Power-up check: no command and waitrequest high before init_done ----
    integer early_cmds = 0, early_grants = 0;
    always @(posedge clk) if (!rst1 && !done1) begin
        if (!wt) early_grants = early_grants + 1;
        if ({scs, sras, scas, swe} != 4'b0111 && {scs, sras, scas, swe} != 4'b1111 &&
            {scs, sras, scas, swe} != 4'b0010 && {scs, sras, scas, swe} != 4'b0001 &&
            {scs, sras, scas, swe} != 4'b0000) early_cmds = early_cmds + 1;
    end

    integer n, k, t0; reg [24:0] ad; reg [15:0] d;
    initial begin
        // 1. Power-up, with a read request already waiting during reset
        a = mkaddr(0, 0, 0); rd = 1;
        repeat (5) @(posedge clk); rst = 0;
        exp_q[0] = 16'hxxxx; exp_known[0] = 0; exp_wr = 1;   // its data is unknown (never written)
        @(posedge clk); while (wt) @(posedge clk);
        #1 rd = 0;
        if (!done1) begin errors = errors + 1; $display("ERROR: request granted before init_done"); end
        if (early_grants || early_cmds) begin
            errors = errors + 1; $display("ERROR: %0d grants, %0d non-init commands during power-up", early_grants, early_cmds);
        end
        drain;

        // 2. Directed: each bank, first/last column, first/last modelled row
        for (n = 0; n < 4; n = n + 1)
            for (k = 0; k < 4; k = k + 1) begin
                ad = mkaddr(n, k[0] ? (1<<MROW)-1 : 0, k[1] ? {COLB{1'b1}} : 0);
                do_write(ad, {n[3:0], k[3:0], 8'h5A} ^ 16'h1234, 2'b11);
            end
        for (n = 0; n < 4; n = n + 1)
            for (k = 0; k < 4; k = k + 1) do_read(mkaddr(n, k[0] ? (1<<MROW)-1 : 0, k[1] ? {COLB{1'b1}} : 0));
        drain;
        // Row address with every row pin set reaches the pins as 0xFFF; the
        // model only stores MROW rows, so check the pins directly.
        k = chip.errors;
        $display("  (next line expected: the model reports the all-ones row as outside its storage)");
        fork
            do_write(mkaddr(2'b11, {ROWB{1'b1}}, {COLB{1'b1}}), 16'hBEEF, 2'b00);   // be=00: changes nothing
            begin : watch_act
                wait ({scs, sras, scas, swe} == 4'b0011 && sba == 2'b11);
                if (sa !== {ROWB{1'b1}}) begin errors = errors + 1; $display("ERROR: row pins %h for row all-ones", sa); end
            end
        join
        repeat (20) @(posedge clk);                   // the WRITE reaches the pins after the grant
        // The model flags exactly one thing here: the row is outside its storage
        if (chip.errors != k + 1) begin errors = errors + 1; $display("ERROR: model errors %0d -> %0d on the all-ones row", k, chip.errors); end
        chip.errors = k;

        // 3. Byte enables, all four patterns, and write -> read back to back
        do_write(mkaddr(1, 3, 77), 16'hAAAA, 2'b11);
        do_write(mkaddr(1, 3, 77), 16'h1155, 2'b01);
        do_write(mkaddr(1, 3, 77), 16'h66FF, 2'b10);
        do_write(mkaddr(1, 3, 77), 16'h0000, 2'b00);          // no byte enabled: still 6655
        ref_ok[key(mkaddr(1, 3, 77))] = 1;
        do_read(mkaddr(1, 3, 77));
        for (n = 0; n < 32; n = n + 1) begin
            ad = mkaddr($random, {$random} % (1<<MROW), $random);
            d = $random;
            do_write(ad, d, 2'b11); do_read(ad);
        end
        drain;

        // 4. Random traffic
        for (n = 0; n < 4000; n = n + 1) begin
            ad = mkaddr($random, {$random} % (1<<MROW), {$random} % 64);   // 64 columns: many re-reads
            d = $random;
            if ($random & 1) do_write(ad, d, ({$random} % 4 == 0) ? (($random & 1) ? 2'b01 : 2'b10) : 2'b11);
            else do_read(ad);
            if (($random & 15) == 0) repeat ($random & 31) @(posedge clk);
        end
        drain;

        // 5. Saturation: a request every clock the controller allows, 60 us
        mon_on = 1; max_gap = 0; last_ref = -1;
        t0 = cyc;
        while (cyc - t0 < 6000) begin
            ad = mkaddr($random, {$random} % (1<<MROW), $random);
            if ($random & 1) do_write(ad, $random, 2'b11); else do_read(ad);
        end
        drain;
        // The longest gap is REFRESH_CLKS + one access (<= 15 clocks) + the refresh itself
        if (max_gap == 0 || max_gap > REF_CLKS + 25) begin
            errors = errors + 1; $display("ERROR: longest refresh gap under load = %0d clocks", max_gap);
        end else $display("  saturation: longest gap between refreshes %0d clocks (limit %0d, chip needs <= 1562)", max_gap, REF_CLKS + 25);

        // 6. Idle for 40 us: refresh must keep running (model checks the interval)
        repeat (4000) @(posedge clk);
        do_read(mkaddr(1, 3, 77));
        drain;

        // 7. Reset in the middle of an access
        @(negedge clk); a = mkaddr(2, 5 % (1<<MROW), 9); wd = 16'h1357; be = 2'b11; wr = 1;
        @(posedge clk); while (wt) @(posedge clk);
        #1 wr = 0;
        repeat (3) @(posedge clk);                    // in the middle of ACTIVATE -> WRITE
        rst1x = 1; repeat (3) @(posedge clk);
        // Re-arm the model for a second power-up (a real chip loses nothing
        // electrically, but the controller redoes the whole sequence)
        chip.mode_set = 0; chip.precharged_all = 0; chip.init_refs = 0; chip.cyc = 0;
        chip.t_last_ref = -1; chip.t_ref = -1000; chip.t_mrd = -1000;
        for (i = 0; i < 4; i = i + 1) begin chip.open_[i] = 0; chip.t_act[i] = -1000; chip.t_idle[i] = 0; end
        forget_all;                                   // contents unknown after the refresh gap
        rst1x = 0; @(posedge clk); #1;
        if (done1) begin errors = errors + 1; $display("ERROR: init_done still 1 after reset"); end
        wait (done1);
        do_write(mkaddr(3, 2, 200), 16'hC0DE, 2'b11);
        do_read(mkaddr(3, 2, 200));
        drain;

        // 8. Memory test: 3 passes
        wait (passes >= 3);
        if (!pass_led || fail_led) begin errors = errors + 1; $display("ERROR: mem test pass_led=%b fail_led=%b", pass_led, fail_led); end

        $display("tb_sdram_ctrl: %0d reads + %0d writes + %0d refreshes on chip 1, mem test %0d passes, model errors %0d + %0d",
                 chip.reads, chip.writes, chip.refreshes, passes, chip.errors, chip2.errors);
        errors = errors + chip.errors + chip2.errors;
        if (errors == 0) $display("tb_sdram_ctrl: errors=0 -> PASS");
        else             $display("tb_sdram_ctrl: errors=%0d -> FAIL", errors);
        $finish;
    end
    initial begin #30_000_000; $display("tb_sdram_ctrl: TIMEOUT -> FAIL"); $finish; end
endmodule
