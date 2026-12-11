// ============================================================================
// error_injector.v  --  On request, flips one bit in some frames so we can
//                       prove the receiver catches errors (Mahmoud, Wave 1 row 2).
//
// Everything passes straight through (data, valid, sop, eop and ready), with no
// added delay. Frames are counted on sop. When inject_en = 1, one frame out of
// every N gets bit 0 of its byte number 100 after sop XOR-ed (sop byte = number
// 0, so this is wire byte 100 = frame offset 92, inside the pixels; the same
// byte frame_blaster damages). The preamble and SFD are never touched.
//   rate_sel (SW6-5): 00 -> N = 1, 01 -> N = 10, 10 -> N = 100, 11 -> N = 1000.
// inject_en and rate_sel must already be synchronized to clk (top.v does it).
// ============================================================================
module error_injector (
    input  wire       clk,
    input  wire       rst,
    input  wire       inject_en,              // SW4 (synchronized)
    input  wire [1:0] rate_sel,               // SW6-5 (synchronized)

    input  wire [7:0] in_data,                // From mac_tx
    input  wire       in_valid,
    input  wire       in_sop,
    input  wire       in_eop,
    output wire       in_ready,

    output wire [7:0] out_data,               // To mii_tx
    output wire       out_valid,
    output wire       out_sop,
    output wire       out_eop,
    input  wire       out_ready
);
    localparam [8:0] HIT_BYTE = 9'd100;       // Byte number after sop that gets damaged

    reg  [9:0] fcount = 10'd0;                // Frame number modulo N
    reg  [8:0] bidx   = 9'd0;                 // Byte number inside the frame (saturates)
    reg        sel    = 1'b0;                 // This frame is the one in N

    reg  [9:0] n_last;                        // N - 1
    always @(*) begin
        case (rate_sel)
            2'd0:    n_last = 10'd0;
            2'd1:    n_last = 10'd9;
            2'd2:    n_last = 10'd99;
            default: n_last = 10'd999;
        endcase
    end

    wire xfer = in_valid && out_ready;
    wire flip = inject_en && sel && !in_sop && (bidx == HIT_BYTE);

    assign out_data  = in_data ^ {7'd0, flip};
    assign out_valid = in_valid;
    assign out_sop   = in_sop;
    assign out_eop   = in_eop;
    assign in_ready  = out_ready;

    always @(posedge clk) begin
        if (rst) begin
            fcount <= 10'd0;
            bidx   <= 9'd0;
            sel    <= 1'b0;
        end else if (xfer) begin
            if (in_sop) begin
                // Byte 0 of a new frame: decide whether this frame is damaged.
                sel    <= (fcount >= n_last);
                fcount <= (fcount >= n_last) ? 10'd0 : fcount + 10'd1;
                bidx   <= 9'd1;
            end else if (bidx != 9'h1FF) begin
                bidx <= bidx + 9'd1;
            end
        end
    end
endmodule
