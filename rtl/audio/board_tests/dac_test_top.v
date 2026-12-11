`timescale 1ns/1ps
// FPGA 2 output side test, no link needed.
// Plays a steady 763 Hz tone into the PCM5102A so the DAC, its wiring and the
// speaker can be checked on their own. Uses the fixed I2S clock (perfectly
// regular BCK), so it also shows whether the DAC accepts the 48.83 kHz rate.
//   LEDR0 : blinks about twice a second while the design runs
module dac_test_top (
    input  wire clk,      // 50 MHz (MAX10_CLK1_50)
    input  wire rst_n,    // KEY0
    output wire bclk,     // PCM5102A BCK
    output wire ws,       // PCM5102A LCK
    output wire dac_sd,   // PCM5102A DIN
    output wire led
);
    wire srst_n;
    reset_sync_n u_rs (.clk(clk), .arst_n(rst_n), .rst_n(srst_n));

    wire       bclk_rise, bclk_fall;
    wire [5:0] bit_idx;
    i2s_clkgen u_clk (.clk(clk), .rst_n(srst_n), .bclk(bclk), .ws(ws),
                      .bclk_rise(bclk_rise), .bclk_fall(bclk_fall), .bit_idx(bit_idx));

    // 64 point sine table, quarter of full scale (about 12 dB below maximum)
    reg  [5:0]  phase;
    reg  [23:0] tone;
    always @(*) begin
        case (phase)
            6'd0 : tone = 24'h000000;
            6'd1 : tone = 24'h0322f5;
            6'd2 : tone = 24'h063e2e;
            6'd3 : tone = 24'h094a03;
            6'd4 : tone = 24'h0c3ef1;
            6'd5 : tone = 24'h0f15ae;
            6'd6 : tone = 24'h11c73b;
            6'd7 : tone = 24'h144cf3;
            6'd8 : tone = 24'h16a09e;
            6'd9 : tone = 24'h18bc80;
            6'd10: tone = 24'h1a9b66;
            6'd11: tone = 24'h1c38b3;
            6'd12: tone = 24'h1d906c;
            6'd13: tone = 24'h1e9f41;
            6'd14: tone = 24'h1f6298;
            6'd15: tone = 24'h1fd88d;
            6'd16: tone = 24'h200000;
            6'd17: tone = 24'h1fd88d;
            6'd18: tone = 24'h1f6298;
            6'd19: tone = 24'h1e9f41;
            6'd20: tone = 24'h1d906c;
            6'd21: tone = 24'h1c38b3;
            6'd22: tone = 24'h1a9b66;
            6'd23: tone = 24'h18bc80;
            6'd24: tone = 24'h16a09e;
            6'd25: tone = 24'h144cf3;
            6'd26: tone = 24'h11c73b;
            6'd27: tone = 24'h0f15ae;
            6'd28: tone = 24'h0c3ef1;
            6'd29: tone = 24'h094a03;
            6'd30: tone = 24'h063e2e;
            6'd31: tone = 24'h0322f5;
            6'd32: tone = 24'h000000;
            6'd33: tone = 24'hfcdd0b;
            6'd34: tone = 24'hf9c1d2;
            6'd35: tone = 24'hf6b5fd;
            6'd36: tone = 24'hf3c10f;
            6'd37: tone = 24'hf0ea52;
            6'd38: tone = 24'hee38c5;
            6'd39: tone = 24'hebb30d;
            6'd40: tone = 24'he95f62;
            6'd41: tone = 24'he74380;
            6'd42: tone = 24'he5649a;
            6'd43: tone = 24'he3c74d;
            6'd44: tone = 24'he26f94;
            6'd45: tone = 24'he160bf;
            6'd46: tone = 24'he09d68;
            6'd47: tone = 24'he02773;
            6'd48: tone = 24'he00000;
            6'd49: tone = 24'he02773;
            6'd50: tone = 24'he09d68;
            6'd51: tone = 24'he160bf;
            6'd52: tone = 24'he26f94;
            6'd53: tone = 24'he3c74d;
            6'd54: tone = 24'he5649a;
            6'd55: tone = 24'he74380;
            6'd56: tone = 24'he95f62;
            6'd57: tone = 24'hebb30d;
            6'd58: tone = 24'hee38c5;
            6'd59: tone = 24'hf0ea52;
            6'd60: tone = 24'hf3c10f;
            6'd61: tone = 24'hf6b5fd;
            6'd62: tone = 24'hf9c1d2;
            6'd63: tone = 24'hfcdd0b;
            default: tone = 24'h000000;
        endcase
    end

    wire taken;
    i2s_tx u_tx (.clk(clk), .rst_n(srst_n), .bclk_fall(bclk_fall), .bit_idx(bit_idx),
                 .sample_in(tone), .sample_taken(taken), .sd(dac_sd));

    always @(posedge clk or negedge srst_n)
        if (!srst_n)    phase <= 6'd0;
        else if (taken) phase <= phase + 1'b1;   // one table step per frame

    reg [24:0] blink;
    always @(posedge clk or negedge srst_n)
        if (!srst_n) blink <= 25'd0;
        else         blink <= blink + 1'b1;
    assign led = blink[24];
endmodule
