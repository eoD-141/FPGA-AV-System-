`timescale 1ns/1ps
// Reset synchronizer: reset starts immediately (asynchronous),
// but ends in step with this clock domain (two flip-flops).
// Use one per clock domain.
module reset_sync_n (
    input  wire clk,
    input  wire arst_n,   // raw reset, e.g. a push button (active low)
    output wire rst_n     // clean reset for this clock domain
);
    reg r1, r2;
    always @(posedge clk or negedge arst_n) begin
        if (!arst_n) begin
            r1 <= 1'b0;
            r2 <= 1'b0;
        end else begin
            r1 <= 1'b1;
            r2 <= r1;
        end
    end
    assign rst_n = r2;
endmodule