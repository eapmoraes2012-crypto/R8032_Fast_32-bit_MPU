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
# ---- REV14: modern instructions (bit unit, immediates, extension, CALLR, LDIRL/FILLL, CMOVL, XADDL, cache lines, PUSHM/POPM, scaled index,
#      DJNZL, MACW/MACL, LEAL forms). ADCW / SUBCW (16-bit carry forms of the 3-operand ALU) give their slots to MACW / MACL.
#   Pages 40..55 are logic (r8032_rom_bx, page[4:0]); page 16 (BSRAM, never used) holds ICINV / DCINV.
rb2 += [0] * (57 * 256 - len(rb2))
def kpage(p, ids, ok_d=R6, ok_a=R6):            # b3 = kk ddd aaa: ids[kk] (None = free) when both fields are valid
    page(p, lambda b: (ids[b >> 6] or 0) if ((b >> 3 & 7) in (ok_d(b >> 6) if callable(ok_d) else ok_d) and (b & 7) in (ok_a(b >> 6) if callable(ok_a) else ok_a)) else 0)
OD = [7, 0, 2, 4, 5, 3]                          # PUSHM / POPM order: AX BC DE HL IX IY
RNG = [(f, l) for f in range(6) for l in range(f, 6)]
# REV14b: the bit unit was removed (area): no shifts by n, CLZL, POPCL, BSWAP, bit fields, LDSB/LDSW; pages F0 F2 F6 F7 FB BD are free again
# REV14c (opcode compaction): page CB holds LDZB (kk 00), XADDL (01), LDZW (10) and, in kk 11, RDCYC d (aaa = 000), ICINV a (ddd = 001)
#   and DCINV a (ddd = 110) (001 / 110 are not register codes); PUSHM / POPM share page E3 (kk 00 / 01); DJNZL is ED 2A 11 000 rrr.
#   ED CC, CD, C5, E5 and D5 are free again.
def cbpage(b):
    k, d, a = b >> 6, b >> 3 & 7, b & 7
    if k < 3: return (359, 421, 361)[k] if d in R6 and a in R6 else 0
    if a == 0 and d in R6: return 322
    if d == 1 and a in R6: return 416
    if d == 6 and a in R6: return 417
    return 0
def pmpage(b):
    k, f, l = b >> 6, b >> 3 & 7, b & 7
    if k > 1 or f not in OD or l not in OD or OD.index(f) > OD.index(l): return 0
    return (363, 384)[k] + RNG.index((OD.index(f), OD.index(l)))
PG14 = {0xCB: (40, lambda: page(40, cbpage)),
        0xC8: (41, lambda: kpage(41, (323, 324, 325, 326), lambda k: (0,) if k >= 2 else R6)),
        0xCA: (42, lambda: kpage(42, (327, 328, 329, 330))),
        0xCE: (43, lambda: kpage(43, (331, 332, 333, 334))),
        0xBE: (48, lambda: kpage(48, (351, 352, 353, 354))), 0xBF: (49, lambda: kpage(49, (355, 356, 357, 358))),
        0xE3: (51, lambda: page(51, pmpage)),
        0xF4: (53, lambda: kpage(53, (405, 406, 407, 408))), 0xF5: (54, lambda: kpage(54, (409, 410, 411, 412)))}
assert len(RNG) == 21
for b2, (p, fill) in PG14.items():
    assert ra2[b2] == 0 and not any(rb2[p * 256:(p + 1) * 256]), hex(b2)
    fill(); ra2[b2] = 0x400; amb2[b2] = p
DIRECT = {0x08: 418, 0x0F: 419, 0x36: 420}
for b2, i in DIRECT.items(): assert ra2[b2] == 0, hex(b2); ra2[b2] = i
for c in R6: assert rb2[10 * 256 + (0xC0 | c)] == 0; rb2[10 * 256 + (0xC0 | c)] = 422   # DJNZL r, nn: ED 2A 11 000 rrr nn nn
# MACW / MACL take the kk = 00 / 10 slots of column 010 (page 34, were ADCW / SUBCW)
for b in range(256):
    if rb2[34 * 256 + b] == 1: rb2[34 * 256 + b] = 423
    elif rb2[34 * 256 + b] == 31: rb2[34 * 256 + b] = 424
