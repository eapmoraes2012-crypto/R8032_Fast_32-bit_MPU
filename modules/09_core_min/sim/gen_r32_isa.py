# gen_r32_isa.py - derives the R8032 ED-page decode ROMs from the base tables (../ref_ed/).
# The R8032 has no 64-bit integer instruction or resource. On the ED page this means:
#   * every Q-size (64-bit) instruction, and WAKE (REV7b: no multiprocessing), is REMOVED: its id becomes 0 in ROM_A/ROM_B, so the opcode decodes as an undefined ED opcode
#     (2-byte NOP, or cause-7 exception when CR14.TE = 1) - the same behaviour as an undefined ED opcode on the Z80;
#   * REV12h: mini-FPU (BCD): the FPU instructions it does not have are REMOVED in the same way (undefined ED opcode, 2-byte NOP / cause 7);
#     of the FPU instructions added to the R8064 (ids 296-301) only FLDM / FSTM / FSPM exist in the R8032;
#   * the absolute forms LDW/LDL (nnnnnnnn),rr and rr,(nnnnnnnn) take a 32-bit address: (nnnn), 4 bytes, so their length goes from 11 to 7 bytes;
#   * MLTSL/MLTUL LAX,rr give DE:AX = AX * rr; DIVSL/DIVUL DE:AX,rr give AX = quotient, DE = remainder.
# Outputs (this folder): rom_ed_a.mem, rom_ed_b.mem, ctrl.mem, ctrl_b.mem (bank bit kept from the base ctrl_b.mem), instr_ids.csv,
#   removed_ids.txt. amb_idx.mem is unchanged. Run gen_decode_rom.py afterwards (r8032_decode_rom.v).
import re, os
R = '../ref_ed/'
rd = lambda f: [int(l, 16) for l in open(R + f) if l.strip()]
rom_a, rom_b, ctrl, ctrl_b = rd('rom_ed_a.mem'), rd('rom_ed_b.mem'), rd('ctrl.mem'), rd('ctrl_b.mem')
rows = [l.rstrip('\n').split(';') for l in open(R + 'instr_ids.csv', encoding='utf-8-sig')]
hdr, rows = rows[0], rows[1:]
Q_MN = re.compile(r'^(ADC|ADD|DEC|DIVS|DIVU|INC|MLTS|MLTU|SUBC|SUB|CP|LD|POP|PUSH|AND|OR|XOR|CALL|RET|JP|SAR|SHL|SHR|RLC|RRC|IN|OUT|CPL|NEG|XCHG|CAS)Q\b')
def removed(mn):
    if Q_MN.match(mn): return 'Q (64-bit)'
    if mn == 'WAKE': return 'single core'     # REV7b: the R8032 is single-core; WAKE (ED 23) is an undefined ED opcode
    return None
# REV12h: mini-FPU (MSX BCD doubles, 08_fpu/bcd): only the FPU instructions it does not have are removed (transcendentals, square root,
#   FRINT, constants other than 0 / 1, binary / integer loads and stores, remainders); FATN / FEXP / FPOW are not added
FPU_IDS = {41, 44, 45, 46, 47, 48, 49, 50, 52, 55, 56, 57, 58, 59, 60, 61, 64, 65, 66} | set(range(203, 211))
RENAME = [('(QHL)', '(HL)'), ('(QIX+dd)', '(IX+dd)'), ('(QIY+dd)', '(IY+dd)'), ('(nnnnnnnn)', '(nnnn)'),
          ('ADCL AX, rr', 'ADCL rr, rr’'), ('ADCW HL, rr', 'ADCW rr, rr’'),
          ('MLTSL QA, rr', 'MLTSL LAX, rr'), ('MLTUL AX, rr', 'MLTUL LAX, rr'),
          ('DIVSL QA, rr', 'DIVSL DE:AX, rr'), ('DIVUL QA, rr', 'DIVUL DE:AX, rr'), ('DX:AX', 'DE:AX')]
