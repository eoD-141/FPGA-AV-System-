// ============================================================================
// frame_blaster.v  --  TEST ONLY. Sends test_frame.hex over and over as MII
//                      nibbles, so the receive path can be tested on a board
//                      before Zeyad's mac_tx and mii_tx exist.
//
// VERILOG SYNTAX PRIMER FOR THIS FILE:
//   - `parameter HEX_FILE = "test_frame.hex"` : A string parameter. Override it
//       at instantiation: `frame_blaster #(.HEX_FILE("other.hex")) u_fb (...);`.
//   - `reg [7:0] rom [0:WIRE_BYTES-1];` + `initial $readmemh(HEX_FILE, rom);` :
//       Fills a memory from a text file with one hex byte per line. Quartus
//       turns this into a ROM whose contents are fixed at configuration time.
//       The path is relative to the Quartus project folder (or the simulation
//       working folder).
//   - `tx_clk <= ~tx_clk;` every clk : Divides 50 MHz by 2 = a 25 MHz clock made
//       from a register (fine for a test transmitter; the real design uses the PLL).
//   - `cond ? a : b` : Ternary operator. `^` : bitwise XOR (flips the bits that are 1).
//
// Why this circuit exists (Omar's handbook, Step 10):
//   It behaves exactly like Zeyad's transmitter on the wires: data changes in the
//   same clk_sys cycle as tx_clk rises, low nibble first, TX_EN high for the whole
//   302 bytes, then IFG_NIBBLES nibble times of silence. With GPIO[0..5] jumpered
//   to GPIO[20..25], mii_rx and mac_rx should count good frames forever.
//   `corrupt` = 1 flips one bit in wire byte 100 (frame offset 92, a pixel byte)
//   of every frame, so every frame must then be reported as an FCS error.
//
// Rule:
//   Test tool only. It never goes into top.v of the final design.
// ============================================================================
module frame_blaster #(
    parameter HEX_FILE = "test_frame.hex"      // 302 bytes written by make_test_frame.py
) (
    input  wire       clk,                     // clk_sys (50 MHz)
    input  wire       rst,                     // Synchronous active-high reset
    input  wire       corrupt,                 // 1 = flip one bit in every frame (e.g. SW[4])
    output reg        tx_clk = 1'b0,           // 25 MHz forwarded clock   -> GPIO[0]
    output reg        tx_en  = 1'b0,           // Transmit enable          -> GPIO[1]
    output reg  [3:0] txd    = 4'd0            // Data nibble, low first   -> GPIO[5:2]
);
    `include "project_params.vh"

    localparam CORRUPT_IDX = 100;              // Wire byte to damage: 7 + 1 + offset 92

    reg [7:0] rom [0:WIRE_BYTES-1];            // The whole frame as it travels on the cable
    initial $readmemh(HEX_FILE, rom);

    reg [8:0] idx  = 9'd0;                     // Wire byte being sent (0..301)
    reg       high = 1'b0;                     // 0 = low nibble next, 1 = high nibble next
    reg [5:0] gap  = 6'd0;                     // Silent nibble times left before the next frame

    always @(posedge clk) begin
        if (rst) begin
            tx_clk <= 1'b0;
            tx_en  <= 1'b0;
            txd    <= 4'd0;
            idx    <= 9'd0;
            high   <= 1'b0;
            gap    <= IFG_NIBBLES[5:0];
        end else begin
            tx_clk <= ~tx_clk;

            if (!tx_clk) begin
                // tx_clk rises at this edge: change the data now (the receiver samples
                // on the falling edge, 20 ns later).
                if (gap != 6'd0) begin
                    gap   <= gap - 6'd1;
                    tx_en <= 1'b0;
                    txd   <= 4'd0;
                end else begin
                    tx_en <= 1'b1;
                    txd   <= (high ? rom[idx][7:4] : rom[idx][3:0])
                             ^ ((corrupt && idx == CORRUPT_IDX && !high) ? 4'h1 : 4'h0);
                    high  <= ~high;
                    if (high) begin
                        // Both nibbles of this byte are out: move to the next byte.
                        if (idx == WIRE_BYTES - 1) begin
                            idx <= 9'd0;
                            gap <= IFG_NIBBLES[5:0];
                        end else begin
                            idx <= idx + 9'd1;
                        end
                    end
                end
            end
        end
    end
endmodule
