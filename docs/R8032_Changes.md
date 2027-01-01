# R8032 — revision summary

## REV1 (2026-11-27): 32-bit CPU

### No FPU and no 64 bits
- **No FPU.**
- **No 64-bit instructions** (size Q). The 92 reserved ids are **undefined ED opcodes** (2-byte NOP with TE = 0; cause 7 with TE = 1).
- 4-byte absolute addresses (`LDW/LDL (nnnn)`, 7-byte instructions); 32-bit timer; 64-byte context block.

### 32-bit internal bus
- 64 × 32 register file, 32-bit ALU (2 × 16 in X2/X3), MUL 32×32→64, DIV 64/32.
- 4-byte fetch, queue of 8 32-bit words; LSU in 4-byte words with 4 byte enables.
- 4 KB caches with 16-byte lines (4 × 32 bits); 32-bit `mem_arb5` arbiter; SDRAM BL = 1.
- **Sv32** MMU (2 levels, 32-bit PTE, 4 MB megapages).
- DMA, exchange buffer (4 lanes × 4 KB) and boot (4,096 words) in 32 bits.
- MLTxL/DIVxL in DE:AX; 64-byte SVCTX/LDCTX; ID of port 3DH = **32H**; HELLO signature "R8032".

### Results
| Item | R8032-REV1 |
| --- | --- |
| LUT (Yosys 0.71) | 9,167 |
| Flip-flops | 5,817 |
| BSRAM | 39 / 46 |
| nextpnr, occupancy | 60 % LUT4, 46 % DFF |
| nextpnr Fmax (setup) | 103.6 MHz |
| Default cartridge clock | 42.95 MHz (option 57.27 MHz) |

Full regression in simulation (`modules/rt_core.sh`): **all tests OK** — Z80 vs. reference model (36,000 instructions, ZEXDOC),
100 random Z80 programs, random native 16/32-bit programs vs. the Python model (step by step and free-running), Z80/R800 timing of the
governor, SoC with SDRAM, exceptions 1–14 in Sv32, DMA, window, boot, real monitor, cartridge top, R8032.COM and R8032AS.

### Pending
Test on the MSX (the self-test already passed on the Tang Nano 20K); run board benchmarks; review the assumptions of the extensions before freezing the ISA.

## REV2 (2026-11-27): cycle optimization

Instructions in native mode run in about half the clocks (benchmarks 1.92× faster; NOP 4.12 → 2.18; PUSH+POP 13.2 → 4.5;
CALL+RET 15.2 → 6.9). Cost: 11,958 LUTs (73 % of the LUT4), Fmax 51.2 MHz in nextpnr (passes at 42.95 MHz). ISA and Z80/R800 timing unchanged.
Details in R8032_Optimizations.md.

## REV3 (2026-11-28): faster instruction fetch

- **Pipelined fetch:** with the MMU off, one 4-byte word per clock (before one every 2).
- **Restart after a branch:** the target is requested at once, and the in-flight word of the old path is discarded.
- **Stage A:** loaded straight from the data coming from the cache.
- **Gain:** the benchmarks became 1.17× faster than REV2 and 2.24× faster than REV1.
- **Cost:** 12,269 LUTs, 75 % of the LUT4, Fmax 61.7–67.0 MHz in nextpnr.
- **Inherited defect fixed:** code fetched from a MegaRAM bank always used bank 0.

Details in R8032_Optimizations.md.

## REV4 (2026-11-28): 1-clock floor

- **Simple instructions** (main page, one micro-operation) now go out one per clock in native mode, dependent on the previous one or not.
- **How:**
  - Stage A reads the control ROM and the first micro-operation in the clock the window is loaded (lookahead read).
  - Stage B receives the register indices already computed by A and issues in the first clock.
  - A bypass in X1 hands a dependent instruction the value the previous one has just computed in X2.
- **Gain:** benchmarks 1.22× faster than REV3 and 2.74× than REV1. Loops of NOP, LD A,B and dependent ADD HL,BC: 1.18 clock per instruction (before 2.12). Per clock, the R8032 is about 1.19× faster than the R800 on the sieve (before 0.94×).
- **Cost:** 12,924 LUTs (+655), 79 % of the LUT4, Fmax 55.4 MHz in nextpnr (passes at 42.95 MHz).
- **Still at 2 clocks or more:** micro-operations of a chain, ED instructions (3 clocks), load use (4 clocks).

Details in R8032_Optimizations.md.

## REV5 (2026-11-28): no DMA and 57.27 MHz

- **DMA removed:** only the boot copier remains; CR19–CR30 free; 833 fewer LUTs.
- **Cartridge clock:** from 42.95 to **57.27 MHz** (CPT 16), with the same clocks per instruction. Native code becomes 1.33× faster in time; the Z80 and R800 modes keep the original time.
- **Timing:** stage A was reorganized without changing any clock (lookups in parallel and direct computation of the available bytes). Fmax of 62.0 MHz in nextpnr, with 8 % slack.
- **Self-test:** at 57.375 MHz. The 42.95 MHz cartridge remains available as a fallback (`r8032_cart_43mhz.fs`).

## Files for testing on the Tang Nano 20K (2026-11-28)

Everything is in `modules/13_soc/tangnano/`; the step-by-step guide is the `README.md` of that folder.

**Ready bitstreams**, generated with the open-source flow and with no hold violations:

| File | Content | Fmax (nextpnr) |
| --- | --- | --- |
| `r8032_selftest.fs` | Self-test on the bare board | 80 MHz |
| `r8032_sdtest.fs` | SDRAM phase test | 173 MHz |
| `r8032_cart.fs` | MSX cartridge | 67 MHz |

**New files:**
- **Self-test top** `r8032_selftest_top`: UART over USB, LEDs, KEY1/KEY2 and a clock counter.
- **Firmware** `fw/selftest.asm`: 14 tests, among them 7 MB of SDRAM, the benchmarks and the sieve in Z80 mode and in R800 mode. It was simulated on the full SoC, with 14/14 OK.
- **Script** `pnr/build_bitstreams.sh`: full open-source flow, Yosys → nextpnr → gowin_pack.
- **Gowin EDA packager**: now generates packages for the three tops (`--top=`).

**New regression tests:**
- `s_jrw_back`: backward `JRW`, a direction the random tests did not cover.
- `s_selftest`: the full self-test, optional, enabled with `SELFTEST=1`.

## REV5b (2026-11-28): default clock back to 43 MHz

- **Board:** the self-test at 57.375 MHz fails (restarts in the first test); at 43.2 MHz it passes with 14/14 OK. The Gowin report gives 32.9 MHz worst case; nextpnr (62–66 MHz) was optimistic.
- **Default:** cartridge 42.95 MHz and self-test 43.2 MHz (CPT 12). The 57 MHz option stays with `R8032_CLK57` / `R8032_ST57` and `make_gowin_pkg.py --clk57`; `R8032_CLK43` and `R8032_ST43` go away.
- **Timing, without changing any clock:** the ED instruction length reaches stage A from a register (`edl_q`, an LUT copy of the length field of the control ROM); the next fetch address `fa + 4` is in a register (`fa4`). The quick regression gives results identical to REV5, clock by clock.

## REV6 (2026-11-29): ALU + branch fusion and 1-clock chains

- **Fusion:** a simple instruction followed by JR cc / JP cc goes out as a single micro-operation; the branch is resolved in M with the registered F.
- **1-clock chains:** second port on the micro-operation ROM; PUSH, POP, CALL, RET, LDIR etc. issue one micro-operation per clock.
- **Front end:** the window coming from the capture register also gets the lookahead read of the ROMs.
- **Gain:** benchmarks 1.13× over REV4/REV5 (3.09× over REV1); sieve 1.44× the R800 per clock.
- **Cost:** about +250 LUTs, +350 flip-flops, 40 BSRAM (39 before).

## REV6b (2026-11-29): timing without changing clocks

- Critical paths of stage A shortened by speculation (window base, load and control computed for the candidates and chosen later),
  registered "fits in the queue" signal, next PC of the fusion delayed one clock; the `^dbg_pc` of the tops is gone.
- **No clock count changes** (benchmarks and z80rand identical to REV6). Work stopped on request before the routed comparison.

## REV7 (2026-11-29): 64-bit FPU compatible with the R8064's

- **Optional FPU** (`modules/08_fpu/`, macro `R8032_FPU`): ST0–ST7 stack of IEEE doubles (53 bits), the same instructions, encodings,
  status word, memory formats and FSAVE/FRSTR block as the R8064 FPU, and the same internal programs (`gen_fpu_prog2.py`).
  **An R8032 binary that uses the FPU runs unmodified on the R8064** (on the R8064 with 64 bits: equal results or 1 ulp apart; `08_fpu/cross/`).
- **New instructions on both CPUs:** FATN (ED BC 44), FEXP (ED BC 45), FPOW ST0,ST1 (ED BC 46: ST0 := ST0 ^ ST1),
  FLDM (HL) (ED BC 50: loads an MSX double), FSTM / FSPM (HL) (ED BC 51 / 52: stores ST0 as an MSX double).
  They cover the MSX math-pack: DECADD/DECSUB/DECMUL/DECDIV, DBLEXP, SIN, COS, TAN, ATN, LOG, SQR, EXP.
- **Area:** the unit alone has 4,847 LUTs, 994 ALUs, 855 FF, 5 MULT18X18, 2 BSRAM. **It does not fit the Tang Nano 20K** together with the SoC
  (the cartridge would reach 22,958 LUT4 of 20,736). So **the board build does not include the FPU**: the FPU opcodes decode as undefined
  ED opcodes of the real size — cause 7 with CR14.TE = 1 (for software emulation), otherwise they are skipped. Board build: 16,806 LUT4 (81 %).
- **Assemblers:** R8032AS / asmref accept all the FPU instructions; R8064AS also got the six new ones.
- **R8064:** `fpu_unit.v` with a 1,024-word ROM, the new step types and the new commands; ids 296–301 in the decode; unit and core
  tests (random programs with FPU) passing.
- **Verification:** arithmetic core against an exact model (120,000 vectors); unit against the command model (over 55,000 commands on the R8032,
  over 36,000 on the R8064); random programs on the core with FPU and without FPU; full regression (`rt_core.sh`) OK.

## REV7b (2026-11-29): no multiprocessing

- **WAKE (ED 23) removed:** the R8032 has a single core, and WAKE was a NOP reserved for a multicore version. ED 23 is now an undefined
  ED opcode (2-byte NOP with TE = 0; cause 7 with TE = 1), like the Q ids; 49 reserved ids.
- **Datasheet:** chapter 16 (multiprocessing) removed.
- **Kept:** FENCE and ISYNC (NOPs, compatibility with the R8064), CASL and XCHGL (atomic, used in multitasking), STDBY.
- R8032AS assembler without WAKE; assembler tests, ROM and full regression redone.

