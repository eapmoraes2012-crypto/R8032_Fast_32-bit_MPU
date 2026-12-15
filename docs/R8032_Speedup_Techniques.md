# R8032 — Speed-up techniques

2026-12-10

## Summary

The R8032 runs the same Z80 code about 4× faster per clock than in REV1 and, at 36 MHz, reaches **6.42 DMIPS**: 72.9× a 3.58 MHz Z80 and 12.0× an R800. On the board (Tang Nano 20K, REV12s), the native sieve takes 574,888 clocks = 16.0 ms, **49.5× the Z80 mode and 8.2× the R800 mode**.

The gains come from four fronts, none of which changes the ISA or the exact timing of the Z80/R800 modes (the governor still counts T-states):

- **Fewer clocks per instruction:** a pipeline that issues one micro-operation per clock, bypass between stages, ALU + branch fusion, 1-clock micro-operation chains, forwarded flags.
- **A front end that keeps up:** 4-byte-per-clock fetch, fast restart after a branch, lookahead read of the ROMs, predecoded instruction length.
- **Memory:** 4 KB caches with burst line fill and speculative data-cache read.
- **Clock:** critical paths cut without changing any clock count, up to 36 MHz (default) and 43.2 MHz (without FPU).

In addition, code written for the R8032's 32-bit extensions gains another 1.83× (geometric mean of six programs) over the same algorithm in Z80 code.

## Base: 32-bit pipeline

The core is an 8-stage in-order pipeline with a 32-bit datapath: a register file of 64 32-bit registers, a 32-bit ALU in two stages (2 × 16 bits in X2/X3), MUL 32×32→64 and DIV 64/32. Each Z80 instruction becomes one or more micro-operations read from ROM.

![REV12s core pipeline: 8 stages, 3 bypasses](img/speedup_pipeline.svg)

The blue arrows are the forwarding paths: without them, a dependent instruction would wait for the result to reach W, as in REV1. The full SoC block diagram is Figure 2-1 of the datasheet.

## Front end: fetch and decode one instruction per clock

The front end hands B one simple instruction per clock in native mode. In REV1 it fetched 4 bytes every 2 clocks and took 9 clocks to restart after a branch.

| Technique | Rev. | How it works | Measured effect |
| --- | --- | --- | --- |
| Pipelined fetch | REV3 | In the clock a word arrives, the core already offers the next address; the I-cache accepts one access per clock (`B2B = 1`) and a copy of the MSX mapper translates the next address in parallel | 4 bytes per clock (before 4 every 2) |
| Restart after a branch | REV3 | The target is requested in the flush clock itself; the in-flight word of the old path is discarded (`FMATCH`) | 9 → 6 clocks to the 1st micro-operation of the target |
| Direct load from the cache data | REV3 | With A empty and waiting for the arriving word, the instruction enters A without going through the queue | — |
| Second aligner port | REV2 | Points to position + length: the next window is captured 1 clock earlier | — |
| Capture only the bytes needed | REV2 | `mlen` table per opcode: the whole instruction on the main page, 3 bytes for ED, 4 for DD/FD | faster restart |
| Lookahead read of the ROMs | REV4/REV6 | The control ROM and the 1st micro-operation are read in the clock the window enters A (`pre_ld`), also from the capture register `win_q` | A passes the instruction to B in 1 clock (before 2) |
| Indices computed in A | REV4 | The register-file indices come out of A at the transfer (`idx_a`): B issues in the clock it receives the instruction | B without a register clock |
| ED decode ahead | REV10 | The ED decoder reads the bytes of the window in the clock it enters A | ADDL / LDL HL,(DE): 3.06 → 2.12 clocks |
| Predecoded length | REV12c/e | Each queue byte receives, when it arrives, the length of an instruction starting there (`plf`); length and next position are kept in registers (`alen_q`, `nq`) | the stage A loop starts at a flip-flop; same clocks |
| Branch prediction | REV2 | 16-entry return stack with a *checkpoint* per branch; predicted repeat of LDIR/CPIR/INIR/OTIR; "soft skip" of false CALL cc / RET cc | fib(16): 4,064 → 1,597 redirections |

The front end dropped from 20–34 % of the time (REV2) to 10–20 % (REV3). With the lookahead read (REV4), a loop of NOPs or of dependent LD A,B runs at 1.18 clock per instruction (REV3: 2.12).

## Execution: one micro-operation per clock

In native mode, a simple instruction goes out 1 clock after the previous one, dependent on it or not; in REV1 there were 4 clocks between micro-operations. The techniques below removed, one by one, the waits between dependent instructions.

