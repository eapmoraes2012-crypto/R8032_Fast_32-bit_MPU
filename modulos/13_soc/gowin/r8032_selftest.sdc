// r8032_selftest.sdc - timing constraint for Gowin EDA: 27 MHz crystal on pin 4 (clk27); the rPLL output (27 x 8 / 5 = 43.2 MHz) is derived by the tool.
create_clock -name clk27 -period 37.037 -waveform {0 18.518} [get_ports {clk27}]
