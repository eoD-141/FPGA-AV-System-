// ============================================================================
// tb_tx_link.v  --  Combined transmit/receive test (mii_tx card "Done when";
//                   Wave 3 row 14 in simulation):
//     udp_ip_tx -> mac_tx -> error_injector -> mii_tx -> 6 wires ->
//     mii_rx -> mac_rx
//   Part 1: the 10 model lines are sent; every frame must arrive with
//           frame_good = 1 and its 290 bytes equal to tx_expect_data.hex.
//   Part 2: inject_en = 1, N = 10: of 30 frames exactly 3 must be fcs_err,
//           27 frame_good, and nothing else.
//   clk_sys = 50 MHz, clk_eth_tx = 24.9 MHz, so the clocks drift.
// ============================================================================
`timescale 1ns/1ps
module tb_tx_link;
    reg clk = 0;      always #10    clk = ~clk;
    reg clk_tx = 0;   always #20.08 clk_tx = ~clk_tx;
    reg arst_n = 0;
    wire rst, rst_tx, rst_link;

    // Cable
    wire       eth_clk, eth_en;
    wire [3:0] eth_d;
    wire #3 rx_clk = eth_clk;                 // a few ns of wire delay
    wire #4 rx_dv  = eth_en;
    wire [3:0] #4 rx_d = eth_d;

    reset_sync u_r0 (.clk(clk),     .arst_n(arst_n), .rst(rst));
    reset_sync u_r1 (.clk(clk_tx),  .arst_n(arst_n), .rst(rst_tx));
    reset_sync u_r2 (.clk(rx_clk),  .arst_n(arst_n), .rst(rst_link));

    reg        line_ready = 0;
    reg [6:0]  line_num = 0;
    reg [15:0] frame_id = 0;
    reg [31:0] timestamp = 0;
    reg        inject_en = 0;
    wire       line_taken;
    wire [14:0] rd_addr;
    reg  [11:0] rd_pixel = 0;
    reg  [11:0] pix [0:19199];
    always @(posedge clk) rd_pixel <= pix[rd_addr];

    wire [7:0] a_d, b_d, c_d;
    wire a_v, a_s, a_e, a_r, b_v, b_s, b_e, b_r, c_v, c_s, c_e, c_r, tx_active;

    udp_ip_tx u_udp (.clk(clk), .rst(rst), .line_ready(line_ready), .line_num(line_num), .frame_id(frame_id),
        .is_audio(1'b0), .line_taken(line_taken), .rd_addr(rd_addr), .rd_pixel(rd_pixel), .timestamp(timestamp),
        .my_mac(48'h020000000001), .dest_mac(48'h020000000002), .my_ip(32'h0A000001), .dest_ip(32'h0A000002),
        .out_data(a_d), .out_valid(a_v), .out_sop(a_s), .out_eop(a_e), .out_ready(a_r));
    mac_tx u_mac (.clk(clk), .rst(rst), .in_data(a_d), .in_valid(a_v), .in_sop(a_s), .in_eop(a_e), .in_ready(a_r),
        .out_data(b_d), .out_valid(b_v), .out_sop(b_s), .out_eop(b_e), .out_ready(b_r));
    error_injector u_inj (.clk(clk), .rst(rst), .inject_en(inject_en), .rate_sel(2'd1),
        .in_data(b_d), .in_valid(b_v), .in_sop(b_s), .in_eop(b_e), .in_ready(b_r),
        .out_data(c_d), .out_valid(c_v), .out_sop(c_s), .out_eop(c_e), .out_ready(c_r));
    mii_tx u_mii (.clk_sys(clk), .rst(rst), .clk_eth_tx(clk_tx), .rst_tx(rst_tx),
        .in_data(c_d), .in_valid(c_v), .in_sop(c_s), .in_eop(c_e), .in_ready(c_r),
        .eth_tx_clk(eth_clk), .eth_tx_en(eth_en), .eth_txd(eth_d), .tx_active(tx_active));

    wire [7:0] m_b; wire m_v, m_f, m_l, clk_ok, ovf;
    mii_rx u_mrx (.eth_rx_clk(rx_clk), .eth_rx_dv(rx_dv), .eth_rxd(rx_d), .rst_link(rst_link),
        .clk(clk), .rst(rst), .out_byte(m_b), .out_valid(m_v), .out_first(m_f), .out_last(m_l),
        .link_clk_ok(clk_ok), .fifo_overflow(ovf));
    wire [7:0] r_d; wire r_v, r_s, r_e, good, ev_byte, ev_fcs, ev_mac, ev_size, ev_rx, link_up;
    mac_rx u_marx (.clk(clk), .rst(rst), .my_mac(48'h020000000002), .in_byte(m_b), .in_valid(m_v),
        .in_first(m_f), .in_last(m_l), .out_data(r_d), .out_valid(r_v), .out_sop(r_s), .out_eop(r_e),
        .frame_good(good), .out_ready(1'b1), .rx_byte(ev_byte), .fcs_err(ev_fcs), .mac_drop(ev_mac),
        .size_err(ev_size), .rx_err(ev_rx), .link_up(link_up));

    reg [15:0] lines [0:200];
    reg [7:0]  expd  [0:2899];
    reg [7:0]  got   [0:299];
    integer k = 0, nf = 0, n_good = 0, n_fcs = 0, n_other = 0, errors = 0, l, i, seed = 9;
    reg checking = 1;

    always @(posedge clk) begin
        if (r_v) begin if (r_s) k = 0; got[k] = r_d; k = k + 1; end
        if (good) begin
            n_good = n_good + 1;
            if (checking) begin
                if (k != 290) begin errors = errors + 1; $display("ERROR frame %0d: %0d bytes", nf, k); end
                for (i = 0; i < 290; i = i + 1)
                    if (got[i] !== expd[(nf % 10)*290 + i]) begin
                        errors = errors + 1;
                        if (errors < 10) $display("ERROR frame %0d byte %0d: %h expected %h", nf, i, got[i], expd[(nf%10)*290 + i]);
                    end
            end
            nf = nf + 1;
        end
        if (ev_fcs) n_fcs = n_fcs + 1;
        if (ev_mac || ev_size || ev_rx) n_other = n_other + 1;
    end

    task send_line(input integer l);
        begin
            @(posedge clk);
            line_num  <= lines[1 + 4*l][6:0];
            frame_id  <= lines[2 + 4*l];
            timestamp <= {lines[3 + 4*l], lines[4 + 4*l]};
            line_ready <= 1;
            @(posedge clk);
            while (!line_taken) @(posedge clk);
            line_ready <= 0;
        end
    endtask

    initial begin
        $readmemh("pix_mem.hex", pix);
        $readmemh("tx_lines.hex", lines);
        $readmemh("tx_expect_data.hex", expd);
        #200 arst_n = 1;
        repeat (20) @(posedge clk);
        // Part 1: lines back to back (no pacing) -> mii_tx's FIFO fills and back-pressure works
        for (l = 0; l < 10; l = l + 1) send_line(l);
        wait (n_good + n_fcs + n_other >= 10);
        repeat (2000) @(posedge clk);
        if (n_good != 10 || n_fcs != 0 || n_other != 0 || ovf) begin
            errors = errors + 1;
            $display("ERROR part 1: good=%0d fcs=%0d other=%0d overflow=%b", n_good, n_fcs, n_other, ovf);
        end
        $display("  part 1: %0d of 10 frames received unchanged with frame_good (link_up=%b)", n_good, link_up);
        // Part 2: error injection 1 in 10
        checking = 0; n_good = 0; n_fcs = 0; n_other = 0;
        inject_en = 1;
        for (l = 0; l < 30; l = l + 1) send_line(l % 10);
        wait (n_good + n_fcs + n_other >= 30);
        repeat (2000) @(posedge clk);
        if (n_good != 27 || n_fcs != 3 || n_other != 0) begin
            errors = errors + 1;
            $display("ERROR part 2: good=%0d fcs=%0d other=%0d", n_good, n_fcs, n_other);
        end
        $display("  part 2: injection 1 in 10 -> %0d good, %0d FCS errors (expected 27, 3)", n_good, n_fcs);
        $display("tb_tx_link: errors=%0d -> %s", errors, errors ? "FAIL" : "PASS");
        $finish;
    end
    initial begin #40_000_000; $display("tb_tx_link: TIMEOUT good=%0d fcs=%0d -> FAIL", n_good, n_fcs); $finish; end
endmodule
