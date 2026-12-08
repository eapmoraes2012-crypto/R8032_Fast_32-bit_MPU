// r8032_sdtest.sdc - timing constraint for Gowin EDA: 27 MHz crystal on pin 4 (clk27); the rPLL output (57.375 MHz) is derived by the tool.
create_clock -name clk27 -period 37.037 -waveform {0 18.518} [get_ports {clk27}]
