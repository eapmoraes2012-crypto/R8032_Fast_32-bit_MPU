# nfmap.py - REV15 opcode map of the R8032 extensions ("new format", NF).
#
# Every R8032 extension is   ED pp op [dddd aaaa] [immediate / displacement]
#   ED pp  two-byte prefix; pp = 20h..27h selects the page (26h, 27h reserved for future pages)
#   op     operation byte (decoded by ROM_B page[pp][op]); in page 20h op = oooo bbbb (bbbb = 3rd register),
#          in page 24h op = bbbbb ooo (bit number), in page 25h op = ooo kkkkk (control register)
#   b4     register byte: dddd = field P1 (high nibble), aaaa = field P0 (low nibble). The micro-operations are the ones of the
#          REV14 encodings: what was b3[5:3] is now b4[7:4], b3[2:0] is b4[3:0] and b2[5:3] is op[3:0] (r8032_core_min.v, nf).
# Register code (4 bits): 0 AX, 1 BC, 2 DE, 3 HL, 4 AX', 5 BC', 6 DE', 7 HL', 8..15 R0..R7 (= N0..N7). AX..HL / AX'..HL' follow
# EXX and EX AF,AF' as on the Z80. 8-bit operands keep the Z80 r code (B C D E H L - A) in the low 3 bits of the nibble.
# IX, IY, SP and PC are only bases of the addressing modes (and the operands of the LDL / LDAL moves of page 22h).
#
# NF[id] = (pp, op, kind, length)   kind: 'R3' op | b (b = register), 'BIT' op | bit << 3, 'CR' op | k, 'O' fixed op byte
PAGES = (0x20, 0x21, 0x22, 0x23, 0x24, 0x25)
PAGES_ALL = PAGES + (0x26,)   # REV15b: + the FPU page
R16 = ['AX', 'BC', 'DE', 'HL', "AX'", "BC'", "DE'", "HL'"] + ['R%d' % i for i in range(8)]
NF = {}
def o(i, pp, op, ln, kind='O'):
    assert i not in NF, i
    NF[i] = (pp, op, kind, ln)

