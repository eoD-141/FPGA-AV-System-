// ============================================================================
// dpram_2clk.v  --  Simple dual-port RAM, write on one clock, read on another
//                   (Adham's frame buffers). Written in Intel's recommended
//                   inference style, so Quartus builds it from M9K blocks,
//                   the same as IP Catalog -> RAM: 2-PORT with two clocks.
// Read latency: q is valid one clock (rd_clk) after rd_addr.
// ============================================================================
module dpram_2clk #(
    parameter WIDTH = 12,
    parameter DEPTH = 19200,
    parameter AW    = 15
) (
    input  wire             wr_clk,
    input  wire             wr_en,
    input  wire [AW-1:0]    wr_addr,
    input  wire [WIDTH-1:0] wr_data,
    input  wire             rd_clk,
    input  wire [AW-1:0]    rd_addr,
    output reg  [WIDTH-1:0] q
);
    reg [WIDTH-1:0] mem [0:DEPTH-1];
`ifdef SIMULATION
    integer i;
    initial for (i = 0; i < DEPTH; i = i + 1) mem[i] = {WIDTH{1'b0}};   // FPGA RAM powers up as 0
`endif
    always @(posedge wr_clk) if (wr_en) mem[wr_addr] <= wr_data;
    always @(posedge rd_clk) q <= mem[rd_addr];
endmodule
