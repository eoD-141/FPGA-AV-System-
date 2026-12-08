// ============================================================================
// tb_udp_ip_tx.v  --  udp_ip_tx against ref_model.py. 10 lines in 3 frames
//                     (including a frame-ID wrap 0xFFFF and lines 117..1) are
//                     sent with out_ready randomly 0; every byte, out_sop and
//                     out_eop must match tx_expect_data.hex.
// ============================================================================
`timescale 1ns/1ps
module tb_udp_ip_tx;
    reg clk = 0;
    always #10 clk = ~clk;
    reg rst = 1;

    reg        line_ready = 0;
    reg [6:0]  line_num = 0;
    reg [15:0] frame_id = 0;
    reg [31:0] timestamp = 0;
    reg        out_ready = 1;
    wire       line_taken, out_valid, out_sop, out_eop;
    wire [14:0] rd_addr;
    wire [7:0] out_data;
    reg  [11:0] rd_pixel = 0;

    reg [11:0] pix [0:19199];
    always @(posedge clk) rd_pixel <= pix[rd_addr];   // one clock read latency, like video_source

    udp_ip_tx dut (
        .clk(clk), .rst(rst),
        .line_ready(line_ready), .line_num(line_num), .frame_id(frame_id), .line_taken(line_taken),
        .rd_addr(rd_addr), .rd_pixel(rd_pixel), .timestamp(timestamp),
        .my_mac(48'h020000000001), .dest_mac(48'h020000000002),
        .my_ip(32'h0A000001), .dest_ip(32'h0A000002),
        .out_data(out_data), .out_valid(out_valid), .out_sop(out_sop), .out_eop(out_eop),
        .out_ready(out_ready));

    reg [15:0] lines [0:200];
    reg [7:0]  expd  [0:290*20-1];
    integer nl, l, k = 0, errors = 0, seed = 11, frames_done = 0, off = 0;

    // Random back-pressure
    always @(posedge clk) out_ready <= ($random(seed) % 3 != 0);

    // Checker
    always @(posedge clk) if (!rst && out_valid && out_ready) begin
        if (out_data !== expd[k]) begin
            errors = errors + 1;
            if (errors < 10) $display("ERROR byte %0d (frame %0d offset %0d): got %h expected %h", k, k/290, k%290, out_data, expd[k]);
        end
        if (out_sop !== (off == 0) || out_eop !== (off == 289)) begin
            errors = errors + 1;
            $display("ERROR sop/eop at offset %0d", off);
        end
        k = k + 1;
        off = (off == 289) ? 0 : off + 1;
        if (out_eop) frames_done = frames_done + 1;
    end

    initial begin
        $readmemh("pix_mem.hex", pix);
        $readmemh("tx_lines.hex", lines);
        $readmemh("tx_expect_data.hex", expd);
        nl = lines[0];
        repeat (5) @(posedge clk);
        rst <= 0;
        for (l = 0; l < nl; l = l + 1) begin
            @(posedge clk);
            line_num   <= lines[1 + 4*l][6:0];
            frame_id   <= lines[2 + 4*l];
            timestamp  <= {lines[3 + 4*l], lines[4 + 4*l]};
            line_ready <= 1;
            @(posedge clk);
            while (!line_taken) @(posedge clk);
            line_ready <= 0;
            timestamp  <= 32'hDEADBEEF;           // must have been latched already
            repeat (($random(seed) & 255) + 20) @(posedge clk);
        end
        while (frames_done < nl) @(posedge clk);
        repeat (20) @(posedge clk);
        if (k != 290*nl) begin errors = errors + 1; $display("ERROR: %0d bytes, expected %0d", k, 290*nl); end
        $display("tb_udp_ip_tx: %0d lines, %0d bytes, errors=%0d -> %s", nl, k, errors, errors ? "FAIL" : "PASS");
        $finish;
    end
    initial begin #20_000_000; $display("tb_udp_ip_tx: TIMEOUT -> FAIL"); $finish; end
endmodule
