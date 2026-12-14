# ============================================================================
# sdram_test.sdc  --  Timing constraints for rtl/test/sdram_test_top.v
#                     (quartus/sdram_test.qsf, RZ-EasyFPGA A2.2).
#
# clk_sdram = PLL c2, 100 MHz. DRAM_CLK = PLL c3, 100 MHz, phase from
# rtl/ip/pll.v (-3000 ps: the chip's clock edge comes 3 ns before ours).
#
# SDRAM numbers used below (ns), from the Hynix HY57V641620 datasheet AC
# table (HY57V641620F(L/S)TP rev 1.0), worst of the -5/-6/-7/-H grades:
# tAS = tCS = tDS = 1.5 (input setup), tAH = tCH = tDH = 0.8 (input hold),
# tAC = 5.4 (access time, CL 3), tOH = 2.0 (output hold, -5/-6; 2.5 for
# -7/-H). Board trace delays are taken as 0 (short traces).
# ============================================================================

# 1. Clocks
create_clock -name clk_sys -period 20.000 [get_ports {CLK_50}]
derive_pll_clocks
derive_clock_uncertainty

set clk_sdram [get_clocks {*pll1|clk\[2\]}]
create_generated_clock -name sdram_clk_pin \
    -source [get_pins -compatibility_mode {*pll1|clk[3]}] \
    [get_ports {DRAM_CLK}]

# Unused PLL outputs (c0, c1) and clk_sys have no paths to the SDRAM logic
# except the reset, which goes through reset_sync.
set_clock_groups -asynchronous \
    -group [get_clocks {clk_sys}] \
    -group [get_clocks {*pll1|clk\[2\] *pll1|clk\[3\] sdram_clk_pin}]

# 2. SDRAM outputs (command, address, DQM, write data): sampled by the chip
#    at the next DRAM_CLK edge.
set sdram_out [get_ports {DRAM_ADDR[*] DRAM_BA[*] DRAM_CS_N DRAM_RAS_N DRAM_CAS_N DRAM_WE_N DRAM_LDQM DRAM_UDQM DRAM_DQ[*] DRAM_CKE}]
set_output_delay -clock sdram_clk_pin -max  1.5 $sdram_out
set_output_delay -clock sdram_clk_pin -min -0.8 $sdram_out

# 3. SDRAM read data: valid from tAC after DRAM_CLK edge CL-1 to tOH after
#    edge CL. sdram_ctrl captures it CAS_LAT + 1 clk_sdram edges after the
#    edge that sends READ, i.e. the second clk_sdram edge after the launching
#    DRAM_CLK edge (3 ns + 10 ns later): multicycle 2 for setup; hold stays on
#    the edge before it.
set_input_delay -clock sdram_clk_pin -max 5.4 [get_ports {DRAM_DQ[*]}]
set_input_delay -clock sdram_clk_pin -min 2.0 [get_ports {DRAM_DQ[*]}]
set_multicycle_path -setup -end 2 -from [get_clocks {sdram_clk_pin}] -to $clk_sdram

# 4. Human-facing pins
set_false_path -from [get_ports {RESET_N}]
set_false_path -to   [get_ports {LED_N[*] SEG[*] DIG[*]}]
