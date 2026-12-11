# R8032-REV2 to REV5 — optimization of cycles per instruction and of the clock

**Date:** 2026-11-27 · **Base:** R8032-REV1 · **Scope:** core `09_core_min/rtl/r8032_core_min.v` (+ `alu_core_s.v`, `r8032_decode.v`), memory subsystem `13_soc/rtl/r8032_memsys.v` and microcode (`gen_z80_rom.py`, `gen_r32_rom.py`).

The instruction set, the architectural behavior and the exact timing of the Z80/R800 modes (governor) **did not change**. The optimizations apply in native mode. Those of the front end and of the issue spacing are off in the governed modes (`gov_wait = 1`).

## Result

### Benchmark programs

Six compiled Z80 programs, running in native mode on the full SoC (`13_soc/sim/tb_bench.v`).

| Program | REV1 clocks | REV2 clocks | Gain |
| --- | --- | --- | --- |
| Sieve of Eratosthenes (8,190 positions) | 2,305,802 | 1,093,770 | 2.11× |
| Bitwise CRC-16 (1 KB) | 496,928 | 255,217 | 1.95× |
| Bubble sort (64 bytes) | 186,000 | 108,223 | 1.72× |
| Recursive Fibonacci fib(16) | 343,617 | 163,018 | 2.11× |
| Memory copy (LDIR + loop) | 415,667 | 206,930 | 2.01× |
| 16×16 shift-and-add multiply | 178,111 | 105,983 | 1.68× |
| **Geometric mean** | | | **1.92×** |

### One-instruction loops

Measured with `13_soc/sim/tb_wait.v`. Values are clocks per instruction.

| Loop | REV1 | REV2 |
| --- | --- | --- |
| NOP | 4.12 | 2.18 |
| LD A,B (each depends on the previous) | 6.84 | 2.18 |
| ADD HL,BC (dependent) | 6.65 | 2.18 |
| ADDL HL,BC | 5.06 | 3.12 |
| LDL HL,(DE) | 6.84 | 3.12 |
| LDL (BC),HL | 5.88 | 3.88 |
| PUSH BC + POP DE | 13.18 | 4.46 |
| CALL + RET | 15.15 | 6.89 |
| CALLL + RETL | 26.94 | 11.66 |

### Cost

| Item | REV1 | REV2 |
| --- | --- | --- |
| LUTs (Yosys) | 9,167 | 11,958 |
| Flip-flops | 5,817 | 6,102 |
| BSRAM | 39 | 39 |
| LUT4 occupancy in nextpnr | 60 % | 73 % |
| Routed Fmax in nextpnr | 103.6 MHz | 51.2 MHz |

REV2 passes at 42.95 MHz with about 3.9 ns of slack and no hold violations. REV1's frequency margin was traded for fewer clocks, because the cartridge clock is fixed at 42.95 MHz by the MSX timing. The 57.27 MHz option (`R8032_CLK57`) no longer closes.

## Optimizations (marked OPT1–OPT15 in the RTL comments)

