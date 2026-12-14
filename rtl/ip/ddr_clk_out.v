// ============================================================================
// ddr_clk_out.v  --  Forwards a clock to an output pin through a DDR output
//                    register (high on the rising edge, low on the falling edge),
//                    so the pin copies the clock with the same delay as the
//                    data registers in the I/O cell (mii_tx card, step 4).
//
// Synthesis: Intel's altddio_out megafunction, width 1, datain_h = 1,
//   datain_l = 0. Zeyad may instead generate "GPIO Lite" from the IP Catalog
//   (DDR output, 1 bit) and put it here; the behaviour is the same.
//   If Quartus refuses altddio_out for Cyclone IV E, define TX_CLK_PLAIN in the
//   project (Assignments -> Settings -> Compiler Settings -> Verilog HDL Input
//   -> Macros) to route the clock straight to the pin instead.
// Simulation (SIMULATION defined): the pin simply follows the clock.
// ============================================================================
module ddr_clk_out (
    input  wire clk,
    output wire pad
);
`ifdef SIMULATION
    assign pad = clk;
`elsif TX_CLK_PLAIN
    assign pad = clk;
`else
    altddio_out ALTDDIO_OUT_component (
        .datain_h   (1'b1),
        .datain_l   (1'b0),
        .outclock   (clk),
        .dataout    (pad),
        .aclr       (1'b0),
        .aset       (1'b0),
        .oe         (1'b1),
        .oe_out     (),
        .outclocken (1'b1),
        .sclr       (1'b0),
        .sset       (1'b0)
    );
    defparam
        ALTDDIO_OUT_component.extend_oe_disable      = "OFF",
        ALTDDIO_OUT_component.intended_device_family = "Cyclone IV E",
        ALTDDIO_OUT_component.invert_output          = "OFF",
        ALTDDIO_OUT_component.lpm_hint               = "UNUSED",
        ALTDDIO_OUT_component.lpm_type               = "altddio_out",
        ALTDDIO_OUT_component.oe_reg                 = "UNREGISTERED",
        ALTDDIO_OUT_component.power_up_high          = "OFF",
        ALTDDIO_OUT_component.width                  = 1;
`endif
endmodule
