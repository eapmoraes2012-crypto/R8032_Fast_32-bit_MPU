# R8032AS — R8032 Assembler for MSX — User Guide

Version 0.0 Alpha · November 19, 2026

`R8032AS.COM` is an assembler that runs **on the MSX** (MSX-DOS 1 or 2, Z80 or R800) and turns R8032 assembly source
into a binary for the R8032. It knows the **whole R8032 instruction set**: the Z80 set (including the undocumented
instructions), the R800 multiplications and every R8032 extension (16/32-bit arithmetic and loads, banks, jumps
and calls, multiply/divide, atomics, system and MMU; the mini-FPU of REV12h: FADD/FSUB/FMUL/FDIV ST0,STn, FADDK/FSUBK ST0,STn (REV12u, k = A), FCOM, FCOPP, FLD/FXCH/FSTP STn, FCHS, FABS, FLD1, FLDZ, FINIT, FLDM/FSTM/FSPM (HL), FSTSW, FSAVE/FRSTR; the R8032 has no 64-bit instructions). It can also send the program to the R8032 cartridge and run it.

| File | Contents |
| --- | --- |
| [`modules/13_soc/msx/asm/R8032AS.COM`](../modules/13_soc/msx/asm/R8032AS.COM) | Ready-to-use binary (17 KB) |
| [`r8032as.asm`](../modules/13_soc/msx/asm/r8032as.asm) | Source (Z80 assembly) |
| [`r8tab.asm`](../modules/13_soc/msx/asm/r8tab.asm) | Instruction table (206 mnemonics, 587 operand forms), generated |
| [`r8isa.py`](../modules/13_soc/msx/asm/r8isa.py) | The instruction set definition the table is generated from |
| [`asmref.py`](../modules/13_soc/msx/asm/asmref.py) | The same assembler in Python (PC cross-assembler and test reference) |

> Status: verified in simulation (section 9). Not yet tested on real hardware.

---

## 1. Usage

```
R8032AS file[.ASM] [/L] [/G[mode]]
```

| Option | Effect |
| --- | --- |
| *(none)* | Assembles `file.ASM` (default extension `.ASM`) into `file.BIN`. |
| `/L` | Also writes `file.LST`: listing with addresses and bytes, error lines, and the symbol table. |
| `/G[mode]` | After an assembly **without errors**, sends `file.BIN` to the R8032 at its start address and executes it, then waits for the end and shows the exit code (any key stops waiting). `mode`: `0` Z80 ROM timing, `1` Z80 DRAM timing (default), `2` R800 ROM, `3` R800 DRAM, `4` native 32-bit. |

The output files go to the same drive as the source. At the end the assembler prints the number of errors, the size
of the binary and its start address:

```
A>R8032AS HELLO /L /G
R8032AS v1.0 - R8032 assembler
0 error(s), 36 bytes at 00004000h
Sending to the R8032.
Running at 00004000h, mode 01 (any key: stop waiting)
Program ended, exit code 000013BAh
```

### The binary file

`file.BIN` is the memory image from the first byte the program generates up to the last one. The start address is
the address of that first byte (normally the first `ORG`). Gaps left by a later `ORG` or by `DS` are filled with 00h.
`ORG` may only move forward once code has been generated.

`/G` loads the image at R8032 **physical** address = start address and executes it at the `END` address (or at the
start address if `END` has no operand). Rules of monitor v1: the image must lie in the 8 MB SDRAM and the entry point
must be below 10000h; the monitor uses 0000h–37FFh, so use `ORG 4000h` (or higher) for programs. The program ends
with `RET` and returns its exit code in HL. The same image can be sent and run later with `R8032 R addr file`
(see the [MSX software guide](R8032_MSX_Software.md)).

## 2. Source format

```
[label[:]]  [instruction or directive  [operands]]  [; comment]
```

- A name that starts in **column 1** is a label (the colon is optional). In other columns a label needs a colon.
  So instructions and directives must not start in column 1.
- Names: letters, digits and `_ . ? @ $`, not starting with a digit, up to 32 characters. Names, instructions,
  registers and directives are **not case sensitive**.
- Comments start with `;` (outside quotes).
- Tabs count as spaces. Lines longer than 255 characters are cut.
- A leading dot is allowed on directives (`.ORG`, `.DB`).

