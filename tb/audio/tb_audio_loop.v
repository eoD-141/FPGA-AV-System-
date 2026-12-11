`timescale 1ns/1ps
// audio_loop_top: one board, mic -> packets -> link stand-in -> DAC.
// SW0 is up, so every 50th packet is dropped by the stand-in. Every dropped
// packet must be concealed, with no break in playback. Same mic model and
// self-checking DAC model as tb_audio_link.
module tb_audio_loop;
    localparam real SIM_NS = 0.25e9;           // 0.25 s, about 150 packets

    reg clk = 0, rst_n = 0;
    always #10 clk = ~clk;

    wire mic_sck, mic_ws, mic_sd, dac_bck, dac_lck, dac_din;
    wire [9:0] ledr;
    audio_loop_top dut (
        .clk(clk), .rst_n(rst_n), .sw0(1'b1),
        .mic_sck(mic_sck), .mic_ws(mic_ws), .mic_sd(mic_sd),
        .dac_bck(dac_bck), .dac_lck(dac_lck), .dac_din(dac_din), .ledr(ledr));

    // =====================================================================
    // Mic model (Board A): sample n = (n * 9E3779B1)[23:0]
    // =====================================================================
    reg        m_ws_last = 1'b1;
    integer    m_pos     = 99;
    reg [31:0] m_n       = 32'd0;
    reg [31:0] m_prod;
    reg [23:0] m_word    = 24'd0;
    reg        m_sd      = 1'b0;
    assign mic_sd = m_sd;

    always @(posedge mic_sck) begin
        if (mic_ws !== m_ws_last) begin
            m_pos = 0;
            if (mic_ws == 1'b0) begin
                m_n    = m_n + 1;
                m_prod = m_n * 32'h9E3779B1;
                m_word = m_prod[23:0];
            end
        end else begin
            m_pos = m_pos + 1;
        end
        m_ws_last = mic_ws;
    end

    always @(negedge mic_sck) begin : mic_out
        integer k;
        k = m_pos + 1;
        if (m_ws_last == 1'b0 && k >= 1 && k <= 24)
            m_sd <= #30 m_word[24 - k];
        else
            m_sd <= #30 1'b0;
    end

    // =====================================================================
    // DAC model and checker (Board B)
    // Sample number n is recovered as (value * 8B2F51) mod 2^24.
    // Allowed steps from one played sample to the next:
    //   +1    normal
    //   +81   start of a packet that stands in for 1 missing packet
    //   +161  start of a packet that stands in for 2 missing packets
    //   -79   the same packet played again (the real copy after a stand-in)
    // =====================================================================
    reg        d_ws_last = 1'b1;
    integer    d_pos     = 99;
    reg [23:0] d_shreg   = 24'd0;
    reg [47:0] d_prod;
    integer    cur, prev = 0, run_ok = 0;
    integer    locked = 0, played = 0, steps_ok = 0;
    integer    fill_pkts = 0, n_back = 0, n_bad = 0, n_silent = 0;
    real       t_lock = 0.0;

    always @(posedge dac_bck) begin
        if (dac_lck !== d_ws_last) d_pos = 0;
        else                       d_pos = d_pos + 1;
        if (d_pos >= 1 && d_pos <= 24)
            d_shreg = {d_shreg[22:0], dac_din};
        if (d_pos == 24 && dac_lck == 1'b0) begin
            d_prod = d_shreg * 48'h8B2F51;
            cur    = d_prod[23:0];
            if (!locked) begin
                if (d_shreg != 24'd0 && run_ok == 1 && cur == prev + 1) begin
                    locked = 1;
                    t_lock = $realtime;
                    $display("playback locked onto the mic stream at %0.4f s (sample %0d)",
                             $realtime * 1.0e-9, cur);
                end
                run_ok = (d_shreg != 24'd0) ? 1 : 0;
                prev   = cur;
            end else begin
                played = played + 1;
                if (d_shreg == 24'd0) begin
                    n_silent = n_silent + 1;
                    if (n_silent <= 3)
                        $display("ERROR: silence in the output at %0.4f s", $realtime * 1.0e-9);
                end else begin
                    if (cur == prev + 1)        steps_ok  = steps_ok + 1;
                    else if (cur == prev + 81)  fill_pkts = fill_pkts + 1;
                    else if (cur == prev + 161) fill_pkts = fill_pkts + 2;
                    else if (cur == prev - 79)  n_back    = n_back + 1;
                    else begin
                        n_bad = n_bad + 1;
                        if (n_bad <= 5)
                            $display("ERROR: played sample %0d right after %0d at %0.4f s",
                                     cur, prev, $realtime * 1.0e-9);
                    end
                    if (cur != prev + 1)
                        $display("  concealment step %0d -> %0d at %0.4f s",
                                 prev, cur, $realtime * 1.0e-9);
                    prev = cur;
                end
            end
        end
        d_ws_last = dac_lck;
    end

    integer errors = 0;
    initial begin
        #200 rst_n = 1'b1;
        #(SIM_NS);
        $display("--- tb_audio_loop ---");
        $display("packets sent %0d, received %0d, lost %0d, concealed %0d",
                 dut.cnt_sent, dut.cnt_good, dut.cnt_lost, dut.cnt_filled);
        $display("played %0d samples after lock: %0d in order, %0d concealed packets, %0d repeats",
                 played, steps_ok, fill_pkts, n_back);
        $display("LEDR0 playing %b, LEDR1 error %b, LEDR2 mic overflow %b, underruns %0d",
                 ledr[0], ledr[1], ledr[2], dut.underruns);
        if (!locked || played < 11000)      begin errors = errors + 1; $display("ERROR: too little playback"); end
        if (n_bad != 0 || n_silent != 0)    begin errors = errors + 1; $display("ERROR: wrong or silent samples"); end
        if (dut.underruns != 0 || ledr[2])  begin errors = errors + 1; $display("ERROR: buffer problem"); end
        // the last drop may still be waiting in the jitter buffer (7 ms) at the end
        if (dut.cnt_lost < 2 || dut.cnt_filled != dut.cnt_lost || n_back != fill_pkts
            || fill_pkts < dut.cnt_lost - 1) begin errors = errors + 1; $display("ERROR: drops not all concealed"); end
        if (!ledr[0] || !ledr[1])           begin errors = errors + 1; $display("ERROR: LEDs wrong"); end
        if (errors == 0) $display("PASS: audio_loop_top, mic to DAC on one board, dropped packets concealed");
        else             $display("FAIL: audio_loop_top, %0d errors", errors);
        $finish;
    end
endmodule
