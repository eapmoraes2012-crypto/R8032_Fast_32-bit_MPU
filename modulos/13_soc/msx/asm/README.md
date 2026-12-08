# R8032AS — R8032 assembler for MSX

`R8032AS.COM` runs on the MSX (MSX-DOS 1/2) and assembles the full R8032 instruction set (Z80, R800 and all R8032
extensions) into a binary; `/L` writes a listing with symbols, `/G` sends the program to the R8032 cartridge and runs it.

```
R8032AS file[.ASM] [/L] [/G[mode]]
```

Full user guide: [docs/R8032_Assembler.md](../../../../docs/R8032_Assembler.md).

| File | Role |
| --- | --- |
| `R8032AS.COM` | Ready-to-use binary |
| `r8032as.asm` | Source (Z80) — `sjasmplus --raw=R8032AS.COM r8032as.asm` |
| `r8isa.py` | Instruction set definition (single source of truth) |
| `isacore.py` | Pattern compiler, operand masks from the RTL decode ROMs, matching/encoding |
| `gen_table.py` | Generates `r8tab.asm` (the table used by R8032AS.COM) |
| `asmref.py` | Same assembler in Python (PC cross-assembler, test reference) |
| `verify_rom.py` | Checks every extension encoding against the RTL decode ROMs |
| `verify_z80.py` | Checks the Z80 base set against sjasmplus (writes `z80_all.asm`) |
| `crosstest.py`, `tests/`, `tests_go/` | Runs R8032AS.COM in the MSX-DOS model and compares with `asmref.py` |
| `run_tests.sh` | Everything above in one command |
