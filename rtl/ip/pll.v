// ============================================================================
// pll.v  --  Every clock the design needs, from the 50 MHz board clock
//            (Zeyad, Wave 1 row 3; cdc_and_fifo_usage.md).
//
//   c0 = 25 MHz   clk_eth_tx   (mii_tx)
//   c1 = 25 MHz   clk_pix      (VGA)
//   c2 = 100 MHz  clk_sdram    (SDRAM controller)
//   c3 = 100 MHz  DRAM_CLK pin, phase-shifted by DRAM_CLK_PHASE_PS
//   locked        1 once all outputs are stable
//
// Synthesis: Intel's altpll megafunction for MAX 10, with the same settings
//   the IP Catalog ALTPLL wizard writes (input 20 000 ps, NORMAL mode).
//   Regenerating it from the IP Catalog under the name "pll" gives the same
//   block.
//   DRAM_CLK_PHASE_PS = -3000 ps (DRAM_CLK leads clk_sdram by 3 ns at 100 MHz).
//   Source: Intel's University Program "System and SDRAM Clocks for DE-series
//   Boards" IP, as shipped with Quartus Prime 25.1std, for MAX 10 / DE10-Lite:
//   ip/altera/university_program/clocks/altera_up_altpll/altera_up_altpll_hw.tcl
//   lines 333-340 (MAX 10: outclk0 = outclk1 = 50 MHz x 2 / 1 = 100 MHz,
//   PHASE_SHIFT -3000), applied to clk1 (the sdram_clk output) in
//   .../altera_up_altpll/hdl/altera_up_altpll.v line 149; clk0 (system/
//   controller clock) has phase 0. Same frequency as here, so no conversion.
//   It has not yet been checked against Terasic's own DE10-Lite SDRAM demo.
// Simulation (SIMULATION defined): ideal clocks with the same frequencies.
// ============================================================================
module pll #(
    parameter DRAM_CLK_PHASE_PS = "-3000"
) (
    input  wire inclk0,      // MAX10_CLK1_50
    input  wire areset,      // Active high
    output wire c0,
    output wire c1,
    output wire c2,
    output wire c3,
    output wire locked
);
`ifdef SIMULATION
    reg r0 = 0, r2 = 0, lk = 0;
    integer n = 0;
    always @(posedge inclk0) begin
        r0 <= ~r0;
        if (areset) begin n <= 0; lk <= 0; end
        else if (n < 20) n <= n + 1;
        else lk <= 1;
    end
    always @(inclk0) begin r2 <= 1; #5 r2 <= 0; end   // 100 MHz: two pulses per 50 MHz period
    assign c0 = r0;
    assign c1 = r0;
    assign c2 = r2;
    assign c3 = r2;
    assign locked = lk;
`else
    wire [4:0] clk;
    altpll altpll_component (
        .areset (areset), .inclk ({1'b0, inclk0}), .clk (clk), .locked (locked),
        .activeclock (), .clkbad (), .clkena ({6{1'b1}}), .clkloss (), .clkswitch (1'b0),
        .configupdate (1'b0), .enable0 (), .enable1 (), .extclk (), .extclkena ({4{1'b1}}),
        .fbin (1'b1), .fbmimicbidir (), .fbout (), .fref (), .icdrclk (), .pfdena (1'b1),
        .phasecounterselect ({4{1'b1}}), .phasedone (), .phasestep (1'b1), .phaseupdown (1'b1),
        .pllena (1'b1), .scanaclr (1'b0), .scanclk (1'b0), .scanclkena (1'b1), .scandata (1'b0),
        .scandataout (), .scandone (), .scanread (1'b0), .scanwrite (1'b0), .sclkout0 (),
        .sclkout1 (), .vcooverrange (), .vcounderrange ());
    defparam
        altpll_component.bandwidth_type          = "AUTO",
        altpll_component.clk0_divide_by          = 2,
        altpll_component.clk0_duty_cycle         = 50,
        altpll_component.clk0_multiply_by        = 1,
        altpll_component.clk0_phase_shift        = "0",
        altpll_component.clk1_divide_by          = 2,
        altpll_component.clk1_duty_cycle         = 50,
        altpll_component.clk1_multiply_by        = 1,
        altpll_component.clk1_phase_shift        = "0",
        altpll_component.clk2_divide_by          = 1,
        altpll_component.clk2_duty_cycle         = 50,
        altpll_component.clk2_multiply_by        = 2,
        altpll_component.clk2_phase_shift        = "0",
        altpll_component.clk3_divide_by          = 1,
        altpll_component.clk3_duty_cycle         = 50,
        altpll_component.clk3_multiply_by        = 2,
        altpll_component.clk3_phase_shift        = DRAM_CLK_PHASE_PS,
        altpll_component.compensate_clock        = "CLK0",
        altpll_component.inclk0_input_frequency  = 20000,
        altpll_component.intended_device_family  = "MAX 10",
        altpll_component.lpm_hint                = "CBX_MODULE_PREFIX=pll",
        altpll_component.lpm_type                = "altpll",
        altpll_component.operation_mode          = "NORMAL",
        altpll_component.pll_type                = "AUTO",
        altpll_component.port_activeclock        = "PORT_UNUSED",
        altpll_component.port_areset             = "PORT_USED",
        altpll_component.port_clkbad0            = "PORT_UNUSED",
        altpll_component.port_clkbad1            = "PORT_UNUSED",
        altpll_component.port_clkloss            = "PORT_UNUSED",
        altpll_component.port_clkswitch          = "PORT_UNUSED",
        altpll_component.port_configupdate       = "PORT_UNUSED",
        altpll_component.port_fbin               = "PORT_UNUSED",
        altpll_component.port_inclk0             = "PORT_USED",
        altpll_component.port_inclk1             = "PORT_UNUSED",
        altpll_component.port_locked             = "PORT_USED",
        altpll_component.port_pfdena             = "PORT_UNUSED",
        altpll_component.port_phasecounterselect = "PORT_UNUSED",
        altpll_component.port_phasedone          = "PORT_UNUSED",
        altpll_component.port_phasestep          = "PORT_UNUSED",
        altpll_component.port_phaseupdown        = "PORT_UNUSED",
        altpll_component.port_pllena             = "PORT_UNUSED",
        altpll_component.port_scanaclr           = "PORT_UNUSED",
        altpll_component.port_scanclk            = "PORT_UNUSED",
        altpll_component.port_scanclkena         = "PORT_UNUSED",
        altpll_component.port_scandata           = "PORT_UNUSED",
        altpll_component.port_scandataout        = "PORT_UNUSED",
        altpll_component.port_scandone           = "PORT_UNUSED",
        altpll_component.port_scanread           = "PORT_UNUSED",
        altpll_component.port_scanwrite          = "PORT_UNUSED",
        altpll_component.port_clk0               = "PORT_USED",
        altpll_component.port_clk1               = "PORT_USED",
        altpll_component.port_clk2               = "PORT_USED",
        altpll_component.port_clk3               = "PORT_USED",
        altpll_component.port_clk4               = "PORT_UNUSED",
        altpll_component.port_clk5               = "PORT_UNUSED",
        altpll_component.port_clkena0            = "PORT_UNUSED",
        altpll_component.port_clkena1            = "PORT_UNUSED",
        altpll_component.port_clkena2            = "PORT_UNUSED",
        altpll_component.port_clkena3            = "PORT_UNUSED",
        altpll_component.port_clkena4            = "PORT_UNUSED",
        altpll_component.port_clkena5            = "PORT_UNUSED",
        altpll_component.port_extclk0            = "PORT_UNUSED",
        altpll_component.port_extclk1            = "PORT_UNUSED",
        altpll_component.port_extclk2            = "PORT_UNUSED",
        altpll_component.port_extclk3            = "PORT_UNUSED",
        altpll_component.self_reset_on_loss_lock = "OFF",
        altpll_component.width_clock             = 5;
    assign c0 = clk[0];
    assign c1 = clk[1];
    assign c2 = clk[2];
    assign c3 = clk[3];
`endif
endmodule
