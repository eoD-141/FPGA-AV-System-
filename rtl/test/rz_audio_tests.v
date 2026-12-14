// ============================================================================
// rz_audio_tests.v  --  The three audio board tests (rtl/audio/board_tests/,
//                       written for the DE10-Lite and left unchanged there)
//                       wrapped for the RZ-EasyFPGA A2.2, so each Quartus
//                       project only has the board's real pins. Projects:
//                       quartus/audio_tests/{fpga1_mictest, fpga2_dactest,
//                       audio_loopback}.
//
// Audio pins (P1 header, same as the whole design, docs/CYCLONE_IV_PORT.md):
//   AUD_BCK  PIN_114 (P1-7)   mic SCK / DAC BCK
//   AUD_WS   PIN_112 (P1-5)   mic WS  / DAC LCK
//   AUD_DATA PIN_11  (P1-33)  mic SD (in) / DAC DIN (out)
// The audio loopback test needs the mic and the DAC at the same time: the
// mic goes on the three audio pins and the DAC on three of the link's TX
// pins (no link is used in that test):
//   DAC_BCK  PIN_138 (P1-23), DAC_LCK PIN_141 (P1-24), DAC_DIN PIN_142 (P1-25)
// LEDs are active low on this board; the DE10-Lite tests had 10 LEDs, the
// four kept are listed per wrapper.
// ============================================================================

// Mic test: LED0..2 = loudness bar (peak above 2^10, 2^11, 2^12),
// LED3 = mic FIFO overflow (must stay off).
module rz_mic_test (
    input  wire       CLK_50,
    input  wire       RESET_N,
    output wire       AUD_BCK,
    output wire       AUD_WS,
    input  wire       AUD_DATA,
    output wire [3:0] LED_N
);
    wire [9:0] ledr;
    mic_test_top u_t (.clk(CLK_50), .rst_n(RESET_N), .mic_sd(AUD_DATA), .bclk(AUD_BCK), .ws(AUD_WS), .ledr(ledr));
    assign LED_N = ~{ledr[9], ledr[2:0]};
endmodule

// DAC test: a tone on the PCM5102A; LED0 blinks while it runs.
module rz_dac_test (
    input  wire       CLK_50,
    input  wire       RESET_N,
    output wire       AUD_BCK,
    output wire       AUD_WS,
    output wire       AUD_DATA,
    output wire [3:0] LED_N
);
    wire led;
    dac_test_top u_t (.clk(CLK_50), .rst_n(RESET_N), .bclk(AUD_BCK), .ws(AUD_WS), .dac_sd(AUD_DATA), .led(led));
    assign LED_N = {3'b111, ~led};
endmodule

// One-board audio loopback: mic -> packets -> DAC. KEY1 (or DIP1 ON) drops
// every 50th packet (was SW0). LED0 playing, LED1 audio error, LED2 mic FIFO
// overflow, LED3 blinks once per 64 packets sent.
module rz_audio_loop (
    input  wire       CLK_50,
    input  wire       RESET_N,
    input  wire       KEY1_N,
    output wire       AUD_BCK,
    output wire       AUD_WS,
    input  wire       AUD_DATA,
    output wire       DAC_BCK,
    output wire       DAC_LCK,
    output wire       DAC_DIN,
    output wire [3:0] LED_N
);
    wire [9:0] ledr;
    audio_loop_top u_t (.clk(CLK_50), .rst_n(RESET_N), .sw0(~KEY1_N),
        .mic_sck(AUD_BCK), .mic_ws(AUD_WS), .mic_sd(AUD_DATA),
        .dac_bck(DAC_BCK), .dac_lck(DAC_LCK), .dac_din(DAC_DIN), .ledr(ledr));
    assign LED_N = ~{ledr[9], ledr[2:0]};
endmodule
