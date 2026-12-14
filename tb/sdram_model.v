// ============================================================================
// sdram_model.v  --  Behavioural, cycle-level SDR SDRAM model (4 banks, 16
//                    data bits, A_BITS address pins, COL_BITS column bits)
//                    that checks the command sequence a controller sends.
//
// Default geometry and timing: Hynix HY57V641620 on the RZ-EasyFPGA A2.2
// (4 banks x 4096 rows x 256 columns x 16; HY57V641620F(L/S)TP datasheet
// rev 1.0). Timings in clocks of 10 ns, rounded up, worst of the -5/-6/-7/-H
// grades because the board's grade is not known: tRCD/tRP 20 ns, tRC and
// tRRC 63 ns, tRAS 42 ns, tDPL 2 CLK, tMRD 2 CLK, 4096 refreshes per 64 ms
// (15.625 us), 200 us power-up wait (usual JEDEC value).
//
// Ideal clock: the model samples commands on the same rising edge as the
// controller's registers (no phase shift); read data is driven from just
// after edge c0+CL-1 until just after edge c0+CL, where c0 is the edge that
// sampled READ. That is the same window, counted in controller clocks, as
// the real chip with DRAM_CLK leading by 3 ns (see rtl/sdram_ctrl.v).
//
// Checks (each violation prints "sdram_model: ERROR ..." and counts in
// `errors`): power-up order (wait >= T_INIT with no command, PRECHARGE all,
// >= 2 AUTO REFRESH, LOAD MODE before any ACTIVATE), mode = CL 3 / BL 1 /
// sequential / programmed write burst, tRCD, tRP, tRC, tRAS, tRFC, tMRD,
// ACTIVATE on an open bank, READ/WRITE on a closed bank, column bits above
// COL_BITS (other than A10) not 0, WRITE data not driven (X/Z) on an enabled
// byte, controller driving DQ while the model drives read data, REFRESH with
// an open bank, refresh interval <= T_REFI, any command with CKE low, X or Z
// on a control pin after power-up.
//
// Storage: 4 banks x 2^ROW_BITS rows x 2^COL_BITS words, indexed by {bank,
// row[ROW_BITS-1:0], col}; an access to a higher row is reported as an error,
// so nothing aliases. ROW_BITS = 4 by default.
// ============================================================================
`timescale 1ns/1ps
module sdram_model #(
    parameter CL     = 3,
    parameter T_RCD  = 2,      // 20 ns
    parameter T_RP   = 2,      // 20 ns
    parameter T_RC   = 7,      // 63 ns (also tRRC / tRFC)
    parameter T_RAS  = 5,      // 42 ns
    parameter T_WR   = 2,      // tDPL 2 CLK, write recovery before auto-precharge
    parameter T_MRD  = 2,      // 2 CLK
    parameter T_INIT = 20000,  // 200 us
    parameter T_REFI = 1562,   // 64 ms / 4096 = 15.625 us
    parameter A_BITS = 12,     // address pins A0..A(A_BITS-1)
    parameter COL_BITS = 8,    // column address bits
    parameter ROW_BITS = 4     // Rows modelled (storage = 4 banks x 2^ROW_BITS rows x 2^COL_BITS words)
) (
    input  wire        clk,
    input  wire        cke,
    input  wire        cs_n, ras_n, cas_n, we_n,
    input  wire [1:0]  ba,
    input  wire [A_BITS-1:0] addr,
    input  wire [1:0]  dqm,
    inout  wire [15:0] dq
);
    integer errors = 0;
    integer cyc = 0;
    integer reads = 0, writes = 0, refreshes = 0;

    localparam MEM_WORDS = 4 * (1 << ROW_BITS) * (1 << COL_BITS);
    reg [15:0] mem [0:MEM_WORDS-1];
    integer i;
    initial for (i = 0; i < MEM_WORDS; i = i + 1) mem[i] = 16'hxxxx;

    // Bank state
    reg        open_   [0:3];
    reg [A_BITS-1:0] row_ [0:3];
    integer    t_act   [0:3];   // cycle of last ACTIVATE
    integer    t_idle  [0:3];   // first cycle an ACTIVATE is allowed again
    initial for (i = 0; i < 4; i = i + 1) begin open_[i] = 0; row_[i] = 0; t_act[i] = -1000; t_idle[i] = 0; end

    // Initialisation tracking
    reg     precharged_all = 0, mode_set = 0;
    integer init_refs = 0;
    integer t_ref = -1000, t_mrd = -1000, t_last_ref = -1;

    // Read data output
    reg [15:0] dq_drv = 16'd0;
    reg        dq_en  = 1'b0;
    assign dq = dq_en ? dq_drv : 16'bz;
    reg [15:0] rd_data [0:7];
    reg        rd_v    [0:7];
    reg [1:0]  rd_dqm  [0:7];
    initial for (i = 0; i < 8; i = i + 1) begin rd_v[i] = 0; rd_data[i] = 0; rd_dqm[i] = 0; end

    task err(input [8*64-1:0] msg);
        begin
            errors = errors + 1;
            if (errors <= 20) $display("sdram_model: ERROR at cycle %0d (t=%0t): %0s", cyc, $time, msg);
        end
    endtask

    wire [3:0]  cmd = {cs_n, ras_n, cas_n, we_n};
    wire [ROW_BITS+COL_BITS+1:0] idx = {ba, row_[ba][ROW_BITS-1:0], addr[COL_BITS-1:0]};
    // Column-address bits that must be 0 on READ/WRITE: everything above
    // COL_BITS except A10 (auto-precharge)
    wire [A_BITS-1:0] col_hi = (addr >> COL_BITS) << COL_BITS;
    wire [A_BITS-1:0] col_bad = col_hi & ~({{(A_BITS-11){1'b0}}, 11'h400});
    reg ctl_seen = 1'b0;

    always @(posedge clk) begin
        cyc = cyc + 1;

        // Read data pipeline: slot 0 is the edge where the data must be valid
        for (i = 0; i < 7; i = i + 1) begin rd_v[i] = rd_v[i+1]; rd_data[i] = rd_data[i+1]; rd_dqm[i] = rd_dqm[i+1]; end
        rd_v[7] = 0;
        // Data for slot 1 goes on the bus now (valid from this edge to the next)
        dq_en  <= #1 rd_v[0] && (rd_dqm[0] != 2'b11);
        dq_drv <= #1 rd_data[0];

        // Pins must be driven (no X/Z) once the controller has started
        if (^{cke, cs_n} === 1'bx) begin if (ctl_seen) err("X/Z on CKE or CS_n"); end
        else ctl_seen = 1'b1;
        if (cke && !cs_n && (^{ras_n, cas_n, we_n, ba} === 1'bx)) err("X/Z on a command or bank pin with CS_n low");
        if (!cke && !cs_n && mode_set && cmd != 4'b0111) err("command with CKE low");
        if (cke && !cs_n && cmd != 4'b0111 && cyc < T_INIT) err("command before the power-up wait ended");
        // Bus contention: the model drives read data while the controller drives DQ
        if (dq_en && (dq !== dq_drv)) err("DQ driven by the controller during read data");

        if (cke && !cs_n) begin
            case (cmd)
            4'b0011: begin // ACTIVATE
                if (!mode_set) err("ACTIVATE before LOAD MODE");
                if (open_[ba]) err("ACTIVATE on an open bank");
                if (cyc < t_idle[ba]) err("ACTIVATE too soon after precharge (tRP/tRAS)");
                if (cyc - t_act[ba] < T_RC) err("ACTIVATE too soon after ACTIVATE (tRC)");
                if (cyc - t_ref < T_RC) err("ACTIVATE too soon after REFRESH (tRFC)");
                if (cyc - t_mrd < T_MRD) err("ACTIVATE too soon after LOAD MODE (tMRD)");
                open_[ba] = 1; row_[ba] = addr; t_act[ba] = cyc;
            end
            4'b0101, 4'b0100: begin // READ / WRITE
                if (!open_[ba]) err("READ/WRITE on a closed bank");
                if (cyc - t_act[ba] < T_RCD) err("READ/WRITE too soon after ACTIVATE (tRCD)");
                if (col_bad != 0) err("column address bits above COL_BITS (other than A10) not 0");
                if ((row_[ba] >> ROW_BITS) != 0) err("row outside the modelled range");
                if (cmd == 4'b0100) begin
                    writes = writes + 1;
                    if ((!dqm[0] && ^dq[7:0] === 1'bx) || (!dqm[1] && ^dq[15:8] === 1'bx)) err("WRITE data not driven on an enabled byte");
                    if (!dqm[0]) mem[idx][7:0]  = dq[7:0];
                    if (!dqm[1]) mem[idx][15:8] = dq[15:8];
                end else begin
                    reads = reads + 1;
                    // Slot CL-1 is driven after edge c0+CL-1, sampled at c0+CL
                    rd_v[CL-1] = 1; rd_data[CL-1] = mem[idx]; rd_dqm[CL-1] = dqm;
                end
                if (addr[10]) begin // auto-precharge
                    open_[ba] = 0;
                    t_idle[ba] = ((cmd == 4'b0100) ? cyc + T_WR : cyc + 1);
                    if (t_idle[ba] < t_act[ba] + T_RAS) t_idle[ba] = t_act[ba] + T_RAS;
                    t_idle[ba] = t_idle[ba] + T_RP;
                end
            end
            4'b0010: begin // PRECHARGE
                if (addr[10]) begin
                    for (i = 0; i < 4; i = i + 1) begin open_[i] = 0; t_idle[i] = cyc + T_RP; end
                    if (cyc < T_INIT) err("PRECHARGE ALL before the power-up wait");
                    precharged_all = 1;
                end else begin
                    open_[ba] = 0; t_idle[ba] = cyc + T_RP;
                end
            end
            4'b0001: begin // AUTO REFRESH
                if (!precharged_all) err("REFRESH before PRECHARGE ALL");
                for (i = 0; i < 4; i = i + 1) begin
                    if (open_[i]) err("REFRESH with an open bank");
                    if (cyc < t_idle[i]) err("REFRESH before precharge finished (tRP)");
                end
                if (cyc - t_ref < T_RC) err("REFRESH too soon after REFRESH (tRFC)");
                if (mode_set && t_last_ref >= 0 && cyc - t_last_ref > T_REFI) err("refresh interval too long");
                t_ref = cyc; t_last_ref = cyc;
                if (!mode_set) init_refs = init_refs + 1;
                refreshes = refreshes + 1;
            end
            4'b0000: begin // LOAD MODE REGISTER
                if (!precharged_all) err("LOAD MODE before PRECHARGE ALL");
                if (init_refs < 2) err("LOAD MODE before 2 REFRESH commands");
                for (i = 0; i < 4; i = i + 1) if (open_[i]) err("LOAD MODE with an open bank");
                if (addr[6:4] != CL[2:0]) err("mode register CAS latency is not CL");
                if (addr[2:0] != 3'b000) err("mode register burst length is not 1");
                if (addr[3] != 1'b0)     err("mode register burst type is not sequential");
                if (addr[9] != 1'b0)     err("mode register write burst mode is not programmed");
                if (addr[8:7] != 2'b00)  err("mode register operating mode is not standard");
                if (cyc - t_ref < T_RC) err("LOAD MODE too soon after REFRESH");
                mode_set = 1; t_mrd = cyc; t_last_ref = cyc;
            end
            4'b0111: ;     // NOP
            default: err("unsupported command");
            endcase
        end
        // Refresh deadline also checked while no command arrives
        if (mode_set && t_last_ref >= 0 && cyc - t_last_ref == T_REFI + 1) err("no REFRESH for longer than tREFI");
    end
endmodule