## 32-bit multiply and divide (2026-12-03)

- **Syntax:** `MLTSL/MLTUL LAX,rr` → DE:AX ← AX × rr (64-bit product); `DIVSL/DIVUL DE:AX,rr` → AX ← DE:AX / rr, DE ← remainder.
  The implicit operand remains optional (`MLTUL BC`, `DIVUL BC`). DIVSL/DIVUL and MLTSL/MLTUL also accept the explicit spelling
  `LDE:LAX,rr` (only in the L forms; `DIVUW LDE:LAX,rr` gives an error). Examples and self-test written as `DIVUL LDE:LAX,LBC` (same binary). On the R8032 only the written form changes: same encoding, same hardware
  (the self-test binary comes out identical).
- **R8064:** the same four instructions now use DE:AX as on the R8032 (before the whole result went to QA: 64-bit product in QA;
  division of QA with {remainder, quotient} in QA). The 32-bit writes preserve the upper 32 bits of AX and DE, like every L write on the R8064.
- R8032AS and R8064AS assemblers updated (R8064AS accepts `DE:AX` as a synonym of `DX:AX`); assembler tests, random R8064 programs
  (10 seeds) and the R8064 core regression OK.
- **Appendix C** without the FPU instructions: they are only in section 5.2 of the datasheet (and in the opcode table 5.1). The appendix lists 140 forms.

## REV8 (2026-12-03): back to the REV5b core

- **On the board, the REV6/REV6b core did not work.** The REV7 self-test hung before the header (Gowin builds) or gave ALU FAIL
  (open-source flow). Diagnosis with the same SoC and the same ROMs: with the REV5b core, 14/14 OK; with the REV6 core, it hangs with no output.
  REV6 variants: without the capture-window lookahead read, it prints only the characters in even positions (an instruction executed
  twice); with 2-clock chains, it hangs; without fusion, it was not tested. Cause not found.
- **REV8 = the REV5b core, no FPU:** the first REV8 (REV5b core + FPU wiring) gave garbage on the serial port; so the FPU left the
  R8032 for good. The core is exactly REV5b's (that of diag A, 14/14 on the board). The 44 FPU ids become reserved ids (undefined ED opcodes:
  2-byte NOP with TE = 0, cause 7 with TE = 1), like the Q ids and WAKE: 93 reserved ids. R8032AS no longer accepts the FPU
  instructions; the datasheet loses the FPU section (5.2 says only that there is no FPU). WAKE stays removed and today's assembler changes stay.
  The REV6 gains (1.13× in the benchmarks) go away; times = REV4/REV5. The R8064 keeps its FPU, with the six new instructions.
- The REV6/6b/7b core is kept as a backup. Full quick regression and random programs (with and without FPU) OK.
- **Board (2026-12-04):** REV8b passes the self-test **14/14 at 27 MHz** (`r8032_selftest_rev8b_27mhz.fs`, CPT 8; the sieve in Z80 mode takes
  22,783,285 clocks = 2/3 of the CPT 12 count, exact Z80 time). The 43.2 MHz bitstream of the same REV8b gives garbage on the serial port, and diag A
  (same core, another build) passes at 43.2 MHz: the logic is right and the failure is one of **timing** (paths at the limit at 43 MHz; nextpnr
  is optimistic, Gowin already gave −7.65 ns of slack for REV5b). Programming: use `openFPGALoader --freq 1M` (at 6 MHz the USB failed).
- **REV8 default clock (2026-12-04): 28.64 MHz on the cartridge** (14.318 MHz × 2, CPT 8, an exact multiple of 3.58 MHz) and **27 MHz in the self-test**
  (28.64 MHz cannot be made from the 27 MHz crystal: PFD < 3 MHz; the self-test at 27 MHz passed 14/14 on the board). 42.95 / 43.2 MHz remain an option
  (`R8032_CLK43` / `R8032_ST43`; `make_gowin_pkg.py --clk43`). Z80 mode with exact time; in R800 mode, at CPT 8 one R800 cycle = 4 clocks,
  the core floor in the governed modes: the R800 sieve became about 7 % slower than a real R800 (983 thousand cycles against 919 thousand).
  The self-test identifies the clock (port 21h bit 5) and prints "27 MHz"; header "R8032-REV8".
- **Board (2026-12-04, 15:54): REV8 with the new default (`r8032_selftest_rev8_27mhz.fs`, 27 MHz, CPT 8): 14/14 OK.** Native sieve 789,499 clocks,
  28.85× the Z80 mode and 4.98× the R800 mode. REV8 is the new stable base.

## REV9 (2026-12-04): REV6 core with the REV8 ISA and clock

- **Diag B (REV6 core) at 27 MHz: 14/14 OK on the board.** REV6 was logically correct; the failures were timing ones at 43 MHz.
  Native sieve 639,649 clocks against REV8's 789,499 (1.23×); fib(16) 1.25×; CRC-16 and memory copy 1.09×.
- **REV9 = the REV6 core** (ALU + branch fusion, 1-clock chains, capture-window lookahead read) **+ the REV8 ISA** (no FPU,
  no WAKE) **+ the REV8 clock** (28.64 MHz on the cartridge, 27 MHz in the self-test, CPT 8). Random programs (5 seeds) and full quick
  regression OK; `tb_wait` times equal to REV6's (PUSH+POP 2.49, CALL+RET 4.25 clocks). REV8 stays as a backup.
- Bitstreams: `r8032_selftest_rev9_27mhz.fs` and `r8032_cart_rev9_28mhz.fs`, no hold violations.
- **Board (2026-12-04, 17:15): REV9 self-test at 27 MHz: 14/14 OK.** Native sieve 640,013 clocks (35.59× the Z80 mode, 6.14× the R800 mode). REV9 is the new stable base.

## REV10 (2026-12-04): more instructions per clock (REV9 + three improvements)

- **ED page decoded ahead** (`R8032_NO_EDLA` turns it off): the ED decoder reads the bytes of the window in the clock it enters
  stage A; the ED instruction goes to B in 2 clocks instead of 3. ADDL / LDL HL,(DE): 3.06 → 2.12 clocks; LDL imm32: 3.22 → 2.44.
- **Forwarded flags** (`R8032_NO_FFWD`): ADC/SBC, RL/RR and DAA right after a flag-changing instruction receive the new flags from X3
  (without waiting for F): 1 clock instead of 2. Conditional branches still read F.
- **Load-use in 3 clocks** (`R8032_NO_LDF`): bypass from M to X1 (zm_*): the instruction that uses the value of a load / IN / MUL-DIV read
  goes out 3 clocks after it (before 4).
- Benchmarks (simulation, clocks): sieve 614,721, CRC-16 145,362, bubble 61,929, fib(16) 89,621, copy 129,403, multiply 62,551:
  1.08× over REV9 and 1.21× over REV8 (geometric mean). CALL+RET 4.00 clocks, CALLL+RETL 4.17.
- Verification: full quick regression, 30 random native programs, 200 random Z80 programs: all OK.
- **Board (2026-12-04, 22:41): REV10 self-test at 27 MHz: 14/14 OK.** Over REV9 on the board: sieve 640,013 → 623,562 (1.03×), CRC-16 1.07×,
  bubble 1.10×, fib 1.05×, copy 1.04×, multiply 1.14×, 7 MB SDRAM test (LDL code) 167.4 M → 131.8 M clocks (1.27×).
  Native sieve 36.53× the Z80 mode and 6.30× the R800 mode. REV10 is the new stable base.

## REV11 (2026-12-05): 35.8 MHz (CPT 10)

- **Default clock:** cartridge **35.7955 MHz** = 14.31818 × 5/2 = 3.579545 × 10 (SRC 7, exact); self-test **36 MHz** = 27 × 4/3 = 3.6 × 10
  (SRC 6). Options: `R8032_CLK28` / `R8032_ST27` (CPT 8), `R8032_CLK43` / `R8032_ST43` (CPT 12), `R8032_CLK57` / `R8032_ST57` (CPT 16).
  `make_gowin_pkg.py --clk28 / --clk43 / --clk57`. SDRAM phase 13 at CPT 10. Port 21h bit 4 = 36 MHz; header "R8032-REV11".
- **Timing cuts (without changing the architecture):** (1) the length field of the control ROM (`len1`, the stage A loop) became generated logic
  (`r8032_clen_lut` in `r8032_decode_rom.v`; Gowin put it in a BSRAM, 2.3 ns clock-to-out); (2) a private copy of `flush_q` for the fetch
  request (`flush_qf`); (3) the M to X1 bypass (REV10) no longer feeds the address / destination adders (`opa_ea`): operand A used
  as an address or branch destination waits 4 clocks after a load again.
- **Gowin EDA:** Fmax 34.96 MHz (REV10) → **36.003 MHz** (REV11), no negative paths at 36 MHz. Clocks: only fib(16) +3.5 % (92,812).
- **Board (2026-12-05): self-test at 36 MHz (Gowin bitstream): 14/14 OK.** Native sieve 608,915 clocks = 16.9 ms (REV10 at 27 MHz:
  23.1 ms; REV5b at 43.2 MHz: 18.3 ms); 46.77× the Z80 mode and 7.74× the R800 mode. Z80 sieve 28,478,966 clocks = 10/12 of the CPT 12 count
  (exact Z80 time). Cartridge package at 35.8 MHz for Gowin: `gowin/rev11_cart36` (on the PC).

## REV12 (2026-12-06): 43.2 MHz with the REV10/11 clocks

- **ED decoder** always reads the candidate window (chosen by registers, with the same rules as the load); the late load decision
  only marks `edp`. Results of the decoder of the instruction in A kept (idh, illh, edl_q, bkh, lenh). Prefixes (bank + DD/FD) added
  once at the load (`pfxa`). Same clock counts.
- **Gowin at 43.2 MHz: 37.17 MHz** (REV11: 36.00). Three families of paths remain at −3.6…−3.8 ns: (1) fetch address → MSX mapper
  translation → comparison with the in-flight word (`i_match`) → `got` → stage A loads / instruction cache address; (2) forwarded
  flags: high sum of X3 → carry of X2 → sum of X2 → X1 bypass → destination adder; (3) length loop → next position → aligner →
  load decision → ROMs (the stage A loop).
- **(2) fixed right after:** only C, H and N are forwarded, and only from 8/16-bit writers; C comes from the registered low half (`cf_nb`),
  without going through the high sum. 32-bit writers wait 2 clocks again. Random tests OK; Gowin not yet run.
- **Family (1) fixed** (`VMATCH`): the memory compares the in-flight word with the request by the core's UNTRANSLATED address (`ipv`
  kept together with `ipa`); `ipv_ok` is cleared on every possible translation change (`i_vchg`: any I/O write, MegaRAM bank write,
  native mode or MMU change), and then the word is requested again. Same clock counts.
