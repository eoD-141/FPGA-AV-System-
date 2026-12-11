`timescale 1ns/1ps
// Testbench for sync_fifo: random traffic, fill-to-full, drain-to-empty and
// full-speed phases. Every word read must equal the next word written
// (no loss, no reordering) and count must always equal the words stored.
module tb_sync_fifo;
    localparam DW    = 16;
    localparam AW    = 4;
    localparam DEPTH = 16;

    reg clk = 0;
    always #10 clk = ~clk;   // 50 MHz

    reg           rst_n = 0;
    reg           winc = 0, rinc = 0;
    reg  [DW-1:0] wdata = 0;
    wire          wfull, rempty, rvalid;
    wire [DW-1:0] rdata;
    wire [AW:0]   count;

    sync_fifo #(.DW(DW), .AW(AW)) dut (
        .clk(clk), .rst_n(rst_n),
        .winc(winc), .wdata(wdata), .wfull(wfull),
        .rinc(rinc), .rdata(rdata), .rvalid(rvalid),
        .rempty(rempty), .count(count)
    );

    reg          w_allow = 1, r_allow = 1;    // phase controls
    integer      w_pct = 50, r_pct = 50;      // chance (%) of trying each cycle
    integer      wseed = 42, rseed = 7;
    reg [DW-1:0] wval = 0, exp_val = 0;
    integer      n_written = 0, n_read = 0, errors = 0;
    integer      nw_acc = 0, nr_acc = 0;      // accepted at the clock edge

    // Accepted requests, seen exactly as the FIFO sees them
    always @(posedge clk) begin
        if (rst_n) begin
            if (winc && !wfull)  nw_acc = nw_acc + 1;
            if (rinc && !rempty) nr_acc = nr_acc + 1;
        end
    end

    // Writer: decides on the falling edge, the FIFO acts on the rising edge
    always @(negedge clk) begin
        if (rst_n) begin
            if (winc) begin                    // last request was accepted
                wval      = wval + 1;
                n_written = n_written + 1;
            end
            winc  = w_allow && !wfull &&
                    (((($random(wseed) % 100) + 100) % 100) < w_pct);
            wdata = wval;
        end
    end

    // Reader: checks each word and the count
    always @(negedge clk) begin
        if (rst_n) begin
            if (rvalid) begin
                if (rdata !== exp_val) begin
                    $display("ERROR: read %0d, expected %0d at %0t ns", rdata, exp_val, $time);
                    errors = errors + 1;
                end
                exp_val = exp_val + 1;
                n_read  = n_read + 1;
            end
            if (count !== nw_acc - nr_acc) begin
                if (errors < 10)
                    $display("ERROR: count %0d, but %0d words are stored", count, nw_acc - nr_acc);
                errors = errors + 1;
            end
            if (wfull !== (count == DEPTH) || rempty !== (count == 0)) begin
                $display("ERROR: full/empty flags wrong at count %0d", count);
                errors = errors + 1;
            end
            rinc = r_allow && !rempty &&
                   (((($random(rseed) % 100) + 100) % 100) < r_pct);
        end
    end

    initial begin
        #55 rst_n = 1;

        // Phase 1: random traffic
        #20000;
        $display("phase 1: %0d written, %0d read", n_written, n_read);

        // Phase 2: reader paused, FIFO must fill up
        r_allow = 0;
        #3000;
        if (!wfull) begin
            $display("ERROR: FIFO never reported full");
            errors = errors + 1;
        end else
            $display("phase 2: FIFO full, count = %0d", count);

        // Phase 3: writer paused, reader drains everything
        w_allow = 0;
        r_allow = 1;
        #3000;
        if (!rempty) begin
            $display("ERROR: FIFO not empty after draining");
            errors = errors + 1;
        end
        if (n_read != n_written) begin
            $display("ERROR: %0d written but %0d read", n_written, n_read);
            errors = errors + 1;
        end
        $display("phase 3: FIFO empty, %0d written, %0d read", n_written, n_read);

        // Phase 4: both sides as fast as possible
        w_allow = 1;
        w_pct   = 100;
        r_pct   = 100;
        #20000;
        w_allow = 0;
        #3000;
        if (n_read != n_written) begin
            $display("ERROR: %0d written but %0d read", n_written, n_read);
            errors = errors + 1;
        end
        $display("phase 4: %0d written, %0d read", n_written, n_read);

        if (errors == 0) $display("PASS: sync_fifo, %0d words, no loss or reordering, count exact", n_read);
        else             $display("FAIL: sync_fifo, %0d errors", errors);
        $finish;
    end
endmodule
