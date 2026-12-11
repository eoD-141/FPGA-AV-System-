# ============================================================================
# rx_test_top.sdc  --  Timing constraints for the receive-path hardware test
#                      (rx_test_top.v). TEST ONLY; the final design uses top.sdc.
#
# SDC PRIMER FOR THIS FILE:
#   - create_clock -period 20.000 : A 20 ns (50 MHz) clock enters on that port.
#   - set_clock_groups -asynchronous : "These clocks have no phase relation";
#       the Timing Analyzer stops checking paths between them. This is only
#       correct because every such path goes through sync_2ff or async_fifo.
#   - set_input_delay -max / -min : How late / early the data on an input pin
#       can change relative to its clock edge, seen at the FPGA pin.
#   - set_false_path : "Never check this path" (buttons, switches, LEDs).
# ============================================================================

# 1. Clocks
create_clock -name clk_sys    -period 20.000 [get_ports {MAX10_CLK1_50}]
create_clock -name clk_eth_rx -period 40.000 [get_ports {GPIO[20]}]
derive_clock_uncertainty

# 2. The receive clock arrives through a jumper wire: its phase against clk_sys
#    is unknown, so it is treated as unrelated.
set_clock_groups -asynchronous -group [get_clocks {clk_eth_rx}] -group [get_clocks {clk_sys}]

# 3. Link data and enable: the sender changes them at its rising edge; mii_rx
#    samples on the falling edge, 20 ns later. +/- 6 ns covers wire skew.
set_input_delay -clock clk_eth_rx -max  6.0 [get_ports {GPIO[21] GPIO[22] GPIO[23] GPIO[24] GPIO[25]}]
set_input_delay -clock clk_eth_rx -min -6.0 [get_ports {GPIO[21] GPIO[22] GPIO[23] GPIO[24] GPIO[25]}]

# 4. Slow, asynchronous or human-facing pins.
set_false_path -from [get_ports {KEY[*] SW[*]}]
set_false_path -to   [get_ports {LEDR[*] HEX0[*] HEX1[*] HEX2[*] HEX3[*] HEX4[*] HEX5[*]}]

# 5. Transmit pins of the test transmitter: driven straight from clk_sys
#    registers; the receiver's falling-edge sampling gives 20 ns of margin.
set_false_path -to [get_ports {GPIO[0] GPIO[1] GPIO[2] GPIO[3] GPIO[4] GPIO[5]}]
