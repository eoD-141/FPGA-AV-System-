// ============================================================================
// mac_tx.v  --  Turns frame contents (offsets 0..289 from udp_ip_tx) into a
//               complete Ethernet frame (Zeyad, Wave 2 row 9; handbook 8.2/8.4).
//
// IDLE -> PREAMBLE (7 x 0x55) -> SFD (0xD5) -> DATA (bytes pass through and
// into crc32) -> PAD (zeros up to 60 data bytes, short frames only) -> FCS (4
// bytes, crc[7:0] first) -> IDLE.
//
// Handshake on both sides: a byte moves when valid and ready are both 1.
// out_sop is on the first preamble byte, out_eop on the last FCS byte. While
// out_ready = 0 everything holds. If udp_ip_tx pauses (in_valid = 0) inside
// DATA, out_valid is 0 for those clocks. mii_tx starts a frame as soon as its
// sop is stored (cut-through), so a pause longer than the bytes already in
// its FIFO would reach the cable; udp_ip_tx makes no pause inside a frame,
// and simulation stops with a FAIL line if mii_tx ever runs dry.
// ============================================================================
module mac_tx (
    input  wire       clk,                    // clk_sys
    input  wire       rst,

    // ---- From udp_ip_tx ----
    input  wire [7:0] in_data,
    input  wire       in_valid,
    input  wire       in_sop,
    input  wire       in_eop,
    output wire       in_ready,

    // ---- To error_injector ----
    output reg  [7:0] out_data  = 8'd0,
    output reg        out_valid = 1'b0,
    output reg        out_sop   = 1'b0,
    output reg        out_eop   = 1'b0,
    input  wire       out_ready
);
    `include "project_params.vh"

    localparam S_IDLE = 3'd0, S_PRE = 3'd1, S_SFD = 3'd2, S_DATA = 3'd3, S_PAD = 3'd4, S_FCS = 3'd5;
    localparam MIN_DATA = MIN_FRAME - FCS_BYTES;   // 60

    reg [2:0]  state = S_IDLE;
    reg [2:0]  pcnt  = 3'd0;                  // Preamble bytes sent
    reg [10:0] dcnt  = 11'd0;                 // Data bytes sent (including padding)
    reg [1:0]  fcnt  = 2'd0;                  // FCS byte number

    wire adv = !out_valid || out_ready;       // Output register can take a byte

    // Bytes into the CRC: data and padding, as they enter the output register.
    wire       take    = (state == S_DATA) && adv && in_valid;
    wire       pad_go  = (state == S_PAD) && adv;
    wire [31:0] crc;
    crc32 u_crc (
        .clk  (clk),
        .rst  (rst),
        .init (state == S_IDLE),
        .en   (take || pad_go),
        .data (pad_go ? 8'h00 : in_data),
        .crc  (crc)
    );

    // In IDLE, stray bytes without in_sop are thrown away; a byte with in_sop waits.
    assign in_ready = ((state == S_IDLE) && !in_sop) || ((state == S_DATA) && adv);

    reg [7:0] fcs_byte;
    always @(*) begin
        case (fcnt)
            2'd0:    fcs_byte = crc[7:0];
            2'd1:    fcs_byte = crc[15:8];
            2'd2:    fcs_byte = crc[23:16];
            default: fcs_byte = crc[31:24];
        endcase
    end

    task emit(input [7:0] d, input s, input e);
        begin
            out_data  <= d;
            out_valid <= 1'b1;
            out_sop   <= s;
            out_eop   <= e;
        end
    endtask

    always @(posedge clk) begin
        if (rst) begin
            state     <= S_IDLE;
            out_valid <= 1'b0;
            out_sop   <= 1'b0;
            out_eop   <= 1'b0;
        end else if (adv) begin
            out_valid <= 1'b0;                // Default: nothing new this clock
            out_sop   <= 1'b0;
            out_eop   <= 1'b0;
            case (state)
                S_IDLE: if (in_valid && in_sop) begin
                    emit(PREAMBLE_BYTE, 1'b1, 1'b0);
                    pcnt  <= 3'd1;
                    state <= S_PRE;
                end
                S_PRE: begin
                    emit(PREAMBLE_BYTE, 1'b0, 1'b0);
                    pcnt <= pcnt + 3'd1;
                    if (pcnt == PREAMBLE_LEN - 1) state <= S_SFD;
                end
                S_SFD: begin
                    emit(SFD_BYTE, 1'b0, 1'b0);
                    dcnt  <= 11'd0;
                    state <= S_DATA;
                end
                S_DATA: if (in_valid) begin
                    emit(in_data, 1'b0, 1'b0);
                    dcnt <= dcnt + 11'd1;
                    if (in_eop) begin
                        fcnt  <= 2'd0;
                        state <= (dcnt + 11'd1 < MIN_DATA) ? S_PAD : S_FCS;
                    end
                end
                S_PAD: begin
                    emit(8'h00, 1'b0, 1'b0);
                    dcnt <= dcnt + 11'd1;
                    if (dcnt + 11'd1 == MIN_DATA) begin
                        fcnt  <= 2'd0;
                        state <= S_FCS;
                    end
                end
                S_FCS: begin
                    emit(fcs_byte, 1'b0, fcnt == 2'd3);
                    fcnt <= fcnt + 2'd1;
                    if (fcnt == 2'd3) state <= S_IDLE;
                end
                default: state <= S_IDLE;
            endcase
        end
    end
endmodule
