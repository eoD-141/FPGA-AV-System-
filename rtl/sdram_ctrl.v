// ============================================================================
// sdram_ctrl.v  --  Simple SDR SDRAM controller with a single-word Avalon-MM
//                   slave (Andrew, Wave 2 row 13; ported to the RZ-EasyFPGA
//                   A2.2 board).
//
// Written because Quartus 25.1 no longer ships the Platform Designer "SDRAM
// Controller Intel FPGA IP" (altera_avalon_new_sdram_controller is listed as
// outdated IP there). Same Avalon port set that sdram_mem_test.v drives.
//
// Memory geometry (parameters):
//   ROW_BITS, COL_BITS, 4 banks, 16 data bits.
//   Default 12 / 8: Hynix HY57V641620 (64 Mbit, 4 banks x 1M x 16) on the
//   RZ-EasyFPGA A2.2: row address RA0-RA11, column address CA0-CA7
//   (HY57V641620F(L/S)TP datasheet rev 1.0, pin description).
//   13 / 10 is the DE10-Lite's IS42S16320D (the original target).
//   Word address mapping: {bank[1:0], row, col} = avs_address[ROW+COL+1:0];
//   the higher avs_address bits must be 0 (the frame store uses far fewer).
//   sdram_addr is ROW_BITS wide (A0..A11 on this board); ROW_BITS >= 11,
//   COL_BITS <= 10, because A10 is the auto-precharge flag.
//
// Clocking: clk = clk_sdram (PLL c2, 100 MHz). The SDRAM clock pin comes from
//   PLL c3, same frequency, phase DRAM_CLK_PHASE_PS (rtl/ip/pll.v).
//   - Commands, address and write data are driven from registers (I/O-cell
//     output registers in the .qsf) and are sampled by the chip at its next
//     clock edge.
//   - Read data is captured READ_LAT = CAS_LAT + 1 of our clocks after the
//     clock edge that puts READ on the pins (see constraints/top.sdc for the
//     matching multicycle constraint).
//
// Operation: close-page. Each access is ACTIVATE -> (tRCD) -> READ or WRITE
//   with auto-precharge (A10 = 1) -> wait until the bank is idle again.
//   Burst length 1, CAS latency 3. Auto-refresh every REFRESH_CLKS clocks;
//   refresh has priority over a new access.
//
// Timing parameters (in clk cycles at 100 MHz = 10 ns). They were first set
//   for the IS42S16320D and are kept because they also meet every speed grade
//   of the HY57V641620 (-5/-6/-7/-H; AC table of the datasheet; the board's
//   grade is not known, so the worst grade is used, value in []):
//     T_RCD   3  (30 ns)   ACTIVATE -> READ/WRITE [tRCD 20]
//     T_RP    3  (30 ns)   PRECHARGE -> ACTIVATE / REFRESH [tRP 20]
//     T_RC    8  (80 ns)   ACTIVATE -> ACTIVATE, REFRESH -> next command
//                          [tRC 63, tRRC (auto refresh) 63]
//     T_MRD   3  (30 ns)   LOAD MODE -> next command [tMRD 2 CLK]
//     T_WRAP  8            after a WRITE with auto-precharge: write recovery +
//                          tRP, and tRAS from the ACTIVATE (>= 110 ns total)
//                          [tDPL 2 CLK + tRP 20, tRAS 42 + tRP 20, tRC 63]
//     T_RDAP  8            after a READ with auto-precharge, before the next
//                          ACTIVATE (>= 110 ns from the ACTIVATE)
//                          [tRAS 42 + tRP 20, tRC 63]
//     CAS latency 3 needs tCK >= 7.5 ns [tCK3, grade -H]: 10 ns.
//     REFRESH_CLKS 700 (7.0 us)   [4096 refreshes per 64 ms: <= 15.6 us;
//                                 also meets the IS42S16320D's 7.81 us]
//     INIT_CLKS 25000 (250 us)    power-up wait with CKE high and NOP (the
//                                 HY57 datasheet extract gives no number;
//                                 200 us is the usual JEDEC value)
//     INIT_REFRESHES 8              [at least 2; 8 covers every common part]
// ============================================================================
module sdram_ctrl #(
    parameter T_RCD          = 3,
    parameter T_RP           = 3,
    parameter T_RC           = 8,
    parameter T_MRD          = 3,
    parameter T_WRAP         = 8,
    parameter T_RDAP         = 8,
    parameter CAS_LAT        = 3,
    parameter REFRESH_CLKS   = 700,
    parameter INIT_CLKS      = 25000,
    parameter INIT_REFRESHES = 8,
    parameter ROW_BITS       = 12,
    parameter COL_BITS       = 8
) (
    input  wire        clk,
    input  wire        rst,                 // Active high, synchronous to clk

    // Avalon-MM slave (one 16-bit word per access)
    input  wire [24:0] avs_address,
    input  wire        avs_read,
    input  wire        avs_write,
    input  wire [15:0] avs_writedata,
    input  wire [1:0]  avs_byteenable,
    output wire        avs_waitrequest,
    output reg  [15:0] avs_readdata      = 16'd0,
    output reg         avs_readdatavalid = 1'b0,
    output reg         init_done         = 1'b0,

    // SDRAM pins
    output reg  [ROW_BITS-1:0] sdram_addr = {ROW_BITS{1'b0}},
    output reg  [1:0]  sdram_ba    = 2'd0,
    output reg         sdram_cs_n  = 1'b1,
    output reg         sdram_ras_n = 1'b1,
    output reg         sdram_cas_n = 1'b1,
    output reg         sdram_we_n  = 1'b1,
    output reg         sdram_cke   = 1'b0,
    output reg  [1:0]  sdram_dqm   = 2'b11,
    inout  wire [15:0] sdram_dq
);
    // Commands {cs_n, ras_n, cas_n, we_n}
    localparam [3:0] CMD_NOP   = 4'b0111,
                     CMD_ACT   = 4'b0011,
                     CMD_READ  = 4'b0101,
                     CMD_WRITE = 4'b0100,
                     CMD_PRE   = 4'b0010,
                     CMD_REF   = 4'b0001,
                     CMD_LMR   = 4'b0000;

    // Mode register: write burst = programmed (0), op mode 00, CAS latency,
    // sequential, burst length 1.
    localparam [2:0]  CL3      = CAS_LAT;
    localparam [12:0] MODE_REG13 = {3'b000, 1'b0, 2'b00, CL3, 1'b0, 3'b000};
    localparam [ROW_BITS-1:0] MODE_REG = MODE_REG13[ROW_BITS-1:0];
    localparam [12:0] A10_13 = 13'h0400;
    localparam [ROW_BITS-1:0] A10 = A10_13[ROW_BITS-1:0];      // A10 = 1
    localparam BA_LO = ROW_BITS + COL_BITS;                    // bank bits of the word address
    localparam [15:0] INIT_W   = INIT_CLKS;
    localparam [3:0]  INIT_R   = INIT_REFRESHES;
    localparam [15:0] W_RP = T_RP - 1, W_RC = T_RC - 1, W_MRD = T_MRD - 1,
                      W_RCD = T_RCD - 1, W_WRAP = T_WRAP - 1, W_RDAP = T_RDAP - 1,
                      REF_LAST = REFRESH_CLKS - 1;

    localparam [3:0] S_INIT_WAIT = 4'd0,
                     S_INIT_PRE  = 4'd1,
                     S_INIT_REF  = 4'd2,
                     S_INIT_LMR  = 4'd3,
                     S_IDLE      = 4'd4,
                     S_REFRESH   = 4'd5,
                     S_ACT       = 4'd6,
                     S_RW        = 4'd7,
                     S_WAIT      = 4'd8;

    reg [3:0]  state   = S_INIT_WAIT;
    reg [3:0]  next_st = S_INIT_WAIT;           // State after S_WAIT
    reg [15:0] wait_cnt = INIT_W;                  // Cycles left in S_WAIT / init wait
    reg [3:0]  ref_cnt  = INIT_R;                 // Init refreshes left

    // Refresh timer
    reg [15:0] refresh_timer   = 16'd0;
    reg        refresh_pending = 1'b0;

    // Latched access
    reg        acc_write = 1'b0;
    reg [24:0] acc_addr  = 25'd0;
    reg [15:0] acc_data  = 16'd0;
    reg [1:0]  acc_be    = 2'b11;

    // Write data path (registered, I/O-cell registers in Quartus)
    reg [15:0] dq_out = 16'd0;
    reg        dq_oe  = 1'b0;
    assign sdram_dq = dq_oe ? dq_out : 16'bz;

    // Read data path: pipe[i] = 1 means a READ went out i+1 edges ago
    reg [CAS_LAT:0] rd_pipe = {(CAS_LAT+1){1'b0}};

    // Accept a new access only in S_IDLE with no refresh due
    wire accept = (state == S_IDLE) && !refresh_pending && (avs_read || avs_write);
    assign avs_waitrequest = !((state == S_IDLE) && !refresh_pending);

    task automatic issue(input [3:0] cmd);
        {sdram_cs_n, sdram_ras_n, sdram_cas_n, sdram_we_n} <= cmd;
    endtask

    always @(posedge clk) begin
        // Defaults: NOP, write data off the bus
        {sdram_cs_n, sdram_ras_n, sdram_cas_n, sdram_we_n} <= CMD_NOP;
        dq_oe <= 1'b0;

        // Read data capture
        rd_pipe           <= {rd_pipe[CAS_LAT-1:0], 1'b0};
        avs_readdatavalid <= rd_pipe[CAS_LAT];
        avs_readdata      <= sdram_dq;

        // Refresh timer (runs once initialisation is done)
        if (init_done) begin
            if (refresh_timer == REF_LAST) begin
                refresh_timer   <= 16'd0;
                refresh_pending <= 1'b1;
            end else begin
                refresh_timer <= refresh_timer + 16'd1;
            end
        end

        if (rst) begin
            state             <= S_INIT_WAIT;
            wait_cnt          <= INIT_W;
            ref_cnt           <= INIT_R;
            init_done         <= 1'b0;
            refresh_timer     <= 16'd0;
            refresh_pending   <= 1'b0;
            sdram_cke         <= 1'b1;
            sdram_dqm         <= 2'b11;
            rd_pipe           <= {(CAS_LAT+1){1'b0}};
            avs_readdatavalid <= 1'b0;
        end else begin
            case (state)
            // ---- Power-up: wait with NOP, precharge all, refreshes, mode ----
            S_INIT_WAIT: begin
                sdram_cke <= 1'b1;
                if (wait_cnt == 16'd0) state <= S_INIT_PRE;
                else wait_cnt <= wait_cnt - 16'd1;
            end
            S_INIT_PRE: begin
                issue(CMD_PRE);
                sdram_addr <= A10;                 // A10 = 1: all banks
                wait_cnt   <= W_RP;
                next_st    <= S_INIT_REF;
                state      <= S_WAIT;
            end
            S_INIT_REF: begin
                issue(CMD_REF);
                ref_cnt  <= ref_cnt - 4'd1;
                wait_cnt <= W_RC;
                next_st  <= (ref_cnt == 4'd1) ? S_INIT_LMR : S_INIT_REF;
                state    <= S_WAIT;
            end
            S_INIT_LMR: begin
                issue(CMD_LMR);
                sdram_ba   <= 2'b00;
                sdram_addr <= MODE_REG;
                wait_cnt   <= W_MRD;
                next_st    <= S_IDLE;
                state      <= S_WAIT;
                init_done  <= 1'b1;                // Refresh timer starts now
            end

            // ---- Normal operation ----
            S_IDLE: begin
                sdram_dqm <= 2'b11;
                if (refresh_pending) begin
                    state <= S_REFRESH;
                end else if (accept) begin
                    acc_write <= avs_write;
                    acc_addr  <= avs_address;
                    acc_data  <= avs_writedata;
                    acc_be    <= avs_byteenable;
                    state     <= S_ACT;
                end
            end
            S_REFRESH: begin
                // Every bank is idle here (close-page), so no precharge needed
                issue(CMD_REF);
                refresh_pending <= 1'b0;
                wait_cnt <= W_RC;
                next_st  <= S_IDLE;
                state    <= S_WAIT;
            end
            S_ACT: begin
                issue(CMD_ACT);
                sdram_ba   <= acc_addr[BA_LO +: 2];
                sdram_addr <= acc_addr[COL_BITS +: ROW_BITS];
                wait_cnt   <= W_RCD;
                next_st    <= S_RW;
                state      <= S_WAIT;
            end
            S_RW: begin
                sdram_ba   <= acc_addr[BA_LO +: 2];
                sdram_addr <= A10 | acc_addr[COL_BITS-1:0];   // A10 = 1: auto-precharge
                if (acc_write) begin
                    issue(CMD_WRITE);
                    sdram_dqm <= ~acc_be;
                    dq_out    <= acc_data;
                    dq_oe     <= 1'b1;
                    wait_cnt  <= W_WRAP;
                end else begin
                    issue(CMD_READ);
                    sdram_dqm  <= 2'b00;
                    rd_pipe[0] <= 1'b1;
                    wait_cnt   <= W_RDAP;
                end
                next_st <= S_IDLE;
                state   <= S_WAIT;
            end
            S_WAIT: begin
                if (acc_write) sdram_dqm <= 2'b11;      // DQM write latency 0
                if (wait_cnt == 16'd0) state <= next_st;
                else wait_cnt <= wait_cnt - 16'd1;
            end
            default: state <= S_IDLE;
            endcase
        end
    end
endmodule
