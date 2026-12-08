// ============================================================================
// avalon_mem_model.v  --  TEST ONLY. Behaviour of an Avalon-MM SDRAM controller
//                         seen from the master: random waitrequest, read data
//                         returned in order LATENCY clocks after the command.
// ============================================================================
module avalon_mem_model #(
    parameter AW = 19,
    parameter LATENCY = 5,
    parameter SEED = 1
) (
    input  wire        clk,
    input  wire [24:0] address,
    input  wire        write,
    input  wire [15:0] writedata,
    input  wire        read,
    output reg  [15:0] readdata = 16'd0,
    output reg         readdatavalid = 1'b0,
    output reg         waitrequest = 1'b0
);
    reg [15:0] mem [0:(1<<AW)-1];
    reg [15:0] pipe_d [0:LATENCY-1];
    reg        pipe_v [0:LATENCY-1];
    integer i, seed = SEED;
    initial for (i = 0; i < LATENCY; i = i + 1) pipe_v[i] = 0;
    always @(posedge clk) begin
        if (write && !waitrequest) mem[address[AW-1:0]] <= writedata;
        pipe_v[0] <= read && !waitrequest;
        pipe_d[0] <= mem[address[AW-1:0]];
        for (i = 1; i < LATENCY; i = i + 1) begin pipe_v[i] <= pipe_v[i-1]; pipe_d[i] <= pipe_d[i-1]; end
        readdatavalid <= pipe_v[LATENCY-1];
        readdata      <= pipe_d[LATENCY-1];
        waitrequest   <= ($random(seed) % 5 == 0);      // controller busy now and then (refresh, row change)
    end
endmodule
