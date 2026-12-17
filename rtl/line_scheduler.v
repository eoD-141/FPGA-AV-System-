// ============================================================================
// line_scheduler.v  --  Announces one line every LINE_PERIOD_CLKS clocks
//                       (7 000 = 140 us): 120 lines per frame, 59.52 frames/s
//                       (Andrew, Wave 1 row 7).
//
// On every wrap of the counter: line_ready = 1 with the next line number.
// line_taken (from udp_ip_tx) lowers line_ready. After line 119 comes line 0
// of the next frame: frame_id + 1 and a one-clock new_frame pulse. The first
// slot after reset is line 0 of frame 0 (with new_frame).
// late: one-clock pulse when a slot arrives while the previous line was never
// taken (that line is skipped; the new one replaces it).
// ============================================================================
module line_scheduler (
    input  wire        clk_sys,
    input  wire        rst,
    input  wire        line_taken,
    output reg         line_ready = 1'b0,
    output reg  [6:0]  line_num   = 7'd0,
    output reg  [15:0] frame_id   = 16'd0,
    output reg         new_frame  = 1'b0,
    output reg         late       = 1'b0
);
    `include "project_params.vh"

    localparam CW = $clog2(LINE_PERIOD_CLKS);  // 13 bits for 7,000
    reg [CW-1:0] cnt   = {CW{1'b0}};
    reg        started = 1'b0;               // The first slot has been announced

    always @(posedge clk_sys) begin
        new_frame <= 1'b0;
        late      <= 1'b0;
        if (rst) begin
            cnt        <= {CW{1'b0}};
            started    <= 1'b0;
            line_ready <= 1'b0;
            line_num   <= 7'd0;
            frame_id   <= 16'd0;
        end else begin
            if (line_taken) line_ready <= 1'b0;

            if (cnt == LINE_PERIOD_CLKS - 1) begin
                cnt        <= {CW{1'b0}};
                line_ready <= 1'b1;
                if (line_ready && !line_taken) late <= 1'b1;
                if (!started) begin
                    started   <= 1'b1;
                    line_num  <= 7'd0;
                    frame_id  <= 16'd0;
                    new_frame <= 1'b1;
                end else if (line_num == V_LINES - 1) begin
                    line_num  <= 7'd0;
                    frame_id  <= frame_id + 16'd1;
                    new_frame <= 1'b1;
                end else begin
                    line_num  <= line_num + 7'd1;
                end
            end else begin
                cnt <= cnt + 1'b1;
            end
        end
    end
endmodule
