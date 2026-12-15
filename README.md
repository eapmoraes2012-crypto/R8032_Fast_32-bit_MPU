# R8032 Fast 32-bit MPU

Fast 32-bit CPU binary compatible with the Z80 and the R800, on FPGA (Tang Nano 20K, GW2AR-18).

The R8032 is a CPU with **a 32-bit internal datapath and bus**. It runs Z80 and R800 code
with the original MSX timing (Z80 in ROM/DRAM, R800 in ROM/DRAM) and adds a native 32-bit mode with an MMU (Sv32), privilege levels,
16/32-bit integer extensions, a 32 × 32 → 64 multiply / 64 / 32 divide unit and a mini-FPU that computes in the MSX BCD double format (the four operations, R8064-compatible opcodes). Target: an MSX cartridge on the Tang Nano 20K.

**Datasheet:** [docs/R8032_Datasheet.md](docs/R8032_Datasheet.md) (architecture, ISA, memory, interfaces, exceptions, FPGA, verification,
Appendix A instruction descriptions, Appendix D native timing) · complete list of the extension forms:
[docs/R8032_Datasheet_Appendix_C.md](docs/R8032_Datasheet_Appendix_C.md) · MSX software: [docs/R8032_MSX_Software.md](docs/R8032_MSX_Software.md)
· assembler for MSX: [docs/R8032_Assembler.md](docs/R8032_Assembler.md).

**Speed-up techniques** (pipeline, front end, execution, memory, ISA extensions, clock, measured results):
[docs/R8032_Speedup_Techniques.md](docs/R8032_Speedup_Techniques.md) · FPU instructions of the R8032 and the R8064 (flags, Z80 flag mapping,
encodings, clocks): [docs/R8032_R8064_FPU.xlsx](docs/R8032_R8064_FPU.xlsx) · revision log: [docs/R8032_Changes.md](docs/R8032_Changes.md).

## Current status (R8032-REV13, 2026-12-14)

- **Stable base on the board: REV12s, self-test 16/16 at 36 MHz** (Tang Nano 20K, Gowin: 87 % logic, 46/46 BSRAM, Fmax 36.52 MHz).
  Native sieve 574,888 clocks = 16.0 ms, **49.5× the Z80 mode and 8.2× the R800 mode**.
- **Dhrystone 2.1** (SDCC Z80 code, 36 MHz): native **6.42 DMIPS**, 72.9× the Z80 mode, 12.0× the R800 mode.
- **REV12t:** the mini-FPU keeps the four operations, compare, stack/sign operations, FLDM/FSTM/FSPM, FSTSW and FSAVE/FRSTR; FLN/FATN
  (tried in REV12r) did not fit the GW2AR-18 and are undefined ED opcodes again. Gowin packages: `rev12t_st36`, `rev12t_cart2_36`.
- **REV13 (area):** the bank prefixes (ED 0B/0D/0E) and DJNZW, SARB/SHLB/SHRB, INW/INL/OUTW/OUTL, XCHGL, CASL, SVCTX/LDCTX are removed
  (undefined ED opcodes), with the debug residue of the RTL: Yosys −509 LUTs, −38 ALUs, −54 FF. Gowin packages: `rev13_st36`, `rev13_cart2_36`.
- **Pending:** the REV13 Gowin build and self-test on the board (expected 15/15), the cartridge board test on an MSX.

## Earlier status (R8032-REV7, 2026-11-29)

- **REV7 — FPU compatible with the R8064** (`modules/08_fpu/`, build macro `R8032_FPU`): IEEE doubles (53 bits) with the R8064 FPU
  instruction set, plus FATN, FEXP, FPOW and the MSX double conversions FLDM / FSTM / FSPM (also added to the R8064). The same binary
  runs on both CPUs (results equal or 1 ulp apart). The unit (4,847 LUTs) **does not fit the Tang Nano 20K** with the SoC, so the board
  build leaves it out and the FPU opcodes trap (cause 7 with CR14.TE = 1) for software emulation. Board build: 16,806 LUT4 (81 %).
  Datasheet section 5.2.


- **REV6 — fusion and 1-clock chains** (native mode): a single-uop instruction and the JR cc / JP cc after it retire as one micro-operation
  (branch resolved in M); chain micro-operations issue 1 clock apart (second port of the uop ROM); windows from the capture register get the
  lookahead ROM read. Benchmarks **1.13× over REV4/REV5, 3.09× over REV1**; sieve about 1.44× an R800 per clock.

- **REV5b — default clock back to 42.95 MHz:** the 57.375 MHz self-test failed on the board (Gowin worst-case Fmax 32.9 MHz),
  while the REV5 logic passes at 43.2 MHz (14 / 14 OK, native sieve 789,010 clocks). 57 MHz stays an option (`R8032_CLK57`,
  `R8032_ST57`). Two worst Gowin paths shortened with no clock-count change (registered ED length, registered `fa + 4`).

- **REV5 — no DMA, 57.27 MHz:** the DMA is removed (boot copier only, −833 LUTs) and the cartridge clock goes from 42.95 to 57.27 MHz
  (CPT 16) with the same clocks per instruction: native code 1.33× faster in time, Z80/R800 modes with their exact original times.
  Stage A was restructured for timing without changing any clock count. 12,349 LUTs, 76 % of the LUT4, Fmax 62.0 MHz in nextpnr
  (8 % margin). (57 MHz later found to fail on the board: see REV5b.)

