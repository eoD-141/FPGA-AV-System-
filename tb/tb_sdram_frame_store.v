// ============================================================================
// tb_sdram_frame_store.v  --  sdram_frame_store with an Avalon memory model:
//   two frames (buffers 1 and 2, every pixel different) are written through
//   the write port, then lines are read back in random order: each must
//   return its 160 pixels in order, followed by line_done. Also runs
//   sdram_mem_test for 2 passes over 64 K words (no failures expected), and
//   once with a stuck data bit injected (failure expected).
// ============================================================================
`timescale 1ns/1ps
module tb_sdram_frame_store;
    reg clk_sys = 0;   always #10   clk_sys = ~clk_sys;
    reg clk_sd  = 0;   always #4.99 clk_sd  = ~clk_sd;
    reg arst_n = 0;
    wire rst_sys, rst_sd;
    reset_sync r0 (.clk(clk_sys), .arst_n(arst_n), .rst(rst_sys));
    reset_sync r1 (.clk(clk_sd),  .arst_n(arst_n), .rst(rst_sd));

    reg wr_en = 0; reg [1:0] wr_buf = 0; reg [14:0] wr_addr = 0; reg [11:0] wr_pixel = 0;
    reg line_req = 0; reg [1:0] line_buf = 0; reg [6:0] line_num = 0;
    wire wr_ready, lpv, line_done; wire [11:0] lp;
    wire [24:0] a; wire w, r, rdv, wait_r; wire [15:0] wd, rd; wire [1:0] be;
    sdram_frame_store dut (.clk_sys(clk_sys), .rst_sys(rst_sys), .clk_sdram(clk_sd), .rst_sdram(rst_sd),
        .wr_en(wr_en), .wr_buf(wr_buf), .wr_addr(wr_addr), .wr_pixel(wr_pixel), .wr_ready(wr_ready),
        .line_req(line_req), .line_buf(line_buf), .line_num(line_num), .line_pixel(lp), .line_pixel_valid(lpv),
        .line_done(line_done), .avm_address(a), .avm_write(w), .avm_writedata(wd), .avm_byteenable(be),
        .avm_read(r), .avm_readdata(rd), .avm_readdatavalid(rdv), .avm_waitrequest(wait_r));
    avalon_mem_model #(.AW(17), .SEED(4)) mem (.clk(clk_sd), .address(a), .write(w), .writedata(wd), .read(r),
        .readdata(rd), .readdatavalid(rdv), .waitrequest(wait_r));

    // Memory test on its own model
    reg mt_rst = 1, stuck = 0;
    wire [24:0] ma; wire mw, mr, mrdv, mwait; wire [15:0] mwd, mrd_raw; wire [1:0] mbe;
    wire mpass, mfail; wire [15:0] mpasses;
    sdram_mem_test #(.WORDS(65536)) u_mt (.clk(clk_sd), .rst(mt_rst), .avm_address(ma), .avm_write(mw),
        .avm_writedata(mwd), .avm_byteenable(mbe), .avm_read(mr), .avm_readdata(mrd_raw | {stuck, 15'd0}),
        .avm_readdatavalid(mrdv), .avm_waitrequest(mwait), .pass_led(mpass), .fail_led(mfail), .passes(mpasses));
    avalon_mem_model #(.AW(16), .SEED(8)) mem2 (.clk(clk_sd), .address(ma), .write(mw), .writedata(mwd), .read(mr),
        .readdata(mrd_raw), .readdatavalid(mrdv), .waitrequest(mwait));

    function [11:0] pix(input [1:0] b, input [14:0] ad); pix = (ad * 7 + b * 1000) & 12'hFFF; endfunction

    integer errors = 0, b, ad, k, n, ln, lines_ok = 0, seed = 21;
    reg [11:0] got [0:159];

    initial begin
        #100 arst_n = 1;
        repeat (10) @(posedge clk_sys);
        for (b = 1; b <= 2; b = b + 1)
            for (ad = 0; ad < 19200; ad = ad + 1) begin
                @(negedge clk_sys); wr_en = 1; wr_buf = b; wr_addr = ad; wr_pixel = pix(b, ad);
                #1; while (!wr_ready) begin @(negedge clk_sys); #1; end
            end
        @(negedge clk_sys); wr_en = 0;
        repeat (500) @(posedge clk_sys);                 // let the write FIFO drain
        for (n = 0; n < 40; n = n + 1) begin
            b = 1 + (n % 2); ln = ($random(seed) & 32'h7FFF) % 120;
            @(negedge clk_sys); line_req = 1; line_buf = b; line_num = ln;
            @(negedge clk_sys); line_req = 0;
            k = 0;
            while (!line_done) begin
                @(posedge clk_sys); #1;
                if (lpv && k < 160) begin got[k] = lp; k = k + 1; end
            end
            // line_done comes with the last pixel
            for (k = 0; k < 160; k = k + 1) if (got[k] !== pix(b, ln*160 + k)) begin
                errors = errors + 1; if (errors < 5) $display("ERROR buf %0d line %0d x %0d: %h expected %h", b, ln, k, got[k], pix(b, ln*160+k));
            end
            lines_ok = lines_ok + 1;
        end
        $display("  %0d lines read back from 2 stored frames", lines_ok);

        mt_rst = 0;
        wait (mpasses == 2);
        if (!mpass || mfail) begin errors = errors + 1; $display("ERROR memory test: pass=%b fail=%b", mpass, mfail); end
        $display("  memory test: %0d clean passes, pass_led=%b fail_led=%b", mpasses, mpass, mfail);
        stuck = 1; wait (mpasses == 3);
        if (!mfail) begin errors = errors + 1; $display("ERROR memory test missed a stuck bit"); end
        $display("  memory test with a stuck data bit: fail_led=%b", mfail);
        $display("tb_sdram_frame_store: errors=%0d -> %s", errors, errors ? "FAIL" : "PASS");
        $finish;
    end
    initial begin #200_000_000; $display("tb_sdram_frame_store: TIMEOUT -> FAIL"); $finish; end
endmodule