| Technique | Rev. | How it works | Measured effect |
| --- | --- | --- | --- |
| Partial-write merge | REV2 | The 8/16-bit result is merged with the old register value already in X3, and the merged value is forwarded | dependent LD A,B: 6.84 → 2.18 clocks |
| Forwarding from X3 and from M | REV2 | B receives the next instruction in the issue clock; the value of a load is forwarded already in M | load → use 5 → 4 clocks |
| 1-clock floor + bypass in X1 | REV4 | The micro-operation issued 1 clock after its producer receives in X1 the complete value the producer computes in X2 (`x2_mrg`), with the same transforms as the register-file read | NOP, LD A,B, ADD HL,BC: 2.12 → 1.18 clock |
| Loads with age | REV4 | The load-use interlock keeps the last 3 destinations with their age | needed for the 1-clock floor |
| ALU + branch fusion | REV6 | A one-micro-operation instruction followed by JR cc / JP cc goes out as one; the branch is resolved in M with the registered F | sieve 1.21×, fib 1.25× (with the chains) |
| 1-clock chains | REV6 | Second port of the micro-operation ROM, always holding the next micro-operation of the chain; its indices are registered at issue | PUSH+POP 3.43 → 2.49; CALLL+RETL 7.01 → 4.59 |
| Forwarded flags | REV10/12 | ADC/SBC, RL/RR and DAA right after a flag writer receive C, H and N from X3 (only from 8/16-bit writers) | 2 → 1 clock |
| Load-use in 3 clocks | REV10 | Bypass from M to X1 (`zm_*`) for the value of a load, IN and MUL/DIV; it does not feed the address adders (REV11) | 4 → 3 clocks |
| Predicted repeat and soft skip | REV2 | LDIR & co. do not empty the front end at each iteration; a false CALL cc / RET cc discards only its own micro-operations | — |

An option studied and dropped was dual issue (two instructions per clock): tracing the six benchmarks gave only 1.02× of maximum gain, because almost every Z80 instruction depends on the previous one through A or F. Fusion, 1-clock chains and forwarded flags, pointed out by the same study (1.07–1.10× each), yielded more with much less hardware.

## Memory: caches that answer in the same clock

The core talks to the SDRAM through two direct-mapped 4 KB caches (instructions and data), 16-byte lines, and a 32-bit arbiter. A cache miss costs ~12 clocks since REV12g (before ~28).

| Technique | Rev. | How it works | Measured effect |
| --- | --- | --- | --- |
| Hit acknowledged in the answer clock | REV2 | A read hit is acknowledged in the clock the cache answers | load → use 5 → 4 clocks |
| Store in 1 clock | REV2 | A store accepted by the cache is acknowledged in the same clock | the store takes 1 clock in M |
| I-cache with 1 access per clock | REV3 | Back-to-back requests, no withdraw clock | 4-byte-per-clock fetch |
| Burst line fill | REV12g | The cache requests the 4 words of the line in one request; the SDRAM gets one READ per clock in the same open row | miss ~28 → ~12 clocks; memory copy −12.4 % |
| Speculative D-cache read | REV12g | The load in X3 offers its address (translated by a copy of the mapper); if the port is free, word and tag are read ahead, and a hit is answered in the 1st clock in M | no load wait clock; sieve −5.5 % |
| Comparison by virtual address (`VMATCH`) | REV12/12m | The in-flight word is compared with the request by the core's untranslated address, and with both candidates (`fa` and the flush destination); any translation change invalidates the comparison | takes the mapper off the critical path; same clocks |

The speculative read only applies in native mode, with the MMU off and not crossing a word; a mapper or mode write in the same clock cancels it. On the board, REV12g gave −9 % on the memory copy, −7 % on the bubble sort and −5 % on fib(16).

## ISA extensions: code written for the R8032

Rewritten with the 32-bit extensions, six programs become on average **1.83×** faster than the same algorithm in Z80 code, on the same R8032 (SoC simulation, REV12r). The gain comes from doing in one instruction what the Z80 does in several:

- **32-bit registers and operations** (L forms: ADDL, LDL, 32-bit immediate LDL): a 32-bit counter or pointer in one instruction, instead of 16-bit pairs with carry.
- **(rr) addressing with the whole 32-bit register** and 4-byte absolute addresses: data beyond 64 KB without page switching.
- **CALLL / RETL, JRW**: long calls and branches.
- **MLTUL / MLTSL** (DE:AX ← AX × rr, 64 bits) and **DIVUL / DIVSL** (64/32): multiply and divide in hardware.
- **BCD mini-FPU** (FADD/FSUB/FMUL/FDIV in the MSX double format): about 10× faster than the math-pack routines running on the R8032 itself.

