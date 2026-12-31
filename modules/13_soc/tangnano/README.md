# R8032-REV6 — files for testing on the Tang Nano 20K

> **Current default clock (REV12k and later): 35.8 MHz** (cartridge 35.7955 MHz, self-test 36 MHz, CPT 10). The `.fs` files in this folder are older REV5/REV6 builds at 42.95 / 43.2 MHz.
>
> REV5b (history): default clock back to 43 MHz (cartridge 42.95 MHz, self-test 43.2 MHz, CPT 12): the self-test at 57.375 MHz failed on the board (section 7). The 57 MHz option remains (`R8032_CLK57` / `R8032_ST57`, Gowin packages with `--clk57`) while the slow paths are being shortened.

| File | What it is | Needs |
| --- | --- | --- |
| `r8032_selftest.fs` | **R8032 self-test** on the bare board. Prints the results over the USB serial port. | Only the Tang Nano 20K and the USB cable |
| `r8032_sdtest.fs` | **SDRAM phase test** (no CPU): sweeps the 16 phases of the SDRAM clock and shows the errors of each one. | Only the Tang Nano 20K |
| `r8032_cart.fs` | **MSX cartridge** (`r8032_cart_top`, **42.95 MHz** from the 14.31818 MHz oscillator) | V9968_Cartridge board + MSX + `R8032.COM` |
| `program.sh`, `program.bat` | Programming with openFPGALoader | openFPGALoader |

The `.fs` files were generated with the open-source flow (Yosys 0.71 + nextpnr-himbaechel + apycula 0.36) by the script `../pnr/build_bitstreams.sh`:

| File | Operating clock | Fmax (nextpnr) | Hold violations |
| --- | --- | --- | --- |
| `r8032_selftest.fs` | 43.2 MHz | 64.5 MHz (REV5b: the REV6 routing in nextpnr did not converge; use the Gowin `selftest6` package) | 0 |
| `r8032_sdtest.fs` | 57.375 MHz | 172.7 MHz | 0 |
| `r8032_cart.fs` | 42.95 MHz | 47.6 MHz (REV6) | 0 |

> **Important:** the Gowin Programmer refuses the apycula `.fs` files ("different ID-code"). With the Gowin Programmer use the Gowin EDA builds (section 6); these `.fs` files are for openFPGALoader.

The Gowin EDA packages (same RTL, but with the Gowin synthesizer and router) are in `R8032_gowin_packages.zip`, which comes with these files; see section 6.

> **Caution:** `r8032_selftest.fs` and `r8032_sdtest.fs` use pins 15–20 for the Tang Nano's own LEDs. On the cartridge board those pins are slot signals. Use these two **only with the Tang Nano out of the cartridge board**.

## REV16: SD card test in the self-test

Since REV16 the self-test also checks the microSD (TF) slot of the Tang Nano 20K, after its other tests. Without a card it prints
`SD card  --  no card (SD tests skipped)` and nothing fails. With a card:

1. Format the card on the PC (FAT32, or exFAT above 32 GB; the Windows format is fine) and put it in the TF slot.
2. Program the self-test (Gowin package `gowin_rev16/selftest`, 36 MHz) and open the serial terminal (115200 8N1), as in section 2.
3. After the usual tests come four SD lines (example from the simulation, 43.2 MHz, 40 MB card with an MBR):

```
SD card               OK  SDHC/SDXC, 41 MB, OCR C0FF8000
SD file system        OK  FAT32 "R8032ST    ", volume at sector 2048 (MBR)
SD read 32 KB         OK  clocks=3018369  (457 KB/s)
SD write sector 1     OK  written, read back and restored
```

| Line | What it checks |
| --- | --- |
| SD card | SPI initialization (CMD0, CMD8, ACMD41, CMD58): type (SD v1, SD v2, SDHC/SDXC), capacity from the CSD, OCR |
| SD file system | sector 0: MBR, GPT or a boot sector without a partition table; boot sector of the first partition: FAT12/16, FAT32 (with the label) or exFAT |
| SD read 32 KB | 64 sectors from the start of the volume, and the speed |
| SD write sector 1 | only on an MBR card whose partition starts after sector 1 (the usual layout): sector 1 is saved, written with a pattern, read back, then restored and checked. The card is left as it was. On a card without a partition table or with GPT the line says `skipped` |

