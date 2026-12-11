# Audio loopback: one 50 MHz board clock
create_clock -name clk -period 20.000 [get_ports clk]
derive_clock_uncertainty
# Reset button, switch and mic data are synchronized inside the design; outputs are slow.
set_false_path -from [get_ports {rst_n sw0 mic_sd}]
set_false_path -to [get_ports *]