- **Family (3), first step — length predecode:** each queue byte receives, when the word arrives, the length of a main-page / CB / DD-FD
  instruction that starts there (`plf`: 2 bytes are enough; the last byte of the word is completed when the next one arrives). Stage A reads
  the length from a register indexed by `apos` (the loop start is no longer mainc_q + prefixes); ED pages still go through the decoder.
  Simulation check: the predecoded length is compared with the decoded one at every instruction; quick regression, 50 random Z80 programs
  and benchmarks: identical, same counts. Gowin package: `gowin/rev12c_st43`.
- **REV12e — length and next position in registers:** the predecoded length of the instruction in A (`alen_q`) and the position of the next one
  (`nq` = position + length) are loaded together with A: the length is looked up in parallel at the candidate positions (all coming from
  registers: `cpos`, `alo`, `nq`; the fetch data is predecoded directly) and chosen at the end. The stage A loop starts at a
  flip-flop, without the 32-input mux or the adder. After an ED instruction, the length is looked up at as = 0. Gowin: **41.06 MHz**
  (TNS −1060 → −68.7; 757 → 133 paths).
- **REV12f — the last three paths:** (1) ED: `apf` = registered position + prefixes; the next position of an ED instruction is `apf + edl_q`
  (a single addition, without the `clen_rawa` mux); (2) the forwarded flags of X3 no longer wait for the mispredicted-branch test in M (`br_fm`; in that case
  the younger instructions are discarded anyway); (3) the instruction cache address no longer waits for the invalidation comparison
  of self-modifying code nor for the cache `ready` (if they block the request, the cache does not accept it). Verification: 4 R8032 seeds, 6 random
  Z80 ones, full quick regression, benchmarks and CPI identical (one more simulation check: the new position is compared with
  position + length at every instruction).
- **Gowin REV12f: 43.202 MHz at 43.2 MHz, with no setup or hold violations** (worst-path slack 0.001 ns: ED length → micro-operation
  ROM / window). Logic 72 %, BSRAM 46/46.
- **Board (2026-12-06, 15:47): REV12f self-test at 43.2 MHz (`gowin/rev12f_st43/impl/impl/pnr/impl.fs`): 14/14 OK.** Native sieve
  608,979 clocks = **14.1 ms** (REV11 at 36 MHz: 16.9 ms; 1.20×); CRC-16 166,165, bubble 61,952, fib(16) 92,871, copy 174,733,
  multiply 65,129 clocks. Z80 sieve 34,174,700 clocks = 0.791 s (the same time as REV11: exact Z80 time); native sieve
  **56.11× the Z80 mode and 9.05× the R800 mode**. REV12f is the new stable base.

## REV12g (2026-12-06): memory system and stage A slack

- **Burst line fill:** the cache requests the 4 words of the line in a single request; the SDRAM gets one READ per clock (same
  open row). A cache miss dropped from ~28 to ~12 clocks.
- **Speculative data-cache read:** the load in X3 offers the address of its word (translated by a copy of the mapper); in a clock in which
  the cache read port is free, the word and the tag are read. In the first clock of the load in M, a hit is answered at once (without the
  wait clock). Native mode only, MMU off, not crossing a word; cancelled if there is a mapper / mode write in the same clock.
- **Stage A:** the next position of an ED instruction is a register too (added in the clock the decoder ROM output comes out).
- **Default clock:** cartridge 42.95 MHz and self-test 43.2 MHz (CPT 12); 35.8 / 36 MHz stay in `--clk36` (`R8032_CLK36` / `R8032_ST36`).
- Simulation: sieve 614,721 → 580,818 (−5.5 %), bubble −7 %, fib −5.3 %, copy −12.4 %, CRC −1.4 %; random programs with and without the
  speculation give the same final state. Gowin: **43.47 MHz** (slack +0.141 ns), logic 75 %.
- **Board (2026-12-06, 19:07): 14/14 at 43.2 MHz.** Native sieve 574,249 clocks = 13.3 ms (REV12f: 608,979); **59.51× the Z80 mode and 9.57× the
  R800 mode**; memory copy −9 %, bubble −7 %, fib −5 %.

## REV12h–REV12k (2026-12-06/07): BCD mini-FPU

- **New unit** `modules/08_fpu/bcd/rtl/fpu_bcd.v`: ST0–ST7 stack of MSX doubles (BCD, 14 digits), the four operations with
  correct rounding at the 14th digit (half to even), FCOM/FCOPP, FLD/FXCH/FSTP STn, FCHS, FABS, FLD1, FLDZ, FINIT, FLDM/FSTM/FSPM (HL),
  FSTSW, FSAVE/FRSTR. **The same opcodes and commands as the R8064 FPU**: the program runs the same on the R8064 (there in binary, possibly differing in the last digit).
- The other R8064 FPU instructions (square root, FRINT, transcendentals, constants other than 0 and 1, binary and integer loads/stores) are undefined
  ED opcodes on the R8032: 2-byte NOP, or cause 7 with CR14.TE = 1 (software emulation). 76 reserved ids.
- Special cases: a single zero; overflow → OE + PE and ±0.99999999999999E+63; underflow → UE + PE and 0; x/0 → ZE and ±max; 0/0 → IE and the indefinite
  value FFFFFFFFFFFFFFFF.
- Hardware: one 16-digit BCD adder (binary carry chain with +6), digit-by-digit control; FADD 4–25 clocks, FMUL average 23 / max. 146,
  FDIV average 21 / max. 157. Yosys: ~2,950 LUT + 580 ALU.
- Verification: unit against the model (`bcd_model.py`, exact rational arithmetic) in ~300 thousand commands (including ties, cancellation, limits);
  core with random programs with FPU (`FPU_PESO=80`), full quick regression, R8032AS assembler (FPU forms back, all tests OK).
- Self-test: 15th test, harmonic sum 1/1 + … + 1/200 in BCD (H(200) = 5.8780309481215).
- **Fix (found by the self-test simulation):** the FPU commands were fired in X1, including on the speculative path after a branch
  not yet resolved (the FLD1 at the top of the loop ran once more after the DJNZ). Since the FPU has state, now the FPU uops only act
  when they ENTER M (in order; a branch resolved in M kills X3, an exception in M kills the instruction); the operands (A and n) travel along the
  pipeline (fa_x2/x3, fn_x2/x3) and the FPU has result latches of its own (fpd, fp_q0, fp_q1), separate from MUL/DIV. Self-test simulated:
  FPU OK, 28,881 clocks.
- **Gowin with the FPU (REV12i, parallel unit):** it fits (logic 91 %), but Fmax **36.3 MHz** at 43.2 MHz (congestion: the core paths
  got longer; and one FPU path, rounding → wd). **REV12j:** compact version with 4 digits per clock
  (`fpu_bcd_compact.v`: 3 shift registers of 16 digits, 4-digit BCD adder; FMUL ~250 and FDIV ~500 clocks on average; Yosys
  2,180 LUT + 390 ALU): logic 86 %, Fmax **39.9 MHz** — still does not close 43.2. Self-test simulated with it: FPU OK, 133,175 clocks.
- **REV12k (choice: the fastest option in practice):** parallel (fast) FPU and default clock back to **35.8 MHz (cartridge) / 36 MHz
  (self-test)**, CPT 10. 43 MHz: `--clk43` (`R8032_CLK43` / `R8032_ST43`) with `--nofpu` (`R8032_NO_FPU`) = REV12g. Gowin packages:
  `gowin/rev12k_st36` and `gowin/rev12k_cart36`.

## REV12l–REV12o (2026-12-07): attempt at 43 MHz with FPU and closure at 28.64 MHz

- **REV12l (compact FPU at 43.2 MHz, Gowin options):** default 39.88 MHz; Place Option 1: 40.38 MHz (−1.6 ns on the worst path);
  Place 2 + Route 1: 30.85 MHz (congested, 26 min of routing). The Gowin options do not close 43.2 MHz.
- **REV12m (timing, same clock counts):** (1) the memory compares the in-flight word with the two candidates of the fetch
  address (`fa` and the flush destination, `i_vx`) and chooses afterwards, instead of comparing the address already multiplexed by `flush_qf` (`VMATCH = 2`); the
  `flush_qf` left the worst paths; (2) the forwarding selector of the X3 flags (`fw_x3`) and the carry source (`ck_x3`) are decoded
  when the uop enters X3. Full regression OK, benchmarks identical to REV12g. Gowin (compact FPU, 43.2 MHz): **38.64 MHz** — the
  remaining path is X3 → carry of X2 → ALU of X2 → bypass to the address/destination adder in X1 → `tgt_x2` (three adders in the same
  clock), with the FPGA at 91 % of the CLS.
- **Decision: safe clock of 28.64 MHz** (cartridge, CPT 8, 14.31818 × 2) and 27 MHz in the self-test (`--clk28`).
- **Board (2026-12-07, 19:32): REV12n (fast FPU + REV12m) at 27 MHz: 15/15 OK.** Gowin: Fmax 33.61 MHz (24 % slack at 27 MHz and 17 %
  at 28.64 MHz), logic 91 %. Native sieve 583,710 clocks = 21.6 ms; FPU (harmonic sum) 28,879 clocks; Z80 sieve 22,783,165 clocks (8/12 of the
  CPT 12 count: exact Z80 time); native sieve **39.03× the Z80 mode and 6.70× the R800 mode**. The sieve in R800 mode (3,913,543 clocks) is
  ~6.7 % above the time of a real R800 at CPT 8 (floor of 4 clocks per R800 cycle), as in REV8.
- **Self-test:** the "native sieve speed" line read the old table positions after the FPU test entry (it printed 0.04× / 39.03×);
  fixed (`TZ80` = test 13, `TR800` = test 14).
- **Cartridge audit:** no large unused block (core ~9 thousand LUT, fast FPU ~3 thousand, caches ~1.3 thousand, MMU ~670, SDRAM + arbiter
  ~800, divider ~560, mapper + MegaRAM ~440, governor ~310, FIFO ~200). Unused on the cartridge, but small: VDP pause in R800 mode
  (~25 LUT); the slot window and the external `irq` are already removed by synthesis.
- **REV12o: the compact FPU is the default** (`R8032_FPU_FAST` / `make_gowin_pkg.py --fpuf` chooses the fast one). Measured latencies (12 thousand commands,
  0 errors): compact FADD/FSUB 28, FMUL 264 (max. 669), FDIV 552 (max. 982) clocks; fast 18 / 67 / 79. Even the compact one is ~10× faster
  than the math-pack in software running on the R8032 itself. Gowin packages: `gowin/rev12o_st27` and `gowin/rev12o_cart28` (28.64 MHz).
- **Board (2026-12-07, 20:24): REV12o (compact FPU) at 27 MHz: 15/15 OK.** Gowin: Fmax 32.79 MHz (logic 88 %, CLS 92 %). FPU (harmonic sum)
  133,175 clocks = 4.9 ms (same as the simulation; fast FPU: 28,879); the other tests with the same clocks as REV12n; speed line
  fixed: **39.03× the Z80 mode and 6.70× the R800 mode**.

