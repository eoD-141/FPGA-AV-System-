// ============================================================================
// image_rom.v  --  One 160 x 120 picture, 12 bits per pixel (Andrew, Wave 1
//                  row 7). Equivalent to IP Catalog -> ROM: 1-PORT, 19 200 x 12,
//                  registered output, initialised from a .mif file.
//
// Quartus fills the ROM from image_rom.mif (in the quartus/ folder), written by
// scripts/png_to_mif.py. Simulation reads image_rom.hex (same script, --hex).
// Read latency: q is valid one clock after addr.
// ============================================================================
module image_rom (
    input  wire        clk,
    input  wire [14:0] addr,                 // line*160 + x
    output reg  [11:0] q = 12'd0
);
    (* ram_init_file = "image_rom.mif" *) reg [11:0] rom [0:19199];
`ifdef SIMULATION
    initial $readmemh("image_rom.hex", rom);
`endif
    always @(posedge clk) q <= rom[addr];
endmodule
