`timescale 1ns/1ps
// One board audio loopback, no network needed.
//   mic -> audio_tx (packets of 80 samples) -> link stand-in -> audio_rx -> DAC
// The link stand-in moves each packet the same way the video team's
// udp_ip_tx and udp_ip_rx will: take the packet (aud_taken), read the 160
// half samples (aud_rd_addr -> aud_rd_half one clock later), and write them
// in order to the receiver (aud_wr_en, aud_wr_idx, aud_wr_half, aud_seq).
// So this board test checks the new packet code on real hardware, and the
// stand-in is a working example of the interface for the merge.
//
// SW0 up drops every 50th packet, to show loss concealment by ear (with it
// on, LEDR1 lights and the sound should stay clean).
//
// Pins: mic SCK/WS/SD on header 31/33/35, DAC BCK/LCK/DIN on 32/34/36.
//   LEDR0 audio playing           LEDR1 audio error (lost packet or buffer)
//   LEDR2 mic FIFO overflow       LEDR9 blinks once per 64 packets sent
module audio_loop_top (
    input  wire       clk,        // MAX10_CLK1_50
    input  wire       rst_n,      // KEY0
    input  wire       sw0,        // SW0: drop packets
    output wire       mic_sck,
    output wire       mic_ws,
    input  wire       mic_sd,
    output wire       dac_bck,
    output wire       dac_lck,
    output wire       dac_din,
    output wire [9:0] ledr
);
    // active high reset, released in step with clk (like top.v's rst_sys)
    wire srst_n;
    reset_sync_n u_rs (.clk(clk), .arst_n(rst_n), .rst_n(srst_n));
    wire rst = ~srst_n;

    reg drop_r1, drop;
    always @(posedge clk) begin drop_r1 <= sw0; drop <= drop_r1; end

    // ---------------- sending side ----------------
    wire        aud_ready;
    wire [15:0] aud_seq;
    reg         aud_taken;
    reg  [7:0]  rd_addr;
    wire [11:0] rd_half;
    wire        tx_overflow;
    wire [15:0] cnt_sent;

    audio_tx u_tx (
        .clk(clk), .rst(rst),
        .mic_sck(mic_sck), .mic_ws(mic_ws), .mic_sd(mic_sd),
        .aud_ready(aud_ready), .aud_seq(aud_seq), .aud_taken(aud_taken),
        .aud_rd_addr(rd_addr), .aud_rd_half(rd_half),
        .fifo_overflow(tx_overflow), .cnt_sent(cnt_sent)
    );

    // ---------------- link stand-in ----------------
    reg         busy;
    reg         rd_v;          // a read was issued last clock
    reg  [7:0]  rd_x;          // its index
    reg  [15:0] seq_l;
    reg         skip;          // this packet is dropped
    reg  [5:0]  pk;            // packet counter 0..49 for SW0
    reg         wr_en;
    reg  [7:0]  wr_idx;
    reg  [11:0] wr_half;

    always @(posedge clk) begin
        if (rst) begin
            busy <= 1'b0; aud_taken <= 1'b0; rd_addr <= 8'd0; rd_v <= 1'b0;
            rd_x <= 8'd0; seq_l <= 16'd0; skip <= 1'b0; pk <= 6'd0;
            wr_en <= 1'b0; wr_idx <= 8'd0; wr_half <= 12'd0;
        end else begin
            aud_taken <= 1'b0;
            wr_en     <= 1'b0;
            if (!busy) begin
                if (aud_ready && !aud_taken) begin
                    aud_taken <= 1'b1;
                    seq_l     <= aud_seq;
                    skip      <= drop && (pk == 6'd49);
                    pk        <= (pk == 6'd49) ? 6'd0 : pk + 6'd1;
                    busy      <= 1'b1;
                    rd_addr   <= 8'd0;
                    rd_v      <= 1'b0;
                end
            end else begin
                // read half rd_addr now, its data arrives next clock
                rd_v <= (rd_addr < 8'd160);
                rd_x <= rd_addr;
                if (rd_addr < 8'd160) rd_addr <= rd_addr + 8'd1;
                if (rd_v) begin
                    wr_en   <= !skip;
                    wr_idx  <= rd_x;
                    wr_half <= rd_half;
                end
                if (!rd_v && rd_addr == 8'd160) busy <= 1'b0;
            end
        end
    end

    // ---------------- receiving side ----------------
    wire        playing, rx_error;
    wire [15:0] cnt_good, cnt_lost, cnt_filled, underruns;
    wire [10:0] level;

    audio_rx u_rx (
        .clk(clk), .rst(rst),
        .aud_wr_en(wr_en), .aud_wr_idx(wr_idx), .aud_wr_half(wr_half), .aud_seq(seq_l),
        .dac_bck(dac_bck), .dac_lck(dac_lck), .dac_din(dac_din),
        .playing(playing), .error(rx_error),
        .cnt_good(cnt_good), .cnt_lost(cnt_lost), .cnt_filled(cnt_filled),
        .underruns(underruns), .level(level)
    );

    assign ledr = {cnt_sent[6], 6'd0, tx_overflow, rx_error, playing};
endmodule