| # | What changed | Effect |
| --- | --- | --- |
| 1 | The partial result (8/16 bits, high byte) is merged with the old register value already in X3, and the merged value is what is forwarded. The "old destination" operand (port D) is forwarded too. | No more partial-write stall: LD A,B and ADD HL,BC no longer wait for stage W. |
| 2 | Forwarding from X3; B receives the next instruction in the clock the current one issues; B issues 1 clock after being loaded. | Spacing from 4 to 3 clocks. |
| 3 | Second aligner port, pointing to the next instruction (position + length). | The next window is captured 1 clock earlier. |
| 4 | The post-load spacing only applies when there is a real dependency. The write is confirmed from a register. A store can write its address back to a register. | PUSH, CALL and RST take one micro-operation less. |
| 5 | A cache read hit is acknowledged in the clock the cache answers. The load value is merged and forwarded already in M. | Load→use in 4 clocks (before 5). |
| 6 | Repeat prediction for LDIR, CPIR, INIR, OTIR and the decrementing forms (target = the instruction itself). | Iterations no longer empty the front end. |
| 7 | Micro-operations issue every 2 clocks. The ADC/SBC carry is read in X2. The next micro-operation of a chain is read from the ROM in the issue clock. | — |
| 8 | Direct loads into stage A from the aligner, without going through `win_q`. Main-page instructions go to B as soon as the length is known. | One instruction every 2 clocks. |
| 9 | Complete ALU result already in X2, used only for forwarding. | Dependent operations also every 2 clocks. |
| 10 | A store accepted by the cache is acknowledged in the same clock. | The store takes 1 clock in M. |
| 11 | The ED decoder id is used at +1 clock (REV1 registered it again). | One ED instruction every 3 clocks (before 4). |
| 12 | The capture requires only the bytes needed: the whole instruction on the main page (`mlen` table, generated from `mainctrl.mem` by `sim/gen_mainlen.py`), 3 bytes for ED, 4 for DD/FD or a bank prefix. | Faster restart after a branch. |
| 13 | Return stack of the prediction with 16 entries (before 4). | — |
| 14 | "Soft skip": a taken, unpredicted branch whose target is the next instruction (the SKIP of CALL cc/RET cc with a false condition) does not empty the front end; only the remaining micro-operations of that instruction are discarded. | — |
| 15 | *Checkpoint* of the return stack with each branch, restored on a misprediction; a taken RET cc also pops. | Fibonacci: from 4,064 to 1,597 redirections. |

## Remaining limits

- **Issue:** at most 1 micro-operation every 2 clocks. The register index is registered before the bank read, and the ALU has two stages.
- **Fetch:** 2 bytes per clock. The instruction cache accepts one request every 2 clocks, which limits long instructions such as LDL immediate (7 bytes).
- **Load:** costs 1 extra clock in M, because the cache read is synchronous.
- **Misprediction:** about 9 clocks. Data-dependent branches (the JR NC of the CRC and of the multiply) dominate the front-end time that remains.

## Verification

| Test | Result |
| --- | --- |
| Full regression (`modules/rt_core.sh`) | Identical to REV1 in every test |
| Z80 against the reference model, including ZEXDOC | 36,000 instructions, 0 divergences |
| Random Z80 programs of the original seeds 1–100 | 100 / 100 |
| Random Z80 programs of the new seeds 1001–1300 | 300 / 300 |
| Random native programs of the original seeds (step by step and free-running) | 0 divergences |
| Random native programs of 30 new seeds (3,000 instructions, step by step and free-running) | 0 divergences |
| Exact Z80/R800 timing of LDIR and of interrupts | OK |
| SoC: Sv32 exceptions, DMA, boot, monitor, cartridge, R8032.COM, R8032AS | OK |
| The 6 benchmarks, with the result checked | OK, included in the regression (`s_bench`) |

`tb_wait.v` was also fixed. It counted iterations by the PC passing the loop start and missed passes when the branches were predicted. It now counts completed instructions.


## REV3 (2026-11-28): faster instruction fetch

Scope:
- `09_core_min/rtl/r8032_core_min.v`
- `10_mode_gov/rtl/r8032_cpu_gov.v`
- `10_mode_gov/rtl/r8032_msx_sys.v`
- `10_msx_mem/rtl/msx_mem.v`
- `13_soc/rtl/r8032_soc.v`
- `13_soc/rtl/r8032_memsys.v`

The changes are marked `FETCH2` in the RTL. They apply with the MMU off; with the MMU on the fetch works as in REV2.