# LEAL d,(xy+rr) / LEAL d,(xy+rr*4): kk = 10 / 11 of the (xy+rr) 8-bit page (38): b3 = kk bbb ddd, d a 32-bit register
for b in range(128, 256):
    if two(b, R6, R6): rb2[38 * 256 + b] = (425, 426)[(b >> 6) - 2]
for i in (1, 31):
    c2[i] = 0; cb2[i] = 0
# control words: copied from a similar instruction (operand class / accesses); length set; no bank prefix
LEN14 = {}
def cw(ids, src, ln):
    for i in ids:
        assert c2[i] == 0, i
        c2[i] = (ctrl[src] & ~15) | ln; cb2[i] = c2[i] & ~(1 << 28); LEN14[i] = ln
cw((322,), 77, 3); cw(range(323, 335), 76, 5); cw(range(351, 359), 77, 3)
cw((359, 361), 75, 3); cw(range(363, 384), 105, 3); cw(range(384, 405), 103, 3)
cw((405, 407, 409, 411), 75, 3); cw((406, 408, 410, 412), 72, 3); cw((416, 417), 77, 3)
cw((418,), 118, 4); cw((419, 420), 77, 2); cw((421,), 187, 3); cw((422,), 132, 5); cw((423, 424), 28, 3); cw((425, 426), 77, 3)
c2[1] = c2[31] = cb2[1] = cb2[31] = 0
# ---- REV14f: (SP+dd), (SP+rr), (PC+rr) addressing ----
#   (SP+dd): page 39 (ED A7 kk mmm rrr dd dd): mmm = 011 W/L (kk: ld W, ld L, st W, st L), 100 8-bit r (kk 00 ld, 01 st), 101 LDAL rr,(SP+dd) (kk 00)
#   (SP+rr): ED CC (W/L, kk bbb ddd as ED DC/EC) and ED D3 (8-bit: 00 ld / 01 st bbb r; LDAL d,(SP+rr) 10, d,(SP+rr*4) 11)
#   (PC+rr): ED CD (W/L) and ED FB (8-bit, LDAL) with the same layouts; PC = address of the next instruction
for b in range(256):
    k, m, rg = b >> 6, b >> 3 & 7, b & 7
    if m == 3 and rg in R6: rb2[39 * 256 + b] = (433, 434, 435, 436)[k]
    if m == 4 and rg in R8 and k < 2: rb2[39 * 256 + b] = (437, 438)[k]
    if m == 5 and rg in R6 and k == 0: rb2[39 * 256 + b] = 439
for (b2w, pw, b28, p8, base) in ((0xCC, 44, 0xD3, 45, 440), (0xCD, 46, 0xFB, 47, 448)):
    assert not any(rb2[pw * 256:pw * 256 + 256]) and not any(rb2[p8 * 256:p8 * 256 + 256])
    page(pw, lambda b, base=base: base + (b >> 6) if two(b, R6, R6) else 0)
    page(p8, lambda b, base=base: (base + 4 + (b >> 6) if two(b, R6, R8) else 0) if b < 128 else (base + 4 + (b >> 6) if two(b, R6, R6) else 0))
    for b2x, px in ((b2w, pw), (b28, p8)): assert ra2[b2x] == 0, hex(b2x); ra2[b2x] = 0x400; amb2[b2x] = px
SP15 = {433: 312, 434: 313, 435: 314, 436: 315, 437: 316, 438: 317, 439: 318}
for base in (440, 448):
    SP15.update({base: 306, base + 1: 307, base + 2: 308, base + 3: 309, base + 4: 310, base + 5: 311, base + 6: 425, base + 7: 426})
for i, src in SP15.items():
    assert c2[i] == 0 and cb2[i] == 0, i
    c2[i] = c2[src]; cb2[i] = cb2[src]
    if i >= 440: cb2[i] &= ~(1 << 28)                          # (SP+rr) / (PC+rr): no bank prefix