gone = {}; out = [hdr]
for r in rows:
    i, mn = int(r[0]), r[1]
    why = (removed(mn) or ('FPU' if i in FPU_IDS else None)) if i else None
    if why: gone[i] = (mn, why); r = [r[0], '(removed in R8032: %s) %s' % (why, mn)] + r[2:]
    else:
        for o, n in RENAME: mn = mn.replace(o, n)
        r = [r[0], mn] + r[2:]
    out.append(r)
# new FPU instructions (R8032 and R8064): id, mnemonic, 3rd byte after ED BC, id whose control word (length / operand class) is copied
NEW = [(299, 'FLDM (HL)', 0x50, 206), (300, 'FSTM (HL)', 0x51, 209), (301, 'FSPM (HL)', 0x52, 210)]
# REV12u (R8032 only): FADDK / FSUBK ST0, STn (ST0 := ST0 +- STn x 10^-k, k = register A): 8 opcodes each (n = b3[2:0]), control word of FADD ST0,STn
NEW8 = [(302, 'FADDK ST0, STn', 0x28, 195), (303, 'FSUBK ST0, STn', 0x30, 195),
        (304, 'FPSDL ST0, STn', 0x38, 195), (305, 'FPSDV ST0, STn', 0x58, 195)]   # fpsd branch: pseudo-division steps (A := q)
AMB_BC = 0x400                                   # ROM_A[BC] is ambiguous: the 3rd byte selects the entry of ROM_B page amb_idx[BC]
assert rom_a[0xBC] & AMB_BC
amb = rd('amb_idx.mem'); pg = amb[0xBC]
for i, mn, b3, cp in NEW:
    assert ctrl[i] == 0 and rom_b[pg * 256 + b3] == 0 and all(int(r[0]) != i for r in out[1:]), i
    ctrl[i] = ctrl[cp]; ctrl_b[i] = ctrl_b[cp]; rom_b[pg * 256 + b3] = i
    out.append([str(i), mn, 'ED BC %02X' % b3] + [''] * (len(hdr) - 3))
for i, mn, b3, cp in NEW8:
    assert ctrl[i] == 0 and all(rom_b[pg * 256 + b3 + j] == 0 for j in range(8)) and all(int(r[0]) != i for r in out[1:]), i
    ctrl[i] = ctrl[cp]; ctrl_b[i] = ctrl_b[cp]
    for j in range(8): rom_b[pg * 256 + b3 + j] = i
    out.append([str(i), mn, 'ED BC --'] + [''] * (len(hdr) - 3))
rom_b = list(rom_b)
c2 = list(ctrl); cb2 = list(ctrl_b)
for i in (67, 78, 79, 90):                       # absolute address: 8 -> 4 bytes
    assert ctrl[i] & 15 == 11, (i, ctrl[i])
    c2[i] = (ctrl[i] & ~15) | 7; cb2[i] = (ctrl_b[i] & ~15) | 7
for i in gone: c2[i] = 0; cb2[i] = 0
ra2 = [0 if (not x & 0x400 and (x & 0x3FF) in gone) else x for x in rom_a]
rb2 = [0 if x in gone else x for x in rom_b]
w = lambda f, v, fmt: open(f, 'w').write('\n'.join(fmt % x for x in v) + '\n')
w('rom_ed_a.mem', ra2, '%03X'); w('rom_ed_b.mem', rb2, '%03X'); w('ctrl.mem', c2, '%08x'); w('ctrl_b.mem', cb2, '%08x')
open('instr_ids.csv', 'w', encoding='utf-8').write('\n'.join(';'.join(r) for r in out) + '\n')
open('removed_ids.txt', 'w').write('R8032: reserved ED-page instruction ids (they decode as undefined ED opcodes)\n' +
    ''.join('%3d  %-12s %s\n' % (i, gone[i][1], gone[i][0]) for i in sorted(gone)))
na = sum(1 for x, y in zip(rom_a, ra2) if x != y); nb = sum(1 for x, y in zip(rom_b, rb2) if x != y)
print('removed ids: %d (Q, WAKE, FPU); ROM_A entries cleared %d, ROM_B entries changed %d; new FPU ids %d' % (len(gone), na, nb, len(NEW) + len(NEW8)))
