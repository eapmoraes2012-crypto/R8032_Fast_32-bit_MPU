# R8032 — Fast 32-bit CPU for the MSX — Datasheet

> **Edition 1.23 · December 31, 2026 · design revision R8032-REV16**
>
> The R8032 is a 32-bit design: the internal datapath and buses are 32 bits wide, with no 64-bit instructions. REV12 runs the REV6 pipeline (fusion, 1-clock chains) with the REV10 improvements at **35.8 MHz (cartridge, 35.7955 MHz) / 36 MHz (self-test)**, with the REV12g memory system (burst line fills, speculative D-cache reads) and a **mini-FPU** that computes in the MSX BCD double format (section 5.2). With the FPU the clock is 35.8 MHz (cartridge) / 36 MHz (self-test); without it (REV12g) 42.95 / 43.2 MHz, 14/14 on the board.

The R8032 is a 32-bit CPU binary compatible with the Z80 and the R800. It is implemented in the Gowin GW2AR-18 FPGA of the Sipeed Tang Nano 20K and is designed as an MSX cartridge. It executes Z80 and R800 code with the original MSX timing, and adds a native 32-bit mode with an MMU, privilege levels, 16/32-bit integer extensions and a multiply/divide unit.

## 1. Overview

**Main features**

- **One core with five operating modes:** Z80 in ROM, Z80 in DRAM, R800 in ROM, R800 in DRAM and native 32-bit. A timing governor reproduces the original Z80 and R800 instruction times in the first four modes (chapter 3).
- **Registers:** 32-bit registers accessed in three sizes: B (8 bits), W (16) and L (32). There is a shadow set (AX'..HL') and eight extra registers R0 to R7. REV15: every R8032 extension names any of these 16 registers directly with a 4-bit code (no bank switching).
- **Pipeline:** an overlapped two-stage decoder with static branch prediction and a return stack, followed by a 7-stage execution pipeline with forwarding. The 32-bit ALU is split in two 16-bit halves (stages X2/X3); REV2 also forwards its complete result from X2. In native mode a simple main-page instruction issues every clock (REV4; REV3: every 2 clocks; REV1: 4), with an X1 bypass for a dependent one.
- **Integer extensions:** 16/32-bit arithmetic, logic, shifts, bit operations, loads with 32-bit absolute addresses and 16-bit displacements, 32-bit stack, jumps, calls and returns, I/O by size, CAS/XCHG, and multiply/divide (8×8, 16×16, 32×32 → 64; 16/8, 32/16, 64/32).
- **Internal bus:** 32 bits everywhere — fetch (4 bytes per request), data (4-byte words with byte enables), caches, arbiter, boot copier, exchange buffer and SDRAM controller (one SDRAM word per access, the native width of the embedded SDRAM).
- **Memory:** 4 KB instruction cache and 4 KB data cache (direct-mapped, 16-byte lines, write-through data cache with a 4-entry write buffer). MMU with instruction and data TLBs and **Sv32** paging (2 levels, 4 KB pages and 4 MB megapages). Physical memory is the board's embedded 32-bit SDRAM (8 MB).
- **MSX memory:** a 4 MB MSX memory mapper and a 2 MB MegaRAM inside the physical memory, usable in every mode.
- **System:** supervisor and user modes, exceptions, a system call, a 32-bit timer comparator, atomic CAS and XCHG, and a 64-byte context save and load (SVCTX/LDCTX).
- **MSX interface:** a message protocol on I/O ports 0Bh to 0Dh with 2 KB FIFOs. The 16 KB exchange buffer holds the boot image. REV12q: on the R8032 cartridge board (`r8032_cart2_top`: A8–A15 and /SLTSL wired) the buffer is also the MSX window at 8000h–BFFFh of the cartridge's slot (zero wait, `r8032_slot_win`), and the core reads/writes it at physical 800000h (32-bit data accesses outside the cache); port EDh reads 57h there and the monitor reports the window in HELLO and serves WPUT/WGET by CPU copies. The V9968_Cartridge board has no window.
- **Software:** a resident monitor, `R8032.COM` and the `r8032io` driver for MSX-DOS, and the R8032AS assembler that runs on the MSX (section 8.5).

**Implementation estimate (cartridge, `r8032_cart_top`, REV5)**

| Item | R8032 |
| --- | --- |
| Clock | **35.7955 MHz = 3.579545 × 10 (CPT 10, default since REV12k)** from the 14.31818 MHz board oscillator (self-test: 36 MHz from the 27 MHz crystal), compact mini-FPU; 42.9545 MHz (CPT 12, `R8032_CLK43`, with `R8032_NO_FPU`: REV12g, 14/14 on the board at 43.2 MHz), 28.6364 MHz (CPT 8, `R8032_CLK28`) and 57.2727 MHz (CPT 16, `R8032_CLK57`) are optional |
| LUT (Yosys 0.71 `synth_gowin`) | 12,681 LUT + 1,741 ALU + 199 RAM16 (REV5: 12,349; REV4: 12,924; REV3: 12,269; REV1: 9,167) |
| Flip-flops (Yosys) | 6,277 (REV5: 5,920; REV4: 6,134) |
| BSRAM (Yosys) | 40 of 46 (the uop ROM is dual-port since REV6) |
| DSP | 4 MULT18X18 |
| nextpnr-himbaechel (placement) | 16,457 LUT4 of 20,736 (79 %), 7,471 DFF (48 %), 40 BSRAM (REV5: 76 %; REV1: 60 % LUT4) |
| Fmax (nextpnr, routed; optimistic, see section 11) | REV6: 47.6 MHz at the 42.95 MHz constraint (seed 3; seed 2 does not finish routing); REV5: 62.0 MHz at the 57.27 MHz constraint (seed 2, no hold violations) (REV4: 55.4; REV3: 61.7–67.0; REV1: 103.6 MHz; section 10.1) |
| Status | simulation complete (chapter 11); self-test passed on the Tang Nano 20K; MSX cartridge test pending |

## 2. Architecture

The SoC has four parts:

- **The core:** pipeline, 32-bit register file, multiplier and divider, BCD mini-FPU, timer and interrupt logic.
- **The MSX system:** mode registers, the timing governor, the MSX memory mapper and MegaRAM, the I/O ports and the FIFOs.
- **The memory subsystem:** MMU (Sv32), caches, arbiter and SDRAM controller — all on 32-bit words.
- **The MSX interface:** the slot interface and the 16 KB buffer, which also holds the boot image.

![R8032 SoC block diagram (REV12t)](img/R8032_block_diagram.svg)

*Figure 2-1. SoC block diagram (REV12t). Groups: MSX interface (left), MSX system, 32-bit core (pipeline Fetch → A → B → X1 → X2 → X3 → M → W, with the X2 → X1 and M → X1 bypasses) and memory subsystem. Since REV12g a cache miss fills the 16-byte line in one SDRAM burst (one READ per clock); the XB path (REV12q) gives the core 32-bit access to the 16 KB buffer at physical 800000h (cartridge boards; off in the self-test). Source: `docs/img/gen_block_diagram.py` (PNG copy `docs/img/R8032_block_diagram.png`).*

### 2.1 Core pipeline

- **Fetch:** a 32-byte prefetch queue (eight 32-bit words) is filled by 4-byte requests to the I cache, back to back while there is room. REV3, MMU off: the fetch is pipelined — in the clock a word arrives the core offers the next one (`i_nxt`, with its address `i_addr_n` translated in parallel by a copy of the MSX mapper) and the memory system sends it to the I cache at once (the I cache accepts one access per clock, `B2B = 1`): one 4-byte fetch per clock (4 bytes per clock; REV2: one every 2 clocks). The memory system acks a word only if it is the one of the address requested in that clock, so after a branch the core requests the target at once — in the flush clock itself for a branch resolved in X2 — and a word still in flight for the old address is discarded (parameter `FMATCH`, set in the SoC; a simple memory without that guarantee uses the REV2 withdraw protocol). With the MMU on, the fetch works as in REV2. A 13-byte aligner (four consecutive queue words plus a byte shift) presents the instruction window to the decoder; a second aligner port (REV2) presents the window of the NEXT instruction (current offset + length).
- **Decoder, stage A:** captures the window, removes the prefixes (DD/FD, CB, ED; REV15: the two-byte NF prefixes ED 20\~25) and reads the ED decoder ROMs (ROM_A, ROM_B) and the main-page ROM. It then reads the first micro-operation and computes the instruction length. REV2 (native mode): in the clock the length becomes known, the instruction goes to stage B and the next one is loaded straight from the second aligner port, so stage A takes one main-page instruction every 2 clocks and one ED instruction every 3 (the ED decoder id is used 1 clock after the window). A window is taken as soon as the whole main-page instruction (length table `mlen`, generated from `mainctrl.mem`), 3 bytes of an ED instruction or 4 bytes of a DD/FD/bank-prefixed one are in the queue. REV3: when stage A is empty and waiting for exactly the word that arrives, the instruction is loaded straight from the fetch data (one clock before it is in the queue); every window records how many of its bytes are valid, so an instruction taken through the capture register also goes to B as soon as its length is known; and when the last micro-operation of a chain issues, the micro-operation ROM already reads the first one of the instruction in stage A. REV4: a window loaded straight into stage A has its main-page control word and its first micro-operation read in the load clock (lookahead, address taken from the window itself), so stage A passes a main-page instruction to B in the clock after it received it: one instruction per clock. ED-page instructions still take 3 clocks (ED decoder).
- **Branch prediction:** stage A predicts JP nn, JR e, CALL nn, RET (16-entry return stack), the backward conditional branches (JR cc, DJNZ, JP cc) and, in REV2, the repeat of the block instructions (LDIR, CPIR, INIR, OTIR and the decrementing forms: target = own address), and restarts the fetch at the target at once. Stage X2 verifies each prediction; a wrong prediction flushes the front end and restores the return stack to the state its branch saw in stage A (a taken RET cc also pops it). REV2 (native mode): a taken, unpredicted branch whose target is the next instruction (the SKIP micro-operation of CALL cc / RET cc with a false condition) does not flush: only the remaining micro-operations of that instruction are discarded.
- **Decoder, stage B:** holds the complete decoded candidate (register indices, interlocks). REV4 (native mode): the register-file indices are computed from stage A in the transfer clock, so B issues in the clock it received the instruction (REV2/REV3: 1 clock later). Issue floor (REV4, native mode): the first micro-operation of an instruction may issue 1 clock after the previous micro-operation; a dependent one gets the producer's X2 value through an X1 bypass. Still 2 clocks: between the micro-operations of a chain, a flag reader in X2 (ADC/SBC/RL/RR carry, DAA, branch condition) right after a flag writer. REV2/REV3: one micro-operation every 2 clocks, dependent or not. In every revision: 4 clocks between a load / IN / MUL-DIV read and a micro-operation that reads its result; 4 clocks before a micro-operation that reads F as an operand (PUSH AF); 3 clocks after a MUL/DIV micro-operation. The next micro-operation of a chain is read from the ROM in the clock its predecessor issues. REV1 issued one micro-operation every 4 clocks (5 after a load). In the governed modes B still waits 4 clocks per instruction for the timing table.
- **REV6 (native mode):**
  - *Fusion:* when B issues a single-micro-operation instruction without memory access, branch, MUL/DIV, I/O or serialization, and A holds a complete JR cc or JP cc (no prefix), both retire together: the micro-operation carries the branch (condition, prediction and the address to go to if the prediction is wrong). The branch is resolved in M with the registered F, which then holds the flags of the micro-operation itself and of every older one; this is the same absolute time at which the separate branch would have been resolved in X2 two clocks later, and only the issue slot disappears. A wrong prediction flushes from M (the younger micro-operation in X3 does not enter M nor write F). The pair is fused only when the first instruction writes flags or the branch is predicted taken (otherwise the separate branch resolves 1 clock earlier, which matters when it is mispredicted).
  - *Chains at 1 clock:* the micro-operation ROM has a second read port (true dual-port BSRAM, no extra blocks): it always holds the micro-operation after the current one, read when B is loaded and at each issue, so the register indices of the next one are computed from it and registered at the issue. A chain micro-operation may then issue in the next clock, with the X1 bypass and the usual load-use and flag rules; after a branch micro-operation (the SKIP of CALL cc / RET cc) the next one still waits 2 clocks. The first port now only serves stage A.
  - *Capture-register lookahead:* a window loaded into A from the capture register (`win_q`) also gets its control word and first micro-operation read in the load clock, as the direct loads do, so A passes it to B one clock later.
- **Execution:** each instruction runs as one or more micro-operations from the micro-operation ROM (107 bits; bit 106 is unused). Stages: XR (register read) → X1 → X2 (ALU low half, branch resolution) → X3 (ALU high half, flags) → M (memory, multiplier, divider) → W (write-back). REV2: stage X2 also computes the complete 32-bit result (for forwarding only; the flags stay in X3), partial writes (8/16 bits, high byte) are merged with the old register value in X2/X3 and, for loads, IN and MUL/DIV results, in M, and every stage forwards the merged complete value (X2 > X3 > M > W), so a partial write no longer waits for W. The ADC/SBC carry-in is read in X2. REV4: a micro-operation issued 1 clock after its producer reads its operands too early; in X1 they are replaced by the producer's complete X2 value (`x2_mrg`), with the transforms of the register read (high byte, immediate, F, PC), and so are the store data and the old value of a partial write. The flags a micro-operation keeps from F (C of INC/DEC, CPL...) are taken from the current F in X3, and the load-use interlock keeps the last 3 load / IN / MUL-DIV destinations with their age.
- **Sizes:** the micro-operation size field keeps 2 bits: 0 = 8, 1 = 16, 2 = 32 bits. The value 3 is an **alias of 32 bits** in every unit (ALU, LSU, write merge, MUL/DIV), so no encoding can produce a 64-bit operation.
- **Serializing instructions:** CR writes, I/O, EI/DI/RETN/IM, privileged instructions and EXX/EX AF wait for an empty pipeline; CR writes (except EI/DI/RETN/IM) and privileged instructions also refetch the instructions that follow.
- **Stores in the governed modes:** a store holds the next instruction until it has left the pipeline, and the front end is refetched when the stored line was in the I cache (self-modifying code, chapter 7).
- **Register file:** 64 entries of 32 bits with three read ports and one write port (section 4.1).
- **Load/store unit:** 4-byte words with byte enables; an access that crosses a 4-byte word (a 16-bit access at offset 3, a 32-bit access at offset 1 to 3) becomes two transactions.
- **Multiplier and divider:** the multiplier uses four 18×18 DSP blocks in one pass (5 clocks) for every size up to 32×32 → 64; the divider is iterative, one bit per clock, with a 64/32 dividend.
- **Memory order:** program order; writes are posted to the data cache's 4-entry write buffer, which has the highest priority in the arbiter. FENCE and ISYNC execute as NOPs. REV2, MMU off: a posted write is acknowledged in the clock the data cache accepts it, and a read hit in the clock the cache answers (one M clock per store, two per load). A store micro-operation may also write its address back to a register: PUSH, CALL and RST store and update SP in one micro-operation.

### 2.2 Memory subsystem

- **Instruction path:** core → MMU-I → I cache → arbiter → SDRAM controller.
- **Data path:** core → MMU-D → D cache → arbiter → SDRAM controller.
- **MMU off:** each request skips the translation stage and reaches the cache in the same clock.
- **Arbiter priority (`mem_arb5`):** D cache > MMU-D walker > I cache > MMU-I walker > boot copier (active only at reset).
- All paths carry a 32-bit word and a 21-bit word index (8 MB). Details are in chapter 7.

## 3. Operating modes

The core is single. The five modes come from three configuration signals: `native32`, `is_z80` and `is_rom`.

| Mode | native32 | is\_z80 | is\_rom | Timing governor |
| --- | --- | --- | --- | --- |
| Z80 in ROM (after reset) | 0 | 1 | 1 | active, Z80 timing |
| Z80 in DRAM | 0 | 1 | 0 | active, Z80 timing |
| R800 in ROM | 0 | 0 | 1 | active, R800 timing (+ ROM wait) |
| R800 in DRAM | 0 | 0 | 0 | active, R800 timing |
| Native 32-bit | 1 | – | – | off |

**Mode registers (`r8032_mode.v`)**

- **Port 3DH:** a read returns **32H** (the R8032 ID). Writing A5H arms **one** write to port 3EH; any other value disarms.
- **Port 3EH (R8032\_MODE):** bit 0 = NATIVE (32-bit native mode). Bits 2:1 are reserved (stored and read back, no effect). Bit 3 = BUSY (read-only, 1 while a requested mode change is pending).
- **Ports E4H/E5H:** an emulated S1990 that handles only register 6 (bit 5: 0 = R800, 1 = Z80; bit 6: 0 = DRAM, 1 = ROM). Reset value 60H (Z80 in ROM). The other S1990 registers pass through.
- A mode change takes effect at an instruction boundary, with the pipeline empty.

**Timing governor (`timing_gov.v`).** In the four governed modes the governor holds the issue of each instruction until the original Z80 or R800 time of the previous one has elapsed, so Z80 and R800 software keeps its timing.

**Native mode.** The governor is off and instructions run at pipeline speed. The MMU, privilege levels and all 32-bit extensions are available. The extensions also decode in the governed modes.

## 4. Programming model

**Registers and sizes.** The registers are 32 bits wide and are accessed in three sizes: B (8 bits), W (16) and L (32). The size is part of the mnemonic (ADDW, LDL, PUSHL ...). In the ED extensions the size field is 00 = W, 01 = L for the ALU/LD rows (the B forms use their own encodings); the other value is not decoded.

- **Architectural registers:** AX (accumulator), BC, DE, HL, IX, IY, SP and PC, all 32 bits. The Z80 registers are their low parts: A and F, BC, DE, HL, IX, IY, SP and PC. A 16-bit (W) or 8-bit write preserves the upper bits, as the Z80 does with 8 bits inside 16; a 32-bit (L) write replaces the whole register.
- **WX:** an extra 32-bit working register.
- **Shadow set:** AX', BC', DE' and HL', switched by EXX and EX AF,AF'. EXINI (`ED 09`) undoes both switches. In 32-bit operations they are written LAX', LBC', LDE', LHL' (the assembler accepts both names).
- **Extra registers:** R0 to R7 (called N0 to N7 before REV15; the assembler still accepts N0..N7). In 32-bit operations they are written LR0 to LR7 for clarity (as LAX, LBC, LDE, LHL); the assembler accepts R, LR and N names.

**Registers addressable in the R8032 extensions** (REV15: 4-bit register code in the register byte `dddd aaaa` or in `bbbb`):

| Code | Register | Code | Register |
| --- | --- | --- | --- |
| 0 | AX (accumulator, 32 bits) | 8 | R0 |
| 1 | BC | 9 | R1 |
| 2 | DE | 10 | R2 |
| 3 | HL | 11 | R3 |
| 4 | AX' | 12 | R4 |
| 5 | BC' | 13 | R5 |
| 6 | DE' | 14 | R6 |
| 7 | HL' | 15 | R7 |

Codes 0\~7 follow EXX and EX AF,AF' as on the Z80: after EXX, code 1 is the physical BC' and code 5 the physical BC (likewise for AX/AX' after EX AF,AF'). IX, IY and SP are not general registers of the extensions: they are the bases of the addressing modes `(IX+dd)`, `(IY+rr)`, `(SP+rr)` ... and are moved with `LDL IX/IY/SP,rr`, `LDL rr,IX/IY/SP`, `LDL IX/IY/SP,nnnn` and `LDAL IX,(IX+rr)` (also IY, SP: xy := xy + rr) (ED 22 B0\~BB). 8-bit operands keep the Z80 register code (B C D E H L - A) in the low 3 bits of the field.

### 4.1 Physical register bank

The bank has 64 entries of 32 bits (`regfile32.v`): three read ports and one write port. Two read ports are in BSRAM; the third (port D) is in LUT RAM.

| Index | Register |
| --- | --- |
| 0 | AX (accumulator) |
| 1, 2, 3 | BC, DE, HL |
| 4 | WX |
| 5, 6, 7, 8 | AX', BC', DE', HL' (shadow set) |
| 9, 10 | IX, IY |
| 11 | SP |
| 12, 13 | internal temporaries |
| 14 | I (interrupt vector register) |
| 15 | R (holds the value written by LD R,A) |
| 16 to 23 | R0 to R7 (register codes 8 to 15; were N0 to N7) |
| 24 | internal temporary |
| 32 to 63 | control registers CR00 to CR31 |

EXX swaps BC/DE/HL with BC'/DE'/HL', and EX AF,AF' swaps AX with AX'. The swap is a register-mapping change; no data moves.

### 4.2 Bank prefixes (removed in REV15)

REV14f and earlier reached BC'..AX' and N0..N7 through the prefixes ED 0B (shadow), ED 0E (N0\~N3) and ED 0D (N4\~N7). REV15 gives every extension the 16 registers directly, so the prefixes have no use; REV15b removes their logic: ED 0B / 0D / 0E are free, undefined ED opcodes (2-byte NOP, or cause 7 with CR14.TE = 1).

### 4.3 Control registers

Control registers are read by MFCR (`ED 25 40+n`, AX ← CR[n]) and STCR (`ED 25 20+k · 0000 rrrr`, rr ← CR[k]) and written by MTCR (`ED 25 60+n`, CR[n] ← AX) and LDCR (`ED 25 00+k · 0000 rrrr`, CR[k] ← rr) (REV15 encodings). All four are privileged. CRnn is register-bank index 32 + nn. All control registers are 32 bits.

| CR | Bank index | Function |
| --- | --- | --- |
| CR00 to CR07 | 32 to 39 | free: software scratch (exception handlers use them, for example to switch stacks) |
| CR08 | 40 | 32-bit timer comparator: an interrupt is requested when the timer equals CR08 (chapter 9). Reset: FFFFFFFFh. |
| CR09 | 41 | exception and interrupt vector (0040h after reset) |
| CR10 | 42 | interrupt enable: bit 0 = IE. A write sets IFF1 and IFF2. |
| CR11 | 43 | exception cause (chapter 9) |
| CR12 | 44 | fault address, or an auxiliary value (SCALL: n; cause 7: 0 = illegal ED opcode, 2 = privileged in user mode) |
| CR13 | 45 | EPC: return address of the exception |
| CR14 | 46 | MMU control: bit 0 = enable; bit 1 = user (old form, accepted on write); bit 2 = TE (enables the illegal-instruction and divide-error exceptions); bits 15:8 = ASID |
| CR15 | 47 | MMU: page-table root (20-bit PPN of the level-1 table) |
| CR16 | 48 | write: flushes the TLB entry of a virtual address |
| CR17 | 49 | write: bit 0 = flush the whole TLB; bit 1 = flush by ASID (bits 15:8); bit 2 = invalidate both caches |
| CR18 | 50 | privilege: bit 0 = U (current mode, 1 = user); bit 1 = PU (previous mode). Exception entry sets {PU = U, U = 0}; SYSRT shifts it right by one bit. |
| CR19 to CR30 | 51 to 62 | free (REV4 and earlier: DMA channels; REV5 has no DMA) |
| CR31 | 63 | free |

**Write timing.** Writes to CR14 or CR18 through MTCR or LDCR take effect a few clocks later: the next instruction may still decode with the old value. To change the privilege mode use JP USER, SYSRT or an exception, which flush the pipeline. Reading CR14 does not return the current mode; read CR18.

### 4.4 Flags

The flag register F is 8 bits wide, with the Z80 layout, including the undocumented Y and X bits. IFF1, IFF2 and IM 0/1/2 exist as on the Z80.

| Bit | 7 | 6 | 5 | 4 | 3 | 2 | 1 | 0 |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| Flag | S | Z | Y | H | X | P/V | N | C |

Rules by operation size (B = 8, W = 16, L = 32 bits):

- **C:** carry out of the top bit of the size (bit 7, 15 or 31). **Z:** the whole result at the operation size. **S:** the top bit of the size.
- **P/V:** parity of the low byte in logical operations (as on the Z80); overflow at the sign bit of the size in arithmetic operations.
- **H:** carry from bit 3 to bit 4 at any size, except ADD HL,pp / ADD IX,xx / ADD IY,yy / ADC HL,pp (bit 11 → 12) and SBC HL,pp (borrow at bit 12), as on the Z80; shifts and rotations clear H.
- **N:** set by subtractions, cleared by additions. **Y, X:** bits 5 and 3 of the result.

These rules apply only to the flags an instruction affects; for example, 16-bit INC and DEC change no flags. The multiply and divide flag rules are in Appendix A.

## 5. Instruction set

The set starts from the Z80 and adds extensions through the ED prefix:

- **The whole Z80 set,** including the undocumented instructions (IXH/IXL/IYH/IYL, SLL, IN F,(C), OUT (C),0, DD CB / FD CB with a register copy). It is verified instruction by instruction against a reference Z80 model, including ZEXDOC (chapter 11).
- **The R800 multiplications** MULUB and MULUW (MLTUB/MLTUW).
- **The R8032 extensions** (326 forms, 115 mnemonics, Appendix C):
  - arithmetic and logic: **three-operand** 16/32-bit ADD, ADC, SUB, SBC, AND, OR, XOR and MLT (`ADDL HL, DE, BC`: HL := DE + BC, REV13; the assembler still accepts `ADDL HL, BC` = `ADDL HL, HL, BC`); CMP, INC, DEC, CPL, NEG; 1-bit shifts and rotations (SAR, SHL, SHR, RLC, RRC); BIT/SET/RES on 16 and 32 bits;
  - loads and stack: LDW/LDL register, immediate, (rr), (nnnn) with a **32-bit absolute address**, (IX+dd)/(IY+dd) with a 16-bit displacement, **(IX+rr)/(IY+rr)** with a register index and **(PC+dd)** relative to the next instruction (REV13; also 8-bit `LD r`, and `LDAL rr,(PC+dd)`); PUSHL/POPL;
  - control flow: JRW/DJNZW (16-bit relative), JPL (32-bit absolute, through a register, conditional), CALLL, RETL;
  - multiply and divide: MLTSB/MLTUB, MLTSW/MLTUW (→ DE:HL), MLTSL/MLTUL LAX,rr (→ **DE:AX** = AX × rr, 64-bit product); DIVSB/DIVUB, DIVSW/DIVUW (DE:AX / rr), DIVSL/DIVUL (**DE:AX 64-bit / rr 32-bit** → AX quotient, DE remainder);
  - atomics: CASL, EXL;
  - I/O and system: INW/INL, OUTW/OUTL on port (C); MFCR, MTCR, LDCR, STCR, PGINV, FLUSH, PROT, RESET, STDBY, SCALL, SYSRT, JP USER, FENCE, ISYNC, SVCTX, LDCTX, EXINI;
  - **REV15 encoding (new format, NF):** every extension is `ED pp op [dddd aaaa] [immediate]` with the two-byte prefix ED 20\~25 (page) and a register byte of two 4-bit codes, so all extensions reach the 16 registers AX BC DE HL AX' BC' DE' HL' R0\~R7 directly; the bank prefixes are gone; each form is one byte longer than in REV14f, with the same micro-operations and clocks per micro-operation. REV15b moves the mini-FPU to page ED 26 and makes ED 28\~2D the Q (64-bit) pages of the R8064, so **153 ED second bytes** and the page ED 27 are free for future instructions (section 5.1).
  - **REV14f addressing:** `(SP+dd)` (16-bit signed displacement from SP), `(SP+rr)` and `(PC+rr)` (SP or the address of the next instruction plus a register), for LDW, LDL, the 8-bit LD r and LDAL (also `LDAL d,(SP+rr*4)` / `(PC+rr*4)`): stack frames and position-independent tables.
  - **REV14e (mnemonics up to 6 characters, Z80 style; encodings unchanged):** LEAL → LDAL, CMOVL → CLDL, MACW / MACL → MLTACW / MLTACL, SUBCL → SBCL, MULW / MULL → MLTW / MLTL, XCHGL → EXL, XADDL → EXADDL, RDCYC → LDCYC. The old names are not accepted by the assembler any more.
  - **REV14:** ALU with a 16-bit immediate (ADD, AND, OR, XOR, CP, MLTL, LDAL d,a,dd); loads with zero extension (LDZB, LDZW; aliases ZEXB, ZEXW) (REV14b: the bit unit and its instructions — shifts by n, CLZL, POPCL, BSWAP, bit fields, LDSB/LDSW — were removed for area); CLDL cc; CALLR; DJNZL on any register; LDIRL and FILLL (32-bit words); PUSHM / POPM of a register range; scaled index (IX+rr\*2) / (IX+rr\*4) and LDAL d,(xy+rr[\*4]); MLTACW / MLTACL; EXADDL; ICINV / DCINV (one cache line); LDCYC (clock counter). ADCW / SUBCW were removed (their slots are MLTACW / MLTACL). Word-mode LDIR in native mode (4 bytes per iteration when aligned); MLTW / MLTL in one micro-operation;

  - **REV14c (opcode compaction):** LDCYC, ICINV, DCINV, LDZB, LDZW and EXADDL share the page ED CB; PUSHM and POPM share ED E3; DJNZL moved into the branch page ED 2A. Instructions, lengths and clocks are unchanged; only these encodings changed. ED C5, CC, CD, D5 and E5 are free again.

