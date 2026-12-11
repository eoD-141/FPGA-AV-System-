# ============================================================================
# top.sdc  --  Timing constraints for the full design (top.v).
#
# Clocks (cdc_and_fifo_usage.md):
#   clk_sys     50 MHz   MAX10_CLK1_50 pin
#   clk_eth_tx  25 MHz   PLL c0           clk_pix  25 MHz  PLL c1
#   clk_sdram  100 MHz   PLL c2           DRAM_CLK 100 MHz PLL c3, -3000 ps
#   (c2/c3 exist only with SDRAM_MODE = 1, revision video_stream_sdram)
#   clk_eth_rx ~25 MHz   GPIO[20], forwarded by the other board
# Every path between two of these clocks goes through sync_2ff, async_fifo,
# the DCFIFO or the hold-and-toggle pattern, so the clocks are declared
# asynchronous to each other.
# ============================================================================

# 1. Clocks
create_clock -name clk_sys    -period 20.000 [get_ports {MAX10_CLK1_50}]
create_clock -name clk_eth_rx -period 40.000 [get_ports {GPIO[20]}]
derive_pll_clocks
derive_clock_uncertainty

# PLL outputs, whatever path Quartus gives the PLL instance. With
# SDRAM_MODE = 0 top.v does not use c2/c3, so Quartus removes them and their
# clocks do not exist; only clocks that exist go into a group.
set clk_eth_tx [get_clocks {*pll1|clk\[0\]}]
set clk_pix    [get_clocks {*pll1|clk\[1\]}]
set sdram_used [expr {[get_collection_size [get_clocks -nowarn {*pll1|clk\[2\]}]] > 0}]
if {$sdram_used} {
    create_generated_clock -name sdram_clk_pin \
        -source [get_pins -compatibility_mode {*pll1|clk[3]}] [get_ports {DRAM_CLK}]
}
set clk_sdram  [get_clocks -nowarn {*pll1|clk\[2\] *pll1|clk\[3\] sdram_clk_pin}]

# 2. Unrelated clocks
set async_groups [list -group [get_clocks {clk_sys}] \
                       -group $clk_eth_tx \
                       -group $clk_pix \
                       -group [get_clocks {clk_eth_rx}]]
if {[get_collection_size $clk_sdram] > 0} {
    lappend async_groups -group $clk_sdram
}
# JTAG clock (USB-Blaster, at most 6 MHz) for the PC dashboard's In-System
# Sources and Probes instance (rtl/ip/hmi_jtag.v). Its source bits reach the
# design only through sync_2ff / reset_sync, and the probe it captures is a
# register that is held still between snapshots (rtl/hmi_status.v), so the
# JTAG clock is asynchronous to every other clock. 33.333 ns (30 MHz) is the
# value in Intel's SDC templates.
if {[get_collection_size [get_ports -nowarn {altera_reserved_tck}]] > 0} {
    create_clock -name altera_reserved_tck -period 33.333 [get_ports {altera_reserved_tck}]
    lappend async_groups -group [get_clocks {altera_reserved_tck}]
}
set_clock_groups -asynchronous {*}$async_groups

# 3. Link inputs (same as rx_test_top.sdc): the sender changes data at its
#    rising edge; mii_rx samples on the falling edge, 20 ns later. +/- 6 ns
#    covers wire and board skew.
set_input_delay -clock clk_eth_rx -max  6.0 [get_ports {GPIO[21] GPIO[22] GPIO[23] GPIO[24] GPIO[25]}]
set_input_delay -clock clk_eth_rx -min -6.0 [get_ports {GPIO[21] GPIO[22] GPIO[23] GPIO[24] GPIO[25]}]

# 4. Link outputs: eth_tx_en and eth_txd leave from I/O-cell registers
#    (FAST_OUTPUT_REGISTER in the .qsf) and the clock from the DDR output
#    register, all on the same clk_eth_tx edge; the receiver samples half a
#    period (20 ns) later. The skew between six output pins is a few ns, so
#    these paths are not timed here.
set_false_path -to [get_ports {GPIO[0] GPIO[1] GPIO[2] GPIO[3] GPIO[4] GPIO[5]}]

# 4b. SDRAM pins (SDRAM_MODE = 1): same numbers and reasoning as
#     sdram_test.sdc (ISSI IS42S16320D: setup 1.5, hold 0.8, tAC 5.4, tOH
#     2.7 ns). With SDRAM_MODE = 0 they are constants and not timed.
if {$sdram_used} {
    set sdram_out [get_ports {DRAM_ADDR[*] DRAM_BA[*] DRAM_CS_N DRAM_RAS_N DRAM_CAS_N DRAM_WE_N DRAM_LDQM DRAM_UDQM DRAM_DQ[*] DRAM_CKE}]
    set_output_delay -clock sdram_clk_pin -max  1.5 $sdram_out
    set_output_delay -clock sdram_clk_pin -min -0.8 $sdram_out
    set_input_delay  -clock sdram_clk_pin -max  5.4 [get_ports {DRAM_DQ[*]}]
    set_input_delay  -clock sdram_clk_pin -min  2.7 [get_ports {DRAM_DQ[*]}]
    set_multicycle_path -setup -end 2 -from [get_clocks {sdram_clk_pin}] -to [get_clocks {*pll1|clk\[2\]}]
} else {
    set_false_path -to [get_ports {DRAM_*}]
    set_false_path -from [get_ports {DRAM_DQ[*]}]
}

# 5. Slow, asynchronous or human-facing pins (each switch and button goes
#    through sync_2ff or reset_sync).
set_false_path -from [get_ports {KEY[*] SW[*]}]
set_false_path -to   [get_ports {LEDR[*] HEX0[*] HEX1[*] HEX2[*] HEX3[*] HEX4[*] HEX5[*]}]
set_false_path -to   [get_ports {VGA_R[*] VGA_G[*] VGA_B[*] VGA_HS VGA_VS}]
# Audio pins (docs/AUDIO_MERGE.md): I2S at about 3 MHz from clk_sys registers.
# The mic data (GPIO[30]) is synchronised inside i2s_rx; the I2S clocks and
# data go out together from registers, with periods hundreds of ns long.
set_false_path -from [get_ports {GPIO[30]}]
set_false_path -to   [get_ports {GPIO[26] GPIO[27] GPIO[28] GPIO[29] GPIO[31]}]