If a line fails it gives the reason (`the card does not initialize`, `read error`, `no 55AAh boot signature`,
`no FAT12/16, FAT32 or exFAT file system`...). The SD lines count in the final `RESULT`: 19 tests with a card (18 when the write test is skipped), 15 without.
Typical problems: a card that does not initialize — try another card, check that it is fully inserted; `no ... file system` — format it again.

## 1. Programming

- **openFPGALoader (Linux, Windows, macOS):**
  - SRAM (temporary, lost at power-off): `openFPGALoader -b tangnano20k r8032_selftest.fs`, or `./program.sh selftest` / `program selftest`.
  - Flash (permanent): `openFPGALoader -b tangnano20k -f r8032_cart.fs`, or `./program.sh cart flash`.
- **Gowin Programmer:**
  - SRAM: *SRAM Program* and choose the `.fs`.
  - Flash: *exFlash Erase, Program*.

## 2. Serial terminal

The Tang Nano 20K shows up with two USB interfaces: JTAG and serial. Open the **serial** one at **115200 8N1**, no flow control:
- **Windows:** "USB Serial Device (COMx)".
- **Linux:** usually `/dev/ttyUSB1`. For example `picocom -b 115200 /dev/ttyUSB1` or `screen /dev/ttyUSB1 115200`.

Open the terminal **before** programming, or press KEY1 afterwards, to see the output from the start.

## 3. Suggested order

1. **`r8032_sdtest.fs`.** Confirms that the embedded SDRAM works and shows the window of good phases. It prints one line per phase, without stopping:
   ```
   P=0 ERR=.... BAD=...... GOT=........ EXP=........
   ...
   P=C ERR=0000 ...
   ```
   - This test runs at 57.375 MHz.
   - At 57 MHz the self-test and the cartridge use **phase 5**, which should show `ERR=0000` (at 43 MHz, phase 12, C). Measured on the board on 2026-11-28 (Gowin build): good phases 2–7 and A–D, bad 8–9 and E–1; phase 5 is the center of the wider window. It matters for the 57 MHz option; at 43 MHz phase 12 was already confirmed by the self-test.
   - LEDs: 0 = PLL locked, 1 = blinking, 2–5 = current phase.
2. **`r8032_selftest.fs`.** The main R8032 test, at 43.2 MHz (section 4).
3. **`r8032_cart.fs`** (42.95 MHz) in the MSX, with the Tang Nano on the V9968_Cartridge board. In MSX-DOS, `R8032 I` should answer `R8032 found`. See `docs/R8032_MSX_Software.md`.

## 4. Self-test: expected output

57.375 MHz clock (27 MHz × 17/8; Z80 = 3.586 MHz, CPT 16). Output obtained in the simulation of the full SoC with the SDRAM model (`../sim/tb_selftest.v`). The simulation tests only 64 KB of SDRAM; on the board it is 7 MB, so that line will have a much larger clock count (about 160 million, around 3 s).

```

R8032 self-test (R8032-REV5) - Tang Nano 20K, 57.4 MHz
(simulation: short SDRAM test)
ID port 3DH (32H)     OK    result=0032  clocks=243
ALU 32-bit            OK    result=0001  clocks=498
MLTUL 32x32->64       OK    result=0001  clocks=246
DIVUL 64/32           OK    result=0001  clocks=294
SDRAM 7 MB            OK    result=0000  clocks=1457011
sieve (native)        OK    result=076B  clocks=788597
CRC-16 1 KB           OK    result=EA10  clocks=181494
bubble sort 64        OK    result=5D60  clocks=72318
fib(16) recursive     OK    result=03DB  clocks=118415
memory copy 6 KB      OK    result=FC00  clocks=198055
multiply 16x16 x256   OK    result=D200  clocks=75311
MegaRAM code fetch    OK    result=0B5A  clocks=1102
sieve (Z80 mode)      OK    result=076B  clocks=45566195
sieve (R800 mode)     OK    result=076B  clocks=7333588
native sieve speed: 57.78x Z80 mode, 9.29x R800 mode
RESULT: ALL OK (14 tests)
Press KEY2 to run again, KEY1 to restart.
```