**Opcode space reserved for the R8064 (REV14c).** Two groups of ED opcodes are kept for the 64-bit R8064, so its integer and FPU instructions can be added without moving any R8032 encoding:

- **Q pages ED 28\~2D (REV15b):** `ED (pp+8) op ...` is the Q-size (64-bit) form of the NF instruction `ED pp op ...` of size L, with the same op and register byte and no extra byte (a Q immediate is 8 bytes; for example `ED 28 1x --` = ADDQ d,a,b, as `ED 20 1x --` = ADDL; `ED 2A 07 -- n64` = LDQ d,n64). One rule covers every present and future L form, with no extra byte. The Q prefix ED 05 of REV14c–REV15 is free.
- **FPU (REV15b):** the FPU is the NF page ED 26: the mini-FPU uses op 00\~71 (section 5.2), and op 80\~FF are reserved for the R8064 FPU instructions the mini-FPU does not have.

**Reserved opcodes.** The reserved instruction ids (the Q-size forms, WAKE and the FPU instructions the mini-FPU does not have, list in Appendix C) the Q pages ED 28\~2D and ED 26 80\~FF are **undefined** on the R8032: with CR14.TE = 0 (reset) they execute as a **2-byte NOP**, exactly like an undefined ED opcode on the Z80; with TE = 1 they raise cause 7 (CR12 = 0). Only the two bytes `ED xx` (an undefined second byte or a Q page) or the three bytes `ED 26 op` are consumed; the bytes that follow are executed as the next instruction.

**Encoding notes**

- **Absolute addresses:** `LDW/LDL (nnnn),rr` and `LDW/LDL rr,(nnnn)` take a 4-byte little-endian address; the instructions are 7 bytes long.
- **CPL and NEG by size (REV15 `ED 21 16\~1B`):** CPLW/CPLL/CPLB x = `ED 21 op · 0001 xxxx`; NEGW/NEGL x = `ED 21 op · xxxx 0001`; NEGB s = `ED 21 1B · ssss 0001` (A ← 0 − s). The Z80 CPL and NEG remain valid for A; NEGB operates on AX.
- **Block instructions:** LDIR `ED B0`, CPIR `ED B1`, INIR `ED B2`, OTIR `ED B3`, LDDR `ED B8`, CPDR `ED B9`, INDR `ED BA`, OTDR `ED BB`.
- **Undefined ED opcodes** (including `ED CF`, `ED ED`, `ED F1`, every free second byte of section 5.1, the reserved pages ED 26 / 27 and every reserved opcode) are illegal: cause 7 with TE = 1, otherwise a 2-byte NOP. A free op byte inside a used page (`ED pp op`) is illegal too and is consumed as the 3 bytes `ED pp op`.

**Known limitation (inherited).** NEGB, IN A,(C) and LD A,I write the main AX and ignore an active EX AF,AF' swap.

### 5.1 ED prefix opcode table (REV15)

REV15 keeps the Z80, R800 and mini-FPU ED opcodes where they were and moves every R8032 extension into six pages behind a **two-byte prefix**:

```
ED pp op [dddd aaaa] [immediate / displacement]
   pp = 20h..25h  page (26h, 27h reserved for future pages)
   op            operation (page 20h: oooo bbbb, bbbb = 3rd register; page 24h: bbbbb ooo, bit number; page 25h: ooo kkkkk, control register)
   dddd aaaa     register byte: destination / first source as 4-bit register codes (section 4)
```

| ED second byte | Use |
| --- | --- |
| 40\~7F | Z80 ED instructions (IN r,(C); OUT (C),r; SBC/ADC HL,rr; LD (nn),rr; LD rr,(nn); NEG; RETN; RETI; IM 0/1/2; LD I,A; LD R,A; LD A,I; LD A,R; RRD; RLD) |
| A0\~A3, A8\~AB, B0\~B3, B8\~BB | Z80 block instructions (LDI ... OTDR) |
| C1, C9, D1, D9, E1, E9, F9; C3, F3 | R800 MULUB A,r (MLTUB); MULUW HL,BC / HL,SP (MLTUW) |
| 20\~25 | **NF pages** of the R8032 extensions (tables below) |
| 26 | **NF page of the FPU** (REV15b; mini-FPU, section 5.2; op 80\~FF reserved for the R8064 FPU) |
| 27 | reserved NF page (future extensions) |
| 28\~2D | reserved: **Q pages** of the R8064 (`ED pp+8` = 64-bit form of page `ED pp`) |
| **free (153)** | 00\~1F, 2E\~3F, 80\~9F, A4\~A7, AC\~AF, B4\~B7, BC\~C0, C2, C4\~C8, CA\~D0, D2\~D8, DA\~E0, E2\~E8, EA\~F2, F4\~F8, FA\~FF |

A free or reserved second byte runs as a 2-byte NOP, or raises cause 7 (CR12 = 0) with CR14.TE = 1.

**Cost of the format.** Every extension is one byte longer than in REV14f (for example `ADDL HL,DE,BC` 3 → 4 bytes, `LDL rr,nnnn` 7 → 8). The micro-operations, and so the execution clocks, are unchanged; the decode in stage A takes the same 3 clocks. Only the extra byte costs anything: code is about one byte per extension larger, and a sequence of extensions limited by the 4-byte fetch can need an extra fetch word. The decoder translates the NF fields into the REV14 micro-operation fields (b4\[7:4\] for the former b3\[5:3\], b4\[3:0\] for b3\[2:0\], op\[3:0\] for b2\[5:3\]) and maps the 4-bit codes to the physical registers through the EXX / EX AF,AF' state.

**ED 20 — three-operand ALU (`ED 20 oooo bbbb · dddd aaaa`; d := a op b)**

| op | Instruction | Bytes |
| --- | --- | --- |
| 00\~0F | ADDW rr, rr’, rr’’ | 4 |
| 10\~1F | ADDL rr, rr’, rr’’ | 4 |
| 20\~2F | SUBW rr, rr’, rr’’ | 4 |
| 30\~3F | SUBL rr, rr’, rr’’ | 4 |
| 40\~4F | ADCL rr, rr’, rr’’ | 4 |
| 50\~5F | SBCL rr, rr’, rr’’ | 4 |
| 60\~6F | MLTACW rr, rr’, rr’’ | 4 |
| 70\~7F | MLTACL rr, rr’, rr’’ | 4 |
| 80\~8F | ANDW rr, rr’, rr’’ | 4 |
| 90\~9F | ANDL rr, rr’, rr’’ | 4 |
| A0\~AF | ORW rr, rr’, rr’’ | 4 |
| B0\~BF | ORL rr, rr’, rr’’ | 4 |
| C0\~CF | XORW rr, rr’, rr’’ | 4 |
| D0\~DF | XORL rr, rr’, rr’’ | 4 |
| E0\~EF | MLTW rr, rr’, rr’’ | 4 |
| F0\~FF | MLTL rr, rr’, rr’’ | 4 |

**ED 21 — ALU with immediate, compare, INC/DEC, CPL/NEG, shifts, multiply/divide, CLDL**

| op | Instruction | Bytes |
| --- | --- | --- |
| 00 | ADDW rr, rr’, nn | 6 |
| 01 | ADDL rr, rr’, nn | 6 |
| 02 | CPW rr, nn | 6 |
| 03 | CPE rr, nn | 6 |
| 04 | ANDW rr, rr’, nn | 6 |
| 05 | ANDL rr, rr’, nn | 6 |
| 06 | ORW rr, rr’, nn | 6 |
| 07 | ORL rr, rr’, nn | 6 |
| 08 | XORW rr, rr’, nn | 6 |
| 09 | XORL rr, rr’, nn | 6 |
| 0A | LDAL rr, (rr’+dd) | 6 |
| 0B | MLTL rr, rr’, nn | 6 |
| 10 | CPW rr, rr’ | 4 |
| 11 | CPE rr, rr’ | 4 |
| 12 | INCW rr | 4 |
| 13 | INCL rr | 4 |
| 14 | DECW rr | 4 |
| 15 | DECL rr | 4 |
| 16 | CPLW rr | 4 |
| 17 | CPLL rr | 4 |
| 18 | NEGW rr | 4 |
| 19 | NEGL rr | 4 |
| 1A | CPLB r | 4 |
| 1B | NEGB r | 4 |
| 20 | SARW rr | 4 |
| 21 | SARL rr | 4 |
| 22 | SHLW rr | 4 |
| 23 | SHLL rr | 4 |
| 24 | SHRW rr | 4 |
| 25 | SHRL rr | 4 |
| 26 | RLCW rr | 4 |
| 27 | RLCL rr | 4 |
| 28 | RRCW rr | 4 |
| 29 | RRCL rr | 4 |
| 2A | SARB u | 4 |
| 2B | SHLB u | 4 |
| 2C | SHRB u | 4 |
| 30 | MLTSB AL, u | 4 |
| 31 | MLTSW HL,rr | 4 |
| 32 | MLTSL LAX, rr | 4 |
| 33 | MLTUW HL, rr | 4 |
| 34 | MLTUL LAX, rr | 4 |
| 35 | DIVSB AX, t | 4 |
| 36 | DIVSW DE:AX, rr | 4 |
| 37 | DIVSL DE:AX, rr | 4 |
| 38 | DIVUB AX, t | 4 |
| 39 | DIVUW DE:AX, rr | 4 |
| 3A | DIVUL DE:AX, rr | 4 |
| 40 | CLDL NZ, rr, rr’ | 4 |
| 41 | CLDL Z, rr, rr’ | 4 |
| 42 | CLDL NC, rr, rr’ | 4 |
| 43 | CLDL C, rr, rr’ | 4 |
| 44 | CLDL PO, rr, rr’ | 4 |
| 45 | CLDL PE, rr, rr’ | 4 |
| 46 | CLDL P, rr, rr’ | 4 |
| 47 | CLDL M, rr, rr’ | 4 |

**ED 22 — loads, stores, stack, blocks, indexed modes, PUSHM/POPM, IX/IY/SP moves**

| op | Instruction | Bytes |
| --- | --- | --- |
| 00 | LDW rr, (rr’) | 4 |
| 01 | LDL rr, (rr’) | 4 |
| 02 | LDW (rr), rr’ | 4 |
| 03 | LDL (rr), rr’ | 4 |
| 04 | LDW rr, rr’ | 4 |
| 05 | LDL rr, rr’ | 4 |
| 06 | LDW rr, nn | 6 |
| 07 | LDL rr, nnnn | 8 |
| 08 | LDW rr, (nnnn) | 8 |
| 09 | LDL rr, (nnnn) | 8 |
| 0A | LDW (nnnn), rr | 8 |
| 0B | LDL (nnnn), rr | 8 |
| 0C | LDZB rr, (rr’) | 4 |
| 0D | LDZW rr, (rr’) | 4 |
| 0E | EXL rr, (rr’) | 4 |
| 0F | CASL (rr’), rr | 4 |
| 10 | EXADDL rr, (rr’) | 4 |
| 11 | POPL rr | 4 |
| 12 | PUSHL rr | 4 |
| 13 | LDIRL | 3 |
| 14 | FILLL | 3 |
| 18 | LDW (IX+dd), rr | 6 |
| 19 | LDW (IX+dd), nn | 7 |
| 1A | LDW rr, (IX+dd) | 6 |
| 1B | LDW (IY+dd), rr | 6 |
| 1C | LDW (IY+dd), nn | 7 |
| 1D | LDW rr, (IY+dd) | 6 |
| 20 | LDL (IX+dd), rr | 6 |
| 21 | LDL (IX+dd), nnnn | 9 |
| 22 | LDL rr, (IX+dd) | 6 |
| 23 | LDL (IY+dd), rr | 6 |
| 24 | LDL (IY+dd), nnnn | 9 |
| 25 | LDL rr, (IY+dd) | 6 |
| 28 | LDW rr, (PC+dd) | 6 |
| 29 | LDL rr, (PC+dd) | 6 |
| 2A | LDW (PC+dd), rr | 6 |
| 2B | LDL (PC+dd), rr | 6 |
| 2C | LD r, (PC+dd) | 6 |
| 2D | LD (PC+dd), r | 6 |
| 2E | LDAL rr, (PC+dd) | 6 |
| 30 | LDW rr, (SP+dd) | 6 |
| 31 | LDL rr, (SP+dd) | 6 |
| 32 | LDW (SP+dd), rr | 6 |
| 33 | LDL (SP+dd), rr | 6 |
| 34 | LD r, (SP+dd) | 6 |
| 35 | LD (SP+dd), r | 6 |
| 36 | LDAL rr, (SP+dd) | 6 |
| 40 | LDW rr, (xy+rr’) | 4 |
| 41 | LDL rr, (xy+rr’) | 4 |
| 42 | LDW (xy+rr’), rr | 4 |
| 43 | LDL (xy+rr’), rr | 4 |
| 44 | LD r, (xy+rr) | 4 |
| 45 | LD (xy+rr), r | 4 |
| 46 | LDAL rr, (xy+rr’) | 4 |
| 47 | LDAL rr, (xy+rr’*4) | 4 |
| 48 | LDW rr, (IY+rr’) | 4 |
| 49 | LDL rr, (IY+rr’) | 4 |
| 4A | LDW (IY+rr’), rr | 4 |
| 4B | LDL (IY+rr’), rr | 4 |
| 4C | LD r, (IY+rr) | 4 |
| 4D | LD (IY+rr), r | 4 |
| 4E | LDAL rr, (IY+rr’) | 4 |
| 4F | LDAL rr, (IY+rr’*4) | 4 |
| 50 | LDW rr, (SP+rr’) | 4 |
| 51 | LDL rr, (SP+rr’) | 4 |
| 52 | LDW (SP+rr’), rr | 4 |
| 53 | LDL (SP+rr’), rr | 4 |
| 54 | LD r, (SP+rr) | 4 |
| 55 | LD (SP+rr), r | 4 |
| 56 | LDAL rr, (SP+rr’) | 4 |
| 57 | LDAL rr, (SP+rr’*4) | 4 |
| 58 | LDW rr, (PC+rr’) | 4 |
| 59 | LDL rr, (PC+rr’) | 4 |
| 5A | LDW (PC+rr’), rr | 4 |
| 5B | LDL (PC+rr’), rr | 4 |
| 5C | LD r, (PC+rr) | 4 |
| 5D | LD (PC+rr), r | 4 |
| 5E | LDAL rr, (PC+rr’) | 4 |
| 5F | LDAL rr, (PC+rr’*4) | 4 |
| 60 | LDW rr, (IX+rr’*2) | 4 |
| 61 | LDW (IX+rr’*2), rr | 4 |
| 62 | LDW rr, (IY+rr’*2) | 4 |
| 63 | LDW (IY+rr’*2), rr | 4 |
| 64 | LDL rr, (IX+rr’*4) | 4 |
| 65 | LDL (IX+rr’*4), rr | 4 |
| 66 | LDL rr, (IY+rr’*4) | 4 |
| 67 | LDL (IY+rr’*4), rr | 4 |
| 70\~84 | PUSHM first,last (one op per register range) | 3 |
| 90\~A4 | POPM first,last (one op per register range) | 3 |
| B0 | LDL IX, rr | 4 |
| B1 | LDL rr, IX | 4 |
| B2 | LDL IX, nnnn | 7 |
| B3 | LDAL IX, (IX+rr) | 4 |
| B4 | LDL IY, rr | 4 |
| B5 | LDL rr, IY | 4 |
| B6 | LDL IY, nnnn | 7 |
| B7 | LDAL IY, (IY+rr) | 4 |
| B8 | LDL SP, rr | 4 |
| B9 | LDL rr, SP | 4 |
| BA | LDL SP, nnnn | 7 |
| BB | LDAL SP, (SP+rr) | 4 |

**ED 23 — system, I/O, cache, branches and calls**

| op | Instruction | Bytes |
| --- | --- | --- |
| 00 / 01 | PROT 0 / PROT 1 | 3 |
| 02 | RESET | 3 |
| 03 | STDBY | 3 |
| 04 | SYSRT | 3 |
| 05 | FENCE | 3 |
| 06 | ISYNC | 3 |
| 07 | EXINI | 3 |
| 08 | SCALL n | 4 |
| 09 | JP USER, (uu) | 4 |
| 0A | PGINV (uu) | 4 |
| 0B | SVCTX (uu) | 4 |
| 0C | LDCTX (uu) | 4 |
| 0D | ICINV (rr) | 4 |
| 0E | DCINV (rr) | 4 |
| 0F | LDCYC rr | 4 |
| 10 | INW rr, (C) | 4 |
| 11 | INL rr, (C) | 4 |
| 12 | OUTW (C), rr | 4 |
| 13 | OUTL (C), rr | 4 |
| 14 | FLUSH | 3 |
| 20 | JRW nn | 5 |
| 21 | JRW cc, nn | 6 |
| 22 | DJNZW nn | 5 |
| 23 | DJNZL rr, nn | 6 |
| 24 | CALLR nn | 5 |
| 25 | JPL nnnn | 7 |
| 26 | JPL cc, nnnn | 8 |
| 27 | JPL (vv) | 4 |
| 28 | JPL cc, (vv) | 4 |
| 29 | CALLL nnnn | 7 |
| 2A | CALLL (rr) | 4 |
| 2B | CALLL cc,(rr) | 4 |
| 2C | RETL | 3 |
| 2D | RETL cc | 4 |

**ED 24 — bit operations (`ED 24 bbbbb ooo · 0000 rrrr`)**

| op | Instruction | Bytes |
| --- | --- | --- |
| 00+8·b | BITW bbbb, tt | 4 |
| 01+8·b | RESW bbbb, tt | 4 |
| 02+8·b | SETW bbbb, tt | 4 |
| 03+8·b | BITL bbbbb, tt | 4 |
| 04+8·b | RESL bbbbb, tt | 4 |
| 05+8·b | SETL bbbbb, tt | 4 |

**ED 25 — control registers (`ED 25 ooo kkkkk [· 0000 rrrr]`)**

| op | Instruction | Bytes |
| --- | --- | --- |
| 00\~1F | LDCR kk, rr | 4 |
| 20\~3F | STCR rr, kk | 4 |
| 40\~5F | MFCR n | 3 |
| 60\~7F | MTCR n | 3 |

**ED 26 — mini-FPU (REV15b; `ED 26 op [· 0000 rrrr]`, n = op[2:0]; 80\~FF reserved for the R8064 FPU)**

| op | Instruction | Bytes |
| --- | --- | --- |
| 00\~07 | FADD ST0, STn | 3 |
| 08\~0F | FXCH STn | 3 |
| 10\~17 | FLD STn | 3 |
| 18\~1F | FSTP STn | 3 |
| 20\~27 | FCOM STn | 3 |
| 28\~2F | FADDK ST0, STn | 3 |
| 30\~37 | FSUBK ST0, STn | 3 |
| 38\~3F | FSUB ST0, STn | 3 |
| 40 | FCHS | 3 |
| 41 | FABS | 3 |
| 42 | FLD1 | 3 |
| 44 | FSTSW | 3 |
| 48\~4F | FDIV ST0, STn | 3 |
| 50 | FLDM (HL) | 3 |
| 51 | FSTM (HL) | 3 |
| 52 | FSPM (HL) | 3 |
| 58\~5F | FMUL ST0, STn | 3 |
| 60 | FCOPP ST0, ST1 | 3 |
| 62 | FINIT | 3 |
| 6A | FLDZ | 3 |
| 70 | FSAVE (uu) | 4 |
| 71 | FRSTR (uu) | 4 |

**Free op bytes per page:** ED 20: 0 of 256; ED 21: 200 of 256; ED 22: 115 of 256; ED 23: 221 of 256; ED 24: 112 of 256; ED 25: 128 of 256; ED 26: 36 of 256 (ED 26 80\~FF reserved); ED 27: reserved page; ED 28\~2D: Q pages of the R8064 (reserved).

REV15c: ROM_A keeps 256 entries; ROM_B holds only the 7 NF pages (ED 20\~26) plus one free page for ED 27, **8 pages = 2,048 × 10 bits** (REV14d–REV15b: 57 pages, 14,592 × 10), with the same 1-clock read. In the open-source flow the self-test goes from 39 to 32 BSRAM blocks (REV12x: 37), which leaves room in the Gowin build for the memories that went to SSRAM.

### 5.2 Mini-FPU (MSX BCD doubles)

REV12h adds a **mini-FPU** that computes directly in the **MSX double** format (the MSX-BASIC math-pack format): 8 bytes in memory, byte 0 =
sign (bit 7) and exponent (excess 64; 0 = zero), bytes 1–7 = 14 BCD digits, high digit first; value = 0.d1…d14 × 10^(E−64). Registers ST0–ST7
form a stack, as on the x87 and the R8064 FPU, and hold the MSX double as loaded.

**Instructions** (REV15b: page ED 26, `ED 26 op [0000 rrrr]`, n = op[2:0], table in section 5.1; the R8064 FPU takes the same page, so a program that uses only these runs unchanged on the R8064, where it computes in binary
IEEE and results may differ in the last digit):

| Group | Instructions |
| --- | --- |
| Arithmetic | FADD, FSUB, FMUL, FDIV ST0, STn (ST0 := ST0 op STn) |
| Scaled add (REV12u, R8032 only) | FADDK ST0, STn / FSUBK ST0, STn: ST0 := ST0 ± STn × 10^−k, k = register A, signed (−128…127) |
| Compare | FCOM STn (C3 C2 C0), FCOPP (compares ST0 with ST1 and pops both) |
| Stack and sign | FLD STn, FXCH STn, FSTP STn, FCHS, FABS, FLD1, FLDZ, FINIT |
| Memory (MSX double at (HL)) | FLDM (HL) (push), FSTM (HL), FSPM (HL) (store and pop) |
| Status and context | FSTSW (F := {0, C3, 0, 0, 0, C2, 0, C0}), FSAVE (uu), FRSTR (uu) (88-byte block, same layout as the R8064; registers in MSX format) |

**Arithmetic.** Results are normalized and **correctly rounded to 14 digits, round half to even**. One zero (byte 0 = 0). Overflow: OE + PE and
±0.99999999999999E+63 (the largest value, as the R8064 FSTM); underflow: UE + PE and 0; x / 0: ZE and ±max; 0 / 0: IE and the indefinite value
FFFFFFFFFFFFFFFF (a register with a digit above 9 is indefinite; an indefinite operand gives the indefinite value; FCOM: unordered + IE). FLDM
normalizes the value it loads and turns an invalid digit into the indefinite value with IE. Stack faults (empty register read, full push):
IE + SF, as on the x87. The control word is fixed (round to nearest, exceptions masked: only the status flags).

**FADDK / FSUBK** (REV12u, R8032 only; REV15b `ED 26 28+n` / `ED 26 30+n`): ST0 := ST0 ± STn × 10^−k with k = A taken as signed (−128…127; REV12v, before 0–255), one rounding, same flags and timing as
FADD / FSUB (≈35 clocks; the alignment takes up to 16 more for a large k). The unit lowers the exponent of STn by k before the alignment: an
8-bit subtractor, about 20 LUT and 13 ALU. Uses: the shift-and-add step of the calculator algorithms (pseudo-division for ln / atan,
pseudo-multiplication for exp / tan), and an exact decimal scaling x·10^−k in both directions (FLDZ, then FADDK ST0,STn with A = k or −k). Measured on the full SoC (`13_soc/sim/faddk/lnatan.py`):
in software FADDK alone does not beat a table-driven polynomial: ln 2,967 clocks (FADDK) × 2,744 (90-entry table + 5-term series), atan 4,283 ×
2,056 (100-entry table + 3-term series), because each trial of the pseudo-division costs 60–120 clocks (FLD, FADDK, FCOM, FSTSW, branch).
On the R8064 these opcodes are undefined.

**Not in the mini-FPU** (REV15b: reserved op bytes ED 26 80\~FF: 3-byte NOP, or cause 7 with CR14.TE = 1 so software can emulate them): FSQRT, FRINT, the
transcendentals (FSIN, FCOS, FSINC, FTAN, FLN, FYL2X, FYL2P, FATN, FEXP, FPOW), FREM/FREM1, FLDPI/FLDL2/FLDLG/FLDLN, and the binary / integer
loads and stores (FLD32, FLD64, FLD80, FILD, FST32, FSP32, FST64, FSP64, FST80, FSTP8, FIST, FISTP).

**Instruction clocks** (REV12s, full SoC simulation, native mode, compact unit, code and data in the caches; `13_soc/sim/fputime/gen.py`): FCHS, FABS, FINIT, FLD STn, FSTP STn, FLD1, FLDZ 5; FXCH 6; FSTSW 9; FCOM, FCOPP 13; FADD / FSUB about 33 on average (≤ 65; π + e: 18), FMUL about 269 (≤ 674), FDIV about 557 (≤ 987), that is the unit time below plus about 5 clocks; FLDM, FSTM, FSPM, FSAVE, FRSTR in the table at the end of this section. The complete table of the FPU instructions of both CPUs (flags, encodings, clocks) is the spreadsheet `docs/R8032_R8064_FPU.xlsx`.

**Timing** (clocks of the unit, measured over 12,000 random commands; the instruction waits in M). REV12o default, the compact unit (`fpu_bcd_compact.v`, module `fpu_bcd_c`, 4 BCD digits per clock): FADD/FSUB average 28 (max. 60), FMUL average 264 (max. 669; REV12w with decimal Booth recoding: 99 average / 294 max. on the same kind of vectors, 212 / 302 with 14 random digits, before 352 / 546), FDIV average 552 (max. 982; REV12x: 353 / 464 with 14 random digits, before 537 / 977), FLDM 11. The fast unit (`R8032_FPU_FAST`, `fpu_bcd.v`, one 16-digit adder): FADD/FSUB 18, FMUL 67 (max. 148), FDIV 79 (max. 150), FLDM 7. FCOM 1–4 and stack / sign operations 1–2 clocks on both; FLDM / FSTM add their two 32-bit memory accesses. Either unit is about 10× or more faster than the MSX math-pack routines running on the R8032 itself. Builds: REV12o at 28.64 MHz (cartridge) / 27 MHz (self-test, 15/15 on the board); with the fast unit the design reached 36.3 MHz, with the compact one 39.9–40.4 MHz (43.2 MHz not met). Unit: `modules/08_fpu/bcd/rtl/fpu_bcd.v` (model `ref/bcd_model.py`).

**Memory and context instructions** (REV12q; R8032 clocks measured in simulation on the full SoC, native mode, compact unit; the Z80 / R800
columns are the time the R8032 takes in its Z80 / R800 modes at 35.8 MHz (CPT 10), derived from those clocks; these instructions do not exist on a
real Z80 or R800, where ED 26 is an 8-T undefined pair and the third byte runs as another instruction, e.g. FLDM (HL) = ED 26 + LD D,B):