## 3. Numbers and expressions

All expression arithmetic is **64-bit** (two's complement), operands must fit their field. Values that do not fit their field cause *value out of range*.

| Form | Example |
| --- | --- |
| Decimal | `100`, `100D` |
| Hexadecimal | `0FFH`, `0x1F`, `$1F`, `&H1F` |
| Binary | `1010B`, `0b1010`, `%1010` |
| Character | `'A'`, `"A"` |
| Current address | `$` (address of the start of the line) |

Operators, from highest to lowest precedence:

| Level | Operators |
| --- | --- |
| unary | `-` `+` `~` (or `NOT`) `!` (logical not) `HIGH` `LOW` `( )` |
| multiplicative | `*` `/` `%` (or `MOD`) — division and modulo are unsigned |
| additive | `+` `-` |
| shift | `<<` (`SHL`) `>>` (`SHR`, logical) |
| relational | `<` `>` `<=` `>=` (signed; result 1 or 0) |
| equality | `==` or `=`, `!=` or `<>` |
| and | `&` (`AND`) |
| xor | `^` (`XOR`) |
| or | `\|` (`OR`) |

Symbols may be used before they are defined (two passes), except where a value is needed in pass 1:
`ORG`, `DS`, `ALIGN`, `IF` and constants such as `IM 1`.

## 4. Directives

| Directive | Meaning |
| --- | --- |
| `ORG expr` | Sets the address. |
| `name EQU expr` / `name = expr` | Defines a constant. |
| `DB` / `DEFB` / `DM` / `DEFM` / `BYTE` / `TEXT` | Bytes and strings: `DB "Text",13,10,0,'x'` |
| `DW` / `DEFW` / `WORD` | 16-bit words (little-endian) |
| `DL` / `DD` / `DWORD` | 32-bit values |
| `DQ` / `QWORD` | 64-bit values |
| `DS n[,fill]` / `DEFS` / `BLOCK` | `n` bytes of `fill` (default 0) |
| `ALIGN n[,fill]` | Fills up to the next multiple of `n` |
| `IF expr` / `IFDEF name` / `IFNDEF name` / `ELSE` / `ENDIF` | Conditional assembly (up to 16 levels) |
| `INCLUDE "file"` | Inserts another source file (up to 3 levels of nesting) |
| `END [entry]` | Ends the source; optional entry point for `/G` |

A data line is generated only if every item on it is correct.

## 5. Instructions

### Z80 and R800

The standard Zilog syntax: `LD A,(IX+5)`, `EX AF,AF'`, `JR NZ,loop`, `OUT (C),A`, etc., including the undocumented
`IXH IXL IYH IYL`, `SLL`/`SLI`, `IN F,(C)`, `OUT (C),0` and the CB forms with copy to a register
(`RES 3,(IY+2),B`). For the ALU, `ADD A,B` and `SUB B` / `SUB A,B` are accepted. R800: `MULUB A,r` / `MLTUB`,
`MULUW HL,BC` / `MULUW HL,SP`.

### R8032 extensions

**REV14f addressing:** `(SP+dd)`, `(SP+rr)`, `(PC+rr)` (and `LDAL d,(SP+rr*4)` / `(PC+rr*4)`) with LDW, LDL, LD r and LDAL: `ldl hl,(sp+8)`, `ld a,(sp+bc)`, `ldl de,(pc+bc)` (PC = address of the next instruction; a table is reached with `ldl bc,tab-next` … `ldl de,(pc+bc)` … `next:`). `(SP)` = `(SP+0)`.

**REV14e mnemonics** (up to 6 characters, Z80 style; same encodings): LDAL (was LEAL), CLDL (CMOVL), MLTACW / MLTACL (MACW / MACL), SBCL (SUBCL), MLTW / MLTL (MULW / MULL), EXL (XCHGL), EXADDL (XADDL), LDCYC (RDCYC). The old names are no longer accepted.

**REV13.** The 16/32-bit ADD, ADC, SUB, SBC, AND, OR, XOR and MLT take **three operands**,
`op d,a,b` (d := a op b, any of the six registers in each place). The two-operand writing `op d,b` is still accepted and is
assembled as `op d,d,b` (same length and speed): the old two-operand opcodes no longer exist. New addressing:
`(IX+rr)` / `(IY+rr)` (register index, W/L and 8-bit `LD`) and `(PC+dd)` (signed 16-bit displacement from the address of
the next instruction; the assembler takes it literally, so a label is written `(PC+label-($+5))`, 5 = length of the
instruction); `LDAL rr,(PC+dd)` gives that address.

**REV14** (REV14b: without the bit unit, so no shifts by n, CLZL, POPCL, BSWAP, bit fields, LDSB/LDSW, SEXB/SEXW). `LDCYC d`. Immediate ALU: `ADDL d,a,nn` (and `ADDL d,nn`),
ANDx, ORx, XORx, `CPL a,nn` / `CPW a,nn`, `MLTL d,a,nn`, `LDAL d,a,dd` (add without flags); **the L forms of ADD, CP, MUL and
LDAL sign-extend the 16-bit value** (write −32768…32767; `CPL HL,0FF80h` compares with FFFFFF80h), AND / OR / XOR zero-extend it.
Extension: `LDZB LDZW d,(a)` and the aliases `ZEXB ZEXW d,a` (or `d`). `CLDL cc,d,a`. `CALLR label`,
`DJNZL r,label`. `LDIRL`, `FILLL`. `PUSHM first,last` / `POPM first,last` with the registers in the order AX BC DE HL IX IY
(first before last; `PUSHM BC` = `PUSHM BC,BC`). Scaled index `(IX+rr*2)` (LDW) and `(IX+rr*4)` (LDL), also IY, written without
spaces around `*`; `LDAL d,(IX+rr)` and `LDAL d,(IX+rr*4)`. `MLTACW/MLTACL d,a,b`, `EXADDL d,(a)`, `ICINV (rr)`, `DCINV (rr)`.
`ADCW` and `SUBCW`/`SBCW` no longer exist (use ADCL / SBCL, or the Z80 `ADC HL,rr` / `SBC HL,rr`).

The size is in the mnemonic: **W** = 16, **L** = 32 bits (`ADDL`, `LDL`, `CMPW`, `PUSHL`…), as in
Appendix A of the [datasheet](R8032_Datasheet.md). There are no 64-bit (Q) forms (*unknown instruction*). The register operand `rr` is one of `BC DE HL IX IY AX`; the size-prefixed names
`LBC LDE LHL LIX LIY LAX` are accepted as well.

```
        ldl hl,11223344h            ; 32-bit immediate          ED 3A 61 44 33 22 11
        ldl bc,(hl)                 ; 32-bit load through a register   ED 3A 04
        ldl (ix+1234h),de           ; 16-bit displacement       ED DD 16 34 12
        ldl ax,(00123456h)          ; 32-bit absolute address   ED 3A B9 56 34 12 00
        addl hl,de,bc               ; REV13: HL := DE + BC        ED C0 62
        addl hl,bc                  ; = ADDL HL,HL,BC             ED C0 64
        mltl iy,ax,de               ; IY := low 32 bits of AX * DE
        ldl hl,(ix+bc)              ; REV13: IX + register        ED EC 44
        ld a,(iy+de)                ; 8-bit form                  ED DB 17
        ldl de,(pc+tab-($+5))       ; REV13: PC-relative          ED A7 42 dd dd
        ldal ix,(pc+tab-($+5))      ; IX := address of tab
        addl hl,de,-1               ; REV14: immediate            ED C8 62 FF FF
        cldl nz,hl,de              ; REV14                       ED BE 22
        ldl de,(ix+bc*4)            ; REV14: scaled index         ED F5 02
        pushm bc,iy                 ; REV14: BC DE HL IX IY       ED E3 03
        cmpl hl,de
        jrw nz,loop                 ; 16-bit relative jump
        jpl (hl)
        calll 00400000h
        bitl 31,ax
        mltul lde:lax,lbc           ; LDE:LAX = LAX * LBC (64-bit product); also MLTUL LAX,LBC or MLTUL LBC
        divsl lde:lax,lbc           ; LAX = LDE:LAX / LBC, LDE = remainder; also DIVSL DE:AX,BC or DIVSL BC
        casl (hl),de
        mtcr 17
        prot on                     ; or PROT 1
```


**Banks.** The bank registers are written by name and the assembler adds the bank prefix (ED 0Eh, ED 0Dh,
ED 0Bh) itself: `N0`–`N3` and `N4`–`N7` (in place of BC, DE, HL, AX) and the shadow registers `BC'`, `DE'`, `HL'`,
`AX'`. Example: `ADDL N2,N3` → `ED 0E F8 64` (= `ADDL N2,N2,N3`). All banked registers of one instruction must be in the same bank, and
cannot be mixed with the unbanked BC, DE, HL or AX (IX and IY are never banked); otherwise the error is
*bank registers mixed*. Only instructions that accept the prefix (datasheet) can use banked registers.


## 6. Listing (`/L`)

```
00004000 21 00 00           start:  ld hl,0
0000400E ED 39 81 1C 40 00          ldq bc,(result_q)
00004014 00 00 00 00 00
00000064 =                  N       equ 100
                            ; comment line
*** value out of range
```

Address, up to 6 bytes per line (more bytes continue on the next lines, up to 24 shown; `DS`, `ALIGN` and `ORG`
fill only on the first line), then the source line. An `EQU` line shows its value. Lines with an error are followed by
`*** message`. The symbol table comes at the end, in order of definition.

## 7. Errors

Errors are reported in pass 2 as `FILE.ASM(line): message`; the line is skipped. If there are errors, `/G` is not
done.

| Message | Cause |
| --- | --- |
| `syntax error` | Malformed expression, label or line (missing `)`, empty operand, `EQU` without label…) |
| `bad number` | Invalid digit for the base |
| `undefined symbol` | Name never defined |
| `value out of range` | Value too large for its field, relative jump too far, bit number, RST vector |
| `division by zero` | `/` or `%` by 0 |
| `unknown instruction` | Mnemonic or directive not known |
| `invalid operands` | No form of the instruction accepts these operands |
| `symbol defined twice` | Same label defined again |
| `phase error` | A label got a different address in pass 2 (usually a consequence of an earlier error) |
| `ORG backwards` | `ORG` below the current address after code was generated |
| `IF/ELSE/ENDIF mismatch` | `ELSE`/`ENDIF` without `IF`, or more than 16 levels |
| `value must be known in pass 1` | Forward reference in `ORG`, `DS`, `ALIGN`, `IF` |
| `bank registers mixed` | See *Banks* |
| `include file not found` / `include nesting too deep` | `INCLUDE` problems |
| `name too long` | Name longer than 32 characters |

## 8. Limits

- No macros, local labels or `PHASE`. Names up to 32 characters.
- Symbols live in the free TPA memory: about 29 KB, more than 1,000 symbols.
- Speed: roughly 40 source lines per second on a 3.58 MHz Z80 (two passes); faster on the R800.

## 9. How it was verified

- **R8032 extensions against the RTL.** `verify_rom.py` encodes every accepted operand combination of every R8032
  extension and decodes it with the decode ROMs of the core (`rom_ed_a/amb_idx/rom_ed_b/ctrl_b.mem`): each one must
  give the expected instruction id and length, and every encoding the ROM accepts must be producible. Result: of the
  122 extension ids in the ROM, 118 are produced by extension forms and 2 (MULUW HL,BC / HL,SP) by the
  R800 forms; the other 2 (155, 159) are duplicates of RLC r / RRC r removed from the core. 0 errors. The register masks of each form are taken from the ROM itself.
- **Z80 set against sjasmplus.** `verify_z80.py` assembles 1,527 Z80 instruction/operand combinations with the
  table and with sjasmplus: identical bytes.
- **The MSX program against the reference.** `crosstest.py` runs `R8032AS.COM` (the real Z80 code, in an MSX-DOS
  model) and `asmref.py` on the same sources and compares the BIN files and the error lists line by line: the full Z80
  set, source lines with every R8032 extension (all registers, banks, conditions, bit numbers), expressions, directives,
  every error message and include nesting. All identical.
- **`/G`:** `HELLO.ASM` assembled, sent to the cartridge model and executed; exit code 13BAh (5050) as expected.

To rerun everything: `cd modules/13_soc/msx/asm && sh run_tests.sh` (needs python3, gcc and sjasmplus).

## 10. Building and cross-assembling on the PC

```
python3 gen_table.py                       # only after changing r8isa.py
sjasmplus --raw=R8032AS.COM r8032as.asm
python3 asmref.py prog.asm prog.bin        # the same assembler on the PC
```