| # | What changed | Effect |
| --- | --- | --- |
| F1 | Pipelined fetch. In the clock a word arrives, the core offers the next one (`i_nxt`, address `i_addr_n`) and the memsys sends it to the instruction cache in the same clock; the cache now accepts one access per clock (`B2B = 1`). A copy of the MSX mapper translates the next address in parallel, off the critical path. | 4 bytes per clock (before 4 bytes every 2 clocks). |
| F2 | The memsys only acknowledges the word of the address the core is requesting in that clock. After a branch the core simply requests the new address: the target of a branch resolved in X2 goes out in the flush clock itself, and the in-flight word of the old path is discarded (parameter `FMATCH`, set in the SoC). | No request-withdraw clock. |
| F3 | With stage A empty and waiting for exactly the word that arrives, the instruction is loaded straight from the cache data, without waiting for the queue write. | — |
| F4 | Every captured window records how many valid bytes it has (`cnb`), so the instruction goes to B as soon as the length is known through this path too. Before, a loop could fall into a 3-clock-per-instruction regime and never leave it. | — |
| F5 | When the last micro-operation of a chain issues, the ROM already reads the first one of the next instruction. | — |

### Result

Benchmarks, in clocks:

| Program | REV2 | REV3 | Gain over REV2 | Gain over REV1 |
| --- | --- | --- | --- | --- |
| Sieve | 1,093,770 | 973,562 | 1.12× | 2.37× |
| CRC-16 | 255,217 | 216,315 | 1.18× | 2.30× |
| Bubble sort | 108,223 | 91,125 | 1.19× | 2.04× |
| Fibonacci | 163,018 | 134,279 | 1.21× | 2.56× |
| Memory copy | 206,930 | 186,429 | 1.11× | 2.23× |
| Multiply | 105,983 | 88,725 | 1.19× | 2.01× |
| **Geometric mean** | | | **1.17×** | **2.24×** |

Other numbers:
- **Front end:** dropped from 20–34 % to 10–20 % of the time.
- **Restart after a branch resolved in X2:** about 6 clocks to the first micro-operation of the target (before 9).
- **One-instruction loops:**

| Loop | REV2 | REV3 |
| --- | --- | --- |
| LDL immediate | 4.22 | 3.33 |
| PUSH+POP | 4.46 | 3.95 |
| CALL+RET | 6.89 | 5.91 |
| CALLL+RETL | 11.66 | 9.85 |

Cost:
- **LUTs:** 12,269 (+311 over REV2), 75 % of the LUT4 in nextpnr.
- **Routed Fmax:** 61.7 MHz (seed 1) to 67.0 MHz (seed 2, no hold violations; seed 1 shows 4 violations of −0.12 ns already known from REV1, in the decoder ROM). REV2 routed at 51.2 MHz; the critical path is now the issue logic, and the 57.27 MHz option fits the estimate again.

### Inherited defect fixed

The mapper copies used in the instruction fetch never received the writes to the MegaRAM bank registers (6000h–7800h), because only the data copy sees memory writes. Code executed from a MegaRAM page (ASCII8 MegaROMs) was always fetched from bank 0. Now the data copy forwards those writes (`bw_o`/`bw_i` in `msx_mem.v`). The case is covered by a new regression test (`s_mega_fetch`, program `13_soc/sim/bench/mega.asm`): before the fix the program did not finish, after it the result is right.

### REV3 verification

| Test | Result |
| --- | --- |
| Full regression | Identical to the reference, plus `s_bench` and `s_mega_fetch` |
| 30 random native programs, new seeds 2001–2030 (step by step and free-running) | 0 divergences |
| 300 random Z80 programs, seeds 2001–2300 | 300 / 300 |
| Mapper module tests | OK |

## REV4 (2026-11-28): 1-clock floor for simple instructions

In REV3 the pipeline issued at most one micro-operation every 2 clocks, even between independent instructions. Now, in native mode, a simple instruction (main page, one micro-operation) issues in the clock after the previous one, dependent or not. The changes are marked "REV4" in the RTL comments.

### What changed

**Stage A, one instruction per clock.**
- When a window is loaded straight into stage A, the main-page control ROM and the micro-operation ROM are read in the same clock, with the address taken from the window itself (lookahead read, `pre_ld`).
- With that, the length and the first micro-operation are ready in the first clock in A, and A passes the instruction to B one clock after receiving it, instead of two.
- ED-page instructions still use the ED decoder, which takes 2 more clocks.