| Mnemonic | Operation | Flags | Binary | Hex | Z80 T | Z80 + M1 | R800 | R800 + waits | R8032 | R8032 with waits |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| FSAVE (rr) | (rr) ← FPU state (88-byte block: status word + ST0–ST7); the FPU is unchanged | F: none. FPU: none | 11101101 00100110 01110000 0000rrrr | ED 26 70 0r | ≈20 | ≈20 | ≈40 | ≈40 | 200 | 201 |
| FRSTR (rr) | FPU state ← (rr) (88-byte block) | F: none. FPU: all, from the block | 11101101 00100110 01110001 0000rrrr | ED 26 71 0r | ≈21 | ≈21 | ≈41 | ≈58 | 204 | 288 |
| FLDM (HL) | push the MSX double at (HL): ST0 ← (HL) | F: none. FPU: C1 ← 0; IE for an invalid digit; IE + SF when the stack is full | 11101101 00100110 01010000 | ED 26 50 | 8 | 10 | ≈5 | ≈8 | 23 | 37 |
| FSTM (HL) | (HL) ← ST0 as an MSX double | F: none. FPU: C1 ← 0; IE + SF when ST0 is empty | 11101101 00100110 01010001 | ED 26 51 | 8 | 10 | ≈3 | ≈3 | 14 | 15 |
| FSPM (HL) | (HL) ← ST0, then pop | F: none. FPU: C1 ← 0; IE + SF when ST0 is empty | 11101101 00100110 01010010 | ED 26 52 | 8 | 10 | ≈4 | ≈4 | 19 | 19 |

rr (REV15b): any of the 16 register codes in the low nibble of the 4th byte (for example FSAVE (HL) = ED 26 70 03, FRSTR (R2) = ED 26 71 0A). The clocks in the table were measured with the REV14f encoding (one byte shorter).

- **Z80 T, Z80 + M1** (T-states): the Z80-mode timing table counts these instructions as an undefined ED pair: 8 T, 10 T with the M1 wait of
  each of the two opcode bytes. FLDM, FSTM and FSPM fit in that time; FSAVE and FRSTR take longer (~200 clocks), so their column is the real clocks / 10.
- **R800, R800 + waits** (R800 cycles, 5 clocks at CPT 10): the table gives 2 cycles, less than the real time, so the column is the R8032 clocks / 5.
- **R8032** (clocks): accesses that hit the D cache. **With waits:** the address was not in the cache and the line comes from the SDRAM: +14 clocks
  for FLDM and +84 for FRSTR (6 lines); the stores (FSTM, FSPM, FSAVE) barely change, they go to the write buffer.
- With the fast unit (`R8032_FPU_FAST`) FLDM takes about 4 clocks less; the other four are practically the same.

## 6. Clock

### 6.1 System clock and governor units

The clock is a parameter chain. `CPT`, the number of clocks per Z80 T-state, goes from the top level to the SoC, the MSX system and the governor. It also sets the PLL multiplier and the SDRAM refresh interval (`REF_INT` = 25 × CPT clocks = 6.98 µs).

| Build | Source (`r8032_clkgen`, SRC) | System clock | CPT | Z80 T-state | R800 cycle |
| --- | --- | --- | --- | --- | --- |
| **Cartridge (default, REV12k)** | SRC 7: 14.31818 MHz × 5/2 | 35.7955 MHz | 10 | 10 clocks (3.579545 MHz) | 5 clocks |
| **Self-test (default, REV12k)** | SRC 6: 27 MHz × 4/3 | 36 MHz | 10 | 10 clocks (3.6 MHz) | 5 clocks |
| Cartridge, `R8032_CLK43` | SRC 3: 14.31818 MHz × 3 | 42.9545 MHz | 12 | 12 clocks (3.579545 MHz) | 6 clocks |
| Cartridge, `R8032_CLK57` (optional) | SRC 3: 14.31818 MHz × 4 (rPLL) | 57.2727 MHz | 16 | 16 clocks | 8 clocks |
| Self-test, `R8032_ST43` | SRC 4: 27 MHz × 8/5 | 43.2 MHz | 12 | 12 clocks (3.6 MHz) | 6 clocks |
| Self-test (REV8–REV10 default) | SRC 5: 27 MHz × 1 | 27 MHz | 8 | 8 clocks (3.375 MHz) | 4 clocks |
| Self-test, `R8032_ST57` (optional) | SRC 0: 27 MHz × 17/8 | 57.375 MHz | 16 | 16 clocks (3.586 MHz) | 8 clocks |
| Cartridge, `R8032_CLK28` (REV8–REV10 default) | SRC 3: 14.31818 MHz × 2 | 28.6364 MHz | 8 | 8 clocks (3.579545 MHz) | 4 clocks |

Other `r8032_clkgen` sources: SRC 0 (27 MHz × 17/8 = 57.375 MHz), SRC 6 (27 MHz × 4/3 = 36 MHz), SRC 7 (14.31818 MHz × 5/2 = 35.7955 MHz), SRC 1 (external 3.579545 MHz × 16), SRC 2 (direct 57.2727 MHz oscillator), SRC 4 (27 MHz × 8/5 = 43.2 MHz), SRC 5 (27 MHz × 1). The cartridge runs from its own 14.31818 MHz oscillator; all exchanges with the MSX are asynchronous I/O cycles, synchronized inside the FPGA.

REV5 added a 57.27 MHz option (CPT 16) **without changing the timing of any instruction**. It was the REV5 default for a day, but the 57.375 MHz self-test fails on the board (section 11), so the default is back to 42.95 / 43.2 MHz (CPT 12) and 57 MHz is selected with `R8032_CLK57` / `R8032_ST57` while the slow paths are being shortened (REV5b). At CPT 16: the pipeline takes the same number of clocks per instruction (chapter 6.2), so native code runs 57.27 / 42.95 = 1.33 times faster in time; the governor counts CPT clocks per Z80 T-state (and CPT/2 per R800 cycle), so Z80 and R800 software keeps its exact original timing; the SDRAM refresh interval scales with CPT (`REF_INT` = 25 × CPT = 6.98 µs); the slot interface samples a write 8 clocks after the synchronized /WR (140 ns instead of 186 ns, while /WR is still low). The cartridge build routes at 62.0 MHz in nextpnr (8 % margin); the 42.95 MHz build is the default. CPT 14 (50.1 MHz) is not offered: the 14.31818 MHz PLL path multiplies by CPT/4. Since REV12k the default is **35.7955 MHz (cartridge) / 36 MHz (self-test), CPT 10**: with the mini-FPU the design does not close 43 MHz in Gowin; 42.95 / 43.2 MHz remain with `R8032_CLK43` / `R8032_ST43` and `R8032_NO_FPU`.

**Timing in the governed modes**

- **Z80:** the T-states of the instruction (table) + (2-byte M1 ? 2 : 1) × M1\_WAIT, in ROM and DRAM.
- **R800:** the total DRAM cycles of the instruction + WAIT\_ROM in ROM mode + a dynamic extra (page break, external memory).
- **Short paths:** for a false condition or the last iteration of a block instruction, the `alt_ev` event shortens the time already loaded.
- **R800 extras:** a refresh of 25 cycles every 210 cycles, and an 8 µs pause between accesses to ports 98H–9BH (VDP). Defaults: M1\_WAIT = 1, WAIT\_ROM = 3.

The Z80 modes are exact at every CPT. The R800 timing is reproduced at CPT 12 and 16; at CPT 8 an R800 cycle is 4 clocks, the core's issue floor in the governed modes. The R8032 regression checks the LDIR and interrupt timing in Z80 and R800 modes clock by clock (`tb_sys_ldir`, `tb_sys_irq`).

### 6.2 Native-mode instruction timing

Measured in simulation on the full SoC (MMU off, code and data in the caches; `modules/13_soc/sim/tb_wait.v`), clocks per instruction:

| Loop body | REV6 | REV4 | REV3 | REV2 | REV1 |
| --- | --- | --- | --- | --- | --- |
| NOP | 1.18 | 1.18 | 2.12 | 2.18 | 4.12 |
| LD A,B (each one depends on the last) | 1.18 | 1.18 | 2.12 | 2.18 | 6.84 |
| ADDL HL,BC | 3.06 | 3.06 | 3.06 | 3.12 | 5.06 |
| LDL HL,(DE) | 3.06 | 3.06 | 3.06 | 3.12 | 6.84 |
| LDL BC,imm32 (7 bytes) | 3.22 | 3.22 | 3.33 | 4.22 | 5.11 |
| LDL (BC),HL | 3.88 | 3.88 | 3.88 | 3.88 | 5.88 |
| PUSH BC + POP DE | 2.49 | 3.43 | 3.95 | 4.46 | 13.18 |
| ADD HL,BC (each one depends on the last) | 1.18 | 1.18 | 2.12 | 2.18 | 6.65 |
| CALLL + RETL (RETL not predicted) | 4.59 | 7.01 | 9.85 | 11.66 | 26.94 |
| CALL + RET | 4.25 | 4.99 | 5.91 | 6.89 | 15.15 |

REV13 forms (REV13, same testbench `tb_wait.v`, kinds 10\~17; clocks per instruction): ADDL HL,DE,BC 2.12 (= ADDL HL,BC before); MLTL HL,DE,BC 8.56; LDL HL,(IX+BC) 2.12 (= LDL HL,(DE)); LDL (IX+BC),HL 3.88 (= LDL (BC),HL); LD A,(IX+BC) 4.83 (three micro-operations: address, load, byte move); LDAL HL,(PC+dd) 2.33; LDL HL,(PC+dd) 2.33 with an aligned address (= LDL HL,(IX+dd)), 3.22 when the word is not aligned (two transactions).

REV14 forms (`tb_wait.v` kinds 18\~29; clocks per instruction, independent instructions unless noted; REV14b: kinds 18, 19, 29 are LDZW, LDCYC, EXADDL): ADDL HL,DE,1234h (5 bytes) 2.18; CLDL NZ,HL,DE 2.12; LDZB HL,(DE) 2.12; MLTL HL,DE,BC 4.77 (REV13: 8.56); MLTACL HL,DE,BC 5.71; LD A,(IX+BC) 3.00 (REV13: 4.83); LDL HL,(IX+BC\*4) 3.94; PUSHM BC,IY + POPM BC,IY (6 registers each) 21.3 for the pair. Block copies of 256 bytes with the caches warm (LDCYC around the instruction): LDIR 2.4 clocks per byte with HL and DE aligned (word mode; 9.1 per byte otherwise), LDIRL 2.3, FILLL 1.3.

REV15 (NF encoding, one byte more per extension): the same kinds give the same clocks per instruction (ADDL HL,DE,BC 2.12, MLTL 4.77, LD A,(IX+BC) 3.00, LDL HL,(IX+BC\*4) 3.94, LDIR 2.40 clocks per byte in word mode, LDIRL 2.30); only LDL HL,(PC+dd) of kind 14 reads 2.89 because its target address is no longer word-aligned with the 6-byte form.