## REV12p (2026-12-07): 35.8 / 36 MHz with the compact FPU

- Same RTL as REV12o (compact FPU, REV12m fixes, declaration of `ic_mbst`/`dc_mbst` before the caches), clock back to CPT 10:
  cartridge **35.7955 MHz**, self-test **36 MHz** (the RTL default; packages `gowin/rev12p_cart36` and `gowin/rev12p_st36`).
- **Gowin (self-test at 36 MHz): Fmax 37.95 MHz**, worst path +1.43 ns, logic 87 %, CLS 92 % (with the 27 MHz target the same logic gave 32.8 MHz:
  Gowin only tries as far as the target).
- **Board (2026-12-07, 21:10): 15/15 at 36 MHz.** Native sieve 582,591 clocks = **16.2 ms** (REV12o at 27 MHz: 21.6 ms; 1.33×); FPU 133,185 clocks
  = 3.7 ms; Z80 sieve 28,478,895 clocks (10/12 of the CPT 12 count: exact Z80 time); R800 sieve 4,704,656 clocks; native sieve
  **48.88× the Z80 mode and 8.07× the R800 mode**. REV12p is the new stable base.

## REV12q (2026-12-08): 16 KB MSX window on the R8032's own board

- **New top `r8032_cart2_top`** (R8032 cartridge board): the V9968 signals on the same pins, plus A8–A15 (pins 51–56, 25, 26), /SLTSL
  (pin 20) and the activity LED (pin 79; lit ~60 ms on each MSX access to the ports or to the window). The converters' OE goes to ground on the board;
  no observation pins. Pin file `tangnano20k_cart2.cst`; package `make_gowin_pkg.py --top=cart2` (`gowin/rev12q_cart2_36`).
  Not pin-compatible with the V9968 (there pin 20 is the OE): one bitstream per board; the V9968 one works on the new board, without the window.
- **MSX window** (`r8032_slot_win`): 8000h–BFFFh of the cartridge slot = the 16 KB exchange buffer, with no WAIT (read ~3 clocks after the
  synchronized /RD, ~85 ns at 35.8 MHz). It only holds while the MSX owns the window (WINDOW = 1); with the R8032 as owner, reads give FFh and writes are
  ignored. Outside page 2 or without /SLTSL the cartridge does not drive the bus. The direction line (and /BUSDIR) follows the window reads.
- **The core sees the buffer** at physical 800000h–FFFFFFh (mirrored every 16 KB; `r8032_memsys` XB = 1): 32-bit data access with
  byte enables, uncached, 1 access clock + ack (MMU off or translated address). Instruction fetch from there is not supported.
- **Port EDh** reads 57h ('W') on the new board (0 on the others). The monitor detects it and answers HELLO with features 07h (b0 window); WPUT/WGET
  copy between the window and the SDRAM with the CPU (32-bit LDL), with CRC.
- **Simulation:** `tb_cart2_win` (MSX with Z80 memory cycles on the window + ports): HELLO 07h, MSX fills the window, WPUT of 256 bytes → SDRAM with
  the right CRC, WGET SDRAM → window read by the MSX, read with the R8032 as owner, bus released outside the window: OK. Quick regression and
  `tb_cart_mon` (V9968, both parts) OK. The path with the MMU on (address translated to 800000h) does not have its own test yet.

## REV12r (2026-12-09): FLN and FATN in the mini-FPU

- **Instructions:** FLN (ST0 := ln ST0, ED 93, id 52) and FATN (ST0 := atan ST0, radians, ED BC 44, id 296), the R8064 encodings. Only in
  the compact unit (default); the fast one (`R8032_FPU_FAST`) answers with the indefinite value and IE. R8032AS assembler: `FLN`, `FLN ST0`, `FATN`,
  `FATN ST0`; Appendix C regenerated (FLN left the list of reserved ids).
- **Algorithm** (`08_fpu/bcd/ref/bcd_trans.py`, step-by-step model of the hardware): ln by decimal pseudo-division (v × (1 ± 10^-k), v in [0.2; 2),
  residue scaled by 10^j to keep the precision near x = 1) + e'·ln 10 from a table and the unit's FADD; atan by vectoring ((X, Y)
  rotated by atan 10^-k; |x| ≥ 1: π/2 − atan(1/|x|), with Y = 1.0 represented as register 0 + a mark when 1 ≤ |x| < 5). Sum of the
  constants by Horner (carry digit kept). ROM of 56 constants of 16 digits (`gen_trans_rom.py`).
- **Precision:** within 0.7 ulp, about 98 % correctly rounded (60-digit reference, random and edge values).
- **Latency (clocks, unit):** FLN average ~680 (max. ~1,560), FATN ~930 (max. ~3,400).
- **Hardware:** operand X = Q and destination Q in the adder step, constant "1 at digit p" (generalizes the rounding), copies to B, shift
  with zeros and a rounding digit, register D (16 count digits). Yosys (unit alone): ~3,740 LUT + 615 ALU (before ~2,170 +
  388).
- **Verification:** unit against the model bit by bit (~92 thousand FLN/FATN commands + mixed sequences + old vectors: 0 errors); core with
  random programs with FLN/FATN (`FPU_PESO=80`, 10 seeds, step by step and free-running: OK); `sim_r32/vec` vectors regenerated (ED 93 stopped
  being an undefined opcode); quick regression OK; assembler (`run_tests.sh`) OK.
- **Self-test:** 16th test "BCD FPU FLN/FATN x16" (8 FLN + 8 FATN; HL = XOR of the result words, expected 2F39h). Simulated on the full
  SoC: OK, 18,635 clocks for the 16 operations (with the loads and stores).
- **Gowin:** packages `gowin/rev12r_st36` and `gowin/rev12r_cart2_36`.

## Measurement (2026-12-09): code written for the R8032 × the same algorithm in Z80 code

The six benchmarks of `13_soc/sim/bench/bench.asm` rewritten with R8032 instructions (`bench/bench32_1..6.asm` → `b21..b26.hex`: 16/32-bit
operations on any pair, 32-bit LDL, DJNZW, MLTUB/MLTUW), same work and same RESULT; full SoC, native mode, clocks (`tb_bench`):

| Benchmark | Z80 code | R8032 code | Gain |
| --- | --- | --- | --- |
| Sieve (8,190) | 580,818 | 412,545 | 1.41× |
| Bitwise CRC-16 (1 KB) | 143,356 | 126,728 | 1.13× |
| Bubble sort 64 + weighted sum | 57,628 | 45,142 | 1.28× |
| Recursive fib(16) | 87,900 | 87,900 | 1.00× |
| 6 KB copy + sum | 113,361 | 68,653 | 1.65× |
| 256 16×16 multiplies | 62,216 | 5,673 | 10.97× |

Geometric mean 1.83× (1.28× without the multiply). ED instructions cost 2 clocks or more, so replacing several 1-clock Z80 instructions
by one ED instruction yields little; the large gain comes from what the Z80 does not have (multiply, divide, FPU) and from moving 32 bits at a time.

## Measurement (2026-12-09): Dhrystone 2.1

Original Dhrystone 2.1 (`13_soc/sim/dhry/`: `dhry_1.c`/`dhry_2.c`/`dhry.h`; only the K&R definitions became ANSI, which SDCC 4.2 requires,
and `main` was replaced by one that marks the start at 80h, runs N loops and checks the final values → RESULT=600Dh). Compiled with
`sdcc -mz80 --opt-code-speed` — **pure Z80 code** (there is no C compiler with the R8032 extensions). The same binary runs in the three
SoC modes (`build.py` only changes the mode-switch header); 36 MHz clocks measured in `tb_bench` between the start and the end:

