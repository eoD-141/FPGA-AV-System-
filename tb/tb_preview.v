// ============================================================================
// tb_preview.v  --  preview with src_sel = 00 (colour bars) and 10 (square):
//   every visible screen pixel must be the colour of source pixel
//   (h>>2, v>>2), one clock late together with hsync/vsync; black outside.
// ============================================================================
`timescale 1ns/1ps
module tb_preview;
    reg clk = 0; always #20 clk = ~clk;
    reg rst = 1; reg [1:0] sel = 0;
    wire [3:0] R, G, B; wire HS, VS;
    preview dut (.clk_pix(clk), .rst(rst), .src_sel(sel), .VGA_R(R), .VGA_G(G), .VGA_B(B), .VGA_HS(HS), .VGA_VS(VS));

    reg [9:0] hd = 0, vd = 0; reg hsd = 1, vsd = 1;
    always @(posedge clk) begin hd <= dut.h; vd <= dut.v; hsd <= dut.hs; vsd <= dut.vs; end
    integer errors = 0, frames = 0;
    reg [11:0] bars [0:15];
    reg [11:0] expc;
    initial begin
        bars[0]=12'hFFF; bars[1]=12'hFF0; bars[2]=12'h0FF; bars[3]=12'h0F0; bars[4]=12'hF0F;
        bars[5]=12'hF00; bars[6]=12'h00F; bars[7]=12'h000; bars[8]=12'h888; bars[9]=12'hF80;
    end
    always @(negedge clk) if (!rst) begin
        if (HS !== hsd || VS !== vsd) begin errors = errors + 1; if (errors < 5) $display("ERROR sync not aligned"); end
        if (hd < 640 && vd < 480) begin
            if (sel == 0) expc = bars[hd[9:6]];
            else expc = ((hd >> 2) >= dut.u_src.sx && (hd >> 2) < dut.u_src.sx + 16 &&
                         (vd >> 2) >= dut.u_src.sy && (vd >> 2) < dut.u_src.sy + 16) ? 12'hF80 : 12'h112;
            if ({R,G,B} !== expc) begin errors = errors + 1; if (errors < 5) $display("ERROR (%0d,%0d) %h expected %h", hd, vd, {R,G,B}, expc); end
        end else if ({R,G,B} !== 0) begin errors = errors + 1; if (errors < 5) $display("ERROR colour outside picture"); end
        if (dut.h == 0 && dut.v == 0) frames = frames + 1;
    end
    initial begin
        repeat (3) @(posedge clk); rst <= 0;
        wait (frames == 2); sel = 2; wait (frames == 4);
        $display("tb_preview: colour bars and moving square on screen, errors=%0d -> %s", errors, errors ? "FAIL" : "PASS");
        $finish;
    end
endmodule