- **REV4 — 1-clock issue floor** (native mode): a simple main-page instruction issues in the clock after the previous one, dependent or not
  (lookahead read of the ROMs in stage A, register indices from stage A, X1 bypass of the producer's X2 value). Benchmarks **1.22× over REV3,
  2.74× over REV1**; NOP / dependent LD A,B loops 1.18 clocks per instruction; per clock about 1.19× an R800 on the sieve. 12,924 LUTs,
  79 % of the LUT4, Fmax 55.4 MHz in nextpnr. Details: [docs/R8032_Optimizations.md](docs/R8032_Optimizations.md).

- **Board test files:** [modules/13_soc/tangnano/](modules/13_soc/tangnano/README.md) — ready-to-load bitstreams for the Tang Nano 20K
  (self-test of the bare board over the USB serial, SDRAM phase test, MSX cartridge), openFPGALoader scripts and the test guide.

- **REV3 — faster instruction fetch** (MMU off): pipelined fetch, one 4-byte word per clock; the target of a branch is requested at once
  and in-flight words of the old path are discarded; stage A loaded straight from the fetch data. Benchmarks **1.17× over REV2, 2.24× over REV1**
  (geometric mean). 12,269 LUTs, 75 % of the LUT4, Fmax 61.7–67.0 MHz in nextpnr. Also fixes an inherited bug: code fetched from a MegaRAM bank
  used bank 0. Details: [docs/R8032_Optimizations.md](docs/R8032_Optimizations.md).

- **REV2 — fewer clocks per instruction** (native mode; ISA and Z80/R800 timing unchanged): one micro-operation and one main-page instruction
  every 2 clocks (REV1: 4), merged partial writes forwarded from X2/X3/M, same-clock store/read-hit acks, block-repeat prediction,
  soft skip of CALL cc / RET cc, 16-entry return stack with checkpoint. Six Z80 benchmark programs run **1.92× faster** (geometric mean,
  1.68× to 2.11×). Cost: 11,958 LUTs (REV1 9,167), 73 % of the LUT4, Fmax 51.2 MHz in nextpnr (passes 42.95 MHz). Details:
  [docs/R8032_Optimizations.md](docs/R8032_Optimizations.md).

- **Verified in simulation** (`modules/rt_core.sh`): Z80 against the reference model (36,000 instructions incl. ZEXDOC, 0 divergences);
  100 random free-running Z80 programs; random native 16/32-bit + system programs against a Python model, step by step and free-running;
  governor timing in Z80 and R800 modes; SoC with SDRAM model (protocol checker), MMU Sv32 exceptions 1–14, DMA, exchange window, boot,
  real monitor, cartridge top; MSX tools R8032.COM (17 cases) and R8032AS (cross-checked against the PC assembler, sjasmplus and the RTL ROMs).
- **Area (Yosys 0.71 + nextpnr, REV2):** 73 % of the GW2AR-18 LUT4, 46 % of the flip-flops, 39 of 46 BSRAM (REV1: 60 % LUT4).
- **On the board (2026-11-28):** the self-test passed on the Tang Nano 20K — 14 / 14 tests, clock counts within 0.02 % of the simulation,
  native sieve 35.09× the Z80 mode and 5.66× the R800 mode. **Not yet done:** the cartridge test on an MSX.

## Modules (`modules/`)

| Folder | Contents |
| --- | --- |
| `03_muldiv` | 32-bit multiplier (DSP) and divider |
| `09_core_min` | core RTL (`rtl/`), ROM generators and unit tests (`sim/`), Z80 test (`sim_z80/`), native test (`sim_r32/`), base ED-page tables (`ref_ed/`) |
| `10_mode_gov` | timing governor, modes, MSX system, FIFO interface |
| `10_msx_mem` | MSX memory mapper + MegaRAM |
| `12_z80/ref` | Z80 reference model (z80ref.c) and ZEXDOC, used by the tests |
| `13_soc` | SoC: memory system (MMU Sv32, caches, arbiter, SDRAM), DMA, exchange buffer, slot interface, cartridge/board tops; `fw/` monitor; `msx/` MSX software; `pnr/`, `gowin/` build flows |

## How to run

- Full regression (Linux/WSL: iverilog, python3): `bash modules/rt_core.sh /tmp/out` (add `quick` to skip the long tests) → `/tmp/out/summary.txt`
- ROMs: `cd modules/09_core_min/sim && python3 gen_r32_isa.py && python3 gen_decode_rom.py && python3 gen_roms.py`
- Native random test: `modules/09_core_min/sim_r32/gen_vectors.sh 3000 1 2 3`
- Benchmarks (REV2): `cd modules/13_soc/sim && iverilog -g2012 -o b.vvp tb_bench.v <SoC files> && vvp b.vvp +b=1 +exp=076b` (also in `rt_core.sh`, step `s_bench`)
- Monitor: `python3 modules/13_soc/fw/build_monitor.py`; MSX tools: `sh modules/13_soc/msx/sim/run_tests.sh`, `sh modules/13_soc/msx/asm/run_tests.sh` (need sjasmplus)
- Gowin package: `python3 modules/13_soc/gowin/make_gowin_pkg.py <out_dir> [<absolute path of out_dir/src>]`
- Yosys estimate: `cd modules/13_soc/pnr && yosys ys_cart.ys` (a recent Yosys is needed for Gowin BSRAM inference)

`.mem` files are generated sources: the master copies are in `modules/09_core_min/sim`; `rt_core.sh` copies them to the other folders.
