// ============================================================================
// crc32.v  --  Ethernet CRC-32, one byte per clock (Zeyad, Wave 1 row 3;
//              handbook Section 8.4).
//
// How it works:
//   init = 1 : register <= 32'hFFFFFFFF (CRC_INIT).
//   en   = 1 : the 8 bits of data are processed least significant bit first
//              with the reflected polynomial 32'hEDB88320 (CRC_POLY).
//   crc = ~register: the value to transmit (crc[7:0] first) or to compare.
//   It is valid the clock after the last en. If init and en are both 1, the
//   byte is processed starting from CRC_INIT.
// ============================================================================
module crc32 (
    input  wire        clk,
    input  wire        rst,          // Synchronous active-high reset
    input  wire        init,         // Restart: load CRC_INIT
    input  wire        en,           // data is a valid byte this clock
    input  wire [7:0]  data,
    output wire [31:0] crc           // Inverted register, ready to send or compare
);
    `include "project_params.vh"

    reg [31:0] r = CRC_INIT;

    function [31:0] crc_byte(input [31:0] c_in, input [7:0] d);
        integer i;
        reg [31:0] c;
        begin
            c = c_in ^ {24'd0, d};
            for (i = 0; i < 8; i = i + 1)
                c = c[0] ? ((c >> 1) ^ CRC_POLY) : (c >> 1);
            crc_byte = c;
        end
    endfunction

    always @(posedge clk) begin
        if (rst)        r <= CRC_INIT;
        else if (en)    r <= crc_byte(init ? CRC_INIT : r, data);
        else if (init)  r <= CRC_INIT;
    end

    assign crc = ~r;
endmodule