**Stage B, issue in the first clock.**
- The register-file indices (A, B and destination) are computed from stage A in the transfer clock (`idx_a`), and B can issue in the clock it receives the instruction.
- Before, B needed one clock just to register those indices.
- The trap and fetch-fault checks of that first clock are combinational.
- A simulation check compares, at every instruction, the indices coming from A against those B computes.

**Issue 1 clock after the previous one.**
- The first micro-operation of an instruction may issue in the clock after the previous micro-operation.
- Still at 2 clocks or more: the micro-operations of a chain; whoever reads flags in X2 (carry of ADC/SBC/RL/RR, DAA, branch condition, F as an operand) right after a flag writer; and whatever comes after MUL/DIV.

**Bypass in X1.**
- A micro-operation issued 1 clock after the one that produces its operand reads the register file too early.
- In stage X1 the operand is replaced by the complete value the producer computes in X2 (`x2_mrg`), with the same transforms as the read: high byte, immediate, F, PC.
- The same holds for the store data and for the old value used in partial writes.

**Loads with age.**
- Since several micro-operations can issue in a row, the load-use interlock (load, IN, MUL/DIV read) now keeps the last 3 destinations, each with its age.
- Before it kept only the one of the last micro-operation issued.

**Flags in the ALU.**
- The second ALU stage uses the current F for the bits it preserves (C of INC/DEC, CPL...), not the F sampled one stage earlier.
- This is needed when two flag-writing micro-operations are in neighboring stages.

### Result

Benchmark programs (same compiled Z80 code, native mode, full SoC in simulation):

| Program | REV3 clocks | REV4 clocks | REV4 / REV3 | REV4 / REV1 |
| --- | --- | --- | --- | --- |
| Sieve of Eratosthenes | 973,562 | 771,682 | 1.26× | 2.99× |
| CRC-16 | 216,315 | 169,034 | 1.28× | 2.94× |
| Bubble sort | 91,125 | 72,247 | 1.26× | 2.57× |
| Recursive fib(16) | 134,279 | 118,326 | 1.13× | 2.90× |
| Memory copy | 186,429 | 153,754 | 1.21× | 2.70× |
| 16×16 multiply | 88,725 | 75,194 | 1.18× | 2.37× |
| **Geometric mean** | | | **1.22×** | **2.74×** |

One-instruction loops (clocks per instruction, `tb_wait.v`; includes the JR that closes the loop every 16 instructions):

| Loop | REV3 | REV4 |
| --- | --- | --- |
| NOP | 2.12 | 1.18 |
| LD A,B (each depends on the previous) | 2.12 | 1.18 |
| ADD HL,BC (each depends on the previous) | 2.12 | 1.18 |
| ADDL HL,BC (ED) | 3.06 | 3.06 |
| LDL HL,(DE) | 3.06 | 3.06 |
| LDL BC,imm32 | 3.33 | 3.22 |
| PUSH BC + POP DE | 3.95 | 3.43 |
| CALL + RET | 5.91 | 4.99 |
| CALLL + RETL | 9.85 | 7.01 |

