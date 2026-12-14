// ============================================================================
// tb_rx_path.v  --  Self-checking Questa testbench for mii_rx + mac_rx.
//
// VERILOG TESTBENCH SYNTAX PRIMER FOR THIS FILE:
//   - `real eth_half = 20.3;` + `always begin #(eth_half); ... end` : A clock
//       whose half-period can be changed while the simulation runs, and which
//       can be stopped (`eth_run = 0`) to test "link clock missing".
//   - `reg [7:0] tx [0:MAX_TX-1];` : The frame currently being sent, as bytes on
//       the wire (preamble, SFD, data, FCS). Tasks edit it to build bad frames.
//   - `function [31:0] crc_byte(...)` : The testbench's own CRC-32. Before any
//       test runs, it is checked against the FCS that Python's zlib wrote into
//       test_frame.hex, so the testbench never trusts itself blindly.
//   - `rxd <= ...; @(posedge eth_clk);` : Non-blocking assignment followed by a
//       wait: the pins change just after the rising edge, as the real sender does.
//   - `task check(...)` : Compares how many events of each kind happened during
//       one test case with the expected numbers.
//
// Tests run (Omar's module card, "Done when"):
//    1. Three good frames back to back: 290 correct bytes each, frame_good x3
//    2. One flipped bit -> fcs_err, no frame_good
//    3. Wrong destination MAC (valid FCS) -> mac_drop
//    4. Broadcast destination FF:FF:FF:FF:FF:FF -> accepted
//    5. Runt (63 bytes, valid FCS) -> size_err
//    6. Oversized (1519 bytes, valid FCS) -> size_err
//    7. RX_DV dropped mid-frame -> fcs_err, no frame_good
//    8. Corrupted SFD -> rx_err
//    9. Link clock stopped -> link_clk_ok falls; restarted -> rises again
//   10. Link clock at 23.04 MHz and 26.04 MHz -> still received
//   12. Size boundaries, valid FCS: exactly 64 bytes and exactly 1518 bytes
//       are accepted (data checked byte for byte); 63 and 1519 are not (5, 6)
//   13. Multicast destination 01:00:5E:00:00:01 (group bit set, not
//       broadcast), valid FCS -> mac_drop
//   14. A bit flipped inside the FCS itself, and an FCS with all 32 bits
//       inverted -> fcs_err each
//   15. Our MAC with only the last bit different (02:..:02 -> 02:..:03 and
//       the first byte's local bit cleared) -> mac_drop each
//   11. (extra) link_up falls LINK_DOWN_CLKS (10 ms) after the last good frame
//   After every error case, one good frame must be received normally.
//
// Needs test_frame.hex (from scripts/make_test_frame.py, default options) in
// the simulation working folder.
// ============================================================================
`timescale 1ns/1ps

module tb_rx_path;
    localparam WIRE_BYTES = 302;               // Preamble + SFD + 290 data + FCS
    localparam DATA_BYTES = 290;
    localparam MAX_TX     = 1600;              // Room for the oversized test frame

    // ---- Clocks: system 50 MHz; link ~24.6 MHz so the phase keeps drifting ----
    reg  clk = 1'b0;
    always #10 clk = ~clk;

    real eth_half = 20.3;                      // Link half-period in ns (changed by test 10)
    reg  eth_run  = 1'b1;                      // 0 = link clock stopped (test 9)
    reg  eth_clk  = 1'b0;
    always begin
        #(eth_half);
        if (eth_run) eth_clk = ~eth_clk;
    end

    // ---- Resets: one reset_sync per clock domain, as in top.v ----
    reg  arst_n = 1'b0;
    wire rst, rst_link;
    reset_sync u_rst_sys  (.clk(clk),     .arst_n(arst_n), .rst(rst));
    reset_sync u_rst_link (.clk(eth_clk), .arst_n(arst_n), .rst(rst_link));

    // ---- Cable pins driven by the testbench ----
    reg       rx_dv = 1'b0;
    reg [3:0] rxd   = 4'd0;

    // ---- Design under test ----
    wire [7:0] mii_byte;
    wire       mii_valid, mii_first, mii_last, link_clk_ok, fifo_overflow;

    mii_rx u_mii_rx (
        .eth_rx_clk    (eth_clk),
        .eth_rx_dv     (rx_dv),
        .eth_rxd       (rxd),
        .rst_link      (rst_link),
        .clk           (clk),
        .rst           (rst),
        .out_byte      (mii_byte),
        .out_valid     (mii_valid),
        .out_first     (mii_first),
        .out_last      (mii_last),
        .link_clk_ok   (link_clk_ok),
        .fifo_overflow (fifo_overflow)
    );

    wire [7:0] od;
    wire       ov, osop, oeop, good, ev_byte, ev_fcs, ev_mac, ev_size, ev_rx, link_up;

    mac_rx u_mac_rx (
        .clk        (clk),
        .rst        (rst),
        .my_mac     (48'h02_00_00_00_00_02),   // Board B
        .in_byte    (mii_byte),
        .in_valid   (mii_valid),
        .in_first   (mii_first),
        .in_last    (mii_last),
        .out_data   (od),
        .out_valid  (ov),
        .out_sop    (osop),
        .out_eop    (oeop),
        .frame_good (good),
        .out_ready  (1'b1),
        .rx_byte    (ev_byte),
        .fcs_err    (ev_fcs),
        .mac_drop   (ev_mac),
        .size_err   (ev_size),
        .rx_err     (ev_rx),
        .link_up    (link_up)
    );

    // ---- Frames ----
    reg [7:0] golden [0:WIRE_BYTES-1];         // test_frame.hex, never modified
    reg [7:0] tx     [0:MAX_TX-1];             // Frame being sent now
    integer   tx_len;                          // Bytes in tx (including preamble, SFD, FCS)

    // CRC-32, reflected, one byte (same maths as crc32.v, checked against zlib below)
    function [31:0] crc_byte(input [31:0] c_in, input [7:0] d);
        integer i;
        reg [31:0] c;
        begin
            c = c_in ^ {24'd0, d};
            for (i = 0; i < 8; i = i + 1)
                c = c[0] ? ((c >> 1) ^ 32'hEDB88320) : (c >> 1);
            crc_byte = c;
        end
    endfunction

    // Copy the golden frame into tx.
    task load_good;
        integer i;
        begin
            for (i = 0; i < WIRE_BYTES; i = i + 1) tx[i] = golden[i];
            tx_len = WIRE_BYTES;
        end
    endtask

    // Recompute the FCS over tx[8 .. 8+data_len-1] and append it (least significant byte first).
    task set_fcs(input integer data_len);
        integer i;
        reg [31:0] c;
        begin
            c = 32'hFFFFFFFF;
            for (i = 0; i < data_len; i = i + 1) c = crc_byte(c, tx[8 + i]);
            c = ~c;
            tx[8 + data_len]     = c[7:0];
            tx[8 + data_len + 1] = c[15:8];
            tx[8 + data_len + 2] = c[23:16];
            tx[8 + data_len + 3] = c[31:24];
            tx_len = 8 + data_len + 4;
        end
    endtask

    // Set the destination MAC (offsets 0..5 = tx[8..13]).
    task set_dst(input [47:0] mac);
        integer i;
        begin
            for (i = 0; i < 6; i = i + 1) tx[8 + i] = mac[47 - 8*i -: 8];
        end
    endtask

    // Drive the first n bytes of tx onto the pins, low nibble first, then the gap.
    task send(input integer n);
        integer i;
        begin
            @(posedge eth_clk);
            for (i = 0; i < n; i = i + 1) begin
                rx_dv <= 1'b1; rxd <= tx[i][3:0]; @(posedge eth_clk);
                rx_dv <= 1'b1; rxd <= tx[i][7:4]; @(posedge eth_clk);
            end
            rx_dv <= 1'b0; rxd <= 4'd0;
            repeat (24) @(posedge eth_clk);    // Inter-frame gap: 24 nibble times
            repeat (40) @(posedge clk);        // Let the last bytes cross the FIFO
        end
    endtask

    // ---- Checker: collect every output byte; on frame_good compare with tx ----
    integer k = 0;                             // Output byte number inside the current frame
    reg [7:0] got [0:MAX_TX-1];
    integer n_good = 0, n_fcs = 0, n_mac = 0, n_size = 0, n_rxerr = 0, errors = 0;
    integer i_chk;

    always @(posedge clk) begin
        if (ov) begin
            if (osop) k = 0;
            got[k] = od;
            k = k + 1;
        end
        if (good) begin
            n_good = n_good + 1;
            if (k != DATA_BYTES && k != tx_len - 12) begin
                $display("ERROR at %0t: frame_good after %0d bytes", $time, k);
                errors = errors + 1;
            end
            for (i_chk = 0; i_chk < k; i_chk = i_chk + 1)
                if (got[i_chk] !== tx[8 + i_chk]) begin
                    $display("ERROR at %0t: byte %0d got %h expected %h", $time, i_chk, got[i_chk], tx[8 + i_chk]);
                    errors = errors + 1;
                end
        end
        if (ev_fcs)  n_fcs   = n_fcs + 1;
        if (ev_mac)  n_mac   = n_mac + 1;
        if (ev_size) n_size  = n_size + 1;
        if (ev_rx)   n_rxerr = n_rxerr + 1;
    end

    // ---- Per-test bookkeeping ----
    integer b_good, b_fcs, b_mac, b_size, b_rxerr;

    task begin_case;
        begin
            b_good = n_good; b_fcs = n_fcs; b_mac = n_mac; b_size = n_size; b_rxerr = n_rxerr;
        end
    endtask

    task check(input [8*40-1:0] name, input integer e_good, input integer e_fcs,
               input integer e_mac, input integer e_size, input integer e_rxerr);
        begin
            if (n_good - b_good != e_good || n_fcs - b_fcs != e_fcs || n_mac - b_mac != e_mac ||
                n_size - b_size != e_size || n_rxerr - b_rxerr != e_rxerr) begin
                $display("ERROR [%0s]: good=%0d fcs=%0d mac=%0d size=%0d rx=%0d, expected %0d %0d %0d %0d %0d",
                         name, n_good - b_good, n_fcs - b_fcs, n_mac - b_mac, n_size - b_size,
                         n_rxerr - b_rxerr, e_good, e_fcs, e_mac, e_size, e_rxerr);
                errors = errors + 1;
            end else begin
                $display("  ok  %0s", name);
            end
        end
    endtask

    // ---- Test sequence ----
    integer   i;
    reg [31:0] c;

    initial begin
        $readmemh("test_frame.hex", golden);

        // 0. Check the testbench's own CRC against the FCS written by Python's zlib.
        c = 32'hFFFFFFFF;
        for (i = 0; i < DATA_BYTES; i = i + 1) c = crc_byte(c, golden[8 + i]);
        c = ~c;
        if (c !== {golden[301], golden[300], golden[299], golden[298]}) begin
            $display("ERROR: testbench CRC %h does not match test_frame.hex FCS", c);
            errors = errors + 1;
        end

        // Reset, released asynchronously; each domain releases on its own clock.
        repeat (5) @(posedge clk);
        arst_n = 1'b1;
        repeat (20) @(posedge clk);

        $display("[tb_rx_path] running ...");

        // 1. Three good frames back to back.
        begin_case; load_good;
        send(tx_len); send(tx_len); send(tx_len);
        check("1  three good frames", 3, 0, 0, 0, 0);
        if (link_up !== 1'b1) begin $display("ERROR: link_up not 1 after good frames"); errors = errors + 1; end

        // 2. One flipped bit in the pixel area (FCS not recomputed).
        begin_case; load_good;
        tx[100] = tx[100] ^ 8'h01;
        send(tx_len);
        load_good; send(tx_len);
        check("2  flipped bit -> fcs_err", 1, 1, 0, 0, 0);

        // 3. Wrong destination MAC, valid FCS.
        begin_case; load_good;
        set_dst(48'h02_00_00_00_00_03); set_fcs(DATA_BYTES);
        send(tx_len);
        load_good; send(tx_len);
        check("3  wrong MAC -> mac_drop", 1, 0, 1, 0, 0);

        // 4. Broadcast destination, valid FCS: accepted (data checked byte for byte).
        begin_case; load_good;
        set_dst(48'hFF_FF_FF_FF_FF_FF); set_fcs(DATA_BYTES);
        send(tx_len);
        check("4  broadcast accepted", 1, 0, 0, 0, 0);

        // 5. Runt: 59 data bytes + 4 FCS = 63 bytes, valid FCS.
        begin_case; load_good;
        set_fcs(59);
        send(tx_len);
        load_good; send(tx_len);
        check("5  runt (63 B) -> size_err", 1, 0, 0, 1, 0);

        // 6. Oversized: 1515 data bytes + 4 FCS = 1519 bytes, valid FCS.
        begin_case; load_good;
        for (i = 8 + DATA_BYTES; i < 8 + 1515; i = i + 1) tx[i] = i[7:0];
        set_fcs(1515);
        send(tx_len);
        load_good; send(tx_len);
        check("6  oversized (1519 B) -> size_err", 1, 0, 0, 1, 0);

        // 7. RX_DV dropped after 150 of 302 bytes.
        begin_case; load_good;
        send(150);
        send(tx_len);
        check("7  RX_DV cut -> fcs_err", 1, 1, 0, 0, 0);

        // 8. Corrupted SFD (0xD5 -> 0xD4).
        begin_case; load_good;
        tx[7] = 8'hD4;
        send(tx_len);
        load_good; send(tx_len);
        check("8  bad SFD -> rx_err", 1, 0, 0, 0, 1);

        // 9. Link clock stopped, then restarted.
        begin_case; load_good;
        eth_run = 1'b0;
        #10_000;                                // 10 us
        if (link_clk_ok !== 1'b0) begin $display("ERROR: link_clk_ok still 1 with the clock stopped"); errors = errors + 1; end
        eth_run = 1'b1;
        #10_000;
        if (link_clk_ok !== 1'b1) begin $display("ERROR: link_clk_ok did not return"); errors = errors + 1; end
        send(tx_len);
        check("9  link clock stop / restart", 1, 0, 0, 0, 0);

        // 10. Link clock at 23.04 MHz, then 26.04 MHz.
        begin_case; load_good;
        eth_half = 21.7;
        send(tx_len); send(tx_len);
        eth_half = 19.2;
        send(tx_len); send(tx_len);
        eth_half = 20.3;
        check("10 link clock 23 / 26 MHz", 4, 0, 0, 0, 0);

        // 12. Size boundaries: 60 data + 4 FCS = 64 bytes; 1514 + 4 = 1518 bytes.
        begin_case; load_good;
        set_fcs(60);
        send(tx_len);
        check("12a exactly 64 B -> accepted", 1, 0, 0, 0, 0);
        begin_case; load_good;
        for (i = 8 + DATA_BYTES; i < 8 + 1514; i = i + 1) tx[i] = i[7:0] ^ 8'hA5;
        set_fcs(1514);
        send(tx_len);
        check("12b exactly 1518 B -> accepted", 1, 0, 0, 0, 0);

        // 13. Multicast (not broadcast), valid FCS.
        begin_case; load_good;
        set_dst(48'h01_00_5E_00_00_01); set_fcs(DATA_BYTES);
        send(tx_len);
        load_good; send(tx_len);
        check("13 multicast -> mac_drop", 1, 0, 1, 0, 0);

        // 14. Damage inside the FCS bytes.
        begin_case; load_good;
        tx[8 + DATA_BYTES + 3] = tx[8 + DATA_BYTES + 3] ^ 8'h80;
        send(tx_len);
        load_good;
        for (i = 0; i < 4; i = i + 1) tx[8 + DATA_BYTES + i] = ~tx[8 + DATA_BYTES + i];
        send(tx_len);
        load_good; send(tx_len);
        check("14 FCS bits flipped -> fcs_err x2", 1, 2, 0, 0, 0);

        // 15. One bit away from our MAC (first and last byte), valid FCS.
        begin_case; load_good;
        tx[13] = tx[13] ^ 8'h01; set_fcs(DATA_BYTES); send(tx_len);
        load_good; tx[8] = tx[8] ^ 8'h02; set_fcs(DATA_BYTES); send(tx_len);
        load_good; send(tx_len);
        check("15 MAC one bit off -> mac_drop x2", 1, 0, 2, 0, 0);

        // 11. link_up must fall LINK_DOWN_CLKS (500,000 clocks = 10 ms) after the last good frame.
        repeat (490_000) @(posedge clk);
        if (link_up !== 1'b1) begin $display("ERROR: link_up fell too early"); errors = errors + 1; end
        repeat (20_000) @(posedge clk);
        if (link_up !== 1'b0) begin $display("ERROR: link_up still 1 after 10 ms without frames"); errors = errors + 1; end
        else $display("  ok  11 link_up timeout");

        if (fifo_overflow !== 1'b0) begin $display("ERROR: fifo_overflow was set"); errors = errors + 1; end

        $display("==========================================================");
        $display("tb_rx_path: good=%0d fcs_err=%0d mac_drop=%0d size_err=%0d rx_err=%0d",
                 n_good, n_fcs, n_mac, n_size, n_rxerr);
        $display("tb_rx_path: errors=%0d -> %s", errors, (errors == 0) ? "PASS" : "FAIL");
        $display("==========================================================");
        $finish;
    end
endmodule
