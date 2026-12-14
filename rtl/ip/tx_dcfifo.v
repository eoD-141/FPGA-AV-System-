// ============================================================================
// tx_dcfifo.v  --  512 x 10-bit dual-clock FIFO, show-ahead (first-word
//                  fall-through), for mii_tx (Zeyad; cdc_and_fifo_usage.md 6).
//
// Synthesis: Intel's dcfifo megafunction (block RAM), with the same settings
//   the IP Catalog "FIFO" wizard writes for: 10 bits, 512 words, separate
//   clocks, show-ahead, rdempty/wrfull, aclr. Regenerating it from the IP
//   Catalog under this name gives the same block.
// Simulation (+define+SIMULATION / -DSIMULATION): the shared async_fifo with
//   9 address bits, which behaves the same way (FWFT, pessimistic flags), so
//   no Intel simulation library is needed.
// ============================================================================
module tx_dcfifo (
    input  wire       wrclk,
    input  wire       wrrst,          // Active-high reset, wrclk domain
    input  wire       wrreq,
    input  wire [9:0] data,
    output wire       wrfull,
    input  wire       rdclk,
    input  wire       rdrst,          // Active-high reset, rdclk domain
    input  wire       rdreq,
    output wire [9:0] q,
    output wire       rdempty
);
`ifdef SIMULATION
    async_fifo #(.WIDTH(10), .ADDR_BITS(9)) u_fifo (
        .wr_clk (wrclk), .wr_rst (wrrst), .wr_en (wrreq), .wr_data (data),
        .full (wrfull), .overflow (),
        .rd_clk (rdclk), .rd_rst (rdrst), .rd_en (rdreq), .rd_data (q),
        .empty (rdempty)
    );
`else
    dcfifo dcfifo_component (
        .aclr    (wrrst | rdrst),     // Both come from the same arst_n; synchronized inside
        .data    (data),
        .rdclk   (rdclk),
        .rdreq   (rdreq),
        .wrclk   (wrclk),
        .wrreq   (wrreq),
        .q       (q),
        .rdempty (rdempty),
        .wrfull  (wrfull),
        .eccstatus (),
        .rdfull  (),
        .rdusedw (),
        .wrempty (),
        .wrusedw ()
    );
    defparam
        dcfifo_component.intended_device_family = "Cyclone IV E",
        dcfifo_component.lpm_numwords           = 512,
        dcfifo_component.lpm_showahead          = "ON",
        dcfifo_component.lpm_type               = "dcfifo",
        dcfifo_component.lpm_width              = 10,
        dcfifo_component.lpm_widthu             = 9,
        dcfifo_component.overflow_checking      = "ON",
        dcfifo_component.rdsync_delaypipe       = 4,
        dcfifo_component.read_aclr_synch        = "ON",
        dcfifo_component.underflow_checking     = "ON",
        dcfifo_component.use_eab                = "ON",
        dcfifo_component.write_aclr_synch       = "ON",
        dcfifo_component.wrsync_delaypipe       = 4;
`endif
endmodule
