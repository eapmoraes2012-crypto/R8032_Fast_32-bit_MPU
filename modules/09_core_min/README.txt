Module 09 - R8032 core (32-bit). rtl/ = RTL (r8032_core_min.v, decoder, 32-bit register file, ALU, write merge), sim/ = unit testbenches and ROM generators,
sim_z80/ = Z80 against the reference model, sim_r32/ = R8032 16/32-bit instructions against the Python model, ref_ed/ = base ED-page tables used by gen_r32_isa.py.

R8032 (27/11/2026): 32-bit datapath and buses, no FPU and no 64-bit instructions. See ../../docs/R8032_Datasheet.md.

ROMs (sim/, the SOURCE; ../rt_core.sh copies them to the other folders):
  gen_r32_isa.py     -> rom_ed_a.mem, rom_ed_b.mem, ctrl.mem, ctrl_b.mem, instr_ids.csv, removed_ids.txt from ref_ed/ (reserved ids -> 0 = undefined ED opcode;
                        LDW/LDL (nnnn) 7 bytes)
  gen_mainlen.py     -> (REV2) main-page length table, written into rtl/r8032_core_min.v (called by gen_roms.py)
  gen_decode_rom.py  -> rtl/r8032_decode_rom.v (ROM_A, ambiguity ROM and ROM_B page 32 as logic)
  gen_roms.py        -> uop.mem (2048 x 107 bits), mainctrl.mem and the test programs prog*.mem (1024 x 32-bit words); it imports
     gen_z80_rom.py  -> microcode of the real Z80 (main page, CB, DD/FD, DDCB/FDCB and the Z80 ED ones); header describes uop bits 80-94
     gen_r32_rom.py  -> microcode of the R8032 ED-page extensions (16/32 bits, MUL/DIV, system); assumptions in ../R8032_ASSUMPTIONS.txt
Tests:
  sim/tb_*.v         -> unit programs (core, former bank prefixes as NOPs, sequencer, blocks, I/O, IRQ, EI delay, LD A,I, word crossing, EXINI, CPL/NEG)
  sim_z80/           -> tb_z80core.v: 2 random programs + 20,000 ZEXDOC instructions step by step against 12_z80/ref/z80ref.c (vec/)
  sim/z80t/          -> z80rand.py: random free-running Z80 programs against a Python model
  sim_r32/           -> gen_r32_prog.py (model + random program) and tb_r32core.v (step by step and +livre free-running); gen_vectors.sh <N> <seeds...>
Privilege and exception model: PRIVILEGE_MODEL.txt. Multiply/divide: 03_muldiv/rtl (32-bit). Full regression: ../rt_core.sh.