NEW14 = [(319, 'CLZL rr, rr’', 'ED CB --'), (320, 'POPCL rr, rr’', 'ED CB --'), (321, 'BSWAP rr, rr’', 'ED CB --'), (322, 'RDCYC rr', 'ED CB --'),
         (323, 'ADDW rr, rr’, nn', 'ED C8 -- nn nn'), (324, 'ADDL rr, rr’, nn', 'ED C8 -- nn nn'), (325, 'CPW rr, nn', 'ED C8 -- nn nn'), (326, 'CPL rr, nn', 'ED C8 -- nn nn'),
         (327, 'ANDW rr, rr’, nn', 'ED CA -- nn nn'), (328, 'ANDL rr, rr’, nn', 'ED CA -- nn nn'), (329, 'ORW rr, rr’, nn', 'ED CA -- nn nn'), (330, 'ORL rr, rr’, nn', 'ED CA -- nn nn'),
         (331, 'XORW rr, rr’, nn', 'ED CE -- nn nn'), (332, 'XORL rr, rr’, nn', 'ED CE -- nn nn'), (333, 'LEAL rr, (rr’+dd)', 'ED CE -- dd dd'), (334, 'MULL rr, rr’, nn', 'ED CE -- nn nn')]
for k, op in enumerate(('SHL', 'SHR', 'SAR', 'ROL')):
    NEW14 += [(335 + k, op + 'W rr, rr’, n', 'ED F0 -- n'), (339 + k, op + 'L rr, rr’, n', 'ED F2 -- n'),
              ((343, 431, 432, 346)[k], op + 'W rr, rr’', 'ED F6 --'), (347 + k, op + 'L rr, rr’', 'ED F7 --')]
for k, cc in enumerate(('NZ', 'Z', 'NC', 'C', 'PO', 'PE', 'P', 'M')): NEW14.append((351 + k, 'CMOVL %s, rr, rr’' % cc, 'ED %s --' % ('BE' if k < 4 else 'BF')))
NEW14 += [(359, 'LDZB rr, (rr’)', 'ED CB --'), (360, 'LDSB rr, (rr’)', 'ED CC --'), (361, 'LDZW rr, (rr’)', 'ED CB --'), (362, 'LDSW rr, (rr’)', 'ED CC --')]
NM = ['AX', 'BC', 'DE', 'HL', 'IX', 'IY']
for j, (f, l) in enumerate(RNG):
    NEW14 += [(363 + j, 'PUSHM %s-%s' % (NM[f], NM[l]), 'ED E3 %02X' % (OD[f] << 3 | OD[l])), (384 + j, 'POPM %s-%s' % (NM[f], NM[l]), 'ED E3 %02X' % (0x40 | OD[f] << 3 | OD[l]))]
NEW14 += [(405, 'LDW rr, (IX+rr’*2)', 'ED F4 --'), (406, 'LDW (IX+rr’*2), rr', 'ED F4 --'), (407, 'LDW rr, (IY+rr’*2)', 'ED F4 --'), (408, 'LDW (IY+rr’*2), rr', 'ED F4 --'),
          (409, 'LDL rr, (IX+rr’*4)', 'ED F5 --'), (410, 'LDL (IX+rr’*4), rr', 'ED F5 --'), (411, 'LDL rr, (IY+rr’*4)', 'ED F5 --'), (412, 'LDL (IY+rr’*4), rr', 'ED F5 --'),
          (413, 'BFEXT rr, rr’, p, n', 'ED BD -- p n'), (414, 'BFEXS rr, rr’, p, n', 'ED BD -- p n'), (415, 'BFINS rr, rr’, p, n', 'ED BD -- p n'),
          (416, 'ICINV (rr)', 'ED CB --'), (417, 'DCINV (rr)', 'ED CB --'), (418, 'CALLR nn', 'ED 08 nn nn'), (419, 'LDIRL', 'ED 0F'), (420, 'FILLL', 'ED 36'),
          (421, 'XADDL rr, (rr’)', 'ED CB --'), (422, 'DJNZL rr, nn', 'ED 2A -- nn nn'), (423, 'MACW rr, rr’, rr’’', 'ED C2+ --'), (424, 'MACL rr, rr’, rr’’', 'ED C2+ --'),
          (425, 'LEAL rr, (xy+rr’)', 'ED DB/EB --'), (426, 'LEAL rr, (xy+rr’*4)', 'ED DB/EB --'),
          (427, 'RORW rr, rr’, n', 'ED FB -- n'), (428, 'RORL rr, rr’, n', 'ED FB -- n'), (429, 'RORW rr, rr’', 'ED FB --'), (430, 'RORL rr, rr’', 'ED FB --')]
