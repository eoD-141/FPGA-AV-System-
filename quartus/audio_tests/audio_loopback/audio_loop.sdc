# audio_loop.sdc -- RZ-EasyFPGA A2.2 audio board test: one 50 MHz clock; every pin
# is slow (I2S at about 3 MHz from registers, keys, LEDs).
create_clock -name clk -period 20.000 [get_ports CLK_50]
derive_clock_uncertainty
set_false_path -from [get_ports {RESET_N AUD_DATA KEY1_N}]
set_false_path -to [get_ports *]