# ---- ED 20: three-operand ALU  ED 20 oooo bbbb dddd aaaa  (d := a op b)
for k, i in enumerate((4, 5, 34, 35, 2, 32, 423, 424, 107, 108, 110, 111, 113, 114, 304, 305)): o(i, 0x20, k << 4, 4, 'R3')
# ---- ED 21: ALU with an immediate, compare, INC/DEC, CPL/NEG, shifts/rotations, multiply/divide, CLDL
for k, i in enumerate((323, 324, 325, 326, 327, 328, 329, 330, 331, 332, 333, 334)): o(i, 0x21, k, 6)        # op d,a,nn (CPx a,nn)
o(37, 0x21, 0x10, 4); o(38, 0x21, 0x11, 4)                                                                   # CPW / CPL a,b
for k, i in enumerate((18, 19, 7, 8)): o(i, 0x21, 0x12 + k, 4)                                               # INCW INCL DECW DECL
for k, i in enumerate((169, 170, 172, 173, 294, 295)): o(i, 0x21, 0x16 + k, 4)                               # CPLW CPLL NEGW NEGL CPLB NEGB
for k, i in enumerate((144, 145, 148, 149, 152, 153, 156, 157, 160, 161, 143, 147, 151)): o(i, 0x21, 0x20 + k, 4)   # SAR SHL SHR RLC RRC W/L, SARB SHLB SHRB
for k, i in enumerate((21, 22, 23, 28, 29, 10, 11, 12, 14, 15, 16)): o(i, 0x21, 0x30 + k, 4)                # MLTSB MLTSW MLTSL MLTUW MLTUL DIVS(B,W,L) DIVU(B,W,L)
for c in range(8): o(351 + c, 0x21, 0x40 + c, 4)                                                             # CLDL cc,d,a
# ---- ED 22: loads, stores, stack, blocks
for k, i in enumerate((75, 87, 72, 84, 77, 89)): o(i, 0x22, k, 4)                    # LDx d,(a)  LDx (a),b  LDx d,a
o(76, 0x22, 0x06, 6); o(88, 0x22, 0x07, 8)                                           # LDW d,nn / LDL d,n32
o(78, 0x22, 0x08, 8); o(90, 0x22, 0x09, 8); o(67, 0x22, 0x0A, 8); o(79, 0x22, 0x0B, 8)   # LDx d,(a32) / LDx (a32),s
o(359, 0x22, 0x0C, 4); o(361, 0x22, 0x0D, 4); o(187, 0x22, 0x0E, 4); o(189, 0x22, 0x0F, 4); o(421, 0x22, 0x10, 4)   # LDZB LDZW EXL CASL EXADDL
o(103, 0x22, 0x11, 4); o(105, 0x22, 0x12, 4); o(419, 0x22, 0x13, 3); o(420, 0x22, 0x14, 3)                  # POPL PUSHL LDIRL FILLL
for k, (i, ln) in enumerate(((68, 6), (69, 7), (73, 6), (70, 6), (71, 7), (74, 6))): o(i, 0x22, 0x18 + k, ln)     # LDW (IX+dd),s / ,nn / d,(IX+dd); IY
for k, (i, ln) in enumerate(((80, 6), (81, 9), (85, 6), (82, 6), (83, 9), (86, 6))): o(i, 0x22, 0x20 + k, ln)     # LDL the same
for k, i in enumerate((312, 313, 314, 315, 316, 317, 318)): o(i, 0x22, 0x28 + k, 6)                        # (PC+dd)
for k, i in enumerate((433, 434, 435, 436, 437, 438, 439)): o(i, 0x22, 0x30 + k, 6)                        # (SP+dd)
for k, i in enumerate((306, 307, 308, 309, 310, 311, 425, 426)): o(i, 0x22, 0x40 + k, 4)                   # (IX+rr): LDW LDL ld, st, LD r ld, st, LDAL, LDAL *4
for k in range(8): o(456 + k, 0x22, 0x48 + k, 4)                                                             # (IY+rr) (REV15 ids)
for k in range(8): o(440 + k, 0x22, 0x50 + k, 4)                                                             # (SP+rr)
for k in range(8): o(448 + k, 0x22, 0x58 + k, 4)                                                             # (PC+rr)
for k, i in enumerate((405, 406, 407, 408, 409, 410, 411, 412)): o(i, 0x22, 0x60 + k, 4)                   # scaled (IX/IY+rr*2) W, (IX/IY+rr*4) L
for j in range(21): o(363 + j, 0x22, 0x70 + j, 3); o(384 + j, 0x22, 0x90 + j, 3)                            # PUSHM / POPM ranges
for k, x in enumerate(('IX', 'IY', 'SP')):                                                                   # REV15 moves: LDL xy,a / LDL d,xy / LDL xy,n32 / LDAL xy,(xy+a)
    b = 464 + 4 * k
    o(b, 0x22, 0xB0 + 4 * k, 4); o(b + 1, 0x22, 0xB1 + 4 * k, 4); o(b + 2, 0x22, 0xB2 + 4 * k, 7); o(b + 3, 0x22, 0xB3 + 4 * k, 4)
# ---- ED 23: system, branches, calls, I/O, cache
for k, (i, ln) in enumerate(((176, 3), (176, 3), (177, 3), (178, 3), (183, 3), (184, 3), (185, 3), (291, 3), (182, 4), (175, 4),
                             (186, 4), (191, 4), (192, 4), (416, 4), (417, 4), (322, 4))):
    if k == 1: continue
    o(i, 0x23, k, ln)                                         # PROT 0 (00) / PROT 1 (01, same id), RESET STDBY SYSRT FENCE ISYNC EXINI SCALL n, JP USER,(a),
                                                              # PGINV (a), SVCTX (a), LDCTX (a), ICINV (a), DCINV (a), LDCYC d
o(53, 0x23, 0x14, 3)                                          # FLUSH
for k, i in enumerate((163, 164, 166, 167)): o(i, 0x23, 0x10 + k, 4)                 # INW INL d,(C) / OUTW OUTL (C),s
for k, (i, ln) in enumerate(((134, 5), (133, 6), (132, 5), (422, 6), (418, 5), (138, 7), (137, 8), (135, 4), (136, 4),
                             (118, 7), (116, 4), (117, 4), (124, 3), (122, 4))):
    o(i, 0x23, 0x20 + k, ln)                                  # JRW nn, JRW cc,nn, DJNZW, DJNZL r,nn, CALLR, JPL n32, JPL cc,n32, JPL (a), JPL cc,(a),
                                                              # CALLL n32, CALLL (a), CALLL cc,(a), RETL, RETL cc
