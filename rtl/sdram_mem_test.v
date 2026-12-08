// ============================================================================
// sdram_mem_test.v  --  On-board memory test for the SDRAM (Andrew, Wave 2
//                       row 13). Avalon-MM master on clk_sdram, in front of
//                       the Platform Designer SDRAM controller.
//
// Repeats forever: write a known pattern over WORDS 16-bit words (1 MB =
// 524 288 words), read everything back and compare. The pattern changes with
// every pass, so a stuck cell or address line cannot pass by luck.
//   pass_led = 1 after the first complete pass with no error (stays on while
//              every pass is clean); fail_led = 1 (sticky) at the first error.
//   passes   = number of completed passes.
// Leave it running for an hour (row 13 "Done when").
// ============================================================================
module sdram_mem_test #(
    parameter WORDS = 524288
) (
    input  wire        clk,                   // clk_sdram
    input  wire        rst,
    output reg  [24:0] avm_address    = 25'd0,
    output reg         avm_write      = 1'b0,
    output reg  [15:0] avm_writedata  = 16'd0,
    output wire [1:0]  avm_byteenable,
    output reg         avm_read       = 1'b0,
    input  wire [15:0] avm_readdata,
    input  wire        avm_readdatavalid,
    input  wire        avm_waitrequest,
    output reg         pass_led = 1'b0,
    output reg         fail_led = 1'b0,
    output reg  [15:0] passes   = 16'd0
);
    assign avm_byteenable = 2'b11;

    function [15:0] pattern(input [24:0] a, input [15:0] p);
        pattern = a[15:0] ^ {a[24:16], 7'd0} ^ {p[7:0], p[15:8]} ^ 16'hA55A;
    endfunction

    localparam S_WRITE = 2'd0, S_READ = 2'd1, S_WAIT = 2'd2;
    reg [1:0]  state = S_WRITE;
    reg [24:0] cmd   = 25'd0;                 // Address of the next command
    reg [24:0] resp  = 25'd0;                 // Address of the next read response

    always @(posedge clk) begin
        if (rst) begin
            state <= S_WRITE; cmd <= 25'd0; resp <= 25'd0;
            avm_write <= 1'b0; avm_read <= 1'b0; pass_led <= 1'b0; fail_led <= 1'b0; passes <= 16'd0;
        end else begin
            // Read responses come back in order
            if (avm_readdatavalid) begin
                if (avm_readdata != pattern(resp, passes)) fail_led <= 1'b1;
                resp <= resp + 25'd1;
            end

            if (!((avm_read || avm_write) && avm_waitrequest)) begin
                avm_write <= 1'b0;
                avm_read  <= 1'b0;
                case (state)
                    S_WRITE: begin
                        avm_write     <= 1'b1;
                        avm_address   <= cmd;
                        avm_writedata <= pattern(cmd, passes);
                        if (cmd == WORDS - 1) begin cmd <= 25'd0; state <= S_READ; end
                        else cmd <= cmd + 25'd1;
                    end
                    S_READ: begin
                        avm_read    <= 1'b1;
                        avm_address <= cmd;
                        if (cmd == WORDS - 1) begin cmd <= 25'd0; state <= S_WAIT; end
                        else cmd <= cmd + 25'd1;
                    end
                    default: ;
                endcase
            end

            if (state == S_WAIT && resp == WORDS) begin    // every word of this pass checked
                resp     <= 25'd0;
                passes   <= passes + 16'd1;
                pass_led <= !fail_led;
                state    <= S_WRITE;
            end
        end
    end
endmodule
