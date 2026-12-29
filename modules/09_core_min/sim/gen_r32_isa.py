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
NEW8 = [(302, 'FADDK ST0, STn', 0x28, 195), (303, 'FSUBK ST0, STn', 0x30, 195)]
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
# ---- REV13: three-operand ALU (dest, srcA, srcB), (IX+rr) / (IY+rr) and (PC+dd) addressing; the two-operand ALU forms are removed ----
#   ALU:  ED 11 sss ccc  kk ddd aaa   (sss = srcB, ddd = destination, aaa = srcA; column ccc and kk select operation and size)
#   (X+rr): ED 11 xxx 100 kk bbb ddd  (W/L)   ED 11 xxx 011 kk bbb rrr  (8-bit r)   xxx = IX (101) / IY (011), bbb = rr, ddd / rrr = data
#   (PC+dd): ED A7 kk mmm rrr dd dd   (mmm = 000 W/L, 001 8-bit r, 010 LEAL)
#   The new ROM_B pages 33..39 are logic (r8032_rom_bx, generated by gen_decode_rom.py) together with page 32.
R6 = (0, 2, 3, 4, 5, 7); R8 = (0, 1, 2, 3, 4, 5, 7)
ALU2 = {1, 2, 4, 5, 31, 32, 34, 35, 107, 108, 110, 111, 113, 114}
rb2 = [0 if x in ALU2 else x for x in rb2]
assert all(rb2[amb[0x36] * 256 + b] == 0 for b in range(256)); ra2[0x36] = 0       # ED 36 held only XORW/XORL: now free
amb2 = list(amb)
rb2 += [0] * (40 * 256 - len(rb2))
def page(p, f):
    for b3 in range(256): rb2[p * 256 + b3] = f(b3)
def two(b, sa, sb): return (b >> 3 & 7) in sa and (b & 7) in sb
ALU3 = [(0, 33, (4, 5, 34, 35)), (2, 34, (1, 2, 31, 32)), (6, 35, (107, 108, 110, 111)), (7, 36, (113, 114, 304, 305))]
for col, p, ids in ALU3:
    page(p, lambda b, ids=ids: ids[b >> 6] if two(b, R6, R6) else 0)
    for sss in range(8):
        b2 = 0xC0 | sss << 3 | col
        assert ra2[b2] == 0, hex(b2)
        if sss in R6: ra2[b2] = 0x400; amb2[b2] = p
page(37, lambda b: (306, 307, 308, 309)[b >> 6] if two(b, R6, R6) else 0)
page(38, lambda b: {0: 310, 1: 311}.get(b >> 6, 0) if two(b, R6, R8) else 0)
def pcpg(b):
    k, m, r = b >> 6, b >> 3 & 7, b & 7
    if m == 0 and r in R6: return (312, 313, 314, 315)[k]
    if m == 1 and r in R8 and k < 2: return (316, 317)[k]
    if m == 2 and r in R6 and k == 0: return 318
    return 0
page(39, pcpg)
for b2, p in ((0xEC, 37), (0xDC, 37), (0xEB, 38), (0xDB, 38), (0xA7, 39)):
    assert ra2[b2] == 0, hex(b2); ra2[b2] = 0x400; amb2[b2] = p
CP = {304: 28, 305: 29, 306: 75, 307: 87, 308: 72, 309: 84, 310: 75, 311: 72, 312: 73, 313: 85, 314: 68, 315: 80, 316: 73, 317: 68, 318: 76}
for i, k in CP.items():
    assert c2[i] == 0 and cb2[i] == 0, i
    c2[i] = ctrl[k]; cb2[i] = ctrl_b[k]
    if 306 <= i <= 311: cb2[i] &= ~(1 << 28)                    # (X+rr): no bank prefix (the index IX / IY is never banked)
c2[318] = (c2[318] & ~15) | 5; cb2[318] = (cb2[318] & ~15) | 5   # LEAL rr,(PC+dd): 5 bytes
HEX3 = {4: 'ED C0+', 5: 'ED C0+', 34: 'ED C0+', 35: 'ED C0+', 1: 'ED C2+', 2: 'ED C2+', 31: 'ED C2+', 32: 'ED C2+',
        107: 'ED C6+', 108: 'ED C6+', 110: 'ED C6+', 111: 'ED C6+', 113: 'ED C7+', 114: 'ED C7+'}
for row in out[1:]:
    i = int(row[0])
    if i in HEX3: row[1] = row[1].replace('rr, rr’', 'rr, rr’, rr’’'); row[2] = HEX3[i] + ' --'
NEW13 = [(304, 'MULW rr, rr’, rr’’', 'ED C7+ --'), (305, 'MULL rr, rr’, rr’’', 'ED C7+ --'),
         (306, 'LDW rr, (xy+rr’)', 'ED DC/EC --'), (307, 'LDL rr, (xy+rr’)', 'ED DC/EC --'),
         (308, 'LDW (xy+rr’), rr', 'ED DC/EC --'), (309, 'LDL (xy+rr’), rr', 'ED DC/EC --'),
         (310, 'LD r, (xy+rr)', 'ED DB/EB --'), (311, 'LD (xy+rr), r', 'ED DB/EB --'),
         (312, 'LDW rr, (PC+dd)', 'ED A7 -- -- --'), (313, 'LDL rr, (PC+dd)', 'ED A7 -- -- --'),
         (314, 'LDW (PC+dd), rr', 'ED A7 -- -- --'), (315, 'LDL (PC+dd), rr', 'ED A7 -- -- --'),
         (316, 'LD r, (PC+dd)', 'ED A7 -- -- --'), (317, 'LD (PC+dd), r', 'ED A7 -- -- --'), (318, 'LEAL rr, (PC+dd)', 'ED A7 -- -- --')]
for i, mn, hx in NEW13: out.append([str(i), mn, hx] + [''] * (len(hdr) - 3))
open('amb_idx.mem', 'w').write('\n'.join('%02X' % x for x in amb2) + '\n')
w = lambda f, v, fmt: open(f, 'w').write('\n'.join(fmt % x for x in v) + '\n')
w('rom_ed_a.mem', ra2, '%03X'); w('rom_ed_b.mem', rb2, '%03X'); w('ctrl.mem', c2, '%08x'); w('ctrl_b.mem', cb2, '%08x')
open('instr_ids.csv', 'w', encoding='utf-8').write('\n'.join(';'.join(r) for r in out) + '\n')
open('removed_ids.txt', 'w').write('R8032: reserved ED-page instruction ids (they decode as undefined ED opcodes)\n' +
    ''.join('%3d  %-12s %s\n' % (i, gone[i][1], gone[i][0]) for i in sorted(gone)))
na = sum(1 for x, y in zip(rom_a, ra2) if x != y); nb = sum(1 for x, y in zip(rom_b, rb2) if x != y)
print('removed ids: %d (Q, WAKE, FPU); ROM_A entries cleared %d, ROM_B entries changed %d; new FPU ids %d' % (len(gone), na, nb, len(NEW) + len(NEW8)))
