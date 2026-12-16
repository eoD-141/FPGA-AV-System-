`timescale 1ns/1ps
// Testbench for rx_playback with the jitter buffer FIFO (sync_fifo).
// Packets of 120 samples arrive as if the sender's crystal runs DRIFT_PPM
// fast (default 1000 ppm, much more than two real 50 ppm board oscillators;
// the test script also runs +3000 and -3000). Checks: every sample plays in
// order, no underruns, buffer average near 300, rate correction tracks DRIFT_PPM.
// The DAC model checks every played sample is the next one in order (no gaps,
// no repeats). Prints buffer level and rate correction every 0.1 s.
module tb_playback #(
    parameter real DRIFT_PPM = 1000.0  // sender's audio crystal is this much fast (negative = slow)
);
    reg clk = 0, rst_n = 0;
    always #10 clk = ~clk;          // FPGA-2 board crystal (playback)

    localparam PKT_NS    = 120.0 * 1024.0 * 20.0 / (1.0 + DRIFT_PPM * 1.0e-6);
    localparam SIM_S     = 0.6;

    reg         winc  = 1'b0;
    reg  [23:0] wdata = 24'd0;
    wire        wfull, rempty, rvalid, rinc;
    wire [23:0] rdata;
    wire [10:0] level;

    sync_fifo #(.DW(24), .AW(10)) u_fifo (
        .clk(clk), .rst_n(rst_n),
        .winc(winc), .wdata(wdata), .wfull(wfull),
        .rinc(rinc), .rdata(rdata), .rvalid(rvalid),
        .rempty(rempty), .count(level)
    );

    wire               bclk, ws, dac_sd, playing;
    wire [15:0]        underruns;
    wire [10:0]        avg_level;
    wire signed [31:0] rate_adj;

    rx_playback dut (
        .clk(clk), .rst_n(rst_n),
        .level(level), .rempty(rempty), .rinc(rinc), .rdata(rdata), .rvalid(rvalid),
        .bclk(bclk), .ws(ws), .dac_sd(dac_sd),
        .playing(playing), .underruns(underruns),
        .avg_level(avg_level), .rate_adj(rate_adj)
    );

    // ---------------- packet writer ----------------
    reg  [31:0] wk = 1, wprod;
    real        t_next;
    integer     errors = 0;

    initial begin
        #100 rst_n = 1;
        t_next = 1000.0;
        forever begin
            #(t_next - $realtime);
            repeat (120) begin
                @(negedge clk);
                wprod = wk * 32'h9E3779B1;
                wdata = wprod[23:0];
                winc  = 1'b1;
                wk    = wk + 1;
            end
            @(negedge clk) winc = 1'b0;
            t_next = t_next + PKT_NS;
        end
    end

    always @(posedge clk) begin
        if (winc && wfull) begin
            $display("ERROR: jitter buffer overflow at %0.3f s", $realtime * 1.0e-9);
            errors = errors + 1;
        end
    end

    // ---------------- DAC model and order check ----------------
    reg        d_ws_last = 1'b1;
    integer    d_pos     = 99;
    reg [23:0] d_shreg   = 24'd0;
    reg [31:0] ek = 1, eprod;
    integer    started = 0, played = 0;

    always @(posedge bclk) begin
        if (ws !== d_ws_last) d_pos = 0;
        else                  d_pos = d_pos + 1;
        if (d_pos >= 1 && d_pos <= 24)
            d_shreg = {d_shreg[22:0], dac_sd};
        if (d_pos == 24 && ws == 1'b0) begin
            eprod = ek * 32'h9E3779B1;
            if (!started) begin
                if (d_shreg == eprod[23:0]) begin
                    started = 1;
                    played  = 1;
                    ek      = ek + 1;
                    $display("playback started at %0.4f s", $realtime * 1.0e-9);
                end
            end else begin
                if (d_shreg !== eprod[23:0]) begin
                    if (errors < 10)
                        $display("ERROR: played %h, expected sample %0d (%h)",
                                 d_shreg, ek, eprod[23:0]);
                    errors = errors + 1;
                end
                ek     = ek + 1;
                played = played + 1;
            end
        end
        d_ws_last = ws;
    end

    // ---------------- progress report ----------------
    integer nupd = 0;
    always @(posedge clk) begin
        if (dut.upd[2]) begin
            nupd = nupd + 1;
            if (nupd % 40 == 0)
                $display("t = %0.2f s   buffer avg %0d samples   rate correction %0.0f ppm",
                         $realtime * 1.0e-9, avg_level, rate_adj / 536.87);
        end
    end

    // ---------------- final checks ----------------
    real ppm;
    // the correction still swings around the sender's offset at 0.6 s:
    // allow 100 ppm plus 15% of the offset
    localparam real TOL_PPM = 100.0 + 0.15 * (DRIFT_PPM < 0.0 ? -DRIFT_PPM : DRIFT_PPM);
    initial begin
        #(SIM_S * 1.0e9);
        ppm = rate_adj / 536.87;
        $display("played %0d samples in order, %0d underruns", played, underruns);
        $display("final buffer avg %0d (target 300), rate correction %0.0f ppm (sender is %0.0f)",
                 avg_level, ppm, DRIFT_PPM);
        if (!started) begin
            $display("ERROR: playback never started");
            errors = errors + 1;
        end
        if (underruns != 0) begin
            $display("ERROR: buffer ran dry");
            errors = errors + 1;
        end
        if (ppm < DRIFT_PPM - TOL_PPM || ppm > DRIFT_PPM + TOL_PPM) begin
            $display("ERROR: rate correction %0.0f ppm is not tracking the sender (%0.0f ppm)", ppm, DRIFT_PPM);
            errors = errors + 1;
        end
        if (avg_level < 270 || avg_level > 330) begin
            $display("ERROR: buffer level drifted away from the target");
            errors = errors + 1;
        end
        if (errors == 0) $display("PASS: rx_playback tracked a %0.0f ppm sender clock with no gaps", DRIFT_PPM);
        else             $display("FAIL: rx_playback, %0d errors", errors);
        $finish;
    end
endmodule