// ============================================================================
// tb_mac_tx.v  --  mac_tx against ref_model.py:
//   Part 1: the 10 model lines (290 data bytes each) must come out as the
//           model's 302-byte wire frames, byte for byte, with in_valid and
//           out_ready both randomly 0.
//   Part 2: frames of 20, 59 and 60 data bytes: padding to 60 + correct FCS.
//   out_sop must be on the first preamble byte, out_eop on the last FCS byte.
// ============================================================================
`timescale 1ns/1ps
module tb_mac_tx;
    reg clk = 0;
    always #10 clk = ~clk;
    reg rst = 1;

    reg  [7:0] in_data = 0;
    reg        in_valid = 0, in_sop = 0, in_eop = 0, out_ready = 1;
    wire       in_ready, out_valid, out_sop, out_eop;
    wire [7:0] out_data;

    mac_tx dut (.clk(clk), .rst(rst),
        .in_data(in_data), .in_valid(in_valid), .in_sop(in_sop), .in_eop(in_eop), .in_ready(in_ready),
        .out_data(out_data), .out_valid(out_valid), .out_sop(out_sop), .out_eop(out_eop), .out_ready(out_ready));

    reg [7:0]  dat  [0:290*10-1];
    reg [7:0]  wire_exp [0:4000];
    reg [15:0] shortv [0:400];
    reg [7:0]  src  [0:4000];
    integer    nsrc = 0, nexp = 0;             // bytes queued for input / expected output
    integer    k = 0, errors = 0, seed = 5, i, p, n, w, frames_out = 0, frames_in = 0;
    integer    fstart = 0;                     // index in wire_exp of the current frame's first byte
    integer    flen [0:20];                    // length of each expected wire frame
    integer    fsrc [0:20];                    // data length of each input frame

    always @(posedge clk) out_ready <= ($random(seed) % 4 != 0);

    // Checker
    integer fo = 0;                            // byte number inside the current output frame
    always @(posedge clk) if (!rst && out_valid && out_ready) begin
        if (out_data !== wire_exp[k]) begin
            errors = errors + 1;
            if (errors < 10) $display("ERROR wire byte %0d (frame %0d, byte %0d): got %h expected %h", k, frames_out, fo, out_data, wire_exp[k]);
        end
        if (out_sop !== (fo == 0) || out_eop !== (fo == flen[frames_out] - 1)) begin
            errors = errors + 1;
            $display("ERROR sop/eop in frame %0d byte %0d", frames_out, fo);
        end
        k = k + 1; fo = fo + 1;
        if (out_eop) begin frames_out = frames_out + 1; fo = 0; end
    end

    // Driver: send frames from src[] with random gaps
    task send_frame(input integer start, input integer len);
        integer j;
        begin
            j = 0;
            while (j < len) begin
                @(negedge clk);
                if ($random(seed) % 5 == 0) begin
                    in_valid = 0;
                end else begin
                    in_valid = 1; in_data = src[start + j]; in_sop = (j == 0); in_eop = (j == len - 1);
                    #1;                                // in_ready is stable until the next rising edge
                    while (!in_ready) begin @(negedge clk); #1; end
                    @(posedge clk); #1;                // the byte moved at this edge
                    j = j + 1;
                end
                in_valid = 0;
            end
            in_valid = 0; in_sop = 0; in_eop = 0;
        end
    endtask

    integer nframes = 0;
    initial begin
        $readmemh("tx_expect_data.hex", dat);
        $readmemh("tx_expect_wire.hex", wire_exp);
        $readmemh("mac_short.hex", shortv);
        for (i = 0; i < 2900; i = i + 1) src[i] = dat[i];
        for (i = 0; i < 10; i = i + 1) begin flen[i] = 302; fsrc[i] = 290; end
        nframes = 10; nsrc = 2900; nexp = 3020;
        // Append the short frames: data to src, wire bytes to wire_exp
        p = 0;
        for (i = 0; i < 3; i = i + 1) begin
            n = shortv[p]; p = p + 1;
            for (w = 0; w < n; w = w + 1) src[nsrc + w] = shortv[p + w][7:0];
            fsrc[nframes] = n; p = p + n; nsrc = nsrc + n;
            n = shortv[p]; p = p + 1;
            for (w = 0; w < n; w = w + 1) wire_exp[nexp + w] = shortv[p + w][7:0];
            flen[nframes] = n; p = p + n; nexp = nexp + n;
            nframes = nframes + 1;
        end
        repeat (5) @(posedge clk);
        rst <= 0;
        p = 0;
        for (i = 0; i < nframes; i = i + 1) begin
            send_frame(p, fsrc[i]);
            p = p + fsrc[i];
        end
        while (frames_out < nframes) @(posedge clk);
        repeat (10) @(posedge clk);
        if (k != nexp) begin errors = errors + 1; $display("ERROR: %0d wire bytes, expected %0d", k, nexp); end
        $display("tb_mac_tx: %0d frames (10 full, 3 padded), %0d wire bytes, errors=%0d -> %s",
                 frames_out, k, errors, errors ? "FAIL" : "PASS");
        $finish;
    end
    initial begin #5_000_000; $display("tb_mac_tx: TIMEOUT -> FAIL"); $finish; end
endmodule