**How to read the output:**
- `result=` is checked against the expected value. Any `FAIL` is a problem.
- **Clocks equal to the simulation:** the `clocks=` numbers should be equal or very close, except the SDRAM line. The logic is synchronous and the SDRAM controller is the same as the model's; small differences can come from the refresh phase.
- **"native sieve speed" line:** compares the sieve in native mode with the same code in Z80 mode and in R800 mode. Those two modes run with the original MSX timing.
- **KEY2:** runs the tests again.
- **KEY1:** restarts everything (SDRAM initialization and firmware copy).

**LEDs** (lit = 0):

| LED | Meaning |
| --- | --- |
| 0 | PLL locked |
| 1 | SDRAM initialized and firmware copied |
| 2 | tests running |
| 3 | **all OK** |
| 4 | **some failure** |
| 5 | blinks: 43.2 MHz clock present |

**If something does not work:**

| Symptom | Probable cause |
| --- | --- |
| Nothing on the serial port and LED 0 off | The PLL did not lock. Check that the `.fs` was programmed. |
| LED 0 on and LED 1 off | The SDRAM did not initialize. Run `r8032_sdtest.fs`. |
| LEDs 0 and 1 on, nothing on the serial port | Wrong serial port (use the second one), or a speed other than 115200. |
| Failure only on the SDRAM line, or wrong results in the following tests | SDRAM phase. Pick a good phase in the sdtest and build the self-test with it: `-DR8032_ST_PSDA=<n>` on the `read_verilog` line of `../pnr/ys_selftest.ys`, then `bash ../pnr/build_bitstreams.sh selftest`. |
| Failure in an instruction test (ALU, MLTUL, DIVUL, sieve...) | Core defect on the real FPGA. Note the line and the `result` value. |

## 5. Self-test I/O map (`r8032_st_io`)

| Port | Function |
| --- | --- |
| 20h (write) | UART TX, with a 16-byte queue |
| 21h (read) | b0 = TX queue full, b1 = TX idle, b2 = KEY2 level, b7 = simulation |
| 22h (write) | firmware LEDs: b0 running, b1 OK, b2 failure |
| 24h (read) | 32-bit clock counter: `INL rr,(C)` with C = 24h reads the 4 bytes; an `OUT (24h)` before restarts the sequence |

The firmware is in `../fw/selftest.asm` and is assembled with the R8032 assembler by `python3 ../fw/build_selftest.py`.

## 6. Gowin EDA (optional)

1. Unzip `R8032_gowin_packages.zip` into `C:\R8032_gowin`. The ROM paths inside the Verilog are `C:/R8032_gowin/<top>/src/`.
2. In each folder (`selftest`, `cart`, `sdtest`), run `run_gowin.bat`. Or create the project in the GUI:
   - Device GW2AR-LV18QN88C8/I7, version C.
   - Files from `src/`.
   - Top `r8032_<top>_top`, SystemVerilog 2017.
   - Pins MSPI, SSPI, READY, DONE and RECONFIG_N as regular I/O.
3. The bitstream is in `proj/impl/pnr/r8032_<top>.fs`.

For another folder, generate the package again:
```
python3 modules/13_soc/gowin/make_gowin_pkg.py --top=selftest <folder> <absolute path of folder/src/>
```

The cartridge package in Gowin uses the original `tangnano20k_cart.cst`, with `LVTTL33`. The open-source flow uses `tangnano20k_cart_oss.cst`, with `LVCMOS33`, because apycula has no `LVTTL33`.

## 7. Status

