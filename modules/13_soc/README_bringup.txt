BRING-UP OF THE BOARD TOP (Tang Nano 20K) - r8032_board_top
============================================================
1) Generate and program:   pnr\build_bitstream_board.bat 0 3 program      (SRC=0: the board's 27 MHz crystal, seed 3; programs the SRAM)
   Without "program" it only generates pnr\r8032_board_src0_s3.fs. Permanent programming: openFPGALoader -b tangnano20k -f <file>.fs
2) Observation outputs (QN88 pins 84 / 83 / 82 / 81; 3.3 V, check that your cartridge/board exposes them):
     dbg_init (84) = 1 when the SDRAM finished initialization (init_done)
     dbg_lock (83) = 1 when the PLL locked
     dbg_sig  (82) = registered XOR of several SoC outputs (only "moves" if the core is running)
     dbg_hb   (81) = heartbeat: clk/2^25, ~1.7 Hz at 57.3 MHz (use an LED or an oscilloscope)
   Expected: lock soon after power-on; init a few ms later (INIT_CYC = 20000 clocks ~ 349 us + sequence); hb blinking.
3) Button (pin 88, active high) = SoC reset (synchronized; the PLL is not restarted).
4) If init does NOT come up: adjust SDR_PSDA (SDRAM clk phase) in r8032_board_top (parameter, 22.5-degree steps; default 4 = 90 degrees).
   Try 0, 2, 4, 6, 8. Each value requires a new bitstream.
5) External clock (SRC 1/2/3): first check which signal reaches the pin (pins 13 / 10 / 80) and its amplitude (LVCMOS33).
LIMITS: the MSX bus (io_*, fm_*) has its inputs at 0; there is still no way to load a program besides what is already in the package's ROM .mem files.