for sx, base in (('SP', 440), ('PC', 448)):
    NEW14 += [(base, 'LDW rr, (%s+rr’)' % sx, 'ED %s --' % ('CC' if sx == 'SP' else 'CD')), (base + 1, 'LDL rr, (%s+rr’)' % sx, 'ED %s --' % ('CC' if sx == 'SP' else 'CD')),
              (base + 2, 'LDW (%s+rr’), rr' % sx, 'ED %s --' % ('CC' if sx == 'SP' else 'CD')), (base + 3, 'LDL (%s+rr’), rr' % sx, 'ED %s --' % ('CC' if sx == 'SP' else 'CD')),
              (base + 4, 'LD r, (%s+rr)' % sx, 'ED %s --' % ('D3' if sx == 'SP' else 'FB')), (base + 5, 'LD (%s+rr), r' % sx, 'ED %s --' % ('D3' if sx == 'SP' else 'FB')),
              (base + 6, 'LDAL rr, (%s+rr’)' % sx, 'ED %s --' % ('D3' if sx == 'SP' else 'FB')), (base + 7, 'LDAL rr, (%s+rr’*4)' % sx, 'ED %s --' % ('D3' if sx == 'SP' else 'FB'))]
NEW14 += [(433, 'LDW rr, (SP+dd)', 'ED A7 -- -- --'), (434, 'LDL rr, (SP+dd)', 'ED A7 -- -- --'), (435, 'LDW (SP+dd), rr', 'ED A7 -- -- --'),
          (436, 'LDL (SP+dd), rr', 'ED A7 -- -- --'), (437, 'LD r, (SP+dd)', 'ED A7 -- -- --'), (438, 'LD (SP+dd), r', 'ED A7 -- -- --'), (439, 'LDAL rr, (SP+dd)', 'ED A7 -- -- --')]
out = [row for row in out if row[0] not in ('1', '31')]
GONE14 = {319, 320, 321, 335, 336, 337, 338, 339, 340, 341, 342, 343, 344, 345, 346, 347, 348, 349, 350, 360, 362, 413, 414, 415, 427, 428, 429, 430, 431, 432}   # REV14b: bit-unit instructions removed
NEW14 = [x for x in NEW14 if x[0] not in GONE14]
for i, mn, hx in NEW14: out.append([str(i), mn, hx] + [''] * (len(hdr) - 3))
# ======================================================================= REV15: new format (nfmap.py)
# All R8032 extensions move to ED pp op [dddd aaaa] [imm] (pp = 20h..25h); the ED second bytes they used are freed. Kept as they were:
# the Z80 ED instructions, the R800 multiplications, the mini-FPU (and its reserved R8064 opcodes) and the prefixes (05, 0B, 0D, 0E).
import nfmap, json
KEEP = set(range(0x40, 0x80)) | {0xA0, 0xA1, 0xA2, 0xA3, 0xA8, 0xA9, 0xAA, 0xAB, 0xB0, 0xB1, 0xB2, 0xB3, 0xB8, 0xB9, 0xBA, 0xBB,
        0xC1, 0xC9, 0xD1, 0xD9, 0xE1, 0xE9, 0xF9, 0xC3, 0xF3}   # REV15b: the FPU moved to page ED 26
OLDLEN = {i: c2[i] & 15 for i in range(512)}
for b in range(256):
    if b not in KEEP: ra2[b] = 0
used = {amb2[b] for b in KEEP if ra2[b] & 0x400}
free_pages = [p_ for p_ in range(57) if p_ not in used]
for i, src in list({456 + k: s_ for k, s_ in enumerate((306, 307, 308, 309, 310, 311, 425, 426))}.items()) + \
              [(464 + 4 * k + j, s_) for k in range(3) for j, s_ in enumerate((89, 89, 88, 425))]:
    assert c2[i] == 0, i
    c2[i] = c2[src]; cb2[i] = cb2[src]
SHIFT = {}
for k, pp in enumerate(nfmap.PAGES_ALL):
    pg = free_pages[k]; rb2[pg * 256:(pg + 1) * 256] = [0] * 256
    assert ra2[pp] == 0, hex(pp); ra2[pp] = 0x400; amb2[pp] = pg