**REV6 (2026-11-29, not yet programmed on the board):** ALU + JR/JP cc fusion and micro-operation chains at 1 clock. Self-test simulated at 43.2 MHz: 14/14 OK, with the `R8032-REV6` banner. Expected clocks on the native lines: sieve 638,939, CRC-16 169,213, bubble sort 68,080, fib(16) 94,450, copy 181,771, multiply 71,111. The Z80 and R800 modes do not change (sieve 34,174,716 and 5,514,940). Native sieve 53.48× the Z80 mode and 8.63× the R800 mode (REV5 on the board: 43.31× and 6.98×). Gowin packages: `gowin\selftest6` and `gowin\cart6`.

**REV5 hardware test (2026-11-28), Gowin EDA builds:**

- **SDRAM at 57.375 MHz (`sdtest`):** good phases 2–7 and A–D; bad 8–9 and E–1. REV5 uses phase 5 at 57 MHz.
- **Self-test at 57.375 MHz:** **fails.** It restarts by itself during the first test. The Gowin report gives a worst-case Fmax of 32.9 MHz; the slow paths are the fetch (address → cache hit) and the ED decoder → micro-operation ROM address. The nextpnr estimate (66 MHz) proved optimistic.
- **Self-test at 43.2 MHz (`selftest43`, `R8032_ST43`):** **ALL OK (14 tests).** The REV4/REV5 logic works on the board. Native sieve: 789,010 clocks, against 973,876 for REV3 (1.23× faster per clock). Z80 mode: 34,174,735 clocks, the same as REV3. Native sieve 43.31× faster than in Z80 mode and 6.98× faster than in R800 mode.
- **Conclusion:** the default went back to 43 MHz. REV5b shortens the two worst Gowin paths without changing any clock (registered ED length `edl_q`; registered `fa + 4`); the `gowin/selftest57b` package is for measuring the new Fmax in Gowin and testing 57 MHz on the board.


**REV5 (current bitstreams):** no DMA and a 57 MHz clock, with the same clocks per instruction. The expected output above is that of the REV5 simulation. The clocks of the native lines stay equal to REV4's, within ~2 % from the interaction with the SDRAM refresh. The sieve in Z80 and R800 modes takes 4/3 of the clocks, because each T-state now has 16 clocks; so those modes keep the original Z80 and R800 timing. Not yet programmed on the board.

**REV4:** 1-clock floor per simple instruction. The expected output above is that of the REV4 simulation; the native sieve drops from 973 thousand to 772 thousand clocks (44.25× the Z80 mode and 7.14× the R800 mode). The Z80 and R800 modes do not change. REV4 was not yet programmed on the board; the result below is REV3's.

**First hardware test, REV3 (2026-11-28): RESULT: ALL OK (14 tests).** Tang Nano 20K, self-test bitstream, 43.2 MHz.

| Test | Simulation | Board | Difference |
| --- | --- | --- | --- |
| ID port 3DH | 268 | 277 | +9 |
| ALU 32-bit | 478 | 482 | +4 |
| MLTUL | 269 | 257 | −12 |
| DIVUL | 344 | 338 | −6 |
| SDRAM (64 KB sim / 7 MB board) | 1,446,484 | 161,954,176 | 112× for 112× the data (3.75 s) |
| sieve (native) | 973,882 | 973,662 | −0.02 % |
| CRC-16 | 236,594 | 236,576 | −18 |
| bubble sort | 91,223 | 91,226 | +3 |
| fib(16) | 134,383 | 134,383 | 0 |
| memory copy | 266,090 | 266,071 | −19 |
| multiply | 88,839 | 88,812 | −27 |
| MegaRAM fetch | 1,142 | 1,100 | −42 |
| sieve (Z80 mode) | 34,174,761 | 34,174,761 | 0 (exact timing) |
| sieve (R800 mode) | 5,515,732 | 5,515,623 | −0.002 % |

All `result=` values equal the expected ones. The differences of a few dozen clocks come from the phase of the SDRAM refresh relative to the cache misses; the Z80 mode gave exactly the same count as the simulation. Native sieve speed confirmed on the hardware: 35.09× the Z80 mode and 5.66× the R800 mode.

Next step: `r8032_sdtest.fs` (phase window) and `r8032_cart.fs` on the MSX.