| Program | Z80 code (clocks) | R8032 code (clocks) | Gain |
| --- | --- | --- | --- |
| 16×16 multiply ×256 | 62,216 | 5,673 | 10.97× |
| Memory copy | 113,361 | 68,653 | 1.65× |
| Sieve | 580,818 | 412,545 | 1.41× |
| Bubble sort | 57,628 | 45,142 | 1.28× |
| CRC-16 | 143,356 | 126,728 | 1.13× |
| fib(16) | 87,900 | 87,900 | 1.00× |

Without the multiply, the geometric mean is 1.28×. There is no C compiler that generates the extensions: Dhrystone (Results section) was measured with SDCC Z80 code.

## Clock: shorter paths without changing the clocks

The clock only rises if every path between two flip-flops fits in the period; the R8032 shortened its paths without changing any clock count (benchmarks and CPI identical at each step). The clock is always a multiple of 3.58 MHz (CPT = clocks per Z80 T-state), so that the governor keeps the exact timing of the Z80 and R800 modes.

Four tricks recur:

1. **Compute for every candidate and choose at the end** (speculation): prefixes, control ROM and micro-operation address are computed in parallel for the candidate windows, and the choice comes after the load decision (REV5, REV12); the memory compares the in-flight word with both possible addresses (REV12m).
2. **Keep in a register what used to be computed on the path**: `fa + 4` (`fa4`), the ED length (`edl_q`), prefixes added once (`pfxa`), length and next position of the instruction in A (`alen_q`, `nq`), flag selectors decoded on entry to X3 (`fw_x3`, `ck_x3`).
3. **Copy logic to separate destinations**: copies of the MSX mapper for the fetch, a private copy of `flush_q` (`flush_qf`), the length field of the control ROM as LUT logic instead of BSRAM (2.3 ns less clock-to-out).
4. **Take off the path what does not need to be there**: the M → X1 bypass does not feed the address adders; the forwarded flags do not wait for the mispredicted-branch test (`br_fm`); the I-cache address does not wait for the self-modifying-code comparison.

| Rev. | Clock on the board | Fmax (Gowin) | What changed in timing |
| --- | --- | --- | --- |
| REV12s | 36 MHz, 16/16 | 36.52 MHz | `XB` = 0 in the self-test: buffer back to 2 BSRAM (logic 97 % → 87 %) |
| REV12f/g | 43.2 MHz, 14/14 (no FPU) | 43.20 / 43.47 MHz | `apf`, `br_fm`, I-cache address earlier |
| REV12e | — | 41.06 MHz | length and next position in registers |
| REV12 | — | 37.17 MHz | candidate ED window, `pfxa`, `VMATCH` |
| REV11 | 36 MHz, 14/14 | 36.00 MHz | `clen` in LUTs, `flush_qf`, bypass off the adders |
| REV8–10 | 27 MHz, 14/14 | 34.96 MHz (REV10) | the REV6 core passes at 27 MHz; at 43 MHz it failed on timing |
| REV5b | 43.2 MHz, 14/14 | 32.9 MHz | `edl_q`, `fa4`; 57 MHz failed on the board |

nextpnr was optimistic throughout the series (62–67 MHz for what Gowin gave as 33 MHz); since REV11 the clock decisions follow the Gowin report. With the compact mini-FPU Gowin reaches 38–40 MHz (it does not close 43.2), so the default is 36 MHz; 43.2 MHz is for the build without FPU.

## Measured results

The same sieve in Z80 code dropped from 2.31 million to 581 thousand clocks between REV1 and REV12g; since then the changes have been in clock and area, not in clocks per instruction.

![8,190-position sieve by revision, REV1–REV12g](img/speedup_sieve_by_rev.svg)

In time, on the board, the native sieve took 18.3 ms in REV5b (43.2 MHz), 14.1 ms in REV12f and 13.3 ms in REV12g (43.2 MHz, no FPU) and 16.0 ms in REV12s (36 MHz, with FPU).

**Dhrystone 2.1** (SDCC, pure Z80 code, the same binary in the three modes, 36 MHz, REV12s):

| Mode | Clocks per loop | Dhrystones/s | DMIPS |
| --- | --- | --- | --- |
| Native | 3,191 | 11,281 | 6.42 |
| R800 | 38,294 | 940 | 0.535 |
| Z80 (3.58 MHz) | 232,795 | 155 | 0.088 |

**Remaining limits:** about 6 clocks to restart after a mispredicted branch (they dominate CRC and multiply); ED instructions at 2 clocks; load use at 3 clocks; and a full FPGA (87 % of the logic and 46/46 BSRAM), which limits what still fits without taking something else out.

## Sources

- `docs/R8032_Optimizations.md` (REV2–REV6, dual-issue study) and `docs/R8032_Changes.md` (REV8–REV12t), R8032_Fast_32-bit_MPU repository
- Board measurements: self-tests on the Tang Nano 20K; Dhrystone and R8032-code benchmarks: `13_soc/sim/dhry/` and `13_soc/sim/bench/`