# ---- ED 24: bits  ED 24 bbbbb ooo 0000 rrrr
for k, i in enumerate((126, 128, 130, 127, 129, 131)): o(i, 0x24, k, 4, 'BIT')       # BITW RESW SETW BITL RESL SETL
# ---- ED 25: control registers  ED 25 ooo kkkkk [0000 rrrr]
o(180, 0x25, 0x00, 4, 'CR'); o(181, 0x25, 0x20, 4, 'CR'); o(292, 0x25, 0x40, 3, 'CR'); o(293, 0x25, 0x60, 3, 'CR')   # LDCR STCR MFCR MTCR

# ---- ED 26 (REV15b): FPU  ED 26 op [0000 rrrr]; n = op[2:0] (STn) as in the former encodings
for i, op in ((195, 0x00), (196, 0x08), (197, 0x10), (198, 0x18), (199, 0x20), (302, 0x28), (303, 0x30), (63, 0x38), (42, 0x48), (54, 0x58)):
    o(i, 0x26, op, 3, 'ST')                                   # FADD FXCH FLD FSTP FCOM FADDK FSUBK FSUB FDIV FMUL ST0,STn / STn
for i, op in ((200, 0x40), (201, 0x41), (202, 0x42), (62, 0x44), (299, 0x50), (300, 0x51), (301, 0x52), (40, 0x60), (43, 0x62), (51, 0x6A)):
    o(i, 0x26, op, 3)                                         # FCHS FABS FLD1 FSTSW FLDM FSTM FSPM (HL) FCOPP FINIT FLDZ
o(193, 0x26, 0x70, 4); o(194, 0x26, 0x71, 4)                  # FSAVE (rr) / FRSTR (rr)
FPU_RESERVED = range(0x80, 0x100)                             # ED 26 80~FF: R8064 FPU instructions the mini-FPU does not have
# ---- ED 28~2D (REV15b): Q pages of the R8064: ED (20+n+8) = 64-bit form of page ED (20+n), same op and length; reserved (illegal) on the R8032
Q_PAGES = tuple(p + 8 for p in PAGES)

PROT1 = (0x23, 0x01)          # second encoding of id 176

def ops(i):
    """all (pp, op) bytes that decode to id i"""
    pp, op, kind, ln = NF[i]
    if kind == 'R3': return [(pp, op | b) for b in range(16)]
    if kind == 'BIT': return [(pp, op | b << 3) for b in range(32 if i in (127, 129, 131) else 16)]   # W: bits 0-15
    if kind == 'CR': return [(pp, op | k) for k in range(32)]
    if kind == 'ST': return [(pp, op | n) for n in range(8)]
    return [(pp, op)] + ([PROT1] if i == 176 else [])

def enc(i, p1=0, p0=0, b=0, op=None):
    """ED pp op [p1 p0] for id i (no immediate); b = 3rd register (R3), bit number (BIT) or control register (CR)"""
    pp, o_, kind, ln = NF[i]
    if op is not None: o_ = op
    if kind == 'R3': o_ |= b
    elif kind == 'BIT': o_ |= b << 3
    elif kind == 'CR': o_ |= b
    elif kind == 'ST': o_ |= b & 7
    out = [0xED, pp, o_]
    if has_b4(i): out.append((p1 & 15) << 4 | (p0 & 15))
    return out

# instructions without the register byte (everything after op is an immediate / displacement)
NOB4 = {69, 71, 81, 83, 466, 470, 474, 118, 124, 132, 134, 138, 176, 177, 178, 183, 184, 185, 291, 292, 293, 418, 419, 420, 53} | set(range(363, 405)) \
       | {195, 196, 197, 198, 199, 302, 303, 63, 42, 54, 200, 201, 202, 62, 299, 300, 301, 40, 43, 51}   # FPU (REV15b)
def has_b4(i): return i not in NOB4