| Mode | Loops | Clocks | Clocks/loop | Dhrystones/s | DMIPS (÷1757) | Relative to Z80 |
| --- | --- | --- | --- | --- | --- | --- |
| Z80 (equivalent to a 3.58 MHz Z80) | 10 | 2,327,949 | 232,795 | 155 | 0.088 | 1× |
| R800 (equivalent to the turbo R's R800) | 50 | 1,914,719 | 38,294 | 940 | 0.535 | 6.1× |
| Native, 36 MHz | 200 | 638,235 | 3,191 | 11,281 | **6.42** | **72.9×** |

In native mode: 250,860 Z80 instructions, CPI 2.54 (12.0× the R800 mode). With code written for the R8032 the benchmarks above gained 1.28×
(mean without the multiply); a compiler that used 32-bit pointers and arithmetic could take Dhrystone to something like 8 DMIPS,
but that is an estimate, not a measurement. To reproduce: `cd 13_soc/sim/dhry && python3 build.py` and
`vvp … tb_bench +hex=dhry/dn.hex +words=662 +exp=600d` (likewise `dr`, `dz`).

## REV12s (2026-12-09): FLN / FATN become a build option

- **Gowin REV12r (self-test 36 MHz): did not fit** — logic 20,511/20,736 (99 %), CLS 100 %, error PR0003 (99 LUTs unplaced). The unit with
  FLN/FATN has ~1,600 more LUTs than the REV12p compact one.
- **Default back to the REV12p compact FPU** (`fpu_bcd_compact.v`, the one that passed 15/15 on the board); in it FLN and FATN give ST0 := indefinite, IE
  (+ SF with an empty stack), as in the fast unit. The unit with FLN/FATN became `fpu_bcd_trans.v` (module `fpu_bcd_t`), chosen with
  `R8032_FPU_TRANS` (`make_gowin_pkg.py --trans`); it only fits by taking something else out of the SoC.
- **Self-test:** test 16 tries ln 2 first; without FLN/FATN in the build it prints "(not in this build)" and counts as OK. Simulated (test 16 only)
  in both builds: OK.
- Quick regression (`rt_core.sh`, core vectors with `R8032_FPU_TRANS`) OK; default unit: 140 thousand commands with no error; unit with
  FLN/FATN: mixed vectors with no error. Gowin packages: `gowin/rev12s_st36` and `gowin/rev12s_cart2_36` (paths with "/", fixed).
- **Gowin `rev12s_st36` (with the XB path in the self-test):** logic 97 %, CLS 98 %, Fmax 36.02 MHz (slack +0.016 ns). Cause: the exchange buffer
  became a RAM (8 BSRAM instead of 2) and pushed the register file and one way of each cache into SSRAM. **`rev12s_st36b` (XB = 0 in the
  self-test, new `XB` parameter of `r8032_soc`): logic 87 %, CLS 91 %, BSRAM 46/46, Fmax 36.52 MHz**, with no negative paths.
- **Board (2026-12-09, 19:37): `rev12s_st36b` at 36 MHz: 16/16 OK.** Native sieve 574,888 clocks = 16.0 ms (REV12p: 582,591); FPU (harmonic
  sum) 133,159; Z80 sieve 28,478,923 (exact Z80 time); R800 sieve 4,697,235; test 16 "(not in this build)" OK (62,436 clocks: the
  time to send the note over the UART); native sieve **49.53× the Z80 mode and 8.17× the R800 mode**. REV12s is the new stable base.

## REV12t (2026-12-09): mini-FPU with the basic operations only

- **Decision:** the R8032 FPU keeps the four operations, compare, stack and sign, FLDM/FSTM/FSPM, FSTSW and FSAVE/FRSTR. FLN (ED 93) and FATN
  (ED BC 44) are undefined ED opcodes again (2-byte NOP; cause 7 with CR14.TE = 1, for emulation): 76 reserved ids, as in REV12q.
- The REV12r files were reverted in the core (decode ROMs and microcode, `sim_r32` vectors), in the assembler (R8032AS / `r8isa.py`,
  Appendix C), in the self-test (back to 15 tests) and in the unit (`fpu_bcd_compact.v` and `fpu_bcd.v` from REV12p, model without FLN/FATN);
  `fpu_bcd_trans.v`, `bcd_trans.py`, `gen_trans_rom.py`, `gen_bvec_trans.py` and the `--trans` option are gone (they remain in the git history, REV12r).
  Kept from REV12s: `XB` = 0 in the self-test.
- **Per-instruction times** (new `13_soc/sim/fputime/gen.py`, full SoC, native mode): FCHS / FABS / FINIT / FLD / FSTP / FLD1 / FLDZ 5,
  FXCH 6, FSTSW 9, FCOM / FCOPP 13, FADD / FSUB ≈33 (≤65), FMUL ≈269 (≤674), FDIV ≈557 (≤987) clocks.
- **Complete table of the FPU instructions of the R8032 and the R8064** (flags IE…C3 and their mapping to C, P/V and Z, encoding, clocks):
  `docs/R8032_R8064_FPU.xlsx`.
- Verification: quick regression OK; assembler (`run_tests.sh`) OK; compact unit 20 thousand commands with no error; self-test simulated (ID, ALU,
  FPU) OK. The ROMs regenerated by the scripts are identical to the reverted ones.

## REV12u (2026-12-15): FADDK / FSUBK

- **New:** `FADDK ST0,STn` (`ED BC 28+n`) and `FSUBK ST0,STn` (`ED BC 30+n`): ST0 := ST0 ± STn × 10^−k, k = register A (0–255). One rounding,
  flags and time of FADD / FSUB. In both units (`fpu_bcd_compact.v`, `fpu_bcd.v`) the exponent of STn is lowered by k before the alignment
  (commands 14 / 15 of kind 0). Decoder: ids 302 / 303 (`gen_r32_isa.py`), microcode `FX(14/15, aI=AX)` (`gen_r32_rom.py`); R8032AS / `r8isa.py`.
- **Cost (Yosys, compact unit alone):** LUT2–4 2,167 → 2,188 (+21), ALU 388 → 401 (+13): inside the synthesis noise.
- **Tests:** model `bcd_model.py` (codes 14 / 15); unit, compact and fast, 190 thousand commands each with no error (`gen_bvec.py`,
  `gen_bvec_ops.py` now include FADDK / FSUBK, with ties and cancellations); full SoC 510 random cases against the model
  (`13_soc/sim/faddk/socfk.py`); quick regression OK; assembler `run_tests.sh` OK.
- **Measurement (`13_soc/sim/faddk/lnatan.py`, warm caches, 24 inputs):**

  | Routine | Clocks per call | Error |
  | --- | --- | --- |
  | ln, pseudo-division with FADDK (k = 0–7, then w − w²/2) | 2,967 | absolute ≤ 3.4e−13 |
  | ln, 90-entry table + atanh series (5 terms) | 2,744 | absolute ≤ 8.3e−14 |
  | atan, pseudo-division with FSUBK / FADDK (k = 0–7, then + y/x) | 4,283 | ≤ 11.7 units of the 14th digit |
  | atan, 100-entry table + 3-term series | 2,056 | ≤ 4.7 units of the 14th digit |

  About 30 trials per call at 60–120 clocks each (FLD, FADDK, FCOM, FSTSW, branch): in software FADDK alone does not beat a table-driven
  polynomial. A gain needs the trial loop inside the unit.

## REV12v (2026-12-15): signed k in FADDK / FSUBK

- k = A is now taken as signed (−128…127): FADDK / FSUBK also scale by 10^+k, so FLDZ + FADDK ST0,STn is an exact decimal scaling in both
  directions (useful for range reduction and number conversion). Both units sign-extend din[7:0] into the exponent subtractor (no extra logic).
- Tests: unit, compact and fast, 190 thousand more commands with negative k (no error); SoC 300 cases (no error).

## REV12w (2026-12-15): FMUL with decimal Booth recoding (compact unit)

- **Technique:** the multiplier digits are taken from the lowest up with a carry c: e = d + c; e ≤ 5 → e passes C += B; e ≥ 6 → 10 − e passes
  C −= B and a carry into the next digit; after the last digit, one more C += B if a carry is left. C is a 10's complement value between the
  passes (|C| < 6 B < 10^15, top digit 0 or 9) and shifts right with sign fill; the shifted-out guard digits stay exact. 2.5 passes per digit
  on average instead of 4.5. Same results bit for bit (exact product, same rounding).
- **Latency (unit):** 14 random digits 352 → **212** clocks average (max. 546 → 302); `gen_bvec.py` vectors 237 → **99** (max. 673 → 294).
- **Cost (Yosys, unit alone):** LUT2–4 2,202 → 2,251 (+49), ALU 401 → 421 (+20), FF +1.
- **Tests:** unit 30 thousand random + 40 thousand arithmetic cases + 5 thousand FMUL with random digits, no error; quick regression OK.
- **Effect on software (`13_soc/sim/faddk/lnatan.py`, full SoC, 24 inputs, clocks per call; table + short series, errors unchanged):**

  | Function | Before | REV12w | Gain |
  | --- | --- | --- | --- |
  | sin x, x in [0, π/4] (101-entry sin/cos table, d ≤ 0.005) | 3,019 | 1,791 | 1.69× |
  | cos x | 3,025 | 1,797 | 1.68× |
  | tan x (sin / cos, one FDIV) | 4,200 | 2,806 | 1.50× |
  | atan t, t in [0, 1] (100-entry table) | 2,056 | 1,712 | 1.20× |
  | ln m (90-entry table) | 2,744 | 2,222 | 1.23× |

  Errors: sin ≤ 1.9, cos ≤ 0.7, tan ≤ 2.2, atan ≤ 4.7 units of the 14th digit; ln ≤ 8.3e−14 absolute. In the series the high-order
  coefficients are stored with few digits (1/24, 1/6, 1/120 to 9 digits): as the multiplier (ST0) a short constant makes FMUL much faster.

## REV12x (2026-12-15): FDIV with fewer trials (compact unit)

- **Technique:** before the digits, the unit computes 2B and 5B in C (B, 2B → `B2`, 4B, 5B → `B5`; 4 passes). Each quotient digit then
  tries 5B, 2B, 2B again (only if the first 2B fitted) and B (skipped when 2B fitted twice): at most 4 trials, 3.5 on average, instead of
  digit + 1 trials (5.5 on average). A trial whose top 4 digits already show remainder < multiple is rejected without a pass (the compare
  is registered in a new state `S_DQ`, one clock per trial). `B2` / `B5` do not rotate: the adder reads them by chunk.
- **Latency (unit):** 14 random digits 537 → **353** clocks average (max. 977 → 464); `gen_bvec.py` vectors 396 → 216 (max. 1,036 → 442).
- **Cost (Yosys, unit alone):** LUT2–4 2,251 → 2,456 (+205), ALU +16, FF +135. The same quick reject without the register is faster (301 average)
  but costs +529 LUT; without the quick reject at all the gain disappears (513).
- **Tests:** unit 60 thousand random + 80 thousand arithmetic cases + 5 thousand FDIV + 5 thousand FMUL with random digits, no error; quick
  regression OK.
- **Effect on software (`lnatan.py`, clocks per call, REV12w → REV12x):** tan 2,806 → 2,545; atan 1,712 → 1,482; ln (table) 2,222 → 1,996;
  sin / cos unchanged (no division). Against REV12v (before Booth and this): sin / cos 1.69×, tan 1.65×, atan 1.39×, ln 1.37×.
- **Gowin `rev12x_st36` (self-test 36 MHz, XB = 0; 2026-12-15):** logic 18,138/20,736 (88 %: 13,635 LUT + 1,953 ALU + 425 SSRAM), CLS 9,574/10,368
  (93 %), registers 6,035 (38 %), BSRAM 46/46; **Fmax 36.09 MHz**, worst slack +0.069 ns, no negative endpoint. The worst path is not in the FPU:
  core `fa` → address compare in `u_mem` → `got` → microcode address (`uaddr`) → uop ROM. REV12s (`rev12s_st36b`): 87 %, CLS 91 %, 36.52 MHz.
- **Board (2026-12-15, 20:56): `rev12x_st36` at 36 MHz: 15/15 OK.** BCD FPU sum 1/k ×200 **91,405 clocks** (REV12s: 133,159; 1.46× faster, from the
  Booth FMUL and the new FDIV); native sieve 582,591 (= REV12p), Z80 sieve 28,478,893, R800 sieve 4,705,318; native sieve 48.88× the Z80 mode and
  8.07× the R800 mode. REV12x is the new stable base.


## REV16b (2027-01-01): cache tags in BSRAM (area)

- `cache_dm`: parameter TBR = 1 (default): the tags read with the access address are one BSRAM array, read with the data address and
  compared after the read (with the tag of stage 1, or with that of the speculative read), instead of the LUT-RAM copies A, B and S.
  Parameter LKC = 0 for the D cache: no lookup copy C (DCINV clears the set whatever its tag, as before with inv_any = 1).
- Same clock counts (benchmarks and `tb_wait` identical); full `rt_core.sh` regression, SD tests and self-test SD: all OK.
- Gowin EDA, self-test (36 MHz): logic **18,662 (90 %) -> 17,144 (83 %)**, SSRAM 441 -> 281, CLS 94 % -> 90 %, BSRAM 41 / 46,
  Fmax 35.49 -> 36.52 MHz. Open-source flow: 21,809 -> 20,008 LUT4.
- Board (REV16, before REV16b): self-test 19 / 19 with an 8 GB SanDisk SDHC (FAT16, MBR): read 331 KB/s at 36 MHz, write test OK; a
  32 GB SanDisk SDXC gives no answer at all in SPI mode (MISO always 1), while the SPI master is verified on the board (registers
  and exchange timing). The Gowin `gowin_build.tcl` option `-gen_text_timing_rpt` is commented out (not accepted by every version).

## REV16 (2026-12-31): SD card with FAT32 / exFAT

Read and write files on the microSD (TF) card of the Tang Nano 20K, formatted FAT32 or exFAT (FAT12/16 too, long names), from the
MSX (R8032.COM) and from native R8032 programs. The ISA and the clocks are unchanged.

### Hardware
- **`r8032_sdspi`** (new): SPI master, mode 0, on R8032 I/O ports **60h DATA**, **61h CTRL** (b0 CS, b1 BUSY, b7 AUTO: a read of DATA
  starts the next exchange), **62h DIV** (SPI clock = clk / (2 (DIV + 1)), reset 59 ≈ 300 kHz). In the SoC; `io_x_rd` multiplexed.
- Pins in every top (cartridge, cartridge board, self-test) and constraint file: sd\_clk 83, sd\_cmd (MOSI) 82, sd\_dat0 (MISO) 84,
  sd\_dat3 (/CS) 81; pull-up on DAT0.

### SD service (`modules/13_soc/sdfs`, new)
- FatFs R0.16 (exFAT, LFN static, TINY, no RTC, CP437) + `diskio_spi.c` (SD v1/v2/SDHC, CMD17/CMD24) + `svc.c` (18 functions: MOUNT,
  OPEN, CLOSE, READ, WRITE, LSEEK, OPENDIR, READDIR, CLOSEDIR, UNLINK, MKDIR, RENAME, STAT, GETFREE, SIZE, SYNC, TRUNCATE, UNMOUNT;
  4 files and 2 directories open) + `crt0.s`, compiled with SDCC 4.2 by `build_sdfs.py` → `SDFS.BIN` (48,408 bytes, 745 bytes free).
- Code at 4000h–FFFFh in mapper segments **F9h–FBh** (physical 3E4000h); data in page 0 at 1000h–193Ch; parameter block 3800h,
  paths 3820h, data 3C00h (the free gap of the monitor).

### Monitor
- `org 0: jp start`; **native API at 0010h** (HL = 32-bit address of a 32-byte block; READ / WRITE of any length in 1 KB calls;
  registers preserved; A = FRESULT, Z = ok).
- **SD ops 40h–51h** (function = OP − 40h); HELLO features **b3** = service loaded; **ST 06** = service not loaded.
- `svcall`: maps the service (A8h and FDh–FFh saved and restored), clears the high halves of the address registers, calls 4000h.
- At reset the monitor clears the `inited` byte of the service (its page-0 data was reloaded).
- Fix: after a native EXEC the exit code is stored with a 32-bit DE, and the high halves of the registers are cleared (a native
  program that left DE or HL with high bits set made the monitor write V\_EXIT and the next messages elsewhere).
- `build_monitor.py`: lines `.r <instruction>` are assembled by the R8032AS host reference (`asmref.py`). The SD code is at 0A00h–0D8Ah.

### MSX software
- R8032.COM: commands **SDDIR, SDGET, SDPUT, SDDEL, SDREN, SDMKD** (quoted paths with blanks); loads `SDFS.BIN` from the current
  drive when the service is absent; `I` shows the SD feature. r8032io: `r8_sd`.

### Self-test (REV16, second part)
- `fw/selftest.asm`: SD card tests after the other tests (assembly, SPI directly): initialization, file system, read of 32 KB with the
  speed, write test on sector 1 with save and restore (MBR cards with the partition after sector 1). Skipped without a card.
- Fix: the `r8032_selftest` module had no SD ports, so in the self-test build the TF pins were not connected to the SoC (the cartridge
  tops were right). Now `r8032_selftest` has `sd_clk/sd_cmd/sd_dat3/sd_dat0` and the top connects them.
- `build_selftest.py` also builds `selftest_sd_l*` (SDONLY: only the SD tests) for `tb_selftest.v -DSDONLY`; `tb_selftest.v` has the SD
  card model; `sd_model.v`: no image = empty slot; `sim/sdt/mk_sdt.sh` makes MBR images (FAT32 40 MB, exFAT 8 MB);
  `rt_core.sh` runs `s_selftest_sd` (MBR + FAT32).
- Real cards: 160 initial clocks and CMD0 up to 10 times (self-test and SDFS.BIN); the self-test prints the command and R1 that stop the initialization (sd_model +sdcmd0skip=N: a card that ignores the first N CMD0; N = 3 passes).
- Simulation: MBR + FAT32 4/4, MBR + exFAT 4/4, FAT32 without a partition table 3 + write skipped; the images are unchanged
  afterwards (`cmp`), fsck clean; full self-test without a card: 15/15, SD skipped, RESULT: SELFTEST OK.

### Verification
| Test | Result |
| --- | --- |
| `sdfs/host_test.c` (service + FatFs on the PC): FAT32 and exFAT images, directory, 5,000-byte file in 5 writes, seek, read, rename, stat, list, getfree | HOST TEST OK (both); fsck clean |
| `tb_soc_sd.v`, FAT32 image (34 MB, mtools HELLO.TXT): detection, MOUNT, GETFREE, read, MKDIR, write 1,524 bytes, seek + read back, native program (3,000 bytes written in 3 calls, short READ, compare, SIZE, STAT), RENAME, STAT, listing, UNLINK, UNMOUNT | RESULT: SD OK; 45 sectors read, 36 written; fsck.vfat clean; NATIVE.BIN and kept.txt read back with mtools |
| `tb_soc_sd.v`, exFAT image (8 MB) | RESULT: SD OK; 44 read, 32 written; fsck.exfat clean |
| `r8032_sdspi` loopback unit test | OK |
| R8032.COM (`msx/sim/run_tests.sh`): 17 old cases + 14 SD cases (the cartridge model runs svc.c + FatFs on a FAT32 image) | ALL TESTS PASSED |
| Full regression `rt_core.sh` with the new monitor (43 groups, now with `s_soc_sd_fat32`): modules 09, 10 and 13, random seeds, benchmarks, monitor, cartridge, SD | all OK |
| Area, cartridge (open-source flow, Yosys 0.71 + nextpnr pack) | 22,097 LUT4 (REV15c 22,094), 9,110 DFF, 34 BSRAM: the SPI master is within the noise of the flow |

## REV15c (2026-12-30): ROM_B reduced to the NF pages

In REV15b only the 7 NF pages (ED 20\~26) of the ED decoder ROM_B are used; the other 50 held stale REV14 contents. `r8032_decode.v`:
NPAGES 57 → 8 (page index 6 → 3 bits; page 7 free for ED 27); `gen_r32_isa.py` writes 2,048 entries and clears the unused page; `make_gowin_pkg.py`
converts 8 pages. Same encodings, ids and clocks (vectors p1/p2 regenerate identical).

| Self-test, Yosys 0.71 + nextpnr pack | REV12x | REV15b | REV15c |
| --- | --- | --- | --- |
| LUT4 | 21,204 | 21,854 | 21,809 |
| ALU | 2,530 | 2,680 | 2,676 |
| DFF | 8,938 | 9,031 | 9,028 |
| BSRAM | 37 | 39 | **32** |

**Gowin forecast** (scaled from `rev12x_st36`, 88 % = 13,635 LUT + 1,953 ALU + 425 SSRAM × 6, BSRAM 46/46): self-test ≈ 78–90 % (most likely ~85 %),
cartridge ≈ 85–92 %; REV15b would have been 90–98 % / 100–105 %.

### Verification
| Test | Result |
| --- | --- |
| Full regression `rt_core.sh` (all modules, `s_rev14` 0014h, exceptions 1–14, monitor, cartridge) | all OK |
| Assembler `run_tests.sh` (ROM check 605 forms, crosstest, `/G`) | ALL TESTS PASSED |
| Self-test on the SoC (`tb_selftest.v`) | ALL OK (15 tests) |
| Cartridge, Yosys 0.71 + nextpnr pack | 22,094 LUT4 (REV15b 22,191), 2,624 ALU, 9,070 DFF, **BSRAM 34 / 46** (REV15b 41) |

## REV15b (2026-12-30): FPU page ED 26, Q pages, bank prefixes removed

- **FPU → page ED 26** (`ED 26 op [0000 rrrr]`, n = op\[2:0\]): FADD 00+n, FXCH 08+n, FLD 10+n, FSTP 18+n, FCOM 20+n, FADDK 28+n, FSUBK 30+n,
  FSUB 38+n, FCHS 40, FABS 41, FLD1 42, FSTSW 44, FDIV 48+n, FLDM/FSTM/FSPM (HL) 50/51/52, FMUL 58+n, FCOPP 60, FINIT 62, FLDZ 6A,
  FSAVE (rr) 70, FRSTR (rr) 71 (any of the 16 registers). ED 26 80\~FF are reserved for the R8064 FPU instructions the mini-FPU does not have.
  The forms that were 2 bytes (ED 18+n, 88+n, 98+n, 14, 80, 82, 92) are now 3; the ED BC forms keep 3 bytes; FSAVE/FRSTR 3 → 4.
  Same micro-operations and FPU commands (n is still the low 3 bits of the byte at the operand offset).
- **Q pages ED 28\~2D** (reserved on the R8032): `ED pp+8 op ...` = 64-bit form of `ED pp op ...`, no extra byte. The Q prefix ED 05 is free.
- **Bank prefixes removed in the core** (`pfx_w` = 0; the bank logic is constant): ED 0B / 0D / 0E are free undefined opcodes.
- **Free ED second bytes: 153** (REV15: 106): 00\~1F, 2E\~3F, 80\~9F, A4\~A7, AC\~AF, B4\~B7, BC\~C0, C2, C4\~C8, CA\~D0, D2\~D8, DA\~E0,
  E2\~E8, EA\~F2, F4\~F8, FA\~FF; plus page ED 27 and the free op bytes of each page.
- Software: assembler FPU forms in ED 26 (605 forms), self-test firmware reassembled (2,435 bytes), random-program model with the new FPU
  encodings and FSAVE/FRSTR on all 16 registers.

### Verification
| Test | Result |
| --- | --- |
| Full regression `rt_core.sh` (all modules; vectors p1/p2 regenerated with the ED 26 FPU encodings) | all OK (`s_rev14` 0014h, exceptions 1–14, monitor, cartridge, `tb_wait` clocks identical) |
| Random R8032 programs with FPU, FSAVE/FRSTR on 16 registers, seeds 1–12, step by step and free-running | 24 / 24, 0 divergences |
| Assembler `run_tests.sh` (ROM check 605 forms, crosstest, `/G`) | ALL TESTS PASSED |
| Self-test firmware on the SoC (`tb_selftest.v`, includes the BCD FPU test) | ALL OK (15 tests; native sieve 58.70x Z80 mode, 9.44x R800 mode) |
| Area (Yosys 0.71 + nextpnr pack, cartridge) | 22,191 LUT4 (REV15: 22,333; −142 from the bank logic), 9,073 DFF, BSRAM 41 / 46 (REV15: 43) |

## REV15 (2026-12-30): new extension format, 16 registers addressed directly

**Format.** Every R8032 extension is now `ED pp op [dddd aaaa] [immediate / displacement]`: a **two-byte prefix** `ED pp`
(pp = 20h–25h selects a page; 26h and 27h are reserved for future pages), an operation byte and a register byte with two 4-bit codes.

| Page | Contents | Free op bytes |
| --- | --- | --- |
| ED 20 | three-operand ALU `oooo bbbb · dddd aaaa` (ADD SUB ADC SBC MLTAC AND OR XOR MLT, W/L) | 0 |
| ED 21 | ALU with immediate, CP, INC/DEC, CPL/NEG, shifts, MLT/DIV, CLDL | 200 |
| ED 22 | loads/stores, (IX/IY/SP/PC + dd / rr), scaled index, PUSHL/POPL, PUSHM/POPM, LDIRL/FILLL, EXL/CASL/EXADDL, IX/IY/SP moves | 115 |
| ED 23 | PROT, RESET, STDBY, SYSRT, FENCE, ISYNC, EXINI, SCALL, JP USER, PGINV, SVCTX/LDCTX, ICINV/DCINV, LDCYC, FLUSH, INW/INL/OUTW/OUTL, JRW, DJNZW/DJNZL, CALLR, JPL, CALLL, RETL | 221 |
| ED 24 | BIT/RES/SET W/L `bbbbb ooo · 0000 rrrr` | 112 |
| ED 25 | LDCR, STCR, MFCR, MTCR `ooo kkkkk` | 128 |

**16 registers.** Register code: AX 0, BC 1, DE 2, HL 3, AX' 4, BC' 5, DE' 6, HL' 7, R0–R7 8–15 (R0–R7 = the old N0–N7). Every
operand of every extension can be any of the 16, mixed freely; codes 0–7 follow EXX / EX AF,AF' as on the Z80. IX, IY and SP are only
bases of the addressing modes; new moves `LDL IX/IY/SP,rr`, `LDL rr,IX/IY/SP`, `LDL IX/IY/SP,nnnn`, `LDAL xy,(xy+rr)` (ids 464–475),
and `(IY+rr)` has its own ids (456–463). **The bank prefixes ED 0B / 0D / 0E are removed** (reserved; an instruction behind them is illegal).

**Kept where they were:** the Z80 ED opcodes (40–7F, blocks), R800 MULUB/MULUW, the mini-FPU opcodes, the Q prefix ED 05 and the
reserved R8064 FPU opcodes. **106 ED second bytes are free** (REV14f: 15), plus the reserved pages ED 26 / 27 and the free op bytes above.

**Cost.** +1 byte per extension (e.g. `ADDL HL,DE,BC` 3 → 4, `LDL rr,nnnn` 7 → 8); same micro-operations and clocks per instruction.
Old binaries that use extensions must be reassembled.

**Hardware.** Core: register byte b4 / a4 from the window; `nf` = ED 20–27; the 4-bit fields go through `rmap16()` (EXX / EX AF state)
to the physical index; the NF fields replace b3\[5:3\] / b3\[2:0\] / b2\[5:3\] of the REV14 micro-operation fields; SCALL n, the
condition of CLDL and the CR number come from the new bytes; immediates and displacement offsets shifted by one byte (`nf_shift.json`).
Decode ROMs regenerated by `gen_r32_isa.py` from the single map `nfmap.py` (same sizes: ROM_A 256, ROM_B 57 pages in BSRAM).

**Area** (Yosys 0.71 + nextpnr pack, cartridge): 22,333 LUT4 (REV14d: 21,995; +338 for the register-byte multiplexers and the three 4-bit → physical maps), 9,091 DFF, BSRAM 43 / 46. The open-source flow over-counts (REV12s: 87 % in Gowin EDA); the Gowin figure is to be read from the `gowin_rev15` build.

**Software.** Assembler (`r8isa.py`, `isacore.py`, R8032AS.COM): 16-register classes, `(IX+dd)` / `(IY+dd)` classes, no bank logic,
611 forms; Appendix C regenerated (326 extension forms). Monitor and self-test firmware, `bench32_7.asm` / `bench32_8.asm` re-encoded
(IX/IY used as data registers became R0–R2; check 28: BC' named directly across EXX). Directed testbenches re-encoded; `tb_bank` is now
the 16-register test.

### Verification
| Test | Result |
| --- | --- |
| Full regression `rt_core.sh` (modules 09, 10, 13; random Z80 seeds 1–100; random R8032 programs step by step and free-running, vectors p1/p2 regenerated; SoC, exceptions 1–14, monitor, cartridge) | all OK |
| Random R8032 programs with the 16 register codes and the IX/IY/SP moves, seeds 1–12 (`gen_vectors.sh 3000 2–12`) | 22 / 22, 0 divergences |
| `bench32_7.asm` (s_rev13) / `bench32_8.asm` (s_rev14, 20 checks) / `jrw.asm` (s_jrw_back) | 5858 / 0014h / 0005: OK |
| R8032 benchmark versions `bench32_1..6` (b21–b26, reassembled; IX/IY data registers → R0/R1) | the 6 results equal the Z80 benchmarks |
| Native clocks (`tb_wait.v` kinds 0–29, re-encoded) | same clocks per instruction as REV14f (e.g. ADDL HL,DE,BC 2.12, MLTL 4.77, LD A,(IX+BC) 3.00, LDIR word 2.40 / byte, LDIRL 2.30); LDL HL,(PC+dd) 2.89 in the loop (its target is no longer aligned with the 6-byte form) |
| Assembler `run_tests.sh` (ROM check 611 forms, crosstest, `/G`) | ALL TESTS PASSED |
| Self-test firmware on the SoC (`tb_selftest.v`) | ALL OK (15 tests), native sieve 58.70× the Z80 mode, 9.44× the R800 mode |

## REV14f (2026-12-30): (SP+dd), (SP+rr), (PC+rr) addressing

| Mode | Encoding | Forms (ids) | Micro-operations |
| --- | --- | --- | --- |
| (SP+dd) | ED A7 kk mmm rrr dd dd: mmm 011 W/L (kk ld W, ld L, st W, st L), 100 LD r (kk 00 ld, 01 st), 101 LDAL rr (kk 00) | 433–439 | 1, as (PC+dd) |
| (SP+rr) | ED CC kk bbb ddd (W/L, as ED DC/EC); ED D3 kk bbb r (LD r ld / st, LDAL, LDAL \*4, as ED DB/EB) | 440–447 | 2, as (IX+rr) |
| (PC+rr) | ED CD (W/L); ED FB (8-bit, LDAL) | 448–455 | 3 (PC is read only on port A: TMP := PC, TMP += rr, access); LDAL \*4: 3 |

PC = address of the next instruction, as in (PC+dd). `(SP)` is accepted as `(SP+0)`. No bank prefix with (SP+rr) / (PC+rr). Decoder pages 44–47 (were empty); free ED opcodes 19 → 15 (CC, CD, D3, FB used). No RTL change: decode ROMs and micro-operations only.

Assembler: classes (SP+dd), (SP+rr), (PC+rr), (SP+rr\*4), (PC+rr\*4) in `isacore.py`, `asmref.py` and R8032AS.COM (`cl_idxsp`, `cl_idxrs`, `cl_idxrp`, …); 587 forms. Tests: random R8032 programs with `t_ldsp` / `t_ldbr` (seeds 1–4 and the regression seeds, step by step and free-running; vectors p1/p2 regenerated); `bench32_8.asm` with 4 more checks (RESULT 0013h); assembler `run_tests.sh` (ROM check 587 forms, 0 errors; crosstest; `/G`).

## REV14e (2026-12-30): mnemonics up to 6 characters, Z80 style

Assembler names only (encodings, ids, micro-operations and clocks unchanged; `bench32_7.asm` / `bench32_8.asm` assemble to the same bytes):

| Old | New |
| --- | --- |
| LEAL | LDAL |
| CMOVL cc | CLDL cc |
| MACW / MACL | MLTACW / MLTACL |
| SUBCL (alias SBCL) | SBCL |
| MULW / MULL | MLTW / MLTL |
| XCHGL | EXL |
| XADDL | EXADDL |
| RDCYC | LDCYC |

The old names are no longer accepted. R8032AS: 206 mnemonics, 564 forms (the SUBCL duplicates are gone); `run_tests.sh`, `verify_rom.py` (0 errors), crosstest and `/G`: all OK. Appendix C regenerated (285 extension forms).

## REV14d (2026-12-30): decoder pages in BSRAM

The ED decoder ROM_B holds all 57 pages in BSRAM again (`r8032_decode.v`: `rom_b[0:NPAGES*256-1]`, address `{page, b3}`); the logic pages 32\~56 (`r8032_rom_bx`, REV13/REV14) and the page-32 output mux are gone. The read keeps its 1-clock latency, so every clock count is unchanged. Area (Yosys 0.71): decoder 582 → 421 LUT, 6 → 10 SPX9; whole cartridge after packing 21,995 LUT4 (REV14c 21,928: within the synthesis noise), **BSRAM 39 → 43 of 46**. `make_gowin_pkg.py` converts the 57 pages for Gowin. Quick regression (`rt_core.sh quick`, including `s_rev13` 5858 and `s_rev14` 000F): all OK.

## REV14c (2026-12-29): opcode space for the R8064 and compaction

**Reserved for the R8064.** `ED 05` is the **Q prefix**: `ED 05 xx ...` is the 64-bit (Q) form of the L-size instruction `ED xx ...`, like the bank prefixes ED 0B / 0D / 0E (undefined on the R8032). One opcode covers every Q form, so the old one-opcode Q forms ED 2B, 34, 39 and WAKE (ED 23) are free. The 24 R8064 FPU opcodes the mini-FPU does not have keep their R8064 encodings (reserved).

**Compaction of the REV14 forms** (same instructions, lengths, micro-operations and clocks; only these encodings changed):

| Instruction | REV14 / 14b | REV14c |
| --- | --- | --- |
| LDZB / LDZW d,(a) | ED CC 00/10 ddd aaa | ED CB 00/10 ddd aaa |
| XADDL d,(a) | ED C5 00 ddd aaa | ED CB 01 ddd aaa |
| RDCYC d | ED CB 11 ddd 000 | unchanged |
| ICINV (a) / DCINV (a) | ED CD 00/01 000 aaa | ED CB 11 001 aaa / 11 110 aaa |
| PUSHM / POPM f,l | ED E3 / E5 00 fff lll | ED E3 00 / 01 fff lll |
| DJNZL r,nn | ED D5 00 000 rrr nn nn | ED 2A 11 000 rrr nn nn |

Free ED opcodes: 10 → **19** (23, 2B, 34, 39, BD, C5, CC, CD, CF, D3, D5, E5, ED, F0, F1, F2, F6, F7, FB); reserved for the R8064: 25 (ED 05 and the FPU opcodes). The REV13 three-operand columns, (xy+rr), the scaled index and CMOVL were not moved: they already fill their second and third bytes, and packing them further would need a fourth byte (slower decode). Decoder pages 16, 50 and 52 are empty again; RTL unchanged except the generated decode ROMs.

Verification: full regression `rt_core.sh` (modules 09, 10 and 13, random R8032 seeds 101–120 and 1–8, vectors p1/p2 regenerated, random Z80 seeds 1–100, benchmarks, monitor, cartridge, `s_rev13` 5858 OK, `s_rev14` 000F OK with `bench32_8.asm` reassembled); `verify_rom.py` 566 forms, R8032AS crosstest and `/G`: all OK.

## REV14b (2026-12-29): bit unit removed (area)

The bit unit `r8032_bitu` was the largest REV14 block (Yosys, block alone: about 936 LUTs + 508 ALU; the shifter about 560 LUTs, the bit-field masks about 190 LUTs + 485 ALU). It is removed together with the instructions that used it:
shifts / rotates by n or by a register (SHL, SHR, SAR, ROL, ROR W/L), CLZL, POPCL, BSWAP, BFEXT, BFEXS, BFINS, LDSB, LDSW and the aliases SEXB, SEXW. Their opcodes are undefined again (ED F0, F2, F6, F7, FB, BD; CB kk 00..10; CC kk 01 / 11). Everything else of REV14 stays (RDCYC keeps ED CB 11 ddd 000). uop bit 103 is free again.

Area (Yosys 0.71 + nextpnr-himbaechel, cartridge, after packing): REV13 21,749 LUT4 (104 %), REV14 23,641 (114 %), **REV14b 21,919 (105 %)**, 2,514 ALU, 9,108 DFF, 39 BSRAM. The open-source flow does not fit any of them in the GW2AR-18; the Gowin EDA build is the reference (REV12s: 87 % logic in Gowin).

Verification: random native programs (seeds 1–5 and the regression seeds), `s_rev14` (`bench32_8.asm`, now 15 self-checks), `verify_rom.py` 566 forms, R8032AS crosstest, quick regression.

## REV14 (2026-12-29): modern instructions and faster existing forms

### New instructions (all mnemonics ≤ 5 letters; ids 319–430)
| Group | Instructions | Encoding |
| --- | --- | --- |
| Shifts / rotates by n | `SHLW/SHLL SHRW/SHRL SARW/SARL ROLW/ROLL RORW/RORL d,a,n` (immediate) and `d,b` (d := d op b, count in a register; `op d,n` = `op d,d,n`) | `ED F0/F2 kk ddd aaa n`, `ED F6/F7 kk ddd bbb`, `ED FB` (ROR) |
| Bit operations | `CLZL`, `POPCL`, `BSWAP` d,a; `BFEXT`/`BFEXS` d,a,pos,len (field, zero / sign extended), `BFINS` d,a,pos,len | `ED CB kk ddd aaa`, `ED BD kk ddd aaa pos len` |
| ALU with immediate | `ADDW/ADDL ANDW/ANDL ORW/ORL XORW/XORL d,a,nn`, `CPW/CPL a,nn`, `MULL d,a,nn`, `LEAL d,a,dd` (add without flags) | `ED C8/CA/CE kk ddd aaa nn nn` |
| Extension | `LDZB LDSB LDZW LDSW d,(a)`; aliases `ZEXB ZEXW` (= ANDL imm), `SEXB SEXW` (= BFEXS) | `ED CC kk ddd aaa` |
| Control flow | `CALLR nn` (relative call), `DJNZL r,nn` (any 32-bit register), `CMOVL cc,d,a` (conditional move, 8 conditions) | `ED 08 nn nn`, `ED D5 0r nn nn`, `ED BE/BF kk ddd aaa` |
| Block | `LDIRL` (32-bit words, BC words), `FILLL` ((DE) := AX, BC words) | `ED 0F`, `ED 36` |
| Stack | `PUSHM first,last` / `POPM first,last` (range in the order AX BC DE HL IX IY; restartable) | `ED E3/E5 00 fff lll` |
| Addressing | `LDW (IX+rr*2)` / `LDL (IX+rr*4)` (and IY, load and store); `LEAL d,(xy+rr)`, `LEAL d,(xy+rr*4)` | `ED F4/F5 kk bbb ddd`, `ED DB/EB 1k bbb ddd` |
| Other | `MACW/MACL d,a,b` (d += a × b), `XADDL d,(a)` (atomic add), `ICINV (rr)` / `DCINV (rr)` (one cache line), `RDCYC d` (clock counter) | `ED C2+ kk ddd aaa` (kk 00 / 10), `ED C5`, `ED CD`, `ED CB 11 ddd 000` |

`ADCW` and `SUBCW` (16-bit three-operand carry forms) are removed: their slots hold MACW / MACL. The 16-bit carry forms remain in the Z80 set (`ADC HL,rr`, `SBC HL,rr`).

### Faster existing forms
- **Word-mode LDIR (native mode):** after the first iteration, when BC ≥ 4, HL and DE are 4-byte aligned and DE − HL is not 1–3, each iteration moves 4 bytes (32-bit load / store, steps of 4). Same result, flags and interrupt behaviour; Z80 / R800 modes unchanged. 9.2 → 2.4 clocks per byte.
- **MULW / MULL / MACx / MULL imm:** one micro-operation, the low half one clock earlier; flags S, Z of the result (C = PV = 0). MULL d,a,b 8.56 → 4.77 clocks.
- **LD r,(xy+rr) / LD r,(PC+dd):** loaded straight into the 8-bit register (no extra byte-move micro-operation). LD A,(IX+BC) 4.83 → 3.00 clocks.
- LDIRL / FILLL are predicted as repeating, like LDIR.

### Hardware
- Core: **bit unit** `r8032_bitu` (funnel shifter, CLZ, popcount, byte swap, bit fields) in X3, result delivered from M like a load (uop bit 103); CMOVL = a non-branch micro-operation with a condition (the old value is kept when false); register-file index 30 reads the clock counter (RDCYC); word-mode LDIR control (uop bit 73 marks the LDIR micro-operations).
- Multiplier: low-half output one clock earlier (`lo_valid`). Caches: one-line invalidation by set (any tag) for ICINV (after the write buffer drains, like the governed-mode self-modifying-code path) and DCINV.
- Decoder: logic ROM_B pages 32–56 (`r8032_rom_bx`, 5-bit page) and BSRAM page 16 (ICINV/DCINV).
- Microcode: 1740 of 2048 entries (chains up to 1659 of 1791).
- Area (Yosys 0.71 + nextpnr, cartridge): +1,002 LUTs and +523 ALU cells in synthesis; after packing 23,641 LUT4 (114 % of the GW2AR-18; REV13 measured the same way: 21,749, 104 %). Check with Gowin EDA; moving the logic decoder pages to BSRAM would recover part.

### Not done
- Single-clock decoding of ED instructions (decoder at 2 clocks per ED instruction): it needs the ED instruction's id and first micro-operation one clock earlier, i.e. a combinational ROM_B path inside the stage-A lookahead, which is the critical path of the design; left for a revision with place-and-route iterations.

### Verification
| Test | Result |
| --- | --- |
| Random native programs (model extended with every REV14 instruction and the word-mode LDIR iteration rule), seeds 1–24 and the regression seeds, step by step and free-running | 0 divergences |
| `s_rev14` (`bench32_8.asm` on the full SoC: 24 self-checks incl. ICINV on self-modifying code, word LDIR through the caches, RDCYC) | 24 / 24 |
| `verify_rom.py` (every assembler form against the decode ROMs) | 623 forms, 0 errors |
| R8032AS crosstest (MSX assembler vs host reference) | all passed |
| Full regression `rt_core.sh` (unit programs, Z80 vs reference incl. ZEXDOC, r32 random seeds 101–120, 100 random Z80 programs, governor and system, SoC benchmarks b1–b28, monitor, cartridge) | all OK |

## REV13 (2026-12-29): three-operand ALU, (xy+rr) and (PC+dd) addressing

### Instruction set
- **Three-operand ALU** `op d, a, b` (d := a op b) for ADD, ADC, SUB, SUBC (alias SBC), AND, OR, XOR and the new **MUL** (low half,
  unsigned), sizes W and L: `ED 11 bbb ccc · kk ddd aaa` (b in the second byte; columns ccc = 000, 010, 110, 111). Any of BC, DE, IY,
  HL, IX, AX in each place; bank prefixes accepted. Example: `ADDL HL,DE,BC` = `ED C0 62`.
- **The two-operand ALU forms are removed** (ED 3E/3F/3C/3D/38/37/36 with 0s rr rr'); ED 36 is now free. The assembler still accepts
  `ADDL HL,BC` and emits `ADDL HL,HL,BC` (same length and clocks). The ids of the removed forms are those of the new forms.
- **(IX+rr) / (IY+rr):** LDW/LDL rr,(xy+rr') and (xy+rr'),rr (`ED DC/EC kk bbb ddd`), LD r,(xy+rr) and (xy+rr),r (`ED DB/EB`).
  Two micro-operations (TMP := xy + rr, then the access; the 8-bit load adds a byte move).
- **(PC+dd):** LDW/LDL/LD r with the PC of the next instruction + a signed 16-bit displacement, and `LEAL rr,(PC+dd)` (`ED A7 kk mmm rrr dd dd`).
- New ids 304–318 (MULW, MULL, 6 indexed, 7 PC-relative).

### Hardware
- Core: register-file index 31 (never written) reads as the next PC as source A (one 2:1 multiplexer in the XR stage).
- Decoder: ROM_B pages 32–39 are logic (`r8032_rom_bx`, generated); the BSRAM ROM_B is unchanged (pages 0–31).
- Microcode: 1551 of 2048 entries used.

### Verification
| Test | Result |
| --- | --- |
| Random native programs (model updated: 3-operand ALU, MUL, (xy+rr), (PC+dd)), seeds 101–120 + 201–203 + fixed vectors p1/p2, step by step and free-running | 0 divergences |
| `verify_rom.py` (every assembler form against the decode ROMs) | 459 forms, 0 errors |
| R8032AS.COM against asmref.py (crosstest, 33,179 extension lines) and `/G` | all OK |
| New SoC test `bench32_7.asm` (b27: every new form, checked against a Python model) | RESULT 5858 OK |
| Full regression (`rt_core.sh`, 21 min): modules 09, 10 and 13, random Z80 seeds 1–100, benchmarks, monitor and cartridge tests | all OK |
| Clocks (tb_wait kinds 10–17) | ADDL HL,DE,BC 2.12; LDL HL,(IX+BC) 2.12; LD A,(IX+BC) 4.83; LDL HL,(PC+dd) 2.33 (aligned); MULL 8.56 |