for i in nfmap.NF:
    pp, op, kind, ln = nfmap.NF[i]
    for (p2, b3) in nfmap.ops(i):
        e = amb2[p2] * 256 + b3; assert rb2[e] == 0, (i, hex(b3)); rb2[e] = i
    SHIFT[i] = ln - OLDLEN[i] if i < 456 else 0
    c2[i] = (c2[i] & ~15) | ln; cb2[i] = (cb2[i] & ~15 & ~(1 << 28)) | ln
json.dump(SHIFT, open('nf_shift.json', 'w'))
hxmap = {}
for i, (pp, op, kind, ln) in nfmap.NF.items():
    hxmap[str(i)] = 'ED %02X %02X%s' % (pp, op, '+' if kind != 'O' else '') + (' --' if nfmap.has_b4(i) else '') + ' ..' * (ln - 3 - nfmap.has_b4(i))
for r in out:
    if r[0] in hxmap: r[2] = hxmap[r[0]]
NMXY = ['IX', 'IY', 'SP']
for k, nm in enumerate(('LDW rr, (IY+rr’)', 'LDL rr, (IY+rr’)', 'LDW (IY+rr’), rr', 'LDL (IY+rr’), rr', 'LD r, (IY+rr)', 'LD (IY+rr), r', 'LDAL rr, (IY+rr’)', 'LDAL rr, (IY+rr’*4)')):
    out.append([str(456 + k), nm, hxmap[str(456 + k)]] + [''] * (len(hdr) - 3))
for k, x in enumerate(NMXY):
    for j, nm in enumerate(('LDL %s, rr' % x, 'LDL rr, %s' % x, 'LDL %s, nnnn' % x, 'LDAL %s, (%s+rr)' % (x, x))):
        out.append([str(464 + 4 * k + j), nm, hxmap[str(464 + 4 * k + j)]] + [''] * (len(hdr) - 3))
# REV15c: only the NF pages (ED 20~26) use ROM_B; keep 8 pages (page 7 free for ED 27), clear the stale ones
_used = sorted({amb2[b_] for b_ in range(256) if ra2[b_] & 0x400})
assert max(_used) < 8, _used
rb2 = rb2[:8 * 256]
for _p in range(8):
    if _p not in _used: rb2[_p * 256:(_p + 1) * 256] = [0] * 256
open('amb_idx.mem', 'w').write('\n'.join('%02X' % x for x in amb2) + '\n')
w = lambda f, v, fmt: open(f, 'w').write('\n'.join(fmt % x for x in v) + '\n')
w('rom_ed_a.mem', ra2, '%03X'); w('rom_ed_b.mem', rb2, '%03X'); w('ctrl.mem', c2, '%08x'); w('ctrl_b.mem', cb2, '%08x')
import re as _re   # REV14e mnemonics (names only; encodings and ids unchanged)
_RN = {'LEAL': 'LDAL', 'CMOVL': 'CLDL', 'MACW': 'MLTACW', 'MACL': 'MLTACL', 'SUBCL': 'SBCL', 'MULW': 'MLTW', 'MULL': 'MLTL',
       'XCHGL': 'EXL', 'XADDL': 'EXADDL', 'RDCYC': 'LDCYC'}
for r in out:
    if len(r) > 1: r[1] = _re.sub(r'^(\w+)', lambda m: _RN.get(m.group(1), m.group(1)), r[1])
open('instr_ids.csv', 'w', encoding='utf-8').write('\n'.join(';'.join(r) for r in out) + '\n')
open('removed_ids.txt', 'w').write('R8032: reserved ED-page instruction ids (they decode as undefined ED opcodes)\n' +
    ''.join('%3d  %-12s %s\n' % (i, gone[i][1], gone[i][0]) for i in sorted(gone)))
na = sum(1 for x, y in zip(rom_a, ra2) if x != y); nb = sum(1 for x, y in zip(rom_b, rb2) if x != y)
print('removed ids: %d (Q, WAKE, FPU); ROM_A entries cleared %d, ROM_B entries changed %d; new FPU ids %d' % (len(gone), na, nb, len(NEW) + len(NEW8)))
