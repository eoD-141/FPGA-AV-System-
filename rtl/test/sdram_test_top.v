// ============================================================================
// sdram_test_top.v  --  On-board SDRAM memory test for the DE10-Lite
//                       (Andrew, Wave 2 row 13). Quartus revision
//                       quartus/sdram_test.qsf; constraints/sdram_test.sdc.
//
//   pll (c2 = clk_sdram 100 MHz, c3 -> DRAM_CLK, -3000 ps)
//   sdram_mem_test (Avalon master) -> sdram_ctrl (Avalon slave) -> DRAM_* pins
//
// The test writes a pattern over WORDS 16-bit words, reads them back and
// compares, forever, with a new pattern each pass. WORDS = 2^25 - 1 covers
// every bank, row and column of the 64 MB chip except its very last word
// (sdram_mem_test counts responses in 25 bits, so 2^25 itself would wrap).
// One pass takes a little under a second.
//
// Controls and display
//   KEY0        reset (hold, release to restart the test)
//   LEDR0       pass_led: on after the first clean pass, stays on while clean
//   LEDR1       fail_led: on (sticky) at the first wrong read
//   LEDR9..2    passes[7:0]
//   HEX3..HEX0  passes, hexadecimal          HEX5..HEX4 off
// ============================================================================
module sdram_test_top (
    input  wire        MAX10_CLK1_50,
    input  wire [1:0]  KEY,
    output wire [9:0]  LEDR,
    output wire [7:0]  HEX0, HEX1, HEX2, HEX3, HEX4, HEX5,
    output wire [12:0] DRAM_ADDR,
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
        .inclk0 (MAX10_CLK1_50), .areset (1'b0),
        .c0 (clk_eth_tx_unused), .c1 (clk_pix_unused), .c2 (clk_sdram), .c3 (clk_dram_pin),
        .locked (pll_locked)
    );
    assign DRAM_CLK = clk_dram_pin;

    wire rst;
    reset_sync u_rst (.clk(clk_sdram), .arst_n(KEY[0] & pll_locked), .rst(rst));

    wire [24:0] address; wire write, read, readdatavalid, waitrequest;
    wire [15:0] writedata, readdata; wire [1:0] byteenable;
    wire pass_led, fail_led; wire [15:0] passes;

    sdram_mem_test #(.WORDS(33554431)) u_test (
        .clk (clk_sdram), .rst (rst),
        .avm_address (address), .avm_write (write), .avm_writedata (writedata),
        .avm_byteenable (byteenable), .avm_read (read), .avm_readdata (readdata),
        .avm_readdatavalid (readdatavalid), .avm_waitrequest (waitrequest),
        .pass_led (pass_led), .fail_led (fail_led), .passes (passes)
    );

    wire [1:0] dqm;
    sdram_ctrl u_ctrl (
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

    // LEDs and displays (slow, read by a person; no synchronizer needed)
    assign LEDR = {passes[7:0], fail_led, pass_led};

    function [6:0] hex7(input [3:0] v);   // segments a..g = bits 0..6, active low
        case (v)
            4'h0: hex7 = 7'b1000000;  4'h1: hex7 = 7'b1111001;
            4'h2: hex7 = 7'b0100100;  4'h3: hex7 = 7'b0110000;
            4'h4: hex7 = 7'b0011001;  4'h5: hex7 = 7'b0010010;
            4'h6: hex7 = 7'b0000010;  4'h7: hex7 = 7'b1111000;
            4'h8: hex7 = 7'b0000000;  4'h9: hex7 = 7'b0010000;
            4'hA: hex7 = 7'b0001000;  4'hB: hex7 = 7'b0000011;
            4'hC: hex7 = 7'b1000110;  4'hD: hex7 = 7'b0100001;
            4'hE: hex7 = 7'b0000110;  default: hex7 = 7'b0001110; // F
        endcase
    endfunction
    assign HEX0 = {1'b1, hex7(passes[3:0])};
    assign HEX1 = {1'b1, hex7(passes[7:4])};
    assign HEX2 = {1'b1, hex7(passes[11:8])};
    assign HEX3 = {1'b1, hex7(passes[15:12])};
    assign HEX4 = 8'hFF;
    assign HEX5 = 8'hFF;
endmodule
