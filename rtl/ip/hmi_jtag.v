// ============================================================================
// hmi_jtag.v  --  The PC dashboard's window into the board, over the
//                 USB-Blaster cable (JTAG): one In-System Sources and Probes
//                 instance, named "HMI0".
//
//   source [23:0]   written by the PC (hmi/hmi_bridge.tcl, write_source_data)
//   probe  [479:0]  read by the PC    (read_probe_data); hmi_status.v holds it
//                   still between snapshots
//
// Synthesis: Intel's altsource_probe megafunction, with the parameters the
//   IP Catalog "In-System Sources and Probes" wizard writes (instance_id,
//   probe_width and source_width 0..511, sld_auto_instance_index, initial
//   source value). source_clk is not used: the source bits change in the
//   JTAG clock domain, and every user of them in top.v / hmi_status.v
//   synchronizes them (like the board switches). Regenerating it from the IP
//   Catalog under this name, with the same widths and instance ID, gives the
//   same block.
// Simulation (SIMULATION defined): `source` is the register sim_source,
//   which a testbench sets by hierarchical name (for example
//   tb.dut.u_hmi_jtag.sim_source = 24'h...); `probe` is visible as a wire.
// ============================================================================
module hmi_jtag #(
    parameter PROBE_BITS  = 480,
    parameter SOURCE_BITS = 24
) (
    input  wire [PROBE_BITS-1:0]  probe,
    output wire [SOURCE_BITS-1:0] source
);
`ifdef SIMULATION
    reg [SOURCE_BITS-1:0] sim_source = {SOURCE_BITS{1'b0}};
    assign source = sim_source;
`else
    altsource_probe altsource_probe_component (
        .probe  (probe),
        .source (source)
    );
    defparam
        altsource_probe_component.enable_metastability    = "NO",
        altsource_probe_component.instance_id             = "HMI0",
        altsource_probe_component.probe_width             = PROBE_BITS,
        altsource_probe_component.sld_auto_instance_index = "YES",
        altsource_probe_component.sld_instance_index      = 0,
        altsource_probe_component.source_initial_value    = "0",
        altsource_probe_component.source_width            = SOURCE_BITS;
`endif
endmodule