The REV1 column is the REV1 tree measured with the same testbench (REV2 fixes the iteration count of `tb_wait.v`, which missed loop passes once branches are predicted; the REV1 datasheet's CALLL + RETL figure, 26.35, came from the old count). The loop figures include the JR that closes the loop every 16 instructions (a NOP alone takes 1 clock). REV6 issues the micro-operations of a chain 1 clock apart (PUSH + POP, CALL + RET, CALLL + RETL above). The remaining limits (REV6): 2 clocks after a branch micro-operation inside a chain and after a flag writer for a flag reader; 3 clocks per ED-page instruction (decoder); 4 clocks from a load to its use; one extra M clock per load (synchronous cache read); about 6 clocks from a branch resolved in X2 to the first micro-operation of its target (REV2: about 9).

Block instructions (REV12s, `modules/13_soc/sim/tb_blk.v`: full SoC, code and data in SDRAM through the caches; the time between two OUTs around the instruction minus the empty case). Each repetition is predicted (target = the instruction itself), so the front end is not flushed:

| Instruction | Clocks, data in the D-cache | Clocks, data from SDRAM (cache misses) |
| --- | --- | --- |
| LDI / LDD | 7 | 7 (sequential run) |
| LDIR / LDDR | 9 per byte + ~10 | 9.75 per byte + ~95 |
| CPI / CPD | 6 | 6 (sequential run) |
| CPIR / CPDR | 8 per byte + ~12 | 8 per byte + ~12 |

LDI/LDD/CPI/CPD: 64 and 128 copies in a row. LDIR/LDDR/CPIR/CPDR: BC = 256 and 1024. An overlapping LDIR (fill, DE = HL + 1) takes the same time. The misses cost LDIR/LDDR about 0.75 clock per byte (destination lines); CPIR/CPDR only read and hide the line fills.

### 6.3 Benchmark programs

Six Z80 programs (`modules/13_soc/sim/bench/bench.asm`, assembled with sjasmplus) run in native mode on the full SoC (`tb_bench.v`: MMU off, mapper RAM, caches on); the testbench counts the clocks from the program start to its end and checks the result against a Python computation. They are compiled Z80 code: the 32-bit extensions are not used.

| Program | REV1 clocks | REV2 clocks | REV3 clocks | REV4 clocks | REV6 clocks | REV6 vs REV4 | REV6 vs REV1 |
| --- | --- | --- | --- | --- | --- | --- | --- |
| Sieve of Eratosthenes, 8,190 flags (1,899 primes) | 2,305,802 | 1,093,770 | 973,562 | 771,682 | 636,617 | 1.21× | 3.62× |
| CRC-16 CCITT, bitwise, 1,024 bytes | 496,928 | 255,217 | 216,315 | 169,034 | 156,663 | 1.08× | 3.17× |
| Bubble sort, 64 bytes, + checksum | 186,000 | 108,223 | 91,125 | 72,247 | 68,036 | 1.06× | 2.73× |
| Recursive Fibonacci fib(16) | 343,617 | 163,018 | 134,279 | 118,326 | 94,407 | 1.25× | 3.64× |
| Memory copy: LDIR 4 KB + byte loop 2 KB + sum | 415,667 | 206,930 | 186,429 | 153,754 | 137,282 | 1.12× | 3.03× |
| 16 × 16 shift-and-add multiply, 256 products | 178,111 | 105,983 | 88,725 | 75,194 | 70,994 | 1.06× | 2.51× |
| **Geometric mean** | | | | | | **1.13×** | **3.09×** |

At 42.95 MHz the REV6 sieve takes 14.8 ms (REV4/REV5: 18.0 ms; REV3: 22.7 ms; REV2: 25.5 ms; REV1: 53.7 ms). An R800 needs 919,270 cycles for the same sieve (measured on the board in the self-test's R800 mode, DRAM refresh and page breaks included): per clock the REV6 is about 1.44 times as fast (REV4: 1.19; REV3: 0.94). REV5 has the clock counts of REV4. REV6 (section 2.1): fusion of a single-uop instruction with the following JR cc / JP cc, chain micro-operations 1 clock apart, and the lookahead read for windows loaded from the capture register. The REV3 profile of these programs: 33–39 % of the clocks issue a micro-operation, 43–46 % wait for the 2-clock spacing, 10–20 % wait for the front end (REV2: 20–34 %) and up to 13 % wait for memory. (The testbench's instruction count includes the wrong-path instructions issued before a mispredicted branch is resolved, so the clock counts are the figure to compare.)

## 7. Memory

| Block | Characteristic |
| --- | --- |
| Instruction cache | 4 KB, direct-mapped, 256 lines of 16 bytes (4 × 32 bits), BSRAM; hit in 1 clock |
| Data cache | 4 KB, direct-mapped, 256 lines of 16 bytes; write-through with a 4-entry write buffer; no write allocate; byte enables |
| TLBs | one for instructions and one for data, fully associative, 2 entries each, tagged with an 8-bit ASID and the global bit |
| Physical memory | 8 MB (32-bit word index of 21 bits = `p_addr[22:2]`) |
| SDRAM | embedded in the GW2AR-18: 64 Mbit, 32 bits, 4 banks × 2048 rows × 256 columns; CL = 2, **BL = 1** (one access = one 32-bit word); open-page policy |
| Boot ROM | 16 KB image in the BSRAM buffer (4 lanes × 4096 bytes), copied to SDRAM address 0 before the core leaves reset |

**Cache miss.** A miss fills the 16-byte line with four 32-bit SDRAM reads and repeats the access. A data write never allocates a line; it goes to the write buffer and then to the SDRAM.

**Cache coherence.** In the **governed modes** (Z80, R800) the hardware keeps the I cache and the prefetch queue coherent with stores, so MSX self-modifying code works: every store holds the next instruction until it has left the pipeline; the memory system looks up the stored line in the I cache and, if it is there (or being filled), invalidates it once the write buffer has written it to the SDRAM, and the core refetches. In **native mode** there is no automatic coherence: after writing code, write CR17 bit 2 (invalidates both caches and refetches). The boot copier invalidates both caches when it completes.

### 7.1 Physical memory map

| Physical range | Size | Use |
| --- | --- | --- |
| 000000h–3FFFFFh | 4 MB | MSX memory mapper: 256 segments of 16 KB |
| 400000h–5FFFFFh | 2 MB | MegaRAM: 256 banks of 8 KB |
| 600000h–7FFFFFh | 2 MB | free (general RAM; reachable through the MMU) |
| 800000h–803FFFh | 16 KB | exchange buffer: boot image, copied to 000000h at reset (section 7.6); not addressable by the core |

REV16: mapper segments F9h–FBh (physical **3E4000h–3EFFFFh**) hold the SD card service (section 8.6) once it is loaded; programs that use the SD card must leave them alone.

The boot image is copied to 000000h at reset. The monitor runs from there.

### 7.2 MSX mapper and MegaRAM

The mapper and MegaRAM work in all modes; their registers and ports are always active. In Z80/R800 modes the 64 KB window always applies; in native mode with the MMU off it applies to addresses below 64 KB (VA\[31:16\] = 0); with the MMU on the MMU translates.

| Port | Function | Reset |
| --- | --- | --- |
| A8h | primary slot, 2 bits per page | 00h |
| FCh / FDh / FEh / FFh | mapper segment of page 0 / 1 / 2 / 3 | 3 / 2 / 1 / 0 |
| 8Eh | MegaRAM mode (write: ASCII8 read-only; read: write mode) | ASCII8 |

**Mapper:** slot 3; physical address = 000000h + {segment\[7:0\], address\[13:0\]}. **MegaRAM:** slot 2, pages 1 and 2; four 8 KB windows (bank registers written at 6000h/6800h/7000h/7800h); physical address = 400000h + {bank\[7:0\], address\[12:0\]}; in ASCII8 mode writes go out with byte-enable zero. The fetch side uses its own copies of the mapper/MegaRAM translation (two in REV3: current and next fetch word); REV3 forwards the MegaRAM bank-register writes of the data side to them (before REV3, code fetched from a MegaRAM bank used bank 0; test `s_mega_fetch`).

### 7.3 MMU (Sv32)

The MMU translates in native mode when CR14 bit 0 = 1. With CR14 bit 0 = 0 the address passes straight through.

- **Virtual address:** 32 bits, all valid (there is no canonical form): VA = {VPN1 \[31:22\], VPN0 \[21:12\], offset \[11:0\]}.
- **Tables:** 2 levels of 1024 PTEs of 4 bytes (one 4 KB page per table). CR15 holds the PPN of the level-1 table; PTE address = {PPN, VPNi, 00}.
- **PTE (32 bits):** \[0\] V, \[1\] R, \[2\] W, \[3\] X, \[4\] U, \[5\] G, \[6\] A, \[7\] D, \[29:10\] PPN (20 bits), \[31:30\] ignored. Non-leaf: V = 1 and R = W = X = 0. V = 0 or (W and not R) is invalid.
- **Megapages:** a leaf at level 1 maps 4 MB; its PPN\[9:0\] must be 0, otherwise the access faults (cause 1). Physical address = {PPN\[19:10\], VA\[21:0\]}.
- **TLB:** tag = VPN (20 bits) + level + ASID + G; replacement: first invalid entry, otherwise round-robin. A flush by virtual address (CR16) compares VA\[31:12\].
- **Table walk:** on a TLB miss the walker reads the PTEs (one 32-bit SDRAM word each) through the same arbiter as the caches.
- **Physical limit:** only PPNs within 8 MB are accepted (PPN\[19:11\] = 0); any other gives cause 4.
- **A and D bits:** maintained by software; an access that needs A = 1 or D = 1 when the bit is 0 faults with cause 3.
- **Protection:** user mode only accesses pages with U = 1; supervisor mode does not execute pages with U = 1.
- **Faults:** CR11 = {write\[4\], data\[3\], code\[2:0\]} with code 1 (invalid page or misaligned megapage), 2 (permission), 3 (A/D) or 4 (outside memory). CR12 receives the address and CR13 the PC of the faulting instruction; execution continues at CR09.

### 7.4 SDRAM interface

**Controller (`sdram_ctrl.v`):** one request at a time, open-page policy, **one 32-bit word per access (BL = 1)**, posted writes (done when the WRITE command is issued), 4 byte enables → per-byte DQM, refresh every `REF_INT` clocks (6.98 µs). Timing parameters in clocks: tRCD = 2, tRP = 2, tRAS = 5, tRC = 7, tRFC = 7, tWR = 2, tMRD = 2. The simulation model (`sdram_model.v`) checks every protocol and timing rule and the mode register (BL 1 or 2, CL 2); all R8032 SoC tests finish with 0 violations.

**SDRAM clock phase:** CLKOUTP shifted by `SDR_PSDA` × T/16: 14 at CPT 8 and 12 at CPT 12 and 16; phase 12 at 43.2 MHz was confirmed on the board by the self-test. At 57.375 MHz the SDRAM test on the board (Gowin EDA build) gave good phases 2–7 and A–D (bad 8–9 and E–1), so REV5 uses **phase 5** at CPT 16 (the center of the wider window) and keeps 12 at CPT 12 (`r8032_sdtest_top` sweeps all 16 phases). The SDRAM ports must be constrained as `LVCMOS33`. Part number GW2AR-LV18QN88**C8/I7** (not the "P" variant).

### 7.5 Boot

After reset the SoC holds the core while it initializes the SDRAM (`INIT_CYC` = 20,000 clocks), copies `BOOT_WORDS` 32-bit words from the 16 KB buffer to SDRAM address 0 (4,096 words in the cartridge, the whole buffer), then invalidates the caches and releases the core. The core starts in Z80-in-ROM mode at address 0. The buffer contents come from the bitstream: `monitor_l0..3.hex`, one file per byte lane (byte *i* of the image is in lane *i* mod 4, entry *i* / 4).

### 7.6 Boot copier (no DMA)

REV5 removes the DMA (REV4 and earlier: 2 or 4 channels, registers CR19–CR30, ports EDh–EFh). What remains is `r8032_boot`, the lowest-priority memory master: after the SDRAM initialization it copies `BOOT_WORDS` 32-bit words from the exchange buffer to SDRAM address 0, one word at a time (about 10 clocks per word, 1.1 ms for the 4,096 words at 35.8 MHz), invalidates both caches and releases the core (section 7.5). CR19–CR30 are free control registers and ports EDh–EFh are not answered. Removing the DMA saved 833 LUTs, 214 flip-flops and 82 ALUs.

## 8. Interfaces

### 8.1 Cartridge board and slot pins

The cartridge top (`r8032_cart_top`) targets the **V9968\_Cartridge board** (Tang Nano 20K with three SN74LVC8T245 level converters and three MOSFET outputs). The board wires only A0–A7, D0–D7, /IORQ, /RD, /WR, /RESET, /WAIT, /INT and /BUSDIR, so the R8032 is an MSX **I/O peripheral** on ports 0Bh, 0Ch and 0Dh. The pin assignment:

| Signal | FPGA pin | Direction | Function |
| --- | --- | --- | --- |
| clk14m | 80 | in | 14.31818 MHz oscillator of the cartridge board (system clock source) |
| clk27 | 4 | in | Tang Nano 20K crystal (unused in the cartridge) |
| btn\_rst | 88 | in | KEY1: reset (pressed = 1) |
| slot\_reset\_n | 86 | in | slot /RESET |
| slot\_iorq\_n, slot\_rd\_n, slot\_wr\_n | 18, 15, 16 | in | slot /IORQ, /RD, /WR |
| slot\_a\[7:0\] | 17, 49, 48, 41, 42, 76, 31, 30 | in | A7 to A0 |
| slot\_d\[7:0\] | 73, 74, 75, 85, 77, 27, 28, 29 | in/out | D7 to D0 (LVTTL33, 8 mA) |
| slot\_data\_dir | 19 | out | converter direction: 1 = FPGA drives the bus (MSX read); also pulls /BUSDIR low |
| slot\_wait | 72 | out | slot WAIT (through a MOSFET; held inactive) |
| slot\_intr | 71 | out | slot /INT (through a MOSFET; 1 = active) |
| oe\_n | 20 | out | converter enable (always 0 = enabled) |
| dbg\_sig, dbg\_hb | 25, 26 | out | observation: core activity and heartbeat |

The pin file is `modules/13_soc/pnr/tangnano20k_cart.cst`.

### 8.2 Slot I/O cycles (`r8032_slot_if`)

/IORQ, /RD, /WR and A0–A7 are synchronized (2 flip-flops); only ports 0Bh–0Dh are answered. A read is ready about 3 system clocks after /RD; a write is sampled 8 clocks after the synchronized /WR falls (`WR_DLY`, about 223 ns at 35.8 MHz). WAIT is not used. The FIFO interrupt drives /INT. The slot /RESET, KEY1 and the "restart the R8032" command each reset the SoC (SDRAM initialization and boot again).

### 8.3 MSX ↔ R8032 protocol

Protocol details specific to the R8032:

- HELLO returns the signature **"R8032"**;
- the physical addresses of WIN\_PUT, WIN\_GET and CRC must be **4-aligned**;
- EXEC mode 04h is **native 32-bit**; the entry and argument fields stay 8 bytes long, and the program receives the **low 32 bits** of the argument in HL; the exit code (EVT 01) is the 32-bit HL.

**Ports (MSX side).**

| Port (MSX) | R8032 side (E8h + n) | Read | Write |
| --- | --- | --- | --- |
| 0Bh | +1 (STATUS) and +4 (FLAGS) | STATUS | COMMAND |
| 0Ch | +0 (DATA) | next byte of the R8032→MSX FIFO | pushes into the MSX→R8032 FIFO |
| 0Dh | +2 (LEN\_L) and +3 (LEN\_H) | LEN\_L then LEN\_H | LEN\_L then LEN\_H |

**STATUS** (read of 0Bh): b0 DATA, b1 SPACE, b2 BUSY, b3 DONE, b4 IRQ, b5 WINDOW, b6 ERROR, b7 always 0 (a floating bus without the card reads FFh). **COMMAND** (write of 0Bh): b0 START, b1 clear FIFOs/LEN pointer/ERROR, b2 enable /INT, b3 restart the R8032, b7 clear DONE and IRQ.

**Messages** (little-endian): request `OP, SEQ, parameters`; reply `OP|80h, SEQ, ST, data`; at most 2,048 bytes.

| OP | Name | Parameters | Reply data |
| --- | --- | --- | --- |
| 00h | PING | — | — |
| 01h | HELLO | host version (1) | "R8032" (5), protocol version (1), maximum message (2 = 2048), window block (2 = 16384), features (1: b0 window — 1 on the R8032 cartridge board (REV12q), 0 on the V9968 board; b1 EXEC; b2 CRC; b3 SD service loaded (REV16)) |
| 02h | RESET | — | — |
| 10h | WIN\_PUT | physical destination (4, 4-aligned), size (2; 0 = 16384) | block CRC-16 (2) |
| 11h | WIN\_GET | physical source (4, 4-aligned), size (2; 0 = 16384) | block CRC-16 (2) |
| 12h | POKE | physical destination (4), data (up to 2,040) | — |
| 13h | PEEK | physical source (4), size (2, up to 2,040) | the bytes read |
| 20h | EXEC | entry (8), mode (1), argument (8) | — (replies when the program starts) |
| 21h | STOP | — | — |
| 30h | CRC | physical address (4, 4-aligned), size (4) | CRC-16 of the area (2) |
| 40h–51h | SD (REV16) | function = OP − 40h; handle (1), mode (1), len (2), pos (4), payload: path(s) NUL-separated, or the data of WRITE (up to 1,024) | FRESULT (1), handle (1), out (4), out2 (4), data (READ: the bytes read; READDIR / STAT: the entry) — section 8.6 |
| F0h | EVT | code (1), data; sent by the R8032 with SEQ = 0 | 01 program finished (exit code, 4); 02 exception; 03 application message |

CRC-16 CCITT-FALSE (polynomial 1021h, initial FFFFh). EXEC mode codes: 00h Z80 ROM, 01h Z80 DRAM, 02h R800 ROM, 03h R800 DRAM, 04h native 32-bit. The monitor calls the program as a subroutine; it ends with RET and returns its exit code in HL. Monitor v1 limit: entry below 10000h. ST codes: 00 ok, 01 unknown command, 02 invalid parameter, 03 address misaligned or outside SDRAM, 04 DMA error, 05 reserved, 06 SD service not loaded (REV16, ops 40h–51h).

**Transfer rate (calculated):** OTIR to port 0Ch takes about 24 T-states per byte: about 14 ms per 2 KB message (150 KB/s); the limit is the Z80.

### 8.4 I/O port map

| Port | Function | Module |
| --- | --- | --- |
| 0Bh, 0Ch, 0Dh | MSX side of the protocol | `r8032_slot_dec` |
| 3DH | read = **32H** (ID); writing A5H arms one write to 3EH | `r8032_mode` |
| 60H / 61H / 62H | REV16 SD card SPI master: DATA, CTRL, DIV (section 8.6) | `r8032_sdspi` |
| 3EH | R8032\_MODE: bit 0 NATIVE (32-bit), bits 2:1 reserved, bit 3 BUSY | `r8032_mode` |
| 8EH | MegaRAM mode | `msx_mem` |
| 98H to 9BH | VDP ports: 8 µs pause between accesses in R800 mode | `timing_gov` |
| A8H | primary slot register | `msx_mem` |
| E4H / E5H | emulated S1990, register 6 | `r8032_mode` |
| E8H to ECH | R8032 side of the FIFO interface: DATA, STATUS, LEN\_L, LEN\_H, FLAGS | `r8032_fifo_if` |
| FCH to FFH | mapper segment registers | `msx_mem` |

In user mode every I/O instruction is privileged (cause 7).

### 8.5 Software

| Program | Where | Function |
| --- | --- | --- |
| Monitor | `modules/13_soc/fw/monitor.asm` (`build_monitor.py` → `monitor_l0..3.hex`) | resident firmware, Z80 code: PING, HELLO, RESET, POKE, PEEK, CRC, WIN\_PUT, WIN\_GET, EXEC, events; REV16: SD ops 40h–51h and the native SD API at 0010h. Ported to the R8032: 32-bit DMA words, LDL instead of LDQ, 4-byte alignment |
| SD service | `modules/13_soc/sdfs/` (`build_sdfs.py` → `SDFS.BIN`) | REV16: FatFs R0.16 (FAT12/16/32 and exFAT, long names) compiled with SDCC, run from mapper segments F9h–FBh (section 8.6) |
| R8032.COM | `modules/13_soc/msx/` | MSX-DOS tool: detect, send and get files, dump, execute; REV16: SD card commands SDDIR, SDGET, SDPUT, SDDEL, SDREN, SDMKD ([user guide](R8032_MSX_Software.md)) |
| r8032io | `modules/13_soc/msx/r8032io.asm` | Z80 driver for MSX programs |
| R8032AS.COM | `modules/13_soc/msx/asm/` | R8032 assembler that runs on the MSX: the R8032 instruction set (no Q; mini-FPU forms), listing, symbols, send and run ([guide](R8032_Assembler.md)); `asmref.py` is the same assembler for the PC |

**Monitor without the DMA (REV5).** The monitor still checks at start whether a DMA exists (the IE port EFh keeps bit 0 only with the DMA); on the REV5 cartridge it does not, so POKE, PEEK and CRC copy with the CPU (native-mode 32-bit LDL loads and stores) and invalidate both caches, and WIN\_PUT/WIN\_GET answer ST = 04. HELLO reports the features EXEC and CRC. The monitor binary is the same as in REV4.

### 8.6 SD card (REV16)

The Tang Nano 20K has a microSD (TF) slot. REV16 reads and writes it with **FAT32 or exFAT** (FAT12/16 too, long file names), from the MSX through R8032.COM and from native R8032 programs.

**Pins** (all builds: cartridge, cartridge board, self-test; DAT0 with the internal pull-up):

| Signal | FPGA pin | Card | Direction |
| --- | --- | --- | --- |
| sd\_clk | 83 | CLK | out |
| sd\_cmd | 82 | CMD = SPI MOSI | out |
| sd\_dat0 | 84 | DAT0 = SPI MISO | in |
| sd\_dat3 | 81 | DAT3 = SPI /CS | out |

**SPI master (`r8032_sdspi`, R8032 I/O ports).** Mode 0 (MISO sampled on the rising edge of the clock, MOSI changed on the falling edge), MSB first.

| Port | Read | Write |
| --- | --- | --- |
| 60h DATA | last byte received; with AUTO = 1 the read also starts the next exchange (FFh out) | byte to send: starts an exchange |
| 61h CTRL | b0 CS (1 = card selected), b1 BUSY, b7 AUTO | b0 CS, b7 AUTO |
| 62h DIV | divider | SPI clock = clk / (2 × (DIV + 1)); reset 59 (≈ 300 kHz at 35.8 MHz, for the card initialization) |

The service initializes the card at DIV = 59 and then runs at DIV = 0 (clk / 2, 17.9 MHz at 35.8 MHz). Each byte takes 16 clocks plus the CPU loop.

**Service (`modules/13_soc/sdfs`).** FatFs R0.16 (exFAT on, LFN static buffer, TINY, no RTC: files get 2025-01-01 00:00, code page 437) + `diskio_spi.c` (SD v1/v2/SDHC/SDXC in SPI mode, single-block CMD17/CMD24) + `svc.c` (dispatcher) + `crt0.s`, compiled with SDCC 4.2 (`-mz80`) by `build_sdfs.py` into `SDFS.BIN` (about 48 KB). It is Z80 code, so it runs in the governed modes and in native mode.

| Item | Where |
| --- | --- |
| Code | 4000h–FFFFh, in mapper segments F9h–FBh = physical 3E4000h–3EFFFFh (`SDFS.BIN` is loaded at 3E4000h). Signature `SDFS` at 4003h, version at 4007h |
| Data | page 0, 1000h–1C00h (monitor RAM), zeroed and initialized by the service on its first call after the load or a reset |
| Parameter block | 3800h (32 bytes); paths 3820h (992 bytes); data 3C00h (1,024 bytes) |
| Stack | below 2100h (native API) or the monitor stack (MSX ops) |

The monitor maps the service for each call (`svcall`): it saves A8h and FDh–FFh, puts pages 1–3 in slot 3 with segments F9h, FAh, FBh, clears the high halves of BC, DE, HL, IX, IY and of the shadow registers (Z80 code uses them as 32-bit addresses in native mode), calls 4000h and restores the mapping. Page 0 (the monitor) stays in place. At reset the monitor clears the service's `inited` byte, so the service rebuilds its data after a reset.

**Functions** (func; `h` = handle, 4 files and 2 directories open at once):

| func | Name | In | Out |
| --- | --- | --- | --- |
| 0 | MOUNT | — | (closes every handle) |
| 1 | OPEN | path, mode = FatFs FA\_\* flags (01 READ, 02 WRITE, 00 OPEN\_EXISTING, 04 CREATE\_NEW, 08 CREATE\_ALWAYS, 10 OPEN\_ALWAYS, 30 OPEN\_APPEND) | h |
| 2 | CLOSE | h | — |
| 3 | READ | h, len (≤ 1,024 per call of the service) | data, out = bytes read |
| 4 | WRITE | h, len, data | out = bytes written (less than len: card full) |
| 5 | LSEEK | h, pos | — |
| 6 | OPENDIR | path | h |
| 7 | READDIR | h | entry (none at the end of the directory) |
| 8 | CLOSEDIR | h | — |
| 9 | UNLINK | path (file or empty directory) | — |
| 10 | MKDIR | path | — |
| 11 | RENAME | path, new path (also moves between directories) | — |
| 12 | STAT | path | entry |
| 13 | GETFREE | — | out = free clusters, out2 = sectors per cluster |
| 14 | SIZE | h | out = size, out2 = position (low 32 bits) |
| 15 | SYNC | h | — |
| 16 | TRUNCATE | h | — (cuts the file at the position) |
| 17 | UNMOUNT | — | — |

**Entry:** size (8 bytes), date (2, FAT format), time (2), attributes (1: 10h directory, 20h archive, 01h read-only, 02h hidden, 04h system), name (NUL-terminated, up to 255 characters). **FRESULT** (FatFs): 0 ok, 1 disk error, 2 internal error, 3 card not ready, 4 no file, 5 no path, 6 invalid name, 7 denied (or directory not empty), 8 exists, 9 invalid object, 10 write protected, 11 invalid drive, 12 not mounted, 13 no FAT32 / exFAT file system, 15 timeout, 16 locked, 17 not enough memory, 18 too many open files, 19 invalid parameter.

**From the MSX** (messages 40h–51h of section 8.3; R8032.COM, [user guide](R8032_MSX_Software.md)): one call of the service per message, so READ and WRITE move at most 1,024 bytes per message. HELLO bit 3 tells whether the service is loaded; without it the SD ops answer ST = 06. R8032.COM loads `SDFS.BIN` (POKE to 3E4000h, CRC check) when it is absent.

**From native programs (API at 0010h).** `CALL 0010h` with HL = 32-bit address of a 32-byte block:

| Offset | Field |
| --- | --- |
| +0 | func (1) |
| +1 | handle (1; in, and out of OPEN / OPENDIR) |
| +2 | mode (1) |
| +3 | FRESULT (1, out) |
| +4 | len (4): READ / WRITE byte count — any length; the monitor splits it into calls of 1,024 bytes |
| +8 | pos (4) |
| +12 | buffer (4): 32-bit address of the data (READ / WRITE) or of the entry (READDIR / STAT) |
| +16 | path (4): 32-bit address of a NUL-terminated path |
| +20 | second path (4): RENAME |
| +24 | out (4): READ / WRITE total bytes; READDIR / STAT size of the entry (0 = end of the directory) |
| +28 | out2 (4) |

On return A = FRESULT and Z = success; BC, DE, HL, IX, IY, BC', DE', HL' and R0–R6 are preserved (AX' is not). The API disables interrupts while it runs and restores them. Buffers and the block may be anywhere in the 8 MB (addresses ≥ 10000h are physical; below 10000h they go through the caller's mapping), except the monitor and service areas 1000h–3FFFh. Call it in native mode. Example (R8032AS):

```
BLK     equ 9000h
        LDL IX,BLK
        ld (ix+0),1             ; OPEN
        ld (ix+2),0Ah           ; FA_WRITE | FA_CREATE_ALWAYS
        LDL HL,name
        LDL (IX+16),HL
        LDL HL,BLK
        call 0010h
        jr nz,error
        ld (ix+0),4             ; WRITE 3000 bytes from 120000h
        LDL HL,3000
        LDL (IX+4),HL
        LDL HL,120000h
        LDL (IX+12),HL
        LDL HL,BLK
        call 0010h
name:   db "/DATA/RESULT.BIN",0
```

**Verification.** `sdfs/host_test.c`: the service and FatFs on the PC with FAT32 and exFAT images (create a directory, write 5,000 bytes in 5 calls, seek, read, rename, stat, list, getfree), checked with `fsck.vfat` / `fsck.exfat` and mtools. `tb_soc_sd.v`: the real monitor and `SDFS.BIN` on the full SoC with the SPI master and the SD card model (`sd_model.v`, SDHC in SPI mode backed by the image file): service detection, MOUNT, GETFREE, read of a file written by mtools, MKDIR, create and write 1,524 bytes, seek and read back, a native program through the API (3,000 bytes written in 3 calls, read back with a short READ, compared, SIZE, STAT), RENAME, STAT, directory listing, UNLINK, UNMOUNT; on FAT32 and exFAT images; the image is checked with `fsck` afterwards. R8032.COM: 14 SD cases against the cartridge model, whose SD ops run the same `svc.c` + FatFs on the host.

**Self-test (REV16).** The Tang Nano self-test (`fw/selftest.asm`, section 12) tests the card after its other tests, in assembly, without the service: SPI initialization (type, capacity from the CSD, OCR), file system (MBR, GPT or none; FAT12/16, FAT32 with its label, exFAT), read of 64 sectors with the speed, and a write test on sector 1 — saved, written with a pattern, read back, restored and checked — only on an MBR card whose partition starts after sector 1. Without a card the SD tests are skipped and nothing fails. In simulation (`tb_selftest.v -DSDONLY`, image with an MBR) all pass on FAT32 and exFAT and the image is byte-identical afterwards; 32 KB read in 3,018,369 clocks (457 KB/s at 43.2 MHz, about 92 clocks per byte, most of it the I/O instructions of the polling loop).

## 9. Interrupts and exceptions

**Interrupt sources:** the SoC `irq` input (level); the **32-bit timer**, a counter of system clocks from reset (not readable) that requests an interrupt when it equals CR08 (it wraps every 2^32 clocks, 120 s at 35.8 MHz). The FIFO interrupt goes to the MSX slot /INT, not to the core.

**Acceptance:** at an instruction boundary when IFF1 = 1, after the one-instruction delay of EI. In supervisor mode the Z80 behavior applies (IM 0/1 and the mode after reset push the PC and jump to 0038h; IM 2 reads the vector at \[I:FFh\]); entry clears IFF1 and IFF2. In user mode the interrupt enters as an exception of cause 0.

**Exceptions.** Entry is the same for every cause and pushes nothing: CR12 := auxiliary, CR11 := cause, CR13 := EPC; CR18 := {PU = U, U = 0}; IFF2 := IFF1, IFF1 := 0; PC := CR09 (0040h after reset).

| Cause (CR11) | Event | CR12 | EPC (CR13) |
| --- | --- | --- | --- |
| {write\[4\], data\[3\], 1 to 4} | MMU fault: 1 page, 2 permission, 3 A/D, 4 outside memory | faulting address | the faulting instruction (restartable) |
| 0 | interrupt accepted in user mode | 0 | the next instruction |
| 5 | SCALL n | n | the instruction after SCALL |
| 6 | divide error (only with TE = 1) | 0 | the divide instruction (nothing was changed) |
| 7 | illegal instruction, including every reserved opcode (only with TE = 1), or privileged instruction in user mode | 0 = illegal, 2 = privileged | the instruction itself |

Priority on the same instruction: privileged, illegal, SCALL. **Return:** SYSRT (`ED A4`) — CR18 >>= 1, IFF1 := IFF2, PC := CR13. There is one saved level; the handler saves CR13/CR18 before re-enabling interrupts. **TE = 0 (reset):** illegal ED opcodes are 2-byte NOPs; a divide error returns quotient all ones, remainder = low part of the dividend, C = P/V = 1, Z = S = 0.

**Privileged instructions** (cause 7 in user mode): MFCR, MTCR, LDCR, STCR, PGINV, FLUSH, PROT, RESET, STDBY, JP USER, SYSRT; DI, EI, IM n, LD I,A and every I/O instruction. Not privileged: HALT, RETI, RETN, LD A,I, LD A,R, LD R,A, SCALL, SVCTX, LDCTX.

**Verification:** `tb_soc_exc` scenarios 1 to 14 (MMU faults on fetch, data, stack, block instructions and interrupt entry; restart; user mode with SCALL/SYSRT; interrupt in user mode; PROT/RESET; STDBY; illegal opcode with TE = 1 and TE = 0) all pass on the R8032 with Sv32 tables, and the random native test (chapter 11) covers causes 5, 6 and 7 in both modes.

## 10. FPGA implementation

### 10.1 Synthesis and place-and-route estimates

Device GW2AR-LV18QN88C8/I7. Flow: Yosys 0.71 (`synth_gowin -nowidelut`) and nextpnr-himbaechel (Gowin); Gowin EDA packages are in `modules/13_soc/gowin/`. Cartridge build (REV5, 57.27 MHz):

| Resource | R8032-REV6 (REV5) |
| --- | --- |
| LUT1–LUT4 | 12,681 (12,349; REV4: 12,924; REV1: 9,167) |
| ALU | 1,741 (1,507) |
| RAM16SDP4 (LUT RAM) | 199 (REV1: 229) |
| Flip-flops | 6,277 (5,920) |
| BSRAM | 40 (20 DPX9B, 2 SDPX9B, 8 SP, 10 SPX9; REV5: 39 with 21 SPX9) |
| MULT18X18 | 4 |

**REV16b (Gowin EDA, measured).** Self-test at 36 MHz: **17,144 logic (83 %)** = 13,455 LUT + 2,003 ALU + 281 SSRAM × 6, 41 / 46 BSRAM, CLS 90 %, Fmax 36.52 MHz (REV16: 18,662, 90 %, 441 SSRAM, 35.49–36.94 MHz depending on the placement). REV16b keeps the cache tags in BSRAM (one array per cache, read with the data) instead of three LUT-RAM copies; clock counts unchanged.

**REV15c (area forecast for Gowin EDA).** Self-test, open-source flow (Yosys 0.71 + nextpnr pack): REV12x 21,204 LUT4 / 2,530 ALU / 37 BSRAM; REV15b 21,854 / 2,680 / 39; REV15c 21,809 / 2,676 / **32**. REV12x measured in Gowin 18,138 logic (88 %: 13,635 LUT + 1,953 ALU + 425 SSRAM × 6) with 46 / 46 BSRAM. Scaled by the open-source ratio, REV15c is about 14,020 LUT + 2,065 ALU; with 5 BSRAM blocks fewer than REV12x, part or all of the SSRAM should return to BSRAM: **forecast ≈ 78–90 % of the logic for the self-test (most likely about 85 %) and about 85–92 % for the cartridge** (the XB path adds about 10 points, REV12s). REV15b with 57 pages: 90–98 % (self-test) and about 100–105 % (cartridge). To be confirmed with the `gowin_rev15c` build.

**REV14d (area, open-source flow):** ROM_B pages 32\~56 moved from logic to BSRAM: the decoder alone goes from 582 to 421 LUT (−161) and from 6 to 10 SPX9 blocks; the whole cartridge packs to 21,995 LUT4 (106 %), 2,508 ALU, 9,093 DFF, **43 of 46 BSRAM** (REV14c: 21,928 LUT4, 39 BSRAM — the whole-design difference is within the synthesis noise of this flow). Check with Gowin EDA.

**REV14b (area, open-source flow):** without the bit unit, 21,919 LUT4 after packing (105 %), 2,514 ALU, 9,108 DFF, 39 BSRAM — 170 LUT4 more than REV13. Still above 100 % in this flow; check with Gowin EDA.

**REV14 (area, open-source flow).** Same cartridge build, Yosys 0.71 `synth_gowin -nowidelut` and nextpnr-himbaechel (GW2AR-18), REV13 → REV14: synthesis 17,051 → 18,053 LUT1–LUT4, 2,062 → 2,585 ALU, 7,311 → 7,417 flip-flops, 279 → 295 RAM16SDP4, BSRAM 39 → 39, MULT18X18 4 → 4; nextpnr packing 21,749 → 23,641 LUT4 (104 % → 114 % of 20,736), 2,466 → 3,228 ALU. With this flow neither REV13 nor REV14 fits the GW2AR-18 any more (the REV6 numbers below came from an older Yosys); the size must be checked with Gowin EDA. The REV14 cost is the bit unit (funnel shifter, CLZ, popcount, bit-field masks), the 17 new logic decoder pages and the CLDL / word-LDIR / LDCYC control. Moving all logic decoder pages (33\~56) back into the BSRAM ROM_B (+5 blocks, 44 of 46) would recover part of it.

REV6 (42.95 MHz): nextpnr placement 16,457 LUT4 (79 %), 7,471 DFF (48 %), 40 BSRAM; routed 47.6 MHz with seed 3 at the 42.95 MHz constraint, no hold violations (seed 2 did not finish routing). The critical path is still stage A's lookahead (instruction position → aligner → bytes available → load decision → uop ROM address), now also selecting the capture-register window. +253 LUTs, +357 flip-flops and +234 ALUs over REV5b: the fusion fields through XR–M and their target adders, the port-2 chain path and its index computation.

REV5 (57.27 MHz, CPT 16): nextpnr placement 15,713 LUT4 (76 %), 7,114 DFF (45 %), 39 BSRAM; routed **62.0 MHz with seed 2** at the 57.27 MHz constraint, no hold violations (8 % margin); the self-test (57.375 MHz) routes at 66.1 MHz (seed 3). Besides the DMA removal (−833 LUTs), two timing changes that keep every clock count: stage A looks up the control word, the prefix removal and the ROM base of the three candidate windows in parallel and selects them after the load decision, and the bytes available after A's instruction are computed as `avp − length` (+32 on wrap) instead of three chained adders. Without them the 57.27 MHz build routed at 55.5 MHz (seed 1) to 60.1 MHz (seed 2).

REV4: nextpnr placement of the cartridge 16,376 LUT4 of 20,736 (79 %), 7,328 DFF (47 %), 39 of 46 BSRAM; routed **55.4 MHz with seed 1, no hold violations** (seed 3: 50.8 MHz; seed 2 does not finish routing). The critical path is the stage-A lookahead (instruction position → aligner → bytes needed → load decision → ROM address). The extra 655 LUTs are the lookahead, the indices computed from stage A, the X1 bypass and the 3-entry load tracker.

REV3 (for reference): nextpnr placement of the R8032-REV3 cartridge: 15,645 LUT4 of 20,736 (75 %), 7,298 DFF of 15,552 (46 %), 39 of 46 BSRAM. nextpnr-himbaechel route (seed 1, constraint 42.95 MHz): **Fmax 61.7 MHz with seed 1 and 67.0 MHz with seed 2** (slack 7.1 to 8.4 ns at 42.95 MHz). Seed 2 has **no hold violations**; seed 1 reports 4 of −0.12 ns on the decoder ROM address inputs (`u_dec.ctrl`, fed from `b32_q` through one LUT) — the same placement-dependent case REV1 had (10) and that Gowin EDA's router is expected to fix. The critical path now starts in the governor's registers and ends in the issue logic (the soft-skip / load-wait terms); the REV2 critical path (stage A's next-instruction aligner, 19.5 ns) and the new fetch paths (I-cache hit → ack → next request; fetch data → stage A) are shorter. REV2 routed at 51.2 MHz and REV1 at 103.6 MHz; REV2 and REV3 spend that margin to save clocks, which pays because the cartridge clock is fixed at 42.95 MHz by the MSX timing (CPT 12). Compared with REV1, the extra LUTs are mostly the second aligner port, the X2/merge forwarding paths, the 16-entry return stack and (REV3, +311 LUTs) the pipelined fetch and the copy of the fetch translation.

The R8032-REV4 leaves about 21 % of the LUT4 free.


**ROM files for Gowin.** ROMs whose width is not a multiple of 4 bits (`uop` 107 bits, `rom_ed_b` 10 bits) are given to Gowin as `$readmemb` files of the exact width (`make_gowin_pkg.py` converts them). Page 32 of ROM_B is logic (`r8032_rom_b32`).

### 10.2 Build macros

| Macro | Effect | Cartridge build |
| --- | --- | --- |
| (default) | REV12k: cartridge 35.80 MHz (CPT 10), self-test 36 MHz (CPT 10), mini-FPU included | yes |
| `R8032_CLK43` / `R8032_ST43` | cartridge 42.95 MHz / self-test 43.2 MHz (CPT 12), the REV12g default (meets timing only with `R8032_NO_FPU`) | no |
| `R8032_CLK28` / `R8032_ST27` | cartridge 28.64 MHz / self-test 27 MHz (CPT 8): the clock of the REV12n/REV12o builds (`--clk28`; self-test 15/15 on the board, Gowin Fmax 33.6 MHz) | yes (REV12o packages) |
| `R8032_NO_FPU` | core without the mini-FPU unit (its instructions still decode; their commands end at once) | no |
| `R8032_FPU_FAST` | REV12o: the 16-digit parallel mini-FPU (`fpu_bcd`) instead of the compact 4-digit unit (`fpu_bcd_c`, the default); `make_gowin_pkg.py --fpuf` | no |
| `R8032_CLK57` | cartridge clock 57.27 MHz (CPT 16); not yet working on the board | no |
| `R8032_ST57` | self-test at 57.375 MHz (CPT 16, SDRAM phase 5) instead of 43.2 MHz | no (Gowin package `--clk57`) |

The macros `R8032_DMA2` and `R8032_NO_DMA` of REV4 no longer exist (no DMA). The REV5 macros `R8032_CLK43` and `R8032_ST43` were removed when 42.95 / 43.2 MHz became the default again (REV5b) and came back in REV12k, when the default became 35.8 / 36 MHz.

### 10.3 Performance

REV4 runs compiled Z80 code in native mode in 2.4 to 3.0 times fewer clocks than REV1 (section 6.3). On the board, the REV3 self-test sieve ran 35.09 times faster in native mode than in Z80 mode and 5.66 times faster than in R800 mode (section 11); REV4 raises this to 44.25 times the Z80 mode and 7.14 times the R800 mode at the same clock; REV5 at 57.375 MHz (CPT 16, the Z80/R800 modes still at their original speed) to 57.78 and 9.29 times (self-test in simulation, section 12). Dhrystone has not been run on the R8032 yet.

## 11. Verification and status

All results below come from the R8032 regression (`modules/rt_core.sh`, iverilog/vvp + Python), run on this revision:

| Area | Test | Result |
| --- | --- | --- |
| Z80 compatibility | `sim_z80`: 2 random programs covering every Z80 page (8,000 instructions each) + 20,000 ZEXDOC instructions, step by step against the reference model `12_z80/ref/z80ref.c` (PC, AF, BC, DE, HL, IX, IY, SP, alternate set, final 64 KB) | 36,000 instructions, 0 divergences |
| Z80 free-running | `z80rand.py`: 100 random programs against the Python model (registers, flags, memory) | 100 / 100; REV2 also seeds 1001–1300, REV3 seeds 2001–2300, REV4 seeds 3001–3300: 300 / 300 each |
| Native 16/32-bit + system | `sim_r32`: random programs against the Python model `gen_r32_prog.py` (ALU, shifts, bits, loads, (IX+dd), absolute 32-bit, stack, branches, calls, MUL/DIV incl. errors, CAS/XCHG, CRs, SCALL/SYSRT/JP USER, user mode, causes 5/6/7, SVCTX/LDCTX, INW/INL/OUTW/OUTL, reserved opcodes as NOPs and as cause 7), each program step by step **and** free-running | 59 programs (about 180,000 instructions) × 2 modes: 0 divergences; REV2, REV3 and REV4 each also 30 new seeds × 3,000 instructions × 2 modes: 0 divergences |
| Core unit programs | core, 16 registers (REV15, replaces the bank-prefix test), sequencer, blocks, I/O, IRQ in LDIR, IM1/IM2, EI delay, LD A,I, word crossing (32-bit), EXINI, CPL/NEG | all OK |
| Governor and MSX system | mode registers, classifier, governor, program under the governor (native, Z80, R800, R800 + external), MSX system, sequences, **LDIR and IRQ timing in Z80 and R800 modes**, FIFO | all OK |
| SoC | SoC from SDRAM, native mapper + MegaRAM, MMU to 8 MB, exceptions 1–14 (Sv32), boot from the buffer (REV5 boot copier), slot interface, clock generator (REV4 and earlier also tested the DMA) | all OK, 0 SDRAM protocol violations |
| Firmware | real monitor in the SoC: PING, HELLO, WIN\_GET, unaligned POKE/PEEK, CRC, EXEC + EVT, reloaded code, self-modifying Z80 code; cartridge top + monitor (including INT and /RESET) | all OK |
| Benchmarks (REV2) | `tb_bench.v`: the 6 programs of section 6.3 on the full SoC, result checked | 6 / 6 OK |
| MegaRAM fetch (REV3) | `s_mega_fetch`: code in MegaRAM bank 5 (bank register written at 6000h), run in native mode | OK |
| Backward JRW (REV3) | `s_jrw_back`: JRW NZ loop backward in native mode (the random test only branches forward) | OK |
| Tang Nano self-test (REV3) | `tb_selftest.v`: the board self-test firmware on the SoC with the SDRAM model (64 KB SDRAM test) | 14 / 14 OK |
| **Board, REV5 (Gowin EDA builds)** | self-test at 43.2 MHz: 14 / 14 OK, native sieve 789,010 clocks (REV3 on the board: 973,876); self-test at 57.375 MHz: **fails** (restarts during the first test). Gowin static timing: Fmax 32.9 MHz worst case (REV3: 33.5 MHz, which runs at 43.2 MHz on the board); the nextpnr figures in chapter 10 are optimistic | 43.2 MHz OK; 57 MHz not usable |
| Self-test at 57.375 MHz (REV5) | `tb_selftest.v` with CPT 16: 14 tests; Z80-mode sieve 45,566,195 clocks = 4/3 of the CPT-12 count (exact Z80 time kept) | 14 / 14 OK |
| Fusion and 1-clock chains (REV6) | step-by-step Z80 and native tests compare a fused pair as one instruction (2,530 pairs in the Z80 set); port-2 indices and uop checked against the uop itself at every chain uop (simulation check); 300 new random Z80 programs (5001–5300) and 20 native ones (6001–6020); self-test simulated (14 / 14, native sieve 53.48× the Z80 mode and 8.63× the R800 mode) | no difference; all OK |
| 1-clock issue (REV4) | stage-A indices checked against stage B's at every instruction (simulation check in the core); random tests above with new seeds; benchmarks | no difference; all OK |
| **Board (Tang Nano 20K)** | `r8032_selftest.fs` at 43.2 MHz, 7 MB SDRAM test; clock counts within 0.02 % of the simulation, Z80-mode sieve identical (34,174,761) | **14 / 14 OK** |
| REV13 forms | random native programs with the three-operand ALU, MUL, (xy+rr), (PC+dd) (seeds 101–120, 201–203, vectors p1/p2, step by step and free-running); `s_rev13` (`bench32_7.asm` on the full SoC, result checked against a Python model); `verify_rom.py` 459 forms; R8032AS crosstest | 0 divergences; all OK |
| REV14 forms | random native programs with every REV14 instruction and the word-mode LDIR rule in the model (seeds 1–24, the regression seeds 101–120 and vectors p1/p2, step by step and free-running); `s_rev14` (`bench32_8.asm` on the full SoC, 24 self-checks: ICINV on self-modifying code, word LDIR through the caches, LDCYC, …); `verify_rom.py` 623 forms; R8032AS crosstest | 0 divergences; 24 / 24; all OK |
| REV14c encodings | full `rt_core.sh` regression with the new decode ROMs (random seeds 101–120 and 1–8, vectors p1/p2 regenerated, `s_rev14` with `bench32_8.asm` reassembled); `verify_rom.py` 566 forms; R8032AS crosstest | 0 divergences; 000F; all OK |
| REV14f addressing | full `rt_core.sh` regression with (SP+dd), (SP+rr), (PC+rr) in the random R8032 programs (step by step and free-running, vectors p1/p2 regenerated); `s_rev14` (`bench32_8.asm`, 19 checks); `verify_rom.py` 587 forms; R8032AS crosstest | 0 divergences; 0013h; all OK |
| REV15 NF encoding | full `rt_core.sh` regression with the NF decoder (random R8032 programs with the 16 register codes, IX/IY/SP moves and EXX on direct shadow registers, seeds 1–12 and the regression seeds, step by step and free-running, vectors p1/p2 regenerated); directed tests re-encoded (core, SoC, exceptions 1–14); monitor and self-test firmware reassembled; `s_rev14` (`bench32_8.asm`, 20 checks); `verify_rom.py` 611 forms; R8032AS crosstest | 0 divergences; 0014h; all OK |
| REV15b FPU page, Q pages | full `rt_core.sh` regression (vectors p1/p2 regenerated with the ED 26 FPU encodings); random R8032 programs with the FPU and FSAVE/FRSTR on 16 registers, seeds 1–12, step by step and free-running; self-test on the SoC (15 tests, BCD FPU included); `verify_rom.py` 605 forms; R8032AS crosstest | 0 divergences; all OK |
| REV16 SD card | `sdfs/host_test.c` (service + FatFs on the PC, FAT32 and exFAT images); `tb_soc_sd.v` on the full SoC with the real monitor, `SDFS.BIN`, the SPI master and the SD card model, FAT32 and exFAT images (MSX ops 40h–51h and a native program through the API at 0010h); images checked with `fsck.vfat` / `fsck.exfat` and mtools afterwards; R8032.COM SD commands (14 cases); full `rt_core.sh` regression with the new monitor | RESULT: SD OK (both images); fsck clean; all OK |
| MSX software | R8032.COM: 17 cases against the cartridge model; R8032AS: ROM check (every extension form against the RTL decode ROMs), Z80 base set identical to sjasmplus, 11,255 extension lines cross-checked between the MSX program and the PC assembler, `/G` send-and-run | all OK |

**Open items.**

- REV16 SD card: verified in simulation only (SD card model in SPI mode); to be tested with real microSD cards (SDHC / SDXC) in the Tang Nano 20K slot.
- MSX cartridge test: the self-test passed on the bare Tang Nano 20K (November 28, 2026); the cartridge bitstream and the test guide are in `modules/13_soc/tangnano/`.
- Board benchmarks beyond the self-test (Dhrystone) have not been run. Native timing is characterized in simulation (`tb_wait.v`, `tb_bench.v`) and by the self-test clock counts on the board.
- Not characterized: cache-miss timing on the board, the MMU on hardware. 57 MHz: REV5b shortens the two worst Gowin paths (below); the 57.375 MHz self-test package `gowin/selftest57b` is to be measured in Gowin EDA and on the board.
- **REV5b timing changes (same clock counts; quick regression identical to REV5, cycle for cycle):** (1) the ED-page instruction length now reaches stage A from a register: the decoder outputs a LUT-ROM copy of the control ROM's length field addressed by the +1 id, the core registers `ill ? 2 : len` (`edl_q`), which equals the +2 value, so the BSRAM → `ed_ill` → length → queue path is gone; (2) the next fetch address `fa + 4` is kept in a register (`fa4`), so the I-cache address no longer goes through a 30-bit adder before the mapper and the tag compare.
- The semantics of the native extensions are the assumptions in `09_core_min/R8032_ASSUMPTIONS.txt`; review them before freezing the ISA.

## 12. Building and programming

**Regression (Linux/WSL, iverilog, python3):** `bash modules/rt_core.sh <out_dir> [quick]` → one `.txt` per test and `summary.txt`.

**ROM generation** (`modules/09_core_min/sim`): `python3 gen_r32_isa.py` (ED-page decode ROMs from the base tables in `ref_ed/`), `python3 gen_decode_rom.py` (`r8032_decode_rom.v`), `python3 gen_roms.py` (micro-operation ROM `uop.mem`, `mainctrl.mem` and the test programs); `rt_core.sh` copies the images to the other folders. Monitor: `python3 modules/13_soc/fw/build_monitor.py`.

**Ready-to-load bitstreams (REV5):** `modules/13_soc/tangnano/` holds `r8032_selftest.fs` (self-test of the bare board at 43.2 MHz, below), `r8032_sdtest.fs` (SDRAM phase sweep at 57.375 MHz), `r8032_cart.fs` (the MSX cartridge at 42.95 MHz), built with the open-source flow, and `program.sh`/`program.bat` (openFPGALoader: `openFPGALoader -b tangnano20k <file>.fs`, add `-f` for the flash). Its `README.md` is the step-by-step board test guide (terminal, expected output, LEDs, troubleshooting).

**Self-test of the bare Tang Nano 20K (REV5):** `r8032_selftest_top` = clkgen (27 MHz × 8/5 = 43.2 MHz, CPT 12, SDRAM phase 12; `R8032_ST57`: 57.375 MHz, CPT 16, phase 5; port 21h bit 6 tells the firmware which one) + SoC + `r8032_st_io` (UART TX on pin 69 through the board's USB serial at 115200 8N1, 6 LEDs, KEY1 restart, KEY2 re-run, 32-bit clock counter on port 24h). Its firmware (`fw/selftest.asm`, built with the R8032 assembler by `fw/build_selftest.py`) prints one line per test: the ID port, 32-bit ALU, MLTUL, DIVUL, a 7 MB SDRAM test, the six benchmark programs of section 6.3 (results checked, clocks counted), code fetched from a MegaRAM bank, and the sieve in Z80 and R800 mode, then the speed of the native mode against them and `RESULT: ALL OK (14 tests)`. REV16 adds the SD card tests (section 8.6; skipped without a card). Simulated with `sim/tb_selftest.v` (SoC + SDRAM model; `SELFTEST=1 bash rt_core.sh` runs it, about 50 minutes).

**Gowin package:** `python3 modules/13_soc/gowin/make_gowin_pkg.py [--top=cart|selftest|sdtest] [--clk43] <out_dir> [<absolute path of out_dir/src>]` writes `r8032_<top>_all.v` (all RTL with the build macros and absolute ROM paths), the ROM and boot image files, `tangnano20k_<top>.cst`, `r8032_<top>.sdc` and the Gowin scripts (generated for the top). Create a project for **GW2AR-LV18QN88C8/I7** (version C), add the files, set the top `r8032_cart_top`, SystemVerilog 2017, dual-purpose pins MSPI/SSPI/READY/DONE/RECONFIG\_N as regular I/O, Run All. Program with *SRAM Program* (temporary) or *exFlash Erase, Program* (permanent).

**Open-source flow:** `bash modules/13_soc/pnr/build_bitstreams.sh [selftest] [sdtest] [cart]`: Yosys (`ys_<top>.ys`) → nextpnr-himbaechel → gowin_pack (apycula), repeating the place and route with other seeds until there is no hold violation; the bitstreams go to `modules/13_soc/tangnano/`. The cartridge uses `tangnano20k_cart_oss.cst` (LVCMOS33 instead of LVTTL33, which apycula lacks). A seed is accepted only with no hold violation **and** the setup constraint met. REV5 results: cartridge 62.0 MHz at 57.27 MHz (seed 2), self-test 66.1 MHz at 57.375 MHz (seed 3), 42.95 MHz cartridge 57.9 MHz (seed 1), SDRAM test 172.7 MHz (unchanged), all without hold violations (REV4 at 42.95/43.2 MHz: cartridge 55.4 MHz, self-test 55.5 MHz).

**SDRAM phase test:** `r8032_sdtest_top` (`-DR8032_SDT27` for 27 MHz) prints one line per phase on the UART (pin 69, 115200 8N1).

## 13. Electrical characteristics and limits

| Item | Value |
| --- | --- |
| Device | Gowin GW2AR-LV18QN88C8/I7 (Tang Nano 20K) |
| I/O level | 3.3 V (LVCMOS33 / LVTTL33) |
| Clock inputs | 14.31818 MHz (pin 80, cartridge board); 27 MHz crystal (pin 4) |
| System clock | 35.7955 MHz (default, CPT 10; self-test 36 MHz); 42.9545 MHz with `R8032_CLK43` (with `R8032_NO_FPU`), 28.6364 MHz with `R8032_CLK28`, 57.2727 MHz with `R8032_CLK57` |
| SDRAM clock phase | `SDR_PSDA` 5 at CPT 16 (REV5, measured), 12 at CPT 12, 14 at CPT 8 |
| Physical memory | 8 MB (embedded 32-bit SDRAM) |

The MSX slot bus is 5 V TTL; the V9968\_Cartridge board uses three SN74LVC8T245 transceivers (data bus with direction from `slot_data_dir`; inputs A0–A7, /IORQ, /RD, /WR, /RESET) and three MOSFETs for /WAIT, /INT and /BUSDIR. The card is powered from the slot +5 V (up to 300 mA per slot); ±12 V are not used. If the Tang Nano 20K is also on USB, the USB supply must not feed back into the slot. Power has not been estimated for the R8032.

## 14. Revision history

| Revision | Date | Summary |
| --- | --- | --- |
| R8032-REV1 | 2026-11-27 | FPU removed; every Q-size instruction removed (undefined ED opcodes); 32-bit absolute addresses in LDW/LDL; MLTxL/DIVxL on DE:AX; 32-bit register file, ALU, LSU, MUL/DIV, timer, CRs; 32-bit fetch (8-word queue) and data bus; 16-byte cache lines on 32-bit words; SDRAM BL = 1; MMU Sv32; DMA, exchange buffer and boot on 32-bit words; ID 32H; monitor, R8032.COM and R8032AS ported; full regression in simulation |
| R8032-REV2 | 2026-11-27 | fewer clocks per instruction (native mode): merged partial writes forwarded from X2/X3/M (no partial-write interlock); X2 forwarding of the complete ALU result; issue every 2 clocks; dependency-aware load spacing; early chain uop read; ADC/SBC carry read in X2; second aligner port and direct stage-A loads (1 main-page instruction / 2 clocks); ED id at +1 clock; capture by instruction length; block-repeat prediction; soft skip of CALL cc / RET cc; 16-entry return stack with checkpoint restore; PUSH/CALL/RST in one store+SP micro-operation; same-clock store ack and read-hit ack. Benchmarks 1.92×; Fmax 51.2 MHz (nextpnr) |
| R8032-REV3 | 2026-11-28 | faster instruction fetch (MMU off): pipelined fetch, one 4-byte word per clock (I cache B2B = 1, next address offered in the ack clock and translated in parallel); ack only for the address requested now, so the target of a branch is requested at once (flush clock) and in-flight words of the old path are discarded; stage A loaded straight from the fetch data; valid-byte count for captured windows; first uop of the next instruction read when a chain ends. Fix (inherited): code fetched from a MegaRAM bank used bank 0. Benchmarks 1.17× over REV2 (2.24× over REV1); Fmax 61.7–67.0 MHz (nextpnr) |
| R8032-REV4 | 2026-11-28 | 1-clock issue floor in native mode: lookahead read of the control word and first micro-operation of a window loaded straight into stage A (one instruction per clock through A); register indices computed from stage A (B issues in its first clock); first micro-operation of an instruction 1 clock after the previous one, X1 bypass of the producer's X2 value; 3-entry load-use tracker with age; current F for the kept flags in X3. Benchmarks 1.22× over REV3 (2.74× over REV1); NOP / dependent LD A,B / ADD HL,BC loops 1.18 clocks per instruction; Fmax 55.4 MHz (nextpnr) |
| R8032-REV5 | 2026-11-28 | DMA removed (boot copier `r8032_boot` only; CR19–CR30 free; −833 LUTs); cartridge clock 57.27 MHz (CPT 16) by default, same clocks per instruction (native code 1.33× faster in time, Z80/R800 times exact); self-test at 57.375 MHz; stage-A timing restructured without changing any clock count (parallel lookups of the 3 candidate windows, available-bytes as `avp − length`); Fmax 62.0 MHz at the 57.27 MHz constraint (nextpnr) |
| R8032-REV5b | 2026-11-28 | Default clock back to 42.95 MHz (cartridge) / 43.2 MHz (self-test), CPT 12, after the 57.375 MHz self-test failed on the board (43.2 MHz: 14 / 14 OK); 57 MHz kept as `R8032_CLK57` / `R8032_ST57`; two Gowin worst paths shortened with no clock-count change (registered ED length `edl_q`, registered `fa + 4`) |
| R8032-REV6 | 2026-11-29 | Native mode: fusion of a single-uop instruction with the following JR cc / JP cc (branch resolved in M with the registered F); chain micro-operations 1 clock apart (second port of the uop ROM); lookahead read for windows loaded from the capture register. Benchmarks 1.13× over REV4/REV5 (3.09× over REV1); PUSH+POP 3.43 → 2.49, CALL+RET 4.99 → 4.25, CALLL+RETL 7.01 → 4.59 clocks |
| R8032-REV6b | 2026-11-29 | Timing only, same clock counts: stage-A speculation (window base, load and control computed for the candidates and selected after the load decision), registered queue-room signal, fused-branch next PC one clock later; `^dbg_pc` removed from the top levels |
| R8032-REV7 | 2026-11-29 | Optional FPU (`R8032_FPU`, section 5.2): IEEE doubles, 53 bits, the R8064 FPU instruction set and programs (same binary runs on both), new FATN, FEXP, FPOW, FLDM, FSTM, FSPM (also on the R8064); not in the Tang Nano build (does not fit: FPU opcodes trap with cause 7 for emulation); R8032AS with the FPU forms; full regression in simulation |
| R8032-REV7b | 2026-11-29 | Multiprocessing support removed: WAKE (ED 23) is now an undefined ED opcode (2-byte NOP with TE = 0, cause 7 with TE = 1); the multiprocessing chapter of the datasheet is removed. FENCE, ISYNC, CASL and XCHGL stay (multitasking, R8064 compatibility) |
| R8032-REV8 | 2026-12-03 | Core back to REV5b (REV6/REV6b hung on the board: no output, or every other character lost); FPU removed (its opcodes are undefined ED opcodes, 2-byte NOP / cause 7); WAKE stays removed. Native timing = REV5 (regression and `tb_wait` identical to REV4/REV5) |
| R8032-REV9 | 2026-12-04 | REV6 core (fusion, 1-clock chains, capture lookahead) with the REV8 ISA and clock: 14/14 on the board at 27 MHz (the REV6 failures were timing at 43 MHz) |
| R8032-REV10 | 2026-12-04 | ED page decoded in advance (ED instructions to B in 2 clocks), flags forwarded from X3 (ADC/SBC/RL/RR/DAA after a flag writer: 1 clock), load-use in 3 clocks (M → X1 bypass) |
| R8032-REV11 | 2026-12-05 | 35.7955 MHz (CPT 10) default; timing cuts (length LUT, private flush copy, no M bypass into the address adders): Gowin Fmax 36.0 MHz; 14/14 on the board at 36 MHz |
| R8032-REV12 | 2026-12-06 | 43.2 MHz with the REV11 clock counts: stage A restructured (predecoded lengths per queue byte, next position in a register, ED decoder fed by registers, prefixes added once), fetch compare on the untranslated address, flags forwarded only from 8/16-bit writers; Gowin Fmax 43.20 MHz (REV12f); 42.95 / 43.2 MHz default again |
| R8032-REV12g | 2026-12-06 | Memory system: line fills in one SDRAM burst (4 reads, one per clock), speculative D-cache read with the address of the load in X3 (a load hit no longer waits a clock in M); ED next position registered. Gowin Fmax 43.47 MHz; board 14/14 at 43.2 MHz: native sieve 574,249 clocks (13.3 ms), 59.5× the Z80 mode, 9.6× the R800 mode |
| R8032-REV12h | 2026-12-06 | Mini-FPU (section 5.2): MSX BCD doubles (14 digits, round half to even), FADD/FSUB/FMUL/FDIV, FCOM/FCOPP, stack and sign operations, FLDM/FSTM/FSPM, FSTSW, FSAVE/FRSTR, with the R8064 encodings; the other FPU opcodes are undefined (76 reserved ids) |
| R8032-REV13 | 2026-12-29 | Three-operand 16/32-bit ALU `op d, a, b` (ADD, ADC, SUB, SUBC, AND, OR, XOR, MUL: ED 11 bbb ccc · kk ddd aaa); the two-operand ALU forms are removed (ED 36 freed; the assembler keeps `op d, b` as `op d, d, b`); `(IX+rr)` / `(IY+rr)` (ED DC/EC W/L, DB/EB 8-bit) and `(PC+dd)` (ED A7) addressing, `LEAL rr,(PC+dd)`; register-file index 31 reads as the next PC; decoder pages 33\~39 in logic. Same clock counts for the former forms |
| R8032-REV14 | 2026-12-29 | Modern instructions (ids 319–430): shifts / rotates by n or by a register, CLZL, POPCL, BSWAP, BFEXT/BFEXS/BFINS, ALU with a 16-bit immediate, LEAL d,a,dd, LDZB/LDSB/LDZW/LDSW, CMOVL, CALLR, DJNZL, LDIRL, FILLL, PUSHM/POPM, (xy+rr\*2/\*4), LEAL d,(xy+rr[\*4]), MACW/MACL, XADDL, ICINV/DCINV, RDCYC; bit unit in X3 (result from M); word-mode LDIR (native, 9.2 → 2.4 clocks per byte); MULW/MULL one micro-operation (8.56 → 4.77 clocks); LD r,(xy+rr) one micro-operation less; ADCW/SUBCW removed; decoder logic pages 40\~56 |
| R8032-REV14b | 2026-12-29 | Bit unit removed for area (shifts by n, CLZL, POPCL, BSWAP, bit fields, LDSB/LDSW); open-source flow 23,641 → 21,919 LUT4 (REV13: 21,749) |
| R8032-REV14c | 2026-12-29 | Opcode space for the R8064: ED 05 = Q prefix (64-bit forms), R8064 FPU opcodes kept; REV14 forms packed into ED CB, E3 and 2A (LDZB/LDZW, XADDL, ICINV/DCINV, POPM, DJNZL re-encoded); 19 free ED opcodes |
| R8032-REV14d | 2026-12-30 | ED decoder: all 57 ROM_B pages in BSRAM (43 of 46 blocks), decoder −161 LUT; same clock counts |
| R8032-REV14e | 2026-12-30 | Mnemonics up to 6 characters in the Z80 style: LDAL, CLDL, MLTACW/MLTACL, SBCL, MLTW/MLTL, EXL, EXADDL, LDCYC (were LEAL, CMOVL, MACW/MACL, SUBCL, MULW/MULL, XCHGL, XADDL, RDCYC); encodings unchanged |
| R8032-REV14f | 2026-12-30 | Addressing (SP+dd) (ED A7, mmm 011~101), (SP+rr) (ED CC / D3) and (PC+rr) (ED CD / FB) for LDW, LDL, LD r and LDAL; 15 free ED opcodes |
| R8032-REV15 | 2026-12-30 | New format of the extensions `ED pp op [dddd aaaa]` (pages ED 20\~25, 26/27 reserved): 4-bit register codes reach AX BC DE HL AX' BC' DE' HL' R0\~R7 directly (bank prefixes removed; N0\~N7 renamed R0\~R7); IX/IY/SP moves (ED 22 B0\~BB); (IY+rr) ids 456–463; +1 byte per extension, same micro-operations; 106 free ED second bytes |
| R8032-REV15b | 2026-12-30 | FPU moved to the NF page ED 26 (ED 26 80\~FF reserved for the R8064 FPU); Q pages ED 28\~2D replace the Q prefix ED 05 (same length as the L form); bank-prefix logic removed (ED 0B / 0D / 0E free); FSAVE / FRSTR take any of the 16 registers; 153 free ED second bytes |
| R8032-REV15c | 2026-12-30 | ROM_B reduced to the 8 NF pages (2,048 × 10 bits; was 57 pages): −7 BSRAM blocks (self-test, open-source flow: 39 → 32); same encodings and clocks |
| R8032-REV16b | 2027-01-01 | Cache tags in BSRAM (one array per cache; no lookup copy in the D cache): Gowin self-test 90 % -> 83 % of the logic, Fmax 36.52 MHz; same clock counts. Board: self-test with an SD card 19 / 19 |
| R8032-REV16 | 2026-12-31 | SD card (TF slot) with FAT32 / exFAT: SPI master on ports 60h–62h (pins 81–84); SD service (FatFs R0.16, SDCC) in mapper segments F9h–FBh; monitor: SD ops 40h–51h, HELLO feature b3, ST 06, native API at 0010h (`org 0: jp start`), exit code stored with a 32-bit DE; R8032.COM: SDDIR, SDGET, SDPUT, SDDEL, SDREN, SDMKD and automatic load of SDFS.BIN |
| R8032-REV12x | 2026-12-15 | Compact FPU: FDIV tries 5B, 2B, 2B, B per quotient digit (2B and 5B precomputed) and rejects a trial on the top 4 digits without a pass: 537 → 353 clocks average with 14 random digits (max. 977 → 464); +205 LUT, +16 ALU, +135 FF (Yosys); tan 1.10×, atan 1.16×, ln 1.11× faster than REV12w |
| R8032-REV12w | 2026-12-15 | Compact FPU: FMUL with decimal Booth recoding (a multiplier digit above 5 = subtractions + a carry): about 1.7× faster (14 random digits: 352 → 212 clocks average); +49 LUT, +20 ALU; sin / cos 1.7×, tan 1.5×, atan 1.2×, ln 1.23× faster in software |
| R8032-REV12v | 2026-12-15 | FADDK / FSUBK: k = A is signed (−128…127), so they also scale by 10^+k |
| R8032-REV12u | 2026-12-15 | FADDK / FSUBK ST0,STn (`ED BC 28+n` / `30+n`): ST0 := ST0 ± STn × 10^−k, k = A; ids 302 / 303; about 20 LUT + 13 ALU in the compact unit; R8032AS has them |
| R8032-REV12s/t | 2026-12-09 | FLN/FATN tried in the compact mini-FPU (REV12r) did not fit the GW2AR-18 and were dropped: the mini-FPU keeps the four operations, compare, stack and sign operations, FLDM/FSTM/FSPM, FSTSW, FSAVE/FRSTR (FLN ED 93 and FATN ED BC 44 are undefined ED opcodes, 76 reserved ids); self-test exchange-buffer path off (`XB` = 0), 87 % logic, 36.52 MHz, 15/15 on the board; per-instruction R8032 clocks in section 5.2 |
| Datasheet 1.0 | 2026-11-27 | first edition (REV1) |
| Datasheet 1.1 | 2026-11-27 | REV2 |
| Datasheet 1.2 | 2026-11-28 | REV3 |
| Datasheet 1.3 | 2026-11-28 | board self-test result; stand-alone description |
| Datasheet 1.4 | 2026-11-28 | REV4 |
| Datasheet 1.5 | 2026-11-28 | REV5 |
| Datasheet 1.6 | 2026-11-28 | REV5b (43 MHz default) |
| Datasheet 1.7 | 2026-11-29 | REV6 |
| Datasheet 1.8 | 2026-11-29 | REV6b, REV7 (FPU) |
| Datasheet 1.9 | 2026-11-29 | this edition (REV7b: no multiprocessing) |
| Datasheet 1.10 | 2026-12-03 | Appendix C without the FPU forms (section 5.2 only); MLTSL/MLTUL written `LAX, rr` (DE:AX ← AX × rr); DIVSL/DIVUL stay `DE:AX, rr` (AX ← quotient, DE ← remainder), both also written with the explicit pair `LDE:LAX, rr` (e.g. `DIVUL LDE:LAX, LBC`). Same encoding and behaviour; the R8064 now does the same |
| Datasheet 1.11 | 2026-12-03 | REV8 (REV5b core, no FPU) |
| Datasheet 1.12 | 2026-12-06 | REV9–REV12h (revision history, clocks, build macros), mini-FPU (section 5.2, ED table) |
| Datasheet 1.13 | 2026-12-29 | REV13: three-operand ALU, (xy+rr), (PC+dd), LEAL; free ED opcodes; block-instruction clocks; 35.8 MHz default clock |
| Datasheet 1.14 | 2026-12-29 | REV14: new instructions (section 5, 5.1, Appendix A.1), timings (6.2), free ED opcodes, verification |
| Datasheet 1.15 | 2026-12-29 | REV14b: bit unit removed |
| Datasheet 1.16 | 2026-12-29 | REV14c: reserved R8064 opcode space (Q prefix, FPU), compacted opcode map, free ED opcodes |
| Datasheet 1.17 | 2026-12-30 | REV14d: decoder pages in BSRAM |
| Datasheet 1.18 | 2026-12-30 | REV14e: new mnemonics |
| Datasheet 1.19 | 2026-12-30 | REV14f: (SP+dd), (SP+rr), (PC+rr) |
| Datasheet 1.20 | 2026-12-30 | REV15: NF encoding, 16 directly addressable registers, opcode map 5.1, register codes |
| Datasheet 1.21 | 2026-12-30 | REV15b: FPU page ED 26, Q pages ED 28\~2D, bank prefixes removed |
| Datasheet 1.22 | 2026-12-30 | REV15c: ROM_B of 8 pages; Gowin area forecast (section 10.1) |
| Datasheet 1.23 | 2026-12-31 | REV16: SD card (section 8.6), ports 60h–62h, SD protocol ops, native SD API; SD card tests in the self-test |

## 15. Multitasking

Single core; multitasking is interleaved execution driven by a kernel in software, using two privilege levels, an MMU with an ASID, the 32-bit timer and SVCTX/LDCTX. Only native mode has protection and the MMU; in Z80/R800 modes multitasking is cooperative inside one address space.

| Feature | Where | Role |
| --- | --- | --- |
| Privilege levels | CR18 {PU, U}; JP USER, SCALL, SYSRT | user code only accesses pages with U = 1; SCALL and every exception enter the supervisor |
| Per-task address space | CR15 (root), CR14\[15:8\] (ASID) | one Sv32 table per task; the TLB is tagged with ASID and G, so a switch needs no flush |
| TLB and cache control | CR16, CR17, PGINV, FLUSH | selective invalidation |
| Timer | CR08 | preemption tick (32 bits) |
| Exceptions | CR09 to CR13 | entry into the kernel |
| Register context | SVCTX (uu), LDCTX (uu) | 64-byte block (15.8) |
| Synchronization | CASL, EXL, DI, EI | locks and critical sections |
| Idle | HALT, STDBY | idle task |

**Context switch** (timer preemption): (1) the timer equals CR08; a user task enters as cause 0 (EPC in CR13, previous mode in CR18 bit 1); (2) the handler switches to the supervisor stack (CR00–CR07 as scratch) and runs SVCTX into the outgoing TCB, then saves CR13, CR18 and the registers outside the block; (3) the scheduler picks a task; (4) write CR15 and CR14 (ASID) — no flush needed unless an ASID is reused; (5) write the next tick to CR08; (6) LDCTX the new task and restore its other registers, CR18 and CR13; (7) SYSRT. The kernel is mapped in every task with G = 1, U = 0. A fault in the middle of LDCTX restarts it with `uu` already changed, so the block must be mapped.

### 15.8 Context block (SVCTX/LDCTX)

SVCTX (uu) stores, and LDCTX (uu) loads, sixteen **4-byte** words (**64 bytes**) at the address in `uu` (BC, DE, HL or AX), least significant byte first:

| Offset | Contents |
| --- | --- |
| 00h | AX |
| 04h | BC |
| 08h | DE |
| 0Ch | HL |
| 10h | IX |
| 14h | IY |
| 18h | SP |
| 1Ch | F (low byte; the other bytes 0 on SVCTX, ignored by LDCTX) |
| 20h to 3Ch | R0 to R7 (were N0 to N7) |

Not included: the PC (LDCTX does not jump), the shadow set and WX, I and R, the interrupt state. SVCTX and LDCTX are not privileged.

## Appendix A — Instruction Descriptions

Each entry follows the format of the Zilog Z380 manual: title, syntax, operation, description, flags, and a table of the forms with their encoding. The time columns give the original Z80 and R800 times, which the governor reproduces in those modes: Z80 T-states, Z80 with the MSX M1 wait, R800 cycles, and R800 with the ROM wait ("–" = no Z80/R800 equivalent). Native-mode clocks per instruction are in Appendix D. Appendix C lists every form with its length and instruction id. The R8032 has no 64-bit forms and no FPU.

> **REV15 encodings.** The binary/hex encodings of the R8032 extension forms in the tables of this appendix are the REV14f ones, kept for reference and for the field definitions. In REV15 every extension is `ED pp op [dddd aaaa] [imm]`: the page and op byte of each form are in section 5.1 and its exact bytes in Appendix C; the old field `rr` (3 bits, b3\[5:3\]) becomes `dddd` (b4\[7:4\]), the old b3\[2:0\] becomes `aaaa` (b4\[3:0\]), the third register of the three-operand ALU goes to op\[3:0\], all as 4-bit register codes (section 4). Register lists such as "BC, DE, IY, HL, IX, AX" in this appendix read, for REV15, as any of the 16 codes (IX/IY/SP only as bases). Immediates and displacements follow the register byte unchanged.

#### ADC — Add with Carry

**Syntax:** `ADC dst, src` (8-bit, Z80) | `ADC[W|L] d, a, b` (REV13: d := a + b + CY; `ADC[W|L] d, b` = `ADC[W|L] d, d, b`)

**Operation:** `A ← A + (HL) + CY`; `A ← A + n + CY`

Adds the source operand and the carry flag to the destination. Suffix: none = 8 bits, W = 16, L = 32.

**Flags** (C Z P/V S N H): C, Z, S affected; P/V overflow; N cleared; H as on the Z80: in ADC HL,pp, from bit 11 to bit 12; in the others, from bit 3 to bit 4

| Syntax | Opcode (binary / hex) | Z80 T | Z80+M1 | R800 T | R800+W |
| --- | --- | --- | --- | --- | --- |
| ADC (HL) | 10 001 110 / 8E | 07 | 08 | 02 | 04 |
| ADC (IX+d) | 11 011 101 · 10 001 110 · ←d→ / DD 8E -- | 19 | 21 | 05 | 07 |
| ADC (IY+d) | 11 111 101 · 10 001 110 · ←d→ / FD 8E -- | 19 | 21 | 05 | 07 |
| ADC n | 11 001 110 · ←n→ / CE -- | 07 | 08 | 02 | 02 |
| ADC p | 11 011 101 · 10 001 r / DD -- | 08 | 10 | 02 | 02 |
| ADC q | 11 111 101 · 10 001 r / FD -- | 08 | 10 | 02 | 02 |
| ADC r | 10 001 r / -- | 04 | 05 | 01 | 01 |
| ADC HL,pp | 11 101 101 · 01 pp1 010 / ED -- | 15 | 17 | 02 | 02 |
| ADCW d, a, b | 11 101 101 · 11 bbb 010 · 00 ddd aaa / ED C2+ -- | – | – | – | – |
| ADCL d, a, b \[32 bits\] | 11 101 101 · 11 bbb 010 · 01 ddd aaa / ED C2+ -- | – | – | – | – |

#### ADD — Add

**Syntax:** `ADD dst, src` (8-bit, Z80) | `ADD[W|L] d, a, b` (REV13: d := a + b; `ADD[W|L] d, b` = `ADD[W|L] d, d, b`)

**Operation:** `A ← A + (HL)`; `A ← A + n`

Adds the source operand to the destination and stores the result in the destination. Suffix: none = 8 bits, W = 16, L = 32.

**Flags** (C Z P/V S N H): 8-bit ADD and ADDW/ADDL: C, Z, S affected; P/V overflow; N cleared; H from bit 3 to bit 4. Exception, as on the Z80: ADD HL,pp, ADD IX,xx and ADD IY,yy affect only C and H (H from bit 11 to bit 12) and clear N; Z, P/V and S are unaffected.

| Syntax | Opcode (binary / hex) | Z80 T | Z80+M1 | R800 T | R800+W |
| --- | --- | --- | --- | --- | --- |
| ADD (HL) | 10 000 110 / 86 | 07 | 08 | 02 | 04 |
| ADD (IX+d) | 11 011 101 · 10 000 110 · ←d→ / DD 86 -- | 19 | 21 | 05 | 07 |
| ADD (IY+d) | 11 111 101 · 10 000 110 · ←d→ / FD 86 -- | 19 | 21 | 05 | 07 |
| ADD n | 11 000 110 · ←n→ / C6 -- | 07 | 08 | 02 | 02 |
| ADD p | 11 011 101 · 10 000 r / DD -- | 08 | 10 | 02 | 02 |
| ADD q | 11 111 101 · 10 000 r / FD -- | 08 | 10 | 02 | 02 |
| ADD r | 10 000 r / -- | 04 | 05 | 01 | 01 |
| ADD HL,pp | 00 pp1 001 / -- | 11 | 12 | 01 | 01 |
| ADD IX,xx | 11 011 101 · 00 xx1 001 / DD -- | 15 | 17 | 02 | 02 |
| ADD IY,yy | 11 111 101 · 00 yy1 001 / FD -- | 15 | 17 | 02 | 02 |
| ADDW d, a, b | 11 101 101 · 11 bbb 000 · 00 ddd aaa / ED C0+ -- | – | – | – | – |
| ADDL d, a, b \[32 bits\] | 11 101 101 · 11 bbb 000 · 01 ddd aaa / ED C0+ -- | – | – | – | – |


**Three-operand forms (REV13):** `d` (b3[5:3]), `a` (b3[2:0]) and `b` (the second byte, bits 5:3) are any of BC, DE, IY, HL, IX, AX (or a bank N0..N7 / BC'..AX' with a bank prefix). The flags are those of the former two-operand form. MLTW / MLTL d, a, b (ED C7+, kk = 10 / 11): d := low half of a × b (REV14: one micro-operation; flags S and Z of the result, C = PV = 0, H and N kept). REV14: ADCW / SUBCW were removed (ED C2+ kk = 00 / 10 are MLTACW / MLTACL); ADCL / SBCL remain.

#### AND — Logical AND

**Syntax:** `AND dst, src` (8-bit, Z80) | `AND[W|L] d, a, b` (REV13: d := a ∧ b; `AND[W|L] d, b` = `AND[W|L] d, d, b`)

**Operation:** `A ← A ∧ r`; `A ← A ∧ (HL)`; `A ← A ∧ n`

Bitwise AND of the source and the destination. Suffix: none = 8 bits, W = 16, L = 32.

**Flags** (C Z P/V S N H): C cleared; Z, S affected; P/V parity; N cleared; H set

| Syntax | Opcode (binary / hex) | Z80 T | Z80+M1 | R800 T | R800+W |
| --- | --- | --- | --- | --- | --- |
| AND r | 10 100 r / -- | 04 | 05 | 01 | 01 |
| AND p | 11 011 101 · 10 100 p / DD -- | 08 | 10 | 02 | 02 |
| AND q | 11 111 101 · 10 100 p / FD -- | 08 | 10 | 02 | 02 |
| AND (HL) | 10 100 110 / A6 | 07 | 08 | 02 | 04 |
| AND (IX+d) | 11 011 101 · 10 100 110 · ← d → / DD A6 -- | 19 | 21 | 05 | 07 |
| AND (IY+d) | 11 111 101 · 10 100 110 · ← d → / FD A6 -- | 19 | 21 | 05 | 07 |
| AND n | 11 100 110 · ← n → / E6 -- | 07 | 08 | 02 | 02 |
| ANDW d, a, b | 11 101 101 · 11 bbb 110 · 00 ddd aaa / ED C6+ -- | – | – | – | – |
| ANDL d, a, b | 11 101 101 · 11 bbb 110 · 01 ddd aaa / ED C6+ -- | – | – | – | – |

#### BIT / SET / RES — Bit Operations

**Syntax:** `BIT[W|L] b, src | SET[W|L] b, dst | RES[W|L] b, dst`

**Operation:** `BIT: Z ← complement of bit b`; `SET: bit b ← 1`; `RES: bit b ← 0`

BIT copies the complement of bit b to the Z flag; SET sets bit b to 1; RES clears bit b. The W and L forms operate on 16/32-bit registers.

**Flags** (C Z P/V S N H): BIT: Z affected; N cleared; H set; P/V and S undefined. SET and RES: no flags affected

| Syntax | Opcode (binary / hex) | Z80 T | Z80+M1 | R800 T | R800+W |
| --- | --- | --- | --- | --- | --- |
| BIT b,r | 11 001 011 · 01 b r / CB -- | 08 | 10 | 02 | 02 |
| BIT b,(HL) | 11 001 011 · 01 b 110 / CB -- | 12 | 14 | 03 | 05 |
| BIT b,(IX+d) | 11 011 101 · 11 001 011 · ← d → · 01 b 110 / DD CB -- -- | 20 | 22 | 05 | 07 |
| BIT b,(IY+d) | 11 111 101 · 11 001 011 · ← d → · 01 b 110 / FD CB -- -- | 20 | 22 | 05 | 07 |
| BITW b, tt | 11 101 101 · 00 110 000 · 0b bbb tt / ED 30 -- | – | – | – | – |
| BITL b, tt | 11 101 101 · 00 110 011 · bb bbb tt / ED 33 -- | – | – | – | – |
| SET b,r | 11 001 011 · 11 b r / CB -- | 08 | 10 | 02 | 02 |
| SET b,(HL) | 11 001 011 · 11 b 110 / CB -- | 15 | 17 | 05 | 08 |
| SET b,(IX+d) | 11 011 101 · 11 001 011 · ← d → · 11 b 110 / DD CB -- -- | 23 | 25 | 07 | 10 |
| SET b,(IY+d) | 11 111 101 · 11 001 011 · ← d → · 11 b 110 / FD CB -- -- | 23 | 25 | 07 | 10 |
| SETW b, tt | 11 101 101 · 00 101 111 · 0b bbb reg / ED 2F -- | – | – | – | – |
| SETL b, tt | 11 101 101 · 00 110 001 · bb bbb tt / ED 31 -- | – | – | – | – |
| RES b,r | 11 001 011 · 10 b r / CB -- | 08 | 10 | 02 | 02 |
| RES b,(HL) | 11 001 011 · 10 b 110 / CB -- | 15 | 17 | 05 | 08 |
| RES b,(IX+d) | 11 011 101 · 11 001 011 · ← d → · 10 b 110 / DD CB -- -- | 23 | 25 | 07 | 10 |
| RES b,(IY+d) | 11 111 101 · 11 001 011 · ← d → · 10 b 110 / FD CB -- -- | 23 | 25 | 07 | 10 |
| RESW b, tt | 11 101 101 · 00 110 000 · 1b bbb tt / ED 30 -- | – | – | – | – |
| RESL b, tt | 11 101 101 · 00 110 010 · bb bbb tt / ED 32 -- | – | – | – | – |

#### CALL — Call Subroutine

**Syntax:** `CALL[L] [cc,] dst`

**Operation:** `if cc true: (SP-1) ← PCH, (SP-2) ← PCL, PC ← nn`; `CALLL: push PC (4 bytes), PC ← target`

Pushes the return address (16 or 32 bits) and transfers control to the target, optionally conditioned on cc.

**Flags** (C Z P/V S N H): none affected

| Syntax | Opcode (binary / hex) | Z80 T | Z80+M1 | R800 T | R800+W |
| --- | --- | --- | --- | --- | --- |
| CALL cc,nn | 11 cc 100 · ← n1 → · ← n0 → / -- -- -- | 10 / 17 | 11 / 18 | 03 / 05 | 03 / 08 |
| CALL nn | 11 001 101 · ← n1 → · ← n0 → / CD -- -- | 17 | 18 | 05 | 08 |
| CALLL (rr) | 11 101 101 · 00 110 111 · 00 001 tt / ED 37 -- | – | – | – | – |
| CALLL cc,(rr) | 11 101 101 · 00 110 111 · 11 cc tt / ED 37 -- | – | – | – | – |
| CALLL imm32 | 11 101 101 · 00 110 101 · imm32 / ED 35 -- -- -- | – | – | – | – |

#### CAS / EX — Atomic Operations

**Syntax:** `CASL (rr'), rr | EXL rr, (rr')`

**Operation:** `CAS: if accumulator = (rr’), then (rr’) ← rr and Z ← 1; else accumulator ← (rr’) and Z ← 0 (atomic)`; `XCHG: rr ↔ (rr’) (atomic exchange)`

CAS atomically compares the accumulator (AX, 32 bits) with memory; XCHG atomically exchanges a register with a memory location.

**Flags** (C Z P/V S N H): CAS: as CP between the accumulator and memory (Z = 1 when they are equal and the store was done). XCHG: none affected

| Syntax | Opcode (binary / hex) |
| --- | --- |
| CASL (rr’), rr \[rr = 32 bits; rr’ = 32-bit address\] | 11 101 101 · 10 101 101 · 00 rr rr’ / ED AD -- |
| EXL rr, (rr’) \[rr = 32 bits; rr’ = 32-bit address\] | 11 101 101 · 10 101 100 · 00 rr rr’ / ED AC -- |

#### CCF / SCF / DAA / NOP — Flag Control and No Operation

**Syntax:** `CCF | SCF | DAA | NOP`

**Operation:** `CCF: CY ← NOT CY`; `SCF: CY ← 1`; `DAA: convert A to BCD`; `NOP: no action`

CCF inverts the carry; SCF sets the carry to 1; DAA adjusts A to BCD after an addition or subtraction; NOP only advances PC.

**Flags** (C Z P/V S N H): CCF: C complemented, H = previous carry, N cleared. SCF: C = 1, N and H cleared. DAA: C, Z, P/V (parity), S, H affected; N unaffected. NOP: none

| Syntax | Opcode (binary / hex) | Z80 T | Z80+M1 | R800 T | R800+W |
| --- | --- | --- | --- | --- | --- |
| CCF | 00 111 111 / 3F | 04 | 05 | 01 | 01 |
| SCF | 00 110 111 / 37 | 04 | 05 | 01 | 01 |
| DAA | 00 100 111 / 27 | 04 | 05 | 01 | 01 |
| NOP | 00 000 000 / 00 | 04 | 05 | 01 | 01 |

#### CP / CMP — Compare

**Syntax:** `CP src / CMP[W|L] rr, rr'`

**Operation:** `A – r`; `A – (HL)`; `A – n`; `rr – rr’`

Subtracts the source from the destination without storing the result; only the flags are updated. CMPW and CMPL compare 16 and 32-bit registers; CPE (Compare Extended) is the manual name of the 32-bit compare (CPE rr, rr’ and CPE rr, nn), so it is not confused with CPL (complement, 2F); CPL rr, rr’ is still accepted.

**Flags** (C Z P/V S N H): C, Z, P/V (overflow), S, H affected; N set

| Syntax | Opcode (binary / hex) | Z80 T | Z80+M1 | R800 T | R800+W |
| --- | --- | --- | --- | --- | --- |
| CP A,r | 10 111 r / -- | 04 | 05 | 01 | 01 |
| CP A,p | 11 011 101 · 10 111 p / DD -- | 08 | 10 | 02 | 02 |
| CP A,q | 11 111 101 · 10 111 p / FD -- | 08 | 10 | 02 | 02 |
| CP A,(HL) | 10 111 110 / BE | 07 | 08 | 02 | 04 |
| CP A,(IX+d) | 11 011 101 · 10 111 110 · ← d → / DD BE -- | 19 | 21 | 05 | 07 |
| CP A,(IY+d) | 11 111 101 · 10 111 110 · ← d → / FD BE -- | 19 | 21 | 05 | 07 |
| CP A,n | 11 111 110 · ← n → / FE -- | 07 | 08 | 02 | 02 |
| CMPW rr, rr’ | 11 101 101 · 00 000 010 · 00 rr rr’ / ED 02 -- | – | – | – | – |
| CMPL rr, rr’ | 11 101 101 · 00 000 010 · 01 rr rr’ / ED 02 -- | – | – | – | – |

#### CPI / CPD / CPIR / CPDR — Block Compare

**Syntax:** `CPI | CPD | CPIR | CPDR`

**Operation:** `A – (HL), HL ← HL ± 1, BC ← BC-1`; `CPIR/CPDR: repeat until BC = 0 or A = (HL)`

Compares A with (HL), decrements BC and increments (CPI/CPIR) or decrements (CPD/CPDR) HL. The R variants repeat until BC = 0 or A = (HL).

**Flags** (C Z P/V S N H): Z, S, H affected; P/V = (BC ≠ 0); N set; C unaffected

| Syntax | Opcode (binary / hex) | Z80 T | Z80+M1 | R800 T | R800+W |
| --- | --- | --- | --- | --- | --- |
| CPI | 11 101 101 · 10 100 001 / ED A1 | 16 | 18 | 04 | 06 |
| CPD | 11 101 101 · 10 101 001 / ED A9 | 16 | 18 | 04 | 06 |
| CPIR | 11 101 101 · 10 110 001 / ED B1 | 21 / 16 | 23 / 18 | 05 / 05 | ? / 08 |
| CPDR | 11 101 101 · 10 111 001 / ED B9 | 21 / 16 | 23 / 18 | 05 / 05 | ? / 08 |

#### CPL / NEG — Complement and Negate

**Syntax:** `CPL | CPL[B|W|L] s/rr | NEG | NEG[B|W|L] s/rr`

**Operation:** `CPL: A ← NOT A; CPLB/W/L: op ← NOT op`; `NEG: A ← 0 - A; NEGB/W/L: op ← 0 - op`

CPL and NEG are the classic Z80 accumulator instructions; the B, W and L suffixed forms operate on 8, 16 and 32-bit operands.

**Flags** (C Z P/V S N H): CPL\*: N and H set, others unaffected. NEG\*: C, Z, P/V (overflow), S, H affected; N set

| Syntax | Opcode (binary / hex) | Z80 T | Z80+M1 | R800 T | R800+W |
| --- | --- | --- | --- | --- | --- |
| CPL | 00 101 111 / 2F | 04 | 05 | 01 | 01 |
| CPLB s | 11 101 101 · 00 100 110 · 00 001 s / ED 26 -- | – | – | – | – |
| CPLW rr | 11 101 101 · 00 100 110 · 01 001 rr / ED 26 -- | – | – | – | – |
| CPLL rr | 11 101 101 · 00 100 110 · 10 001 rr / ED 26 -- | – | – | – | – |
| NEG | 11 101 101 · 01 000 100 / ED 44 | 08 | 10 | 02 | 02 |
| NEGB s | 11 101 101 · 00 100 110 · 00 s 001 / ED 26 -- | – | – | – | – |
| NEGW rr | 11 101 101 · 00 100 110 · 01 rr 001 / ED 26 -- | – | – | – | – |
| NEGL rr | 11 101 101 · 00 100 110 · 10 rr 001 / ED 26 -- | – | – | – | – |

#### DEC — Decrement

**Syntax:** `DEC[W|L] dst`

**Operation:** `(HL) ← (HL) - 1`; `r ← r – 1`

Subtracts 1 from the operand. Suffix: none = 8 bits, W = 16, L = 32.

**Flags** (C Z P/V S N H): C unaffected; Z, S, H affected; P/V overflow; N set (16-bit DEC: no flags affected)

| Syntax | Opcode (binary / hex) | Z80 T | Z80+M1 | R800 T | R800+W |
| --- | --- | --- | --- | --- | --- |
| DEC (HL) | 00 110 101 / 35 | 11 | 12 | 04 | 07 |
| DEC (IX+d) | 11 011 101 · 00 110 101 · ←d→ / DD 35 -- | 23 | 25 | 07 | 10 |
| DEC (IY+d) | 11 111 101 · 00 110 101 · ←d→ / FD 35 -- | 23 | 25 | 07 | 10 |
| DEC r | 00 r 101 / -- | 04 | 05 | 01 | 01 |
| DEC IX | 11 011 101 · 00 101 011 / DD 2B | 10 | 12 | 02 | 02 |
| DEC IY | 11 111 101 · 00 101 011 / FD 2B | 10 | 12 | 02 | 02 |
| DEC pp | 00 pp1 011 / -- | 06 | 07 | 01 | 01 |
| DECW rr | 11 101 101 · 00 111 100 · 00 rr 001 / ED 3C -- | – | – | – | – |
| DECL rr \[32 bits\] | 11 101 101 · 00 111 100 · 01 rr 001 / ED 3C -- | – | – | – | – |

#### DI / EI / HALT / IM — Interrupt Control and Halt

**Syntax:** `DI | EI | HALT | IM n`

**Operation:** `DI: IFF ← 0`; `EI: IFF ← 1`; `HALT: CPU halted until interrupt or reset`; `IM n: selects interrupt mode 0, 1 or 2`

DI and EI disable and enable maskable interrupts; HALT stops the CPU; IM selects the interrupt mode.

**Flags** (C Z P/V S N H): none affected

| Syntax | Opcode (binary / hex) | Z80 T | Z80+M1 | R800 T | R800+W |
| --- | --- | --- | --- | --- | --- |
| DI | 11 110 011 / F3 | 04 | 05 | 02 | 02 |
| EI | 11 111 011 / FB | 04 | 05 | 01 | 01 |
| HALT | 01 110 110 / 76 | 04 | 05 | 02 | 02 |
| IM 0 | 11 101 101 · 01 000 110 / ED 46 | 08 | 10 | 03 | 03 |
| IM 1 | 11 101 101 · 01 010 110 / ED 56 | 08 | 10 | 03 | 03 |
| IM 2 | 11 101 101 · 01 011 110 / ED 5E | 08 | 10 | 03 | 03 |

#### DIVS — Signed Divide

**Syntax:** `DIVS[B|W|L] ...`

**Operation:** `A ← AX / r, AH ← AX % r (remainder) [r = 8 bits]`; `AX ← DE:AX / rr, DE ← DE:AX % rr` (W: 32-bit dividend, 16-bit results; L: 64-bit dividend, 32-bit results)

Signed division; produces quotient and remainder.

**Flags** (C Z P/V S N H): without error, Z = quotient zero, S = sign of the quotient (DIVS; 0 for DIVU), P/V = C = 0; H and N unchanged; bits 5 and 3 = 0. Divide error (zero divisor or quotient that does not fit): with TE = 0, C = P/V = 1, Z = S = 0, quotient = all ones and remainder = low part of the dividend; with TE = 1, exception cause 6 and nothing is changed

| Syntax | Opcode (binary / hex) |
| --- | --- |
| DIVSB r | 11 101 101 · 00 111 101 · 00 001 r / ED 3D -- |
| DIVSW DE:AX, rr | 11 101 101 · 00 111 101 · 01 001 rr / ED 3D -- |
| DIVSL DE:AX, rr (or LDE:LAX, rr) \[32 bits\] | 11 101 101 · 00 111 101 · 10 001 rr / ED 3D -- |

#### DIVU — Unsigned Divide

**Syntax:** `DIVU[B|W|L] ...`

**Operation:** `A ← AX / r, AH ← AX % r (remainder) [r = 8 bits]`; `AX ← DE:AX / rr, DE ← DE:AX % rr` (W: 32-bit dividend, 16-bit results; L: 64-bit dividend, 32-bit results)

Unsigned division; produces quotient and remainder.

**Flags** (C Z P/V S N H): without error, Z = quotient zero, S = sign of the quotient (DIVS; 0 for DIVU), P/V = C = 0; H and N unchanged; bits 5 and 3 = 0. Divide error (zero divisor or quotient that does not fit): with TE = 0, C = P/V = 1, Z = S = 0, quotient = all ones and remainder = low part of the dividend; with TE = 1, exception cause 6 and nothing is changed

| Syntax | Opcode (binary / hex) |
| --- | --- |
| DIVUB r | 11 101 101 · 00 111 100 · 00 001 r / ED 3C -- |
| DIVUW DE:AX, rr | 11 101 101 · 00 111 100 · 01 001 rr / ED 3C -- |
| DIVUL DE:AX, rr (or LDE:LAX, rr) \[32 bits\] | 11 101 101 · 00 111 100 · 10 001 rr / ED 3C -- |

#### DJNZ — Decrement and Jump if Not Zero

**Syntax:** `DJNZ e | DJNZW ee`

**Operation:** `DJNZ: B ← B-1; if B ≠ 0, PC ← PC + e + 2`; `DJNZW: BC ← BC-1; if BC ≠ 0, PC ← PC + ee + 2 (ee = -32768 ~ +32767)`

Decrements B (DJNZW: the 16-bit counter) and, if the result is not zero, performs a relative jump.

**Flags** (C Z P/V S N H): none affected

| Syntax | Opcode (binary / hex) | Z80 T | Z80+M1 | R800 T | R800+W |
| --- | --- | --- | --- | --- | --- |
| DJNZ e | 00 010 000 · ← e → / 10 -- | 08 / 13 | 09 / 14 | 02 / 03 | 02 / 03 |
| DJNZW ee | 11 101 101 · 00 101 110 · ← e1 → · ← e0 → / ED 2E -- -- | – | – | – | – |

#### EX / EXX / EXINI — Register Exchanges

**Syntax:** `EX op1, op2 | EXX | EXINI`

**Operation:** `DE ↔ HL`; `AF ↔ AF'`; `H ↔ (SP+1), L ↔ (SP)`; `EXX: BC ↔ BC', DE ↔ DE', HL ↔ HL'`; `EXINI: return to the main register group`

EX exchanges two registers or a register and the top of the stack; EXX exchanges BC, DE and HL with their shadow registers; EXINI (ED 09) returns to the main register group.

**Flags** (C Z P/V S N H): none affected (EX AF,AF' loads the alternate AF pair)

| Syntax | Opcode (binary / hex) | Z80 T | Z80+M1 | R800 T | R800+W |
| --- | --- | --- | --- | --- | --- |
| EX DE,HL | 11 101 011 / EB | 04 | 05 | 01 | 01 |
| EX AF,AF' | 00 001 000 / 08 | 04 | 05 | 01 | 01 |
| EX (SP),HL | 11 100 011 / E3 | 19 | 20 | 05 | 07 |
| EX (SP),IX | 11 011 101 · 11 100 011 / DD E3 | 23 | 25 | 06 | 08 |
| EX (SP),IY | 11 111 101 · 11 100 011 / FD E3 | 23 | 25 | 06 | 08 |
| EXX | 11 011 001 / D9 | 04 | 05 | 01 | 01 |
| EXINI | 11 101 101 · 10 110 100 / ED 09 | – | – | – | – |

#### IN / OUT — Port Input and Output

**Syntax:** `IN[W|L] dst, (port) | OUT[W|L] (port), src`

**Operation:** `IN: A ← (n); r ← (C); rr ← (C) [16/32 bits]`; `OUT: (n) ← A; (C) ← r; (C) ← rr [16/32 bits]`

IN reads the port into the destination; OUT writes the source to the port. Suffix: none = 8 bits, W = 16, L = 32.

**Flags** (C Z P/V S N H): IN A,(n) and OUT: none affected; IN r,(C): Z, P/V (parity), S affected, N and H cleared; W/L forms: none affected

| Syntax | Opcode (binary / hex) | Z80 T | Z80+M1 | R800 T | R800+W |
| --- | --- | --- | --- | --- | --- |
| IN A,(n) | 11 011 011 · ← n → / DB -- | 11 | 12 | 03 | 10 / 09 |
| IN r,(C) | 11 101 101 · 01 r 000 / ED -- | 12 | 14 | 03 | 10 / 09 |
| INW rr, (C) | 11 101 101 · 00 100 111 · 00 rr 001 / ED 27 -- | – | – | – | – |
| INL rr, (C) | 11 101 101 · 00 100 111 · 01 rr 001 / ED 27 -- | – | – | – | – |
| OUT (C),r | 11 101 101 · 01 r 001 / ED -- | 12 | 14 | 03 | 10 / 09 |
| OUT (n),A | 11 010 011 · ← n → / D3 -- | 11 | 12 | 03 | 10 / 09 |
| OUTW (C), rr | 11 101 101 · 00 100 111 · 00 rr 110 / ED 27 -- | – | – | – | – |
| OUTL (C), rr | 11 101 101 · 00 100 111 · 01 rr 110 / ED 27 -- | – | – | – | – |

#### INC — Increment

**Syntax:** `INC[W|L] dst`

**Operation:** `(HL) ← (HL) + 1`; `r ← r + 1`

Adds 1 to the operand. Suffix: none = 8 bits, W = 16, L = 32.

**Flags** (C Z P/V S N H): C unaffected; Z, S, H affected; P/V overflow; N cleared (16-bit INC: no flags affected)

| Syntax | Opcode (binary / hex) | Z80 T | Z80+M1 | R800 T | R800+W |
| --- | --- | --- | --- | --- | --- |
| INC (HL) | 00 110 100 / 34 | 11 | 12 | 04 | 07 |
| INC (IX+d) | 11 011 101 · 00 110 100 · ←d→ / DD 34 -- | 23 | 25 | 07 | 10 |
| INC (IY+d) | 11 111 101 · 00 110 100 · ←d→ / FD 34 -- | 23 | 25 | 07 | 10 |
| INC r | 00 r 100 / -- | 04 | 05 | 01 | 01 |
| INC IX | 11 011 101 · 00 100 011 / DD 23 | 10 | 12 | 02 | 02 |
| INC IY | 11 111 101 · 00 100 011 / FD 23 | 10 | 12 | 02 | 02 |
| INC pp | 00 pp0 011 / -- | 06 | 07 | 01 | 01 |
| INCW rr | 11 101 101 · 00 111 110 · 00 rr 001 / ED 3E -- | – | – | – | – |
| INCL rr \[32 bits\] | 11 101 101 · 00 111 110 · 01 rr 001 / ED 3E -- | – | – | – | – |

#### INI / IND / INIR / INDR / OUTI / OUTD / OTIR / OTDR — Block I/O

**Syntax:** `INI | IND | INIR | INDR | OUTI | OUTD | OTIR | OTDR`

**Operation:** `INI/IND: (HL) ← (C), B ← B-1, HL ← HL ± 1`; `OUTI/OUTD: (C) ← (HL), B ← B-1, HL ← HL ± 1`; `INIR/INDR/OTIR/OTDR: repeat until B = 0`

Transfer one byte between port (C) and memory at (HL), decrement B and increment (I) or decrement (D) HL. The R variants repeat until B = 0.

**Flags** (C Z P/V S N H): C unaffected; Z affected; N set; P/V, S and H undefined

| Syntax | Opcode (binary / hex) | Z80 T | Z80+M1 | R800 T | R800+W |
| --- | --- | --- | --- | --- | --- |
| INI | 11 101 101 · 10 100 010 / ED A2 | 16 | 18 | 04 | 12 / 11 |
| IND | 11 101 101 · 10 101 010 / ED AA | 16 | 18 | 04 | 12 / 11 |
| INIR | 11 101 101 · 10 110 010 / ED B2 | 21 / 16 | 23 / 18 | 04 / 03 | ? / 11 / 12 |
| INDR | 11 101 101 · 10 111 010 / ED BA | 21 / 16 | 23 / 18 | 04 / 03 | ? / 11 / 12 |
| OUTI | 11 101 101 · 10 100 011 / ED A3 | 16 | 18 | 04 | 12 / 11 |
| OUTD | 11 101 101 · 10 101 011 / ED AB | 16 | 18 | 04 | 12 / 11 |
| OTIR | 11 101 101 · 10 110 011 / ED B3 | 21 / 16 | 23 / 18 | 04 / 03 | ? / 11 / 12 |
| OTDR | 11 101 101 · 10 111 011 / ED BB | 21 / 16 | 23 / 18 | 04 / 03 | ? / 11 / 12 |

#### JP — Jump

**Syntax:** `JP[L] [cc,] dst`

**Operation:** `PC ← HL | IX | IY | nn`; `if cc true, PC ← nn`; `JPL: PC ← imm32 | (vv)`

Transfers control to the target address, optionally conditioned on cc. JPL uses 32-bit addresses. JP USER hands control to ordinary user software (P0).

**Flags** (C Z P/V S N H): none affected

| Syntax | Opcode (binary / hex) | Z80 T | Z80+M1 | R800 T | R800+W |
| --- | --- | --- | --- | --- | --- |
| JP (HL) | 11 101 001 / E9 | 04 | 05 | 01 | 03 |
| JP (IX) | 11 011 101 · 11 101 001 / DD E9 | 08 | 10 | 02 | 04 |
| JP (IY) | 11 111 101 · 11 101 001 / FD E9 | 08 | 10 | 02 | 04 |
| JP cc,nn | 11 cc 010 · ← n1 → · ← n0 → / -- -- -- | 10 / 10 | 11 / 11 | 03 / 03 | 03 / 05 |
| JP nn | 11 000 011 · ← n1 → · ← n0 → / C3 -- -- | 10 | 11 | 03 | 05 |
| JP USER, (uu) \[uu = 32 bits\] | 11 101 101 · 00 001 uu / ED -- | – | – | – | – |
| JPL (vv) | 11 101 101 · 00 101 010 · 01 vv 001 / ED 2A -- | – | – | – | – |
| JPL cc, (vv) | 11 101 101 · 00 101 010 · 00 cc vv / ED 2A -- | – | – | – | – |
| JPL cc, imm32 | 11 101 101 · 00 101 010 · 10 cc 001 · imm32 / ED 2A -- … -- | – | – | – | – |
| JPL imm32 | 11 101 101 · 00 101 100 · imm32 / ED 2C -- … -- | – | – | – | – |

#### JR — Jump Relative

**Syntax:** `JR[W] [cc,] e`

**Operation:** `if cc true, PC ← PC + e + 2` (JR: 8 bits; JRW: ee = -32768 \~ +32767)

Relative jump by a signed displacement (8 bits for JR, 16 bits for JRW), optionally conditioned on cc.

**Flags** (C Z P/V S N H): none affected

| Syntax | Opcode (binary / hex) | Z80 T | Z80+M1 | R800 T | R800+W |
| --- | --- | --- | --- | --- | --- |
| JR C,e | 00 111 000 · ← e → / 38 -- | 07 / 12 | 08 / 13 | 02 / 03 | 02 / 03 |
| JR e | 00 011 000 · ← e → / 18 -- | 12 | 13 | 03 | 03 |
| JR NC,e | 00 110 000 · ← e → / 30 -- | 07 / 12 | 08 / 13 | 02 / 03 | 02 / 03 |
| JR NZ,e | 00 100 000 · ← e → / 20 -- | 07 / 12 | 08 / 13 | 02 / 03 | 02 / 03 |
| JR Z,e | 00 101 000 · ← e → / 28 -- | 07 / 12 | 08 / 13 | 02 / 03 | 02 / 03 |
| JRW cc, ee | 11 101 101 · 00 101 010 · 00 cc 001 · ← e1 → · ← e0 → / ED 2A -- -- -- | – | – | – | – |
| JRW ee | 11 101 101 · 00 101 101 · ← e1 → · ← e0 → / ED 2D -- -- | – | – | – | – |

#### LD — Load

**Syntax:** `LD[W|L] dst, src`

**Operation:** `dst ← src`

Copies the source operand (register, immediate, memory or special register) to the destination. Suffix: none = 8 bits, W = 16, L = 32. Flags are not affected, except for LD A,I and LD A,R (S, Z affected; P/V = IFF2; N and H cleared).

**Flags** (C Z P/V S N H): none affected (except LD A,I / LD A,R)

| Syntax | Opcode (binary / hex) | Z80 T | Z80+M1 | R800 T | R800+W |
| --- | --- | --- | --- | --- | --- |
| LD r,r' | 01 r r' / -- | 04 | 05 | 01 | 01 |
| LD r,n | 00 r 110 · ← n → / -- -- | 07 | 08 | 02 | 02 |
| LD u,u' | 11 011 101 · 01 u u' / DD -- | 08 | 10 | 02 | 02 |
| LD v,v' | 11 111 101 · 01 v v' / FD -- | 08 | 10 | 02 | 02 |
| LD u,n | 11 011 101 · 00 u 110 · ← n → / DD -- -- | 11 | 13 | 03 | 03 |
| LD v,n | 11 111 101 · 00 v 110 · ← n → / FD -- -- | 11 | 13 | 03 | 03 |
| LD r,(HL) | 01 r 110 / -- | 07 | 08 | 02 | 04 |
| LD r,(IX+d) | 11 011 101 · 01 r 110 · ← d → / DD -- -- | 19 | 21 | 05 | 07 |
| LD r,(IY+d) | 11 111 101 · 01 r 110 · ← d → / FD -- -- | 19 | 21 | 05 | 07 |
| LD (HL),r | 01 110 r / -- | 07 | 08 | 02 | 04 |
| LD (IX+d),r | 11 011 101 · 01 110 r · ← d → / DD -- -- | 19 | 21 | 05 | 07 |
| LD (IY+d),r | 11 111 101 · 01 110 r · ← d → / FD -- -- | 19 | 21 | 05 | 07 |
| LD (HL),n | 00 110 110 · ← n → / 36 -- | 10 | 11 | 03 | 05 |
| LD (IX+d),n | 11 011 101 · 00 110 110 · ← d → · ← n → / DD 36 -- -- | 19 | 21 | 05 | 07 |
| LD (IY+d),n | 11 111 101 · 00 110 110 · ← d → · ← n → / FD 36 -- -- | 19 | 21 | 05 | 07 |
| LD A,(BC) | 00 001 010 / 0A | 07 | 08 | 02 | 04 |
| LD A,(DE) | 00 011 010 / 1A | 07 | 08 | 02 | 04 |
| LD A,(nn) | 00 111 010 · ← n1 → · ← n0 → / 3A -- -- | 13 | 14 | 04 | 06 |
| LD (BC),A | 00 000 010 / 02 | 07 | 08 | 02 | 04 |
| LD (DE),A | 00 010 010 / 12 | 07 | 08 | 02 | 04 |
| LD (nn),A | 00 110 010 · ← n1 → · ← n0 → / 32 -- -- | 13 | 14 | 04 | 06 |
| LD A,I | 11 101 101 · 01 010 111 / ED 57 | 09 | 11 | 02 | 02 |
| LD A,R | 11 101 101 · 01 011 111 / ED 5F | 09 | 11 | 02 | 02 |
| LD I,A | 11 101 101 · 01 000 111 / ED 47 | 09 | 11 | 02 | 02 |
| LD R,A | 11 101 101 · 01 001 111 / ED 4F | 09 | 11 | 02 | 02 |
| LD (nn),pp | 11 101 101 · 01 pp0 011 · ← n1 → · ← n0 → / ED -- -- -- | 20 | 22 | 06 | 08 |
| LD (nn),HL | 00 100 010 · ← n1 → · ← n0 → / 22 -- -- | 16 | 17 | 05 | 07 |
| LD (nn),IX | 11 011 101 · 00 100 010 · ← n1 → · ← n0 → / DD 22 -- -- | 20 | 22 | 06 | 08 |
| LD (nn),IY | 11 111 101 · 00 100 010 · ← n1 → · ← n0 → / FD 22 -- -- | 20 | 22 | 06 | 08 |
| LD pp,(nn) | 11 101 101 · 01 pp1 011 · ← n1 → · ← n0 → / ED -- -- -- | 20 | 22 | 06 | 08 |
| LD pp,nn | 00 pp0 001 · ← n1 → · ← n0 → / -- -- -- | 10 | 11 | 03 | 03 |
| LD HL,(nn) | 00 101 010 · ← n1 → · ← n0 → / 2A -- -- | 16 | 17 | 05 | 07 |
| LD IX,(nn) | 11 011 101 · 00 101 010 · ← n1 → · ← n0 → / DD 2A -- -- | 20 | 22 | 06 | 08 |
| LD IX,nn | 11 011 101 · 00 100 001 · ← n1 → · ← n0 → / DD 21 -- -- | 14 | 16 | 04 | 04 |
| LD IY,(nn) | 11 111 101 · 00 101 010 · ← n1 → · ← n0 → / FD 2A -- -- | 20 | 22 | 06 | 08 |
| LD IY,nn | 11 111 101 · 00 100 001 · ← n1 → · ← n0 → / FD 21 -- -- | 14 | 16 | 04 | 04 |
| LD SP,HL | 11 111 001 / F9 | 06 | 07 | 01 | 01 |
| LD SP,IX | 11 011 101 · 11 111 001 / DD F9 | 10 | 12 | 02 | 02 |
| LD SP,IY | 11 111 101 · 11 111 001 / FD F9 | 10 | 12 | 02 | 02 |
| LDW (adr32), rr | 11 101 101 · 00 111 011 · 00 rr 001 · adr32 / ED 3B -- -- | – | – | – | – |
| LDW (IX+dd), nn | 11 101 101 · 11 011 101 · 01 rr 001 · dd · nn / ED DD -- | – | – | – | – |
| LDW (IX+dd), rr | 11 101 101 · 11 011 101 · 00 rr 001 · dd / ED DD -- | – | – | – | – |
| LDW (IY+dd), nn | 11 101 101 · 11 111 101 · 01 rr 001 · dd · nn / ED FD -- | – | – | – | – |
| LDW (IY+dd), rr | 11 101 101 · 11 111 101 · 00 rr 001 · dd / ED FD -- | – | – | – | – |
| LDW (rr), rr’ \[rr = 32-bit address; rr’ = 16 bits\] | 11 101 101 · 00 111 011 · 11 rr rr’ / ED 3B -- | – | – | – | – |
| LDW rr, (adr32) | 11 101 101 · 00 111 011 · 10 rr 001 · adr32 / ED 3B -- -- | – | – | – | – |
| LDW rr, (IX+dd) | 11 101 101 · 11 011 101 · 10 rr 001 · dd / ED DD -- | – | – | – | – |
| LDW rr, (IY+dd) | 11 101 101 · 11 111 101 · 10 rr 001 · dd / ED FD -- | – | – | – | – |
| LDW rr, (rr’) \[rr = 16 bits; rr’ = 32-bit address\] | 11 101 101 · 00 111 011 · 00 rr rr’ / ED 3B -- | – | – | – | – |
| LDW rr, nn | 11 101 101 · 00 111 011 · 01 rr 001 · ← n1 → · ← n0 → / ED 3B -- -- -- | – | – | – | – |
| LDW rr, rr’ | 11 101 101 · 00 111 011 · 01 rr rr’ / ED 3B -- | – | – | – | – |
| LDL (adr32), rr | 11 101 101 · 00 111 010 · 00 rr 001 · adr32 / ED 3A -- … -- | – | – | – | – |
| LDL (IX+dd), rr | 11 101 101 · 11 011 101 · 00 rr 001 · dd / ED DD -- | – | – | – | – |
| LDL (IX+dd), imm32 | 11 101 101 · 11 011 101 · 01 rr 001 · dd · imm32 / ED DD -- | – | – | – | – |
| LDL (IY+dd), rr | 11 101 101 · 11 111 101 · 00 rr 001 · dd / ED FD -- | – | – | – | – |
| LDL (IY+dd), imm32 | 11 101 101 · 11 111 101 · 01 rr 001 · dd · imm32 / ED FD -- | – | – | – | – |
| LDL (rr), rr’ \[rr = 32-bit address; rr’ = 32 bits\] | 11 101 101 · 00 111 010 · 11 rr rr’ / ED 3A -- | – | – | – | – |
| LDL rr, (IX+dd) | 11 101 101 · 11 011 101 · 10 rr 001 · dd / ED DD -- | – | – | – | – |
| LDL rr, (IY+dd) | 11 101 101 · 11 111 101 · 10 rr 001 · dd / ED FD -- | – | – | – | – |
| LDL rr, (rr’) \[rr = 32 bits; rr’ = 32-bit address\] | 11 101 101 · 00 111 010 · 00 rr rr’ / ED 3A -- | – | – | – | – |
| LDL rr, imm32 | 11 101 101 · 00 111 010 · 01 rr 001 · imm32 / ED 3A -- … -- | – | – | – | – |
| LDL rr, rr’ | 11 101 101 · 00 111 010 · 01 rr rr’ / ED 3A -- | – | – | – | – |
| LDL rr, (adr32) | 11 101 101 · 00 111 010 · 10 rr 001 · adr32 / ED 3A -- … -- | – | – | – | – |
| LDW / LDL rr, (xy+rr’) \[REV13\] | 11 101 101 · 11 xxx 100 · 0s rr’ rr / ED DC/EC -- (xxx = IY 011 / IX 101; s = W 0 / L 1) | – | – | – | – |
| LDW / LDL (xy+rr’), rr \[REV13\] | 11 101 101 · 11 xxx 100 · 1s rr’ rr / ED DC/EC -- | – | – | – | – |
| LD r, (xy+rr) \[REV13\] | 11 101 101 · 11 xxx 011 · 00 rr r / ED DB/EB -- | – | – | – | – |
| LD (xy+rr), r \[REV13\] | 11 101 101 · 11 xxx 011 · 01 rr r / ED DB/EB -- | – | – | – | – |
| LDW / LDL rr, (PC+dd) \[REV13\] | 11 101 101 · 10 100 111 · 0s 000 rr · dd / ED A7 -- -- -- | – | – | – | – |
| LDW / LDL (PC+dd), rr \[REV13\] | 11 101 101 · 10 100 111 · 1s 000 rr · dd / ED A7 -- -- -- | – | – | – | – |
| LD r, (PC+dd) \[REV13\] | 11 101 101 · 10 100 111 · 00 001 r · dd / ED A7 -- -- -- | – | – | – | – |
| LD (PC+dd), r \[REV13\] | 11 101 101 · 10 100 111 · 01 001 r · dd / ED A7 -- -- -- | – | – | – | – |
| LDAL rr, (PC+dd) \[REV13\] | 11 101 101 · 10 100 111 · 00 010 rr · dd / ED A7 -- -- -- | – | – | – | – |
| LDW / LDL rr, (SP+dd) \[REV14f\] | 11 101 101 · 10 100 111 · 0s 011 rr · dd / ED A7 -- -- -- | – | – | – | – |
| LDW / LDL (SP+dd), rr \[REV14f\] | 11 101 101 · 10 100 111 · 1s 011 rr · dd / ED A7 -- -- -- | – | – | – | – |
| LD r, (SP+dd) / LD (SP+dd), r \[REV14f\] | 11 101 101 · 10 100 111 · 0k 100 r · dd / ED A7 -- -- -- (k 0 load, 1 store) | – | – | – | – |
| LDAL rr, (SP+dd) \[REV14f\] | 11 101 101 · 10 100 111 · 00 101 rr · dd / ED A7 -- -- -- | – | – | – | – |
| LDW / LDL rr, (SP+rr’) and (SP+rr’), rr \[REV14f\] | 11 101 101 · 11 001 100 · kk rr’ rr / ED CC -- (kk: ld W, ld L, st W, st L) | – | – | – | – |
| LDW / LDL rr, (PC+rr’) and (PC+rr’), rr \[REV14f\] | 11 101 101 · 11 001 101 · kk rr’ rr / ED CD -- | – | – | – | – |
| LD r, (SP+rr) / LD (SP+rr), r; LDAL rr, (SP+rr’[*4]) \[REV14f\] | 11 101 101 · 11 010 011 · kk rr’ r / ED D3 -- (kk: LD r ld, st, LDAL, LDAL *4) | – | – | – | – |
| LD r, (PC+rr) / LD (PC+rr), r; LDAL rr, (PC+rr’[*4]) \[REV14f\] | 11 101 101 · 11 111 011 · kk rr’ r / ED FB -- | – | – | – | – |

**REV14f addressing.** `(SP+dd)`: address = SP + dd (signed 16 bits; `(SP)` = `(SP+0)`), one micro-operation as `(PC+dd)`. `(SP+rr)`: SP + rr, as `(IX+rr)` (2 micro-operations). `(PC+rr)`: address of the next instruction + rr, one micro-operation more than `(IX+rr)` (the PC is read only on port A). No bank prefix with `(SP+rr)` / `(PC+rr)`.

**REV13 addressing.** `(xy+rr)`: address = IX or IY + rr (any of BC, DE, IY, HL, IX, AX), 32 bits, no displacement; no bank prefix. `(PC+dd)`: address = the address of the NEXT instruction + dd (signed 16 bits), as for JR; the assembler takes `(PC+dd)` literally, so a label is written `(PC+label-($+6))` (REV15; `($+5)` before). `LDAL rr,(PC+dd)` loads that address itself (position-independent code). The 8-bit forms take the Z80 register r (B C D E H L A).

#### LDI / LDD / LDIR / LDDR — Block Load

**Syntax:** `LDI | LDD | LDIR | LDDR`

**Operation:** `(DE) ← (HL), DE ← DE ± 1, HL ← HL ± 1, BC ← BC-1`; `LDIR/LDDR: repeat until BC = 0`

Copies (HL) to (DE), decrements BC and increments (LDI/LDIR) or decrements (LDD/LDDR) HL and DE. The R variants repeat until BC = 0.

**Flags** (C Z P/V S N H): P/V = (BC ≠ 0) for LDI/LDD and 0 for LDIR/LDDR; N and H cleared; C, Z, S unaffected

| Syntax | Opcode (binary / hex) | Z80 T | Z80+M1 | R800 T | R800+W |
| --- | --- | --- | --- | --- | --- |
| LDI | 11 101 101 · 10 100 000 / ED A0 | 16 | 18 | 04 | 07 |
| LDD | 11 101 101 · 10 101 000 / ED A8 | 16 | 18 | 04 | 07 |
| LDIR | 11 101 101 · 10 110 000 / ED B0 | 21 / 16 | 23 / 18 | 04 / 04 | ? / 07 |
| LDDR | 11 101 101 · 10 111 000 / ED B8 | 21 / 16 | 23 / 18 | 04 / 04 | ? / 07 |

#### MLTS — Signed Multiply

**Syntax:** `MLTS[B|W|L] ...`

**Operation:** `AX ← A * r [r = 8 bits]`; `DE:HL ← HL * rr` (W, 32-bit product); `DE:AX ← AX * rr` (L, 64-bit product)

Signed multiplication; the product has twice the width of the operands.

**Flags** (C Z P/V S N H): Z = product zero; C = the high half is significant (differs from the sign extension of the low half); S = sign of the product; P/V = C; H and N unchanged; bits 5 and 3 = 0

| Syntax | Opcode (binary / hex) |
| --- | --- |
| MLTSB r | 11 101 101 · 00 111 111 · 00 001 r / ED 3F -- |
| MLTSW HL,rr | 11 101 101 · 00 111 111 · 01 001 rr / ED 3F -- |
| MLTSL LAX, rr (or LDE:LAX, rr) \[32 bits\] | 11 101 101 · 00 111 111 · 10 001 rr / ED 3F -- |

#### MLTU — Unsigned Multiply

**Syntax:** `MLTU[B|W|L] ...`

**Operation:** `HL ← A * r [r = 8 bits]`; `DE:HL ← HL * BC | SP | rr` (W, 32-bit product); `DE:AX ← AX * rr` (L, 64-bit product)

Unsigned multiplication; the product has twice the width of the operands. MLTUB is inherited from the R800 (registers defined in the second byte).

**Flags** (C Z P/V S N H): Z = product zero; C = the high half is nonzero (as MULUB/MULUW on the R800); S = P/V = 0; H and N unchanged; bits 5 and 3 = 0

| Syntax | Opcode (binary / hex) | Z80 T | Z80+M1 | R800 T | R800+W |
| --- | --- | --- | --- | --- | --- |
| MLTUB r | 11 101 101 · 11 r 001 / ED -- | – | – | 14 | 14 |
| MLTUW HL, BC | 11 101 101 · 11 000 011 / ED C3 | – | – | – | – |
| MLTUW HL, rr | 11 101 101 · 00 111 110 · 01 001 rr / ED 3E -- | – | – | – | – |
| MLTUW HL, SP | 11 101 101 · 11 110 011 / ED F3 | – | – | – | – |
| MLTUL LAX, rr (or LDE:LAX, rr) \[32 bits\] | 11 101 101 · 00 111 110 · 10 001 rr / ED 3E -- | – | – | – | – |

#### OR — Logical OR

**Syntax:** `OR dst, src` (8-bit, Z80) | `OR[W|L] d, a, b` (REV13: d := a ∨ b; `OR[W|L] d, b` = `OR[W|L] d, d, b`)

**Operation:** `A ← A ∨ r`; `A ← A ∨ (HL)`; `A ← A ∨ n`

Bitwise OR of the source and the destination. Suffix: none = 8 bits, W = 16, L = 32.

**Flags** (C Z P/V S N H): C, N, H cleared; Z, S affected; P/V parity

| Syntax | Opcode (binary / hex) | Z80 T | Z80+M1 | R800 T | R800+W |
| --- | --- | --- | --- | --- | --- |
| OR r | 10 110 r / -- | 04 | 05 | 01 | 01 |
| OR p | 11 011 101 · 10 110 p / DD -- | 08 | 10 | 02 | 02 |
| OR q | 11 111 101 · 10 110 p / FD -- | 08 | 10 | 02 | 02 |
| OR (HL) | 10 110 110 / B6 | 07 | 08 | 02 | 04 |
| OR (IX+d) | 11 011 101 · 10 110 110 · ← d → / DD B6 -- | 19 | 21 | 05 | 07 |
| OR (IY+d) | 11 111 101 · 10 110 110 · ← d → / FD B6 -- | 19 | 21 | 05 | 07 |
| OR n | 11 110 110 · ← n → / F6 -- | 07 | 08 | 02 | 02 |
| ORW d, a, b | 11 101 101 · 11 bbb 110 · 10 ddd aaa / ED C6+ -- | – | – | – | – |
| ORL d, a, b | 11 101 101 · 11 bbb 110 · 11 ddd aaa / ED C6+ -- | – | – | – | – |

#### POP — Pop from Stack

**Syntax:** `POP[L] rr`

**Operation:** `IXh ← (SP+1), IXl ← (SP), SP ← SP + 2`; `qqH ← (SP+1), qqL ← (SP), SP ← SP + 2`; `rrl ← (SP+3) … rrh ← (SP)`

Loads the register from the top of the stack and increments SP by 2 (POP) or 4 (POPL).

**Flags** (C Z P/V S N H): none affected

| Syntax | Opcode (binary / hex) | Z80 T | Z80+M1 | R800 T | R800+W |
| --- | --- | --- | --- | --- | --- |
| POP IX | 11 011 101 · 11 100 001 / DD E1 | 14 | 16 | 04 | 06 |
| POP IY | 11 111 101 · 11 100 001 / FD E1 | 14 | 16 | 04 | 06 |
| POP qq | 11 qq0 001 / -- | 10 | 11 | 03 | 05 |
| POPL rr | 11 101 101 · 00 111 000 · 00 001 rr / ED 38 -- | – | – | – | – |

#### PUSH — Push onto Stack

**Syntax:** `PUSH[L] rr`

**Operation:** `(SP-2) ← qqL, (SP-1) ← qqH, SP ← SP – 2`; `(SP+3) ← rrl … (SP) ← rrh`

Decrements SP by 2 (PUSH) or 4 (PUSHL) and stores the register at the new top of the stack.

**Flags** (C Z P/V S N H): none affected

| Syntax | Opcode (binary / hex) | Z80 T | Z80+M1 | R800 T | R800+W |
| --- | --- | --- | --- | --- | --- |
| PUSH IX | 11 011 101 · 11 100 101 / DD E5 | 15 | 17 | 05 | 07 |
| PUSH IY | 11 111 101 · 11 100 101 / FD E5 | 15 | 17 | 05 | 07 |
| PUSH qq | 11 qq0 101 / -- | 11 | 12 | 04 | 06 |
| PUSHL rr | 11 101 101 · 00 111 000 · 10 001 rr / ED 38 -- | – | – | – | – |

#### RET / RETI / RETN / RST — Returns and Restart

**Syntax:** `RET[L] [cc] | RETI | RETN | RST p`

**Operation:** `RET: PCH ← (SP+1), PCL ← (SP)`; `RETL: PC ← (SP), SP ← SP + 4`; `RST: push PC; PC ← t*8`

RET pops the return address from the stack (optionally conditioned on cc); RETI and RETN return from a maskable and a non-maskable interrupt (RETN restores IFF1 from IFF2); RST pushes PC and jumps to the fixed vector p.

**Flags** (C Z P/V S N H): none affected

| Syntax | Opcode (binary / hex) | Z80 T | Z80+M1 | R800 T | R800+W |
| --- | --- | --- | --- | --- | --- |
| RET | 11 001 001 / C9 | 10 | 11 | 03 | 05 |
| RET cc | 11 cc 000 / -- | 05 / 11 | 06 / 12 | 01 / 03 | 01 / 05 |
| RETL cc | 11 101 101 · 00 000 011 · 01 cc 000 / ED 03 -- | – | – | – | – |
| RETL | 11 101 101 · 00 000 100 / ED 04 | – | – | – | – |
| RETI | 11 101 101 · 01 001 101 / ED 4D | 14 | 16 | 05 | 07 |
| RETN | 11 101 101 · 01 000 101 / ED 45 | 14 | 16 | 05 | 07 |
| RST p | 11 t 111 / -- | 11 | 12 | 04 | 06 / 07 |

#### RL — Rotate Left through Carry

**Syntax:** `RL dst`

**Operation:** `CY ← r[7]; r ← (r << 1) | previous CY`

Rotates the operand left through the carry flag (9-bit rotation).

**Flags** (C Z P/V S N H): C, Z, S affected; P/V parity; N cleared; H cleared

| Syntax | Opcode (binary / hex) | Z80 T | Z80+M1 | R800 T | R800+W |
| --- | --- | --- | --- | --- | --- |
| RL r | 11 001 011 · 00 010 r / CB -- | 08 | 10 | 02 | 02 |
| RL (HL) | 11 001 011 · 00 010 110 / CB 16 | 15 | 17 | 05 | 08 |
| RL (IX+d) | 11 011 101 · 11 001 011 · ← d → · 00 010 110 / DD CB -- 16 | 23 | 25 | 07 | 10 |
| RL (IY+d) | 11 111 101 · 11 001 011 · ← d → · 00 010 110 / FD CB -- 16 | 23 | 25 | 07 | 10 |

#### RLC — Rotate Left Circular

**Syntax:** `RLC[W|L] dst`

**Operation:** `CY ← r[7]; r ← (r << 1) | r[7]` (MSB of the operand)

Rotates the operand left; the most significant bit goes to both the carry and bit 0.

**Flags** (C Z P/V S N H): C, Z, S affected; P/V parity (8 bits); N cleared; H cleared

| Syntax | Opcode (binary / hex) | Z80 T | Z80+M1 | R800 T | R800+W |
| --- | --- | --- | --- | --- | --- |
| RLC r | 11 001 011 · 00 000 r / CB -- | 08 | 10 | 02 | 02 |
| RLC (HL) | 11 001 011 · 00 000 110 / CB 06 | 15 | 17 | 05 | 08 |
| RLC (IX+d) | 11 011 101 · 11 001 011 · ← d → · 00 000 110 / DD CB -- 06 | 23 | 25 | 07 | 10 |
| RLC (IY+d) | 11 111 101 · 11 001 011 · ← d → · 00 000 110 / FD CB -- 06 | 23 | 25 | 07 | 10 |
| RLCW rr \[16 bits\] | 11 101 101 · 00 000 110 · 01 rr 110 / ED 06 -- | – | – | – | – |
| RLCL rr \[32 bits\] | 11 101 101 · 00 000 110 · 10 rr 110 / ED 06 -- | – | – | – | – |

#### RLCA / RLA / RRCA / RRA — Accumulator Rotates

**Syntax:** `RLCA | RLA | RRCA | RRA`

**Operation:** `RLCA: CY ← A[7], A ← A<<1 | A[7]`; `RLA: A ← A<<1 | CY, CY ← A[7]`; `RRCA: CY ← A[0], A ← A>>1 | A[0]<<7`; `RRA: A ← A>>1 | CY<<7, CY ← A[0]`

Rotate the accumulator left/right, either circularly (RLCA/RRCA) or through the carry (RLA/RRA).

**Flags** (C Z P/V S N H): C affected; Z, P/V, S unaffected; N cleared; H cleared

| Syntax | Opcode (binary / hex) | Z80 T | Z80+M1 | R800 T | R800+W |
| --- | --- | --- | --- | --- | --- |
| RLCA | 00 000 111 / 07 | 04 | 05 | 01 | 01 |
| RLA | 00 010 111 / 17 | 04 | 05 | 01 | 01 |
| RRCA | 00 001 111 / 0F | 04 | 05 | 01 | 01 |
| RRA | 00 011 111 / 1F | 04 | 05 | 01 | 01 |

#### RLD / RRD — Rotate BCD Digit

**Syntax:** `RLD | RRD`

**Operation:** `RLD: the nibbles of A[3:0] and (HL) rotate left`; `RRD: they rotate right`

Rotate the BCD digits of A and (HL) by one nibble to the left (RLD) or right (RRD).

**Flags** (C Z P/V S N H): C unaffected; Z, S affected; P/V parity; N cleared; H cleared

| Syntax | Opcode (binary / hex) | Z80 T | Z80+M1 | R800 T | R800+W |
| --- | --- | --- | --- | --- | --- |
| RLD | 11 101 101 · 01 101 111 / ED 6F | 18 | 20 | 05 | 08 |
| RRD | 11 101 101 · 01 100 111 / ED 67 | 18 | 20 | 05 | 08 |

#### RR — Rotate Right through Carry

**Syntax:** `RR dst`

**Operation:** `CY ← r[0]; r ← (r >> 1) | (previous CY << MSB)`

Rotates the operand right through the carry flag (9-bit rotation).

**Flags** (C Z P/V S N H): C, Z, S affected; P/V parity; N cleared; H cleared

| Syntax | Opcode (binary / hex) | Z80 T | Z80+M1 | R800 T | R800+W |
| --- | --- | --- | --- | --- | --- |
| RR r | 11 001 011 · 00 011 r / CB -- | 08 | 10 | 02 | 02 |
| RR (HL) | 11 001 011 · 00 011 110 / CB 1E | 15 | 17 | 05 | 08 |
| RR (IX+d) | 11 011 101 · 11 001 011 · ← d → · 00 011 110 / DD CB -- 1E | 23 | 25 | 07 | 10 |
| RR (IY+d) | 11 111 101 · 11 001 011 · ← d → · 00 011 110 / FD CB -- 1E | 23 | 25 | 07 | 10 |

#### RRC — Rotate Right Circular

**Syntax:** `RRC[W|L] dst`

**Operation:** `CY ← r[0]; r ← (r >> 1) | (r[0] << MSB)`

Rotates the operand right; bit 0 goes to both the carry and the most significant bit.

**Flags** (C Z P/V S N H): C, Z, S affected; P/V parity (8 bits); N cleared; H cleared

| Syntax | Opcode (binary / hex) | Z80 T | Z80+M1 | R800 T | R800+W |
| --- | --- | --- | --- | --- | --- |
| RRC r | 11 001 011 · 00 001 r / CB -- | 08 | 10 | 02 | 02 |
| RRC (HL) | 11 001 011 · 00 001 110 / CB 0E | 15 | 17 | 05 | 08 |
| RRC (IX+d) | 11 011 101 · 11 001 011 · ← d → · 00 001 110 / DD CB -- 0E | 23 | 25 | 07 | 10 |
| RRC (IY+d) | 11 111 101 · 11 001 011 · ← d → · 00 001 110 / FD CB -- 0E | 23 | 25 | 07 | 10 |
| RRCW rr \[16 bits\] | 11 101 101 · 00 000 111 · 01 rr 110 / ED 07 -- | – | – | – | – |
| RRCL rr \[32 bits\] | 11 101 101 · 00 000 111 · 10 rr 110 / ED 07 -- | – | – | – | – |

#### SAR / SHL / SHR — Multi-bit Shifts

**Syntax:** `SAR[B|W|L] ... | SHL[B|W|L] ... | SHR[B|W|L] ...`

**Operation:** `SAR: CY ← last bit shifted out; operand ← operand >> n (sign replicated)`; `SHL: CY ← last bit shifted out; operand ← operand << n`; `SHR: CY ← last bit shifted out; operand ← operand >> n (zeros enter on the left)`

Shifts on 8, 16 and 32-bit operands: SAR arithmetic right, SHL logical left, SHR logical right.

**Flags** (C Z P/V S N H): C, Z, P/V, S affected; N and H cleared

| Syntax | Opcode (binary / hex) |
| --- | --- |
| SARB s \[s = 8 bits\] | 11 101 101 · 00 101 001 · 00 110 s / ED 29 -- |
| SARW rr \[16 bits\] | 11 101 101 · 00 101 001 · 01 110 rr / ED 29 -- |
| SARL rr \[32 bits\] | 11 101 101 · 00 101 001 · 10 110 rr / ED 29 -- |
| SLAW rr \[16 bits\] | 11 101 101 · 00 101 001 · 01 rr 110 / ED 29 -- |
| SLAL rr \[32 bits\] | 11 101 101 · 00 101 001 · 10 rr 110 / ED 29 -- |
| SRLW rr \[16 bits\] | 11 101 101 · 00 101 000 · 01 rr 110 / ED 28 -- |
| SRLL rr \[32 bits\] | 11 101 101 · 00 101 000 · 10 rr 110 / ED 28 -- |

#### SBC — Subtract with Carry

**Syntax:** `SBC dst, src`

**Operation:** `A ← A - (HL) - CY`; `A ← A - n - CY`

Subtracts the source operand and the carry flag from the destination.

**Flags** (C Z P/V S N H): C, Z, S affected; P/V overflow; N set; H as on the Z80: in SBC HL,pp, from the borrow at bit 12; in the others, from bit 3 to bit 4

| Syntax | Opcode (binary / hex) | Z80 T | Z80+M1 | R800 T | R800+W |
| --- | --- | --- | --- | --- | --- |
| SBC (HL) | 10 011 110 / 9E | 07 | 08 | 02 | 04 |
| SBC (IX+d) | 11 011 101 · 10 011 110 · ←d→ / DD 9E -- | 19 | 21 | 05 | 07 |
| SBC (IY+d) | 11 111 101 · 10 011 110 · ←d→ / FD 9E -- | 19 | 21 | 05 | 07 |
| SBC n | 11 011 110 · ←n→ / DE -- | 07 | 08 | 02 | 02 |
| SBC p | 11 011 101 · 10 011 r / DD -- | 08 | 10 | 02 | 02 |
| SBC q | 11 111 101 · 10 011 r / FD -- | 08 | 10 | 02 | 02 |
| SBC r | 10 011 r / -- | 04 | 05 | 01 | 01 |
| SBC HL,pp | 11 101 101 · 01 pp0 010 / ED -- | 15 | 17 | 02 | 02 |

#### SLA — Shift Left Arithmetic

**Syntax:** `SLA dst`

**Operation:** `CY ← r[7]; r ← r << 1; r[0] ← 0`

Shifts the operand left; bit 7 goes to the carry and bit 0 is cleared.

**Flags** (C Z P/V S N H): C, Z, S affected; P/V parity; N and H cleared

| Syntax | Opcode (binary / hex) | Z80 T | Z80+M1 | R800 T | R800+W |
| --- | --- | --- | --- | --- | --- |
| SLA r | 11 001 011 · 00 100 r / CB -- | 08 | 10 | 02 | 02 |
| SLA (HL) | 11 001 011 · 00 100 110 / CB 26 | 15 | 17 | 05 | 08 |
| SLA (IX+d) | 11 011 101 · 11 001 011 · ← d → · 00 100 110 / DD CB -- 26 | 23 | 25 | 07 | 10 |
| SLA (IY+d) | 11 111 101 · 11 001 011 · ← d → · 00 100 110 / FD CB -- 26 | 23 | 25 | 07 | 10 |

#### SRA — Shift Right Arithmetic

**Syntax:** `SRA dst`

**Operation:** `CY ← r[0]; r ← r >> 1 (sign bit kept)`

Shifts the operand right keeping the sign bit; bit 0 goes to the carry.

**Flags** (C Z P/V S N H): C, Z, S affected; P/V parity; N and H cleared

| Syntax | Opcode (binary / hex) | Z80 T | Z80+M1 | R800 T | R800+W |
| --- | --- | --- | --- | --- | --- |
| SRA r | 11 001 011 · 00 101 r / CB -- | 08 | 10 | 02 | 02 |
| SRA (HL) | 11 001 011 · 00 101 110 / CB 2E | 15 | 17 | 05 | 08 |
| SRA (IX+d) | 11 011 101 · 11 001 011 · ← d → · 00 101 110 / DD CB -- 2E | 23 | 25 | 07 | 10 |
| SRA (IY+d) | 11 111 101 · 11 001 011 · ← d → · 00 101 110 / FD CB -- 2E | 23 | 25 | 07 | 10 |

#### SRL — Shift Right Logical

**Syntax:** `SRL dst`

**Operation:** `CY ← r[0]; r ← r >> 1; r[7] ← 0`

Shifts the operand right; bit 7 is cleared and bit 0 goes to the carry.

**Flags** (C Z P/V S N H): C, Z, S affected; P/V parity; N and H cleared

| Syntax | Opcode (binary / hex) | Z80 T | Z80+M1 | R800 T | R800+W |
| --- | --- | --- | --- | --- | --- |
| SRL r | 11 001 011 · 00 111 r / CB -- | 08 | 10 | 02 | 02 |
| SRL (HL) | 11 001 011 · 00 111 110 / CB 3E | 15 | 17 | 05 | 08 |
| SRL (IX+d) | 11 011 101 · 11 001 011 · ← d → · 00 111 110 / DD CB -- 3E | 23 | 25 | 07 | 10 |
| SRL (IY+d) | 11 111 101 · 11 001 011 · ← d → · 00 111 110 / FD CB -- 3E | 23 | 25 | 07 | 10 |

#### SUB — Subtract

**Syntax:** `SUB dst, src` (8-bit, Z80) | `SUB[W|L] d, a, b` (REV13: d := a − b; `SUB[W|L] d, b` = `SUB[W|L] d, d, b`)

**Operation:** `A ← A – (HL)`; `A ← A – n`

Subtracts the source operand from the destination and stores the result in the destination. Suffix: none = 8 bits, W = 16, L = 32.

**Flags** (C Z P/V S N H): C, Z, S, H affected; P/V overflow; N set

| Syntax | Opcode (binary / hex) | Z80 T | Z80+M1 | R800 T | R800+W |
| --- | --- | --- | --- | --- | --- |
| SUB (HL) | 10 010 110 / 96 | 07 | 08 | 02 | 04 |
| SUB (IX+d) | 11 011 101 · 10 010 110 · ←d→ / DD 96 -- | 19 | 21 | 05 | 07 |
| SUB (IY+d) | 11 111 101 · 10 010 110 · ←d→ / FD 96 -- | 19 | 21 | 05 | 07 |
| SUB n | 11 010 110 · ←n→ / D6 -- | 07 | 08 | 02 | 02 |
| SUB p | 11 011 101 · 10 010 r / DD -- | 08 | 10 | 02 | 02 |
| SUB q | 11 111 101 · 10 010 r / FD -- | 08 | 10 | 02 | 02 |
| SUB r | 10 010 r / -- | 04 | 05 | 01 | 01 |
| SUBW d, a, b | 11 101 101 · 11 bbb 000 · 10 ddd aaa / ED C0+ -- | – | – | – | – |
| SUBL d, a, b \[32 bits\] | 11 101 101 · 11 bbb 000 · 11 ddd aaa / ED C0+ -- | – | – | – | – |

#### SBCL — Subtract with Carry (32 bits)

**Syntax:** `SBCL d, a, b` (REV14e name, was SUBCL; REV13: d := a − b − CY; `SBCL d, b` = `SBCL d, d, b`; the 16-bit form was removed in REV14)

**Operation:** `rr ← rr - rr’ – CY`

Subtracts the source operand and the carry flag from the destination for 16 and 32-bit operands.

**Flags** (C Z P/V S N H): all affected; N set

| Syntax | Opcode (binary / hex) |
| --- | --- |
| SBCL d, a, b \[32 bits\] | 11 101 101 · 11 bbb 010 · 11 ddd aaa / ED C2+ -- |

#### XOR — Logical Exclusive OR

**Syntax:** `XOR dst, src` (8-bit, Z80) | `XOR[W|L] d, a, b` (REV13: d := a ⊕ b; `XOR[W|L] d, b` = `XOR[W|L] d, d, b`)

**Operation:** `A ← A ⊕ r`; `A ← A ⊕ (HL)`; `A ← A ⊕ n`

Bitwise exclusive OR of the source and the destination. Suffix: none = 8 bits, W = 16, L = 32.

**Flags** (C Z P/V S N H): C, N, H cleared; Z, S affected; P/V parity

| Syntax | Opcode (binary / hex) | Z80 T | Z80+M1 | R800 T | R800+W |
| --- | --- | --- | --- | --- | --- |
| XOR r | 10 101 r / -- | 04 | 05 | 01 | 01 |
| XOR p | 11 011 101 · 10 101 p / DD -- | 08 | 10 | 02 | 02 |
| XOR q | 11 111 101 · 10 101 p / FD -- | 08 | 10 | 02 | 02 |
| XOR (HL) | 10 101 110 / AE | 07 | 08 | 02 | 04 |
| XOR (IX+d) | 11 011 101 · 10 101 110 · ← d → / DD AE -- | 19 | 21 | 05 | 07 |
| XOR (IY+d) | 11 111 101 · 10 101 110 · ← d → / FD AE -- | 19 | 21 | 05 | 07 |
| XOR n | 11 101 110 · ← n → / EE -- | 07 | 08 | 02 | 02 |
| XORW d, a, b | 11 101 101 · 11 bbb 111 · 00 ddd aaa / ED C7+ -- | – | – | – | – |
| XORL d, a, b | 11 101 101 · 11 bbb 111 · 01 ddd aaa / ED C7+ -- | – | – | – | – |

#### System Instructions — FENCE, ISYNC, SVCTX, LDCTX, LDCR, STCR, PGINV, FLUSH, PROT, RESET, SCALL, SYSRT, JP USER, STDBY

**Syntax:** `FENCE | ISYNC | SVCTX (uu) | LDCTX (uu) | LDCR kk, rr | STCR rr, kk | PGINV (uu) | FLUSH | PROT 0/1 | RESET | SCALL n | SYSRT | JP USER, (uu) | STDBY`

**Operation:**

| Instruction | Operation | Privileged |
| --- | --- | --- |
| FENCE, ISYNC | memory barrier and instruction synchronization; NOP in the R8032 (single in-order core; see chapter 2) | no |
| SVCTX (uu) | stores the 64-byte context block at (uu): AX, BC, DE, HL, IX, IY, SP, F, R0 to R7, 4 bytes each (section 15.8) | no |
| LDCTX (uu) | loads the 64-byte context block from (uu); execution continues with the next instruction | no |
| LDCR kk, rr | CR\[kk\] ← rr | yes |
| STCR rr, kk | rr ← CR\[kk\] | yes |
| PGINV (uu) | flushes the TLB entry of the virtual address in uu (as a write to CR16) | yes |
| FLUSH | flushes the whole TLB (CR17 ← 1) and the pipeline | yes |
| PROT 0 / PROT 1 | CR14 bit 0 ← 0 / 1 (MMU off / on); the other CR14 bits are kept | yes |
| RESET | CR14 ← 0 (MMU and TE off), CR18 ← 0 (supervisor), CR10 ← 0 (interrupts off), PC ← 0. Registers, the other CRs, I, the interrupt mode and EXX are not changed. | yes |
| SCALL n | exception of cause 5: CR12 ← n, CR13 ← address of the next instruction, supervisor mode, PC ← CR09 (chapter 9) | no |
| SYSRT | mode ← PU (CR18 ← CR18 >> 1), IFF1 ← IFF2, PC ← CR13 | yes |
| JP USER, (uu) | mode ← user, PC ← uu (uu = BC, DE, HL or AX) | yes |
| STDBY | waits for an interrupt, repeating itself like HALT | yes |

`uu` is BC, DE, HL or AX (32 bits), coded as in chapter 4: in SVCTX/LDCTX the third byte is 08h + rr (store) or 48h + rr (load), with rr = 0 BC, 2 DE, 4 HL, 7 AX.

**Flags** (C Z P/V S N H): not affected, except LDCTX, which loads F from the block.

| Syntax | Opcode (binary / hex) |
| --- | --- |
| FENCE | 11 101 101 · 10 100 101 / ED A5 |
| ISYNC | 11 101 101 · 10 100 110 / ED A6 |
| SVCTX (uu) | 11 101 101 · 10 101 110 · 00 001 uu / ED AE 08+uu |
| LDCTX (uu) | 11 101 101 · 10 101 110 · 01 001 uu / ED AE 48+uu |
| LDCR kk, rr \[rr = 32 bits; kk = 0\~31\] | 11 101 101 · 00 100 000 · kk kkk rr / ED 20 -- |
| STCR rr, kk \[rr = 32 bits; kk = 0\~31\] | 11 101 101 · 00 100 001 · kk kkk rr / ED 21 -- |
| PGINV (uu) | 11 101 101 · 11 uu 100 / ED -- |
| FLUSH | 11 101 101 · 10 010 100 / ED 94 |
| PROT 0 / PROT 1 | 11 101 101 · 00 000 00x / ED 00, ED 01 |
| RESET | 11 101 101 · 00 100 101 / ED 25 |
| SCALL n \[n = 0\~255\] | 11 101 101 · 00 100 010 · ← n → / ED 22 -- |
| SYSRT | 11 101 101 · 10 100 100 / ED A4 |
| JP USER, (uu) | 11 101 101 · 10 110 1uu / ED B4 (BC), B5 (DE), B6 (HL), B7 (AX) |
| STDBY | 11 101 101 · 00 100 100 / ED 24 |


### A.1 REV14 instructions

REV14b removed the bit unit: SHL/SHR/SAR/ROL/ROR by n or by a register, CLZL, POPCL, BSWAP, BFEXT/BFEXS/BFINS, LDSB/LDSW and SEXB/SEXW no longer exist. `ZEXB/ZEXW d,a` remain (aliases of ANDL d,a,0FFh / 0FFFFh).

`d`, `a`, `b` are any of BC, DE, IY, HL, IX, AX (b3[5:3], b3[2:0] and, for MACx, the second byte). Flags: "BU" = S, Z, X, Y and P (parity of the low byte) of the result, H = N = 0, C as noted; "—" = flags unchanged.

| Syntax | Operation | Flags | Clocks (native) |
| --- | --- | --- | --- |
| `ADDW/ADDL d,a,nn`, `ANDW/ANDL`, `ORW/ORL`, `XORW/XORL d,a,nn` | d := a op nn (L: ADD sign-extends nn, logic zero-extends it; `op d,nn` = `op d,d,nn`) | as the register form | 2.2 |
| `CPW/CPE a,nn` | flags of a − nn (L: nn sign-extended) | as CMPW / CMPL | 2.2 |
| `LDAL d,a,dd` | d := a + dd (sign-extended), flags unchanged | — | 2.2 |
| `MLTL d,a,nn` | d := low 32 bits of a × nn (sign-extended) | S, Z; C = PV = 0 | 4.8 |
| `MLTACW/MLTACL d,a,b` | d := d + low half of a × b | as ADDW / ADDL | 5.7 |
| `LDZB/LDZW d,(a)` | d := byte / word at (a), zero extended to 32 bits | — | 2.1 |
| `CLDL cc,d,a` | if cc (NZ Z NC C PO PE P M): d := a | — | 2.1 |
| `CALLR nn` | push the 4-byte return address; PC := next instruction + nn (signed 16 bits) | — | as CALLL |
| `DJNZL r,nn` | r := r − 1 (32 bits); if r ≠ 0, PC := next instruction + nn | — | as DJNZW |
| `LDIRL` | repeat (DE) := (HL) (32 bits), HL += 4, DE += 4, BC −= 1 (32-bit count of words) until BC = 0 | H = N = 0, PV = BC ≠ 0 (0 at the end) | 2.3 per byte |
| `FILLL` | repeat (DE) := AX, DE += 4, BC −= 1 until BC = 0 | as LDIRL | 1.3 per byte |
| `PUSHM f,l` / `POPM f,l` | push / pop the registers f..l in the order AX BC DE HL IX IY (POPM restores what PUSHM saved); SP changes only after the last access, so a fault restarts the instruction | — | ~1 per register (PUSHM), ~2 (POPM) |
| `LDW d,(IX+rr*2)`, `LDW (IX+rr*2),d`, `LDL d,(IX+rr*4)`, `LDL (IX+rr*4),d` (also IY) | address = xy + rr × 2 / × 4 | — | 3.9 |
| `LDAL d,(xy+rr)` / `LDAL d,(xy+rr*4)` | d := xy + rr / xy + rr × 4 | — | 2.1 / 4 |
| `EXADDL d,(a)` | atomically: t := (a); (a) := t + d; d := t | of the 32-bit add | ~5 |
| `ICINV (rr)` / `DCINV (rr)` | invalidate the I-cache / D-cache line that holds address rr (the line of that set whatever its tag; ICINV waits for the stores before it to reach the SDRAM and refetches) | — | pipeline drain |
| `LDCYC d` | d := free-running clock counter (the timer of CR8) | — | 2.1 |

**Word-mode LDIR (native mode).** From the second iteration, when BC ≥ 4, HL and DE are multiples of 4 and DE − HL is not 1\~3, an iteration moves 4 bytes and steps HL, DE and BC by 4. The result, the flags and the interrupt points are those of the byte-by-byte copy; the Z80 and R800 modes never use it.

## Appendix C — Extension forms

The complete list of the 140 R8032 integer and system extension forms (encoding, length, instruction id) and of the 93 reserved ids is in
[R8032_Datasheet_Appendix_C.md](R8032_Datasheet_Appendix_C.md), generated from the RTL decode ROMs by
`modules/13_soc/msx/asm/gen_appendix_c.py`.

## Appendix D — Native-mode timing method

`modules/13_soc/sim/tb_wait.v` builds a loop of 16 copies of the body (8 for the 7-byte LDL immediate) closed by JR, writes it straight into the SDRAM model and runs it on the full SoC (real micro-operation and decoder ROMs, MMU bypassed, caches and arbiter active) in native mode. After 20,000 warm-up clocks, so that code and data are in the caches, it counts the instructions completed over 40,000 clocks: CPI = clocks / instructions (REV2; REV1 counted the passes of the PC through the loop start, which misses passes when the loop's branches are predicted). The benchmark programs of section 6.3 (`tb_bench.v`) count the clocks between the program's start (80h) and its end loop (40h). Cache misses and MMU walks are not included.
