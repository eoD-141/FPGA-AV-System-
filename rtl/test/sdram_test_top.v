// ============================================================================
// sdram_test_top.v  --  On-board SDRAM memory test (Andrew, Wave 2 row 13),
//                       ported to the RZ-EasyFPGA A2.2 (HY57V641620, 8 MB).
//                       Quartus revision quartus/sdram_test.qsf;
//                       constraints/sdram_test.sdc.
//
//   pll (c2 = clk_sdram 100 MHz, c3 -> DRAM_CLK, phase in rtl/ip/pll.v)
//   sdram_mem_test (Avalon master) -> sdram_ctrl (Avalon slave) -> DRAM_* pins
//
// The test writes a pattern over WORDS 16-bit words, reads them back and
// compares, forever, with a new pattern each pass. WORDS = 2^22 - 1 covers
// every bank, row and column of the 4M x 16 chip except its very last word.
// One pass takes about 0.1 s.
//
// Controls and display
//   RESET      reset (hold, release to restart the test)
//   LED0       pass: on after the first clean pass, stays on while clean
//   LED1       fail: on (sticky) at the first wrong read
//   LED3..2    passes[1:0]
//   4 digits   passes, hexadecimal
// If LED1 comes on, try another DRAM_CLK phase in rtl/ip/pll.v.
// ============================================================================
module sdram_test_top (
    input  wire        CLK_50,
    input  wire        RESET_N,
    output wire [3:0]  LED_N,
    output wire [7:0]  SEG,
    output wire [3:0]  DIG,
    output wire [11:0] DRAM_ADDR,
    output wire [1:0]  DRAM_BA,
    output wire        DRAM_CAS_N,
    output wire        DRAM_CKE,
    output wire        DRAM_CLK,
    output wire        DRAM_CS_N,
    inout  wire [15:0] DRAM_DQ,
    output wire        DRAM_LDQM,
    output wire        DRAM_RAS_N,
    output wire        DRAM_UDQM,
    output wire        DRAM_WE_N
);
    wire clk_eth_tx_unused, clk_pix_unused, clk_sdram, clk_dram_pin, pll_locked;
    pll u_pll (
        .inclk0 (CLK_50), .areset (1'b0),
        .c0 (clk_eth_tx_unused), .c1 (clk_pix_unused), .c2 (clk_sdram), .c3 (clk_dram_pin),
        .locked (pll_locked)
    );
    assign DRAM_CLK = clk_dram_pin;

    wire rst;
    reset_sync u_rst (.clk(clk_sdram), .arst_n(RESET_N & pll_locked), .rst(rst));

    wire [24:0] address; wire write, read, readdatavalid, waitrequest;
    wire [15:0] writedata, readdata; wire [1:0] byteenable;
    wire pass_led, fail_led; wire [15:0] passes;

    sdram_mem_test #(.WORDS(4194303)) u_test (
        .clk (clk_sdram), .rst (rst),
        .avm_address (address), .avm_write (write), .avm_writedata (writedata),
        .avm_byteenable (byteenable), .avm_read (read), .avm_readdata (readdata),
        .avm_readdatavalid (readdatavalid), .avm_waitrequest (waitrequest),
        .pass_led (pass_led), .fail_led (fail_led), .passes (passes)
    );

    wire [1:0] dqm;
    sdram_ctrl #(.ROW_BITS(12), .COL_BITS(8)) u_ctrl (
        .clk (clk_sdram), .rst (rst),
        .avs_address (address), .avs_read (read), .avs_write (write),
        .avs_writedata (writedata), .avs_byteenable (byteenable),
        .avs_waitrequest (waitrequest), .avs_readdata (readdata),
        .avs_readdatavalid (readdatavalid), .init_done (),
        .sdram_addr (DRAM_ADDR), .sdram_ba (DRAM_BA), .sdram_cs_n (DRAM_CS_N),
        .sdram_ras_n (DRAM_RAS_N), .sdram_cas_n (DRAM_CAS_N), .sdram_we_n (DRAM_WE_N),
        .sdram_cke (DRAM_CKE), .sdram_dqm (dqm), .sdram_dq (DRAM_DQ)
    );
    assign DRAM_LDQM = dqm[0];
    assign DRAM_UDQM = dqm[1];

    // LEDs and display (slow, read by a person; no synchronizer needed)
    assign LED_N = ~{passes[1:0], fail_led, pass_led};

    function [7:0] hex7(input [3:0] v);   // segments a..g = bits 0..6, dot = bit 7, active low
        case (v)
            4'h0: hex7 = 8'hC0;  4'h1: hex7 = 8'hF9;  4'h2: hex7 = 8'hA4;  4'h3: hex7 = 8'hB0;
            4'h4: hex7 = 8'h99;  4'h5: hex7 = 8'h92;  4'h6: hex7 = 8'h82;  4'h7: hex7 = 8'hF8;
            4'h8: hex7 = 8'h80;  4'h9: hex7 = 8'h90;  4'hA: hex7 = 8'h88;  4'hB: hex7 = 8'h83;
            4'hC: hex7 = 8'hC6;  4'hD: hex7 = 8'hA1;  4'hE: hex7 = 8'h86;  default: hex7 = 8'h8E; // F
        endcase
    endfunction
    seg7_mux #(.SCAN_CLKS(100_000), .BLANK_CLKS(2_000), .LABEL_CLKS(1)) u_seg (
        .clk(clk_sdram), .rst(rst),
        .hex0(hex7(passes[3:0])), .hex1(hex7(passes[7:4])), .hex2(hex7(passes[11:8])),
        .hex3(hex7(passes[15:12])), .hex5(hex7(passes[15:12])), .disp_sel(2'd0),
        .SEG(SEG), .DIG(DIG));
endmodule