**Comparison with the R800 at the same clock:** the sieve takes 919,270 cycles on the R800 of the MSX turbo R (measured on the board in the self-test's R800 mode, with DRAM refresh and page change) and 771,682 clocks on the R8032-REV4. Per clock, the R8032 became about 1.19× faster than the R800 (in REV3 it was 0.94×).

### Cost

- **LUTs:** 12,924 in Yosys (+655 over REV3); 16,376 LUT4 in nextpnr (79 %).
- **Flip-flops:** 6,134.
- **Routed cartridge Fmax:** 55.4 MHz (seed 1, no hold violations); REV3 gave 61.7–67.0 MHz. Still above the cartridge's 42.95 MHz. The critical path is now the lookahead read of stage A: instruction position → aligner → bytes needed → load decision → ROM address.

### Remaining limits

- **ED-page instructions** (the 16/32-bit extensions): 3 clocks per instruction in the decoder.
- **Chain micro-operations** (PUSH, POP, CALL, RET, LDIR...): 2 clocks between them.
- **Load use:** 4 clocks between a load and whoever uses the value.
- **Branch resolved in X2:** about 6 clocks to the first micro-operation of the target.

### REV4 verification

| Test | Result |
| --- | --- |
| Full regression (`rt_core.sh`) | all OK; benchmarks 6/6 with the right result |
| 100 random Z80 programs of the regression + 300 with new seeds (3001–3300) | 0 errors |
| 30 random native programs, seeds 3001–3030 (step by step and free-running) | 0 divergences |
| Stage A indices against stage B's (simulation check, every instruction) | no difference |

The first version, without the load age, failed in 28 of the 100 random Z80 programs and in the bubble sort. The tests found the defect, which was fixed before the revision was closed.

## REV5 (2026-11-28): no DMA and a 57.27 MHz clock

The goal was to raise the clock without touching the instruction timing: each instruction still takes the same number of clocks as in REV4.

**DMA removed.**
- Only the boot copier (`r8032_boot`) remains; it copies the image from the buffer to the SDRAM at reset.
- CR19–CR30 became free and ports EDh–EFh no longer exist.
- The monitor already detected the absence of the DMA and now copies with the CPU. WIN_PUT and WIN_GET answer ST = 04, and HELLO announces "EXEC CRC".
- Savings: 833 LUTs, 214 flip-flops and 82 ALUs.

**Two timing changes in stage A, without changing any clock:**
- Prefix removal, the control ROM lookup and the micro-operation ROM address are computed in parallel for the three candidate windows (direct load, second aligner port and cache data). The choice only happens after the load decision, instead of going through those computations after it.
- The bytes available after the instruction in A were 3 adders in series (position + length, minus the queue start, and the queue minus that). Now they are `avp − length`, with +32 when it wraps. `avp` comes ready from registers, and the result is the same.

**Clock.**
- The cartridge now uses 14.31818 MHz × 4 = 57.27 MHz (CPT 16).
- The governor counts 16 clocks per Z80 T-state and 8 per R800 cycle, so the Z80 and R800 modes keep the original time.
- The SDRAM refresh follows the CPT.
- The self-test ran at 57.375 MHz (27 MHz × 17/8). **In REV5b the default went back to 43.2 / 42.95 MHz** (it fails on the board at 57 MHz); 57 MHz stays with `R8032_ST57` / `R8032_CLK57`.

### Result

| | REV4 (42.95 MHz) | REV5 (57.27 MHz) |
| --- | --- | --- |
| Routed cartridge Fmax (nextpnr) | 55.4 MHz | 62.0 MHz (8 % slack over 57.27) |
| Routed self-test Fmax | 55.5 MHz (at 43.2) | 66.1 MHz (at 57.375) |
| LUTs (Yosys) | 12,924 | 12,349 |
| LUT4 in nextpnr | 79 % | 76 % |
| Native sieve (benchmark) | 771,682 clocks = 18.0 ms | 771,682 clocks = 13.5 ms |
| Time gain, native mode | — | 1.33× |
| Z80 and R800 modes | original time | original time (same µs) |

In the self-test simulated at 57.375 MHz, the native sieve is 57.78× faster than in Z80 mode and 9.29× faster than in R800 mode (in REV4, at 43.2 MHz, it was 44.25× and 7.14×). The Z80 and R800 modes run at the original time; the native mode gains from the clock.

Without the two timing changes, the same cartridge at 57.27 MHz routed between 55.5 MHz (seed 1, does not close) and 60.1 MHz (seed 2), and the self-test did not close on seeds 1 and 2.

### REV5 verification

| Test | Result |
| --- | --- |
| Full regression (without the 4 DMA tests, removed) | all OK; benchmarks with the same clocks as REV4 |
| One-instruction loops (`tb_wait.v`) | identical to REV4 |
| 300 random Z80 programs (seeds 4001–4300) and 20 native ones (4001–4020, step by step and free-running) | 0 errors, 0 divergences |
| Self-test simulated at 57.375 MHz (CPT 16) | 14/14 OK; sieve in Z80 mode = 4/3 of the CPT 12 clocks, i.e. the same time |
| R8032.COM against the cartridge model | 17/17 (HELLO now announces "EXEC CRC") |
| Governor tests (exact LDIR and IRQ in Z80 and R800 modes) | OK; these tests already run with CPT 16 |

## REV5b (2026-11-28): slow Gowin paths

The Gowin timing report (worst case, 57.375 MHz build) showed two long paths that nextpnr underestimated:

1. **Fetch (30.4 ns):** `fa` → adder `fa + 4` → mapper translation → memsys `i_match` comparison → `ic_addr` mux → asynchronous read of the I-cache tag → comparison → `hit0`.
2. **ED decoder (29.6 ns):** BSRAM output `b32_q` → `ed_ill` → length `clen_rawa` → queue adder → queue read in LUT RAM → shifter → opcode comparison → micro-operation ROM address.

Changes, all at no cost in clocks:

- **Registered ED length (`edl_q`):** the decoder gets an LUT-ROM copy of the length field of the control ROM, addressed by the +1-clock id; the core registers `ill ? 2 : len`, which is exactly the +2-clock value used before. Path 2 now starts at a flip-flop.
- **Registered `fa + 4` (`fa4`):** updated together with `fa` (reset, flush, predicted branch, advance). The address of the next word goes straight to the mapper and the I-cache. A simulation-only check confirms `fa4 == fa + 4` at every clock.
- **Verification:** quick regression identical to REV5's (same clocks in every test, CPI and benchmarks included), with no `fa4` divergence.
- **Next step:** measure the Gowin Fmax with the `gowin/selftest57b` package. If the fetch still limits, the next idea is to compare the in-flight address in the virtual domain (before the mapper), which takes the 21-bit comparison off the tag path.

## Study: two instructions per clock and other options (2026-11-28)

An instrumented testbench (`13_soc/sim/estudo/tb_trace.v`) records what the core does at each clock of the 6 benchmarks (REV5b, native mode) and `analisa.py` assigns each clock to a cause. The gains are upper bounds computed on the current timing and **do not add up**.

**Where the clocks go:** 42–54 % issue a micro-operation; 18–28 % are waiting in B (uop chain, load use, flag reader right after a writer); 13–35 % are front end, almost all of it a bubble between A and B (the instruction arrives late in A) and fetch restart after a predicted branch; 0–16 % are memory waits.

| Change | sieve | CRC | bubble | fib | copy | mult | geo. mean |
| --- | --- | --- | --- | --- | --- | --- | --- |
| Two instructions per clock (independent neighboring pairs) | 1.3 % | 1.2 % | 3.0 % | 0.0 % | 5.3 % | 0.7 % | 1.02× |
| ALU + JR/JP cc fusion into one uop | 8.7 % | 10.9 % | 0.2 % | 5.4 % | 5.3 % | 22.5 % | 1.10× |
| Uop chain at 1 clock | 8.8 % | 4.8 % | 8.6 % | 10.8 % | 13.3 % | 0.7 % | 1.09× |
| Flag reader 1 clock after the writer | 3.3 % | 10.3 % | 2.8 % | 5.4 % | 0.0 % | 16.7 % | 1.07× |
| Load use 4 → 3 clocks | 4.6 % | 1.2 % | 8.5 % | 5.4 % | 5.3 % | 0.3 % | 1.05× |
| ED 3 → 2 clocks | 1.1 % | 0 | 0 | 0 | 2.7 % | 0 | 1.01× |

**Conclusion:** dual issue yields about 2 % (at most some 6 % even counting every pair of independent simple instructions next to each other, at any distance), because almost every Z80 instruction depends on the previous one through A or F, and because the front end does not yet sustain even one instruction per clock. Fusing a compare/ALU operation with the conditional branch, 1-clock chains and the A→B bubble of the front end are worth much more, with much less hardware.


## REV6 (2026-11-29): ALU + branch fusion and 1-clock chains

Both changes came from the study above. They apply in native mode; the Z80 and R800 modes keep the governor timing. The changes are marked "REV6" in the RTL.

**Fusion.**
- When B issues a one-micro-operation instruction without memory access, branch, MUL/DIV, I/O or serialization, and A holds a complete JR cc or JP cc with no prefix, both go out together.
- The micro-operation carries the branch: condition, prediction and the address to go to if the prediction is wrong.
- The branch is resolved in M with the registered F, which already holds the flags of the micro-operation itself and of all the older ones. That is the same moment at which the separate branch would be resolved in X2, two clocks later; only its issue clock disappears.
- Misprediction: flush from M. The younger micro-operation, in X3, does not enter M nor write F.
- It only fuses when the first instruction writes flags or when the branch is predicted taken. In the other cases the separate branch resolves 1 clock earlier, which matters when it is wrong (the memory copy was 1.3 % slower).
- On its own, fusion hardly paid off: the front end took 2 clocks to put in B the instruction after the branch. So a third change came with it: the window loaded into A from the capture register (`win_q`) also gets the lookahead read of the control ROM and of the first micro-operation, like the direct loads.

**1-clock chains.**
- The micro-operation ROM got a second read port (dual-port BSRAM, no extra blocks). It always holds the micro-operation after the current one: it is read when B is loaded and at each issue.
- The register indices of the next micro-operation come out of that port and are registered at the issue, so it can go out in the next clock, with the X1 bypass and the normal load and flag rules.
- The first port is now for stage A only, which no longer loses the read during a chain.
- Exception: after a branch micro-operation in the middle of the chain (the SKIP of CALL cc / RET cc) the next one stays at 2 clocks. The random Z80 tests found this case (10 of 100 programs failed): the SKIP kills the younger micro-operations of the instruction by the PC one clock after X2, and a micro-operation issued 1 clock after it still forwarded its value (the SP) to the next instruction.

### Result

| Program | REV4/REV5 | REV6 | Gain |
| --- | --- | --- | --- |
| Sieve | 771,682 | 636,617 | 1.21× |
| CRC-16 | 169,034 | 156,663 | 1.08× |
| Bubble sort | 72,247 | 68,036 | 1.06× |
| fib(16) | 118,326 | 94,407 | 1.25× |
| Memory copy | 153,754 | 137,282 | 1.12× |
| 16×16 multiply | 75,194 | 70,994 | 1.06× |
| **Geometric mean** | | | **1.13×** |

Loops: PUSH+POP 3.43 → 2.49 clocks; CALL+RET 4.99 → 4.25; CALLL+RETL 7.01 → 4.59. Per clock, the sieve is about 1.44× faster than on the R800 (REV4: 1.19×). Separating the contributions in the whole: the `win_q` lookahead read alone gives about 1.03×, the fusion another 1.01×, and the 1-clock chains the rest.

### REV6 verification

| Test | Result |
| --- | --- |
| Full regression (`rt_core.sh`) | all OK; benchmarks 6/6 with the right result |
| Z80 step by step + ZEXDOC | 36,000 instructions, 0 divergences (2,530 fused pairs; the testbench compares the pair as one instruction) |
| 100 random Z80 programs + 300 with new seeds (5001–5300) | 0 errors |
| 20 new random native programs (6001–6020, step by step and free-running) | 0 divergences |
| Indices and micro-operation of port 2 against those computed from the micro-operation itself (simulation check, every chain) | no difference |
| Tang Nano self-test simulated (SoC + SDRAM) | 14/14 OK |
| Exact Z80/R800 timing (LDIR and interrupts) | OK |

Diagnostic macros: `R8032_NO_FUSE` (no fusion), `R8032_NO_WQPRE` (no `win_q` lookahead read), `R8032_CHAIN2` (2-clock chains, single port).
