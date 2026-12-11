// ============================================================================
// mac_rx.v  --  Ethernet MAC receiver: finds the preamble and SFD, checks the
//               destination address, the frame size and the CRC-32 (FCS),
//               removes the FCS and passes frame offsets 0..289 to udp_ip_rx.
//
// VERILOG SYNTAX PRIMER FOR THIS FILE:
//   - `localparam S_IDLE = 2'd0, ...` : Named constants for the states of a
//       state machine. `2'd0` = a 2-bit number with decimal value 0.
//   - `function [31:0] crc32_byte(...); ... endfunction` : A function is pure
//       combinational logic (no clock, no delays). Calling it inside an `always`
//       block builds the XOR network for one whole byte in a single clock.
//   - `for (i = 0; i < 8; i = i + 1)` inside a function : Unrolled by synthesis
//       into 8 copies of the logic; it is NOT a loop that runs over time.
//   - `c[0] ? a : b` : Ternary operator (if c[0] is 1 pick a, else pick b).
//   - `always @(*)` : Combinational block: re-evaluates whenever any input it
//       reads changes. Used here as a small look-up (case) table.
//   - `~crc_next` : Bitwise NOT of all 32 bits (the Ethernet "final invert").
//   - `` `include "project_params.vh" `` inside the module : Pulls in MIN_FRAME,
//       MAX_FRAME, CRC_POLY, LINK_DOWN_CLKS and the other shared constants.
//
// Why this circuit exists (Handbook Sections 8.2, 8.4 and 8.6):
//   mii_rx delivers every byte that crossed the cable, good or bad. mac_rx
//   decides whether the frame is real and correct:
//     IDLE  --first byte 0x55-->  PRE  --0xD5 (SFD)-->  DATA  --last byte-->  IDLE
//   In DATA, every byte goes into a 4-byte delay line. The byte leaving the
//   delay line is frame data (offsets 0..289): it goes to Eyad's udp_ip_rx and
//   into the CRC. When the last byte arrives, the 4 bytes still inside the
//   delay line are the FCS, and every check is done in that same clock.
//
// Output timing (Handbook Section 8.6), agreed with Eyad:
//   - Bytes reach udp_ip_rx BEFORE the frame is judged.
//   - out_sop with offset 0; out_eop with offset 289 (the last data byte).
//   - frame_good = 1 in the same clock as out_eop if the FCS matched, the size
//     was 64..1518 bytes and the destination was this board's MAC or broadcast.
//     udp_ip_rx stores the line and commits it only when frame_good = 1.
//   - A frame with fewer than 5 bytes after the SFD produces no output at all,
//     only a size_err pulse.
//   - If a new out_sop arrives without an out_eop before it, the previous frame
//     was cut short: udp_ip_rx must throw it away.
//
// Rule:
//   out_ready must be 1 whenever out_valid is 1: the cable cannot be paused.
//   If it is ever 0, the byte is lost and rx_err pulses.
// ============================================================================
module mac_rx (
    input  wire        clk,                   // clk_sys (50 MHz)
    input  wire        rst,                   // Synchronous active-high reset (reset_sync on clk)
    input  wire [47:0] my_mac,                // This board's MAC: MAC_A or MAC_B from SW[9]

    // ---- From mii_rx (one byte per out_valid; never paused) ----
    input  wire [7:0]  in_byte,               // Received byte
    input  wire        in_valid,              // 1 = in_byte is valid this cycle
    input  wire        in_first,              // 1 = first byte after RX_DV rose
    input  wire        in_last,               // 1 = last byte before RX_DV fell

    // ---- To Eyad's udp_ip_rx (frame offsets 0..289) ----
    output reg  [7:0]  out_data   = 8'd0,     // Frame byte
    output reg         out_valid  = 1'b0,     // 1 = out_data is valid this cycle
    output reg         out_sop    = 1'b0,     // 1 = offset 0 (first Dest MAC byte)
    output reg         out_eop    = 1'b0,     // 1 = last data byte (offset 289 for our frames)
    output reg         frame_good = 1'b0,     // With out_eop: FCS, size and address all correct
    input  wire        out_ready,             // Must be 1 whenever out_valid is 1

    // ---- One-clock event pulses for Mahmoud's stats_display (Handbook Section 8.6) ----
    output reg         rx_byte    = 1'b0,     // A byte arrived from the cable (for throughput)
    output reg         fcs_err    = 1'b0,     // CRC-32 did not match
    output reg         mac_drop   = 1'b0,     // Frame was for another MAC address
    output reg         size_err   = 1'b0,     // Frame shorter than 64 or longer than 1518 bytes
    output reg         rx_err     = 1'b0,     // Bad preamble/SFD, frame cut short, or out_ready was 0

    // ---- Link status for Adham and Mahmoud ----
    output reg         link_up    = 1'b0      // 1 while good frames arrive (0 after 10 ms without one)
);
    `include "project_params.vh"

    // ---- State machine ----
    localparam S_IDLE = 2'd0;                 // Waiting for the first byte of a frame
    localparam S_PRE  = 2'd1;                 // Inside the preamble, waiting for the SFD
    localparam S_DATA = 2'd2;                 // Receiving frame bytes (offset 0 onwards)
    localparam S_DROP = 2'd3;                 // Bad start: ignore bytes until the frame ends

    reg [1:0]  state    = S_IDLE;
    reg [7:0]  sr0 = 8'd0, sr1 = 8'd0, sr2 = 8'd0, sr3 = 8'd0; // 4-byte delay line, sr0 = newest
    reg [10:0] cnt      = 11'd0;              // Bytes received since the SFD (saturates at 2047)
    reg [31:0] crc      = CRC_INIT;           // Running CRC register (not yet inverted)
    reg        mine_ok  = 1'b0;               // Destination bytes so far equal my_mac
    reg        bcast_ok = 1'b0;               // Destination bytes so far equal FF:FF:FF:FF:FF:FF
    // Width of the link-up timer follows LINK_DOWN_CLKS, so the timer can always
    // reach it (a fixed width would leave link_up stuck at 1 if the constant grew).
    localparam QUIET_W = $clog2(LINK_DOWN_CLKS + 1);
    reg [QUIET_W-1:0] quiet = {QUIET_W{1'b0}}; // clk cycles since the last good frame (saturates)

    // CRC-32, reflected form, one byte per call. Same maths as Zeyad's crc32.v:
    // XOR the byte into the low 8 bits, then 8 times: shift right, and XOR with
    // CRC_POLY whenever the bit that fell out was 1.
    function [31:0] crc32_byte(input [31:0] c_in, input [7:0] d);
        integer i;
        reg [31:0] c;
        begin
            c = c_in ^ {24'd0, d};
            for (i = 0; i < 8; i = i + 1)
                c = c[0] ? ((c >> 1) ^ CRC_POLY) : (c >> 1);
            crc32_byte = c;
        end
    endfunction

    // Byte number cnt (0..5) of this board's MAC address, most significant byte first.
    reg [7:0] mac_byte;
    always @(*) begin
        case (cnt[2:0])
            3'd0:    mac_byte = my_mac[47:40];
            3'd1:    mac_byte = my_mac[39:32];
            3'd2:    mac_byte = my_mac[31:24];
            3'd3:    mac_byte = my_mac[23:16];
            3'd4:    mac_byte = my_mac[15:8];
            3'd5:    mac_byte = my_mac[7:0];
            default: mac_byte = 8'h00;
        endcase
    end

    wire [31:0] crc_next = crc32_byte(crc, sr3);      // CRC including the byte leaving the delay line
    wire [31:0] fcs_rx   = {in_byte, sr0, sr1, sr2};  // On in_last: the received FCS (sent LSB first)
    // Frame length including this byte (Dest MAC..FCS). One bit wider than cnt, so
    // a frame long enough to saturate cnt (2047) gives 2048 > MAX_FRAME, not 0.
    wire [11:0] total    = {1'b0, cnt} + 12'd1;

    always @(posedge clk) begin
        // ---- Defaults: every output pulse lasts exactly one clock ----
        out_valid  <= 1'b0;
        out_sop    <= 1'b0;
        out_eop    <= 1'b0;
        frame_good <= 1'b0;
        rx_byte    <= in_valid;
        fcs_err    <= 1'b0;
        mac_drop   <= 1'b0;
        size_err   <= 1'b0;
        rx_err     <= 1'b0;
        if (out_valid && !out_ready) rx_err <= 1'b1;  // udp_ip_rx could not take a byte

        // ---- Link-up timer: drop link_up after LINK_DOWN_CLKS without a good frame ----
        if (quiet != {QUIET_W{1'b1}}) quiet   <= quiet + 1'b1;
        if (quiet >= LINK_DOWN_CLKS)  link_up <= 1'b0;

        if (rst) begin
            state   <= S_IDLE;
            cnt     <= 11'd0;
            link_up <= 1'b0;
            quiet   <= {QUIET_W{1'b0}};
        end else if (in_valid) begin
            if (in_first) begin
                // ---- A new frame starts, whatever state we were in ----
                if (state == S_DATA || state == S_PRE) rx_err <= 1'b1; // previous frame never ended
                if (in_last) begin
                    rx_err <= 1'b1;                                    // a one-byte "frame"
                    state  <= S_IDLE;
                end else if (in_byte == PREAMBLE_BYTE) begin
                    state  <= S_PRE;
                end else begin
                    rx_err <= 1'b1;                                    // does not start with 0x55
                    state  <= S_DROP;
                end
            end else begin
                case (state)
                    S_IDLE: begin
                        // A byte without in_first: the rest of a dropped frame. Ignore it.
                    end

                    S_PRE: begin
                        if (in_byte == SFD_BYTE) begin
                            state    <= S_DATA;
                            cnt      <= 11'd0;
                            crc      <= CRC_INIT;
                            mine_ok  <= 1'b1;
                            bcast_ok <= 1'b1;
                        end else if (in_byte != PREAMBLE_BYTE) begin
                            rx_err <= 1'b1;                            // corrupted preamble or SFD
                            state  <= S_DROP;
                        end
                        if (in_last) begin
                            rx_err <= 1'b1;                            // frame ended inside the preamble
                            state  <= S_IDLE;
                        end
                    end

                    S_DATA: begin
                        // Shift the delay line.
                        sr0 <= in_byte;
                        sr1 <= sr0;
                        sr2 <= sr1;
                        sr3 <= sr2;

                        // Destination address check on offsets 0..5.
                        if (cnt < 11'd6) begin
                            if (in_byte != mac_byte) mine_ok  <= 1'b0;
                            if (in_byte != 8'hFF)    bcast_ok <= 1'b0;
                        end

                        // Once 4 bytes are behind it, the byte leaving the delay line is frame data.
                        if (cnt >= 11'd4) begin
                            out_data  <= sr3;
                            out_valid <= 1'b1;
                            out_sop   <= (cnt == 11'd4);
                            crc       <= crc_next;
                        end

                        if (cnt != 11'h7FF) cnt <= cnt + 11'd1;

                        // End of frame: run every check now, in priority order.
                        if (in_last) begin
                            state   <= S_IDLE;
                            out_eop <= (cnt >= 11'd4);
                            if (total < MIN_FRAME || total > MAX_FRAME) size_err <= 1'b1;
                            else if (~crc_next != fcs_rx)               fcs_err  <= 1'b1;
                            else if (!(mine_ok || bcast_ok))             mac_drop <= 1'b1;
                            else begin
                                frame_good <= 1'b1;
                                link_up    <= 1'b1;
                                quiet      <= {QUIET_W{1'b0}};
                            end
                        end
                    end

                    S_DROP: begin
                        if (in_last) state <= S_IDLE;
                    end

                    default: state <= S_IDLE;
                endcase
            end
        end
    end
endmodule
