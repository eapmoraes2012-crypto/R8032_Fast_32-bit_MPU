# gen_r32_rom.py - microcode of the R8032's own INTEGER instructions (ED page, 16/32 bits): ALU, loads, stores, stack, branches, calls,
# shifts, bits, multiply/divide, system, and the FPU instructions (same opcodes as the R8064). No Q-size (64-bit) instructions.
# It is NOT run on its own: gen_roms.py calls aplica(uops, livre) after the Z80.
# The semantics was INFERRED from the mnemonics, the decode ROM and the instructions that already existed: see ../R8032_ASSUMPTIONS.txt.
# uop index = 256 + id (instr_ids.csv). The registers come from the 3rd byte fields (b3): fpos=1 -> destination b3[5:3], source A b3[2:0];
# fpos=0 -> destination b3[2:0], source A b3[5:3]; source B is always b3[2:0]. Codes: 000 BC, 010 DE, 011 IY, 100 HL, 101 IX, 111 AX.
# uop bits [95..105]: [95] r8 (the destination field is an 8-bit Z80 register: SARB/SHLB/SHRB), [96] ccf (condition coming from b3[5:3]),
#   [97] ccinv (opposite condition: skip branch of CALL cc / RET cc).  immsel with isz = 1 / 2: bit number in b3[6:3] / b3[7:3].
#   [98] mdu (multiplication/division; the alu field becomes the command: 0-3 triggers MULU/MULS/DIVU/DIVS, 8+n reads result n, 16 keeps the high part of the dividend),
#   [99] r8b (source B = 8-bit Z80 register), [100] bb2 (source B field in the 2nd byte), [101] crk (LDCR/STCR: CR in b3[7:3]).
#   [102] priv (privileged instruction: exception in user mode), [103] (free; REV14 bit unit removed in REV14b),
#   [104] scall (the instruction is a system call: always an exception), [105] ju (JP USER: register by the 2 low bits of the 2nd byte).
#   [106] fpu (with [98]: the command goes to the FPU unit 08_fpu/rtl/fpu_u32.v; see the FPU block below).
# Sizes: sz / isz 0 = 8, 1 = 16, 2 = 32 bits (the R8032 has no 64-bit size; the value 3 is an alias of 32 in the hardware and is not used here).
# Privilege and exception model: ../PRIVILEGE_MODEL.txt.
from gen_z80_rom import POS, ADD, ADC, SUB, SBC, AND, OR, XOR, CP, INC, DEC, SHL, SHR, SAR, ROL, ROR, SP, TMP, ZERO
POS.update(r8=95, ccf=96, ccinv=97, mdu=98, r8b=99, bb2=100, crk=101, priv=102, scall=104, ju=105, fpu=106)
IX, IY, BC, AX, DE, HL, T2, T3 = 9, 10, 1, 0, 2, 3, 12, 24
def uop(**k):
    v = 0
    for n, x in k.items(): v |= x << POS[n]
    return v
FPU_IDS = {41, 44, 45, 46, 47, 48, 49, 50, 52, 55, 56, 57, 58, 59, 60, 61, 64, 65, 66} | set(range(203, 211)) | {296, 297, 298}   # REV12h: FPU instructions the mini-FPU does not have: reserved (no uops)
def aplica(uops, livre):
    """adds the R8032 integer instructions; 'livre' = 1st free chain entry; returns the new 1st free entry"""
    nextfree = [livre]; memo = {}
    import json, os
    SHIFT = {int(k): v for k, v in json.load(open(os.path.join(os.path.dirname(os.path.abspath(__file__)), 'nf_shift.json'))).items()}
    BITIDS = {126, 127, 128, 129, 130, 131, 163, 164, 166, 167}   # REV15: the bit number stays in the op byte (offset 2); I/O: ioff = byte lane
    def chain(i, ulist):
        if i in FPU_IDS: return                                  # REV12h: not in the mini-FPU
        if SHIFT.get(i) and i not in BITIDS:                     # REV15 new format: the immediates move by the extra bytes (prefix + register byte)
            ulist = [dict(k, ioff=k['ioff'] + SHIFT[i]) if 'ioff' in k else k for k in ulist]
        nxt = None
        for k in reversed(ulist[1:]):
            k = dict(k)
            if nxt is not None: k['more'] = 1; k['nxt'] = nxt
            v = uop(**k)
            if v not in memo:
                assert nextfree[0] < 1792, 'uop ROM full (chains up to 1791)'
                memo[v] = nextfree[0]; uops[nextfree[0]] = v; nextfree[0] += 1
            nxt = memo[v]
        k = dict(ulist[0])
        if nxt is not None: k['more'] = 1; k['nxt'] = nxt
        assert 256 + i not in (600, 601), ('uop 600 / 601 are the interrupt-entry chains', i)
        uops[256 + i] = uop(**k)
    D1 = dict(dF=1, fpos=1)                       # destination = b3[5:3]
    D0 = dict(dF=1, fpos=0)                       # destination = b3[2:0]
    MOV = dict(alu=ADD, use_imm=1, immz=1)        # result = operand A
    SZ = {'W': 1, 'L': 2}
    FULL = 2                                      # full register (32 bits)
    def duo(ids): return zip('WL', ids)
    # ---- REV13: three-operand ALU d, a, b (destination b3[5:3], source A b3[2:0], source B b2[5:3]); flags by size.
    #      The two-operand forms (ED 36..3F) are removed: "ADDL HL,BC" is assembled as ADDL HL,HL,BC (same length and time) ----
    for a, ids in ((ADD, (4, 5)), (ADC, (1, 2)), (SUB, (34, 35)), (SBC, (31, 32)), (AND, (107, 108)), (OR, (110, 111)), (XOR, (113, 114))):
        for s, i in duo(ids): chain(i, [dict(alu=a, aF=1, bF=1, bb2=1, wren=1, fwe=1, sz=SZ[s], **D1)])
    for s, i in duo((37, 38)): chain(i, [dict(alu=CP, aD=1, bF=1, fwe=1, sz=SZ[s], **D1)])                       # CPx: only flags
    for s, i in duo((18, 19)): chain(i, [dict(alu=INC, aD=1, wren=1, fwe=1, sz=SZ[s], **D1)])                    # INCx rr (C kept)
    for s, i in duo((7, 8)):   chain(i, [dict(alu=DEC, aD=1, wren=1, fwe=1, sz=SZ[s], **D1)])                    # DECx rr
    # ---- 1-bit shifts: SAR (reg in b3[2:0]); SHL, SHR, RLC, RRC (reg in b3[5:3]); B = 8-bit Z80 register ----
    for a, fp, ids in ((SAR, D0, (143, 144, 145)), (SHL, D1, (147, 148, 149)), (SHR, D1, (151, 152, 153)), (ROL, D1, (None, 156, 157)), (ROR, D1, (None, 160, 161))):
        for sz, i in enumerate(ids):
            if i is not None: chain(i, [dict(alu=a, aD=1, wren=1, fwe=1, sz=sz, r8=(1 if sz == 0 else 0), **fp)])
    # ---- bits: BIT/RES/SET n, tt (tt in b3[2:0]; n in b3[6:3] for W and b3[7:3] for L) ----
    for s, w, (ib, ir, ist) in (('W', 1, (126, 128, 130)), ('L', 2, (127, 129, 131))):
        chain(ib,  [dict(alu=AND, use_imm=1, immsel=2, isz=w, ioff=2, aD=1, fwe=1, fop=7, sz=SZ[s], **D0)])       # BIT: Z = bit is 0 (flags as Z80 BIT)
        chain(ir,  [dict(alu=AND, use_imm=1, immsel=3, isz=w, ioff=2, aD=1, wren=1, sz=SZ[s], **D0)])             # RES
        chain(ist, [dict(alu=OR,  use_imm=1, immsel=2, isz=w, ioff=2, aD=1, wren=1, sz=SZ[s], **D0)])             # SET
    # ---- REV13: (xy+rr) addressing, xy = IX / IY in b2[5:3] (source B), rr in b3[5:3]: TMP := rr + xy, then the access through TMP.
    #      Data register in b3[2:0] (8-bit forms: Z80 r code). 8-bit load: into T2, then into r through the ALU (high byte of B/D/H). ----
    PCI = 31                                      # REV13: register-file index 31 reads as the PC of the next instruction (r8032_core_min.v)
    # REV15: the base is fixed by the id (IX: 306..311, 425, 426; IY: 456..463): index rr in P1 (b4[7:4]), data register in P0 (b4[3:0])
    TOR8 = dict(alu=ADD, aI=ZERO, bI=T2, wren=1, sz=0, r8=1, fpos=0)                                             # r (b3[2:0]) := T2[7:0]
    for xr, ids in ((IX, (306, 307, 308, 309, 310, 311)), (IY, (456, 457, 458, 459, 460, 461))):
        EAX = dict(alu=ADD, aF=1, fpos=0, bI=xr, wren=1, dI=TMP, sz=FULL)                                        # TMP := rr + xy
        for s, ild, ist in (('W', ids[0], ids[2]), ('L', ids[1], ids[3])):
            z = SZ[s]
            chain(ild, [EAX, dict(rd=1, aI=TMP, immz=1, wren=1, sz=z, dF=1, fpos=0)])                            # LDx rr, (xy+rr')
            chain(ist, [EAX, dict(wr=1, aI=TMP, immz=1, bF=1, sz=z)])                                             # LDx (xy+rr'), rr
        chain(ids[4], [EAX, dict(rd=1, aI=TMP, immz=1, wren=1, sz=0, r8=1, fpos=0)])                             # LD r, (xy+rr)  (REV14: loaded straight into r)
        chain(ids[5], [EAX, dict(wr=1, aI=TMP, immz=1, bF=1, r8b=1, sz=0)])                                      # LD (xy+rr), r
    # ---- REV13: (PC+dd) addressing: address = PC of the next instruction + dd (signed 16 bits at offset 3); data register in b3[2:0] ----
    PE = dict(aI=PCI, ioff=3, isz=1, sext=1)
    for s, ild, ist in (('W', 312, 314), ('L', 313, 315)):
        z = SZ[s]
        chain(ild, [dict(rd=1, wren=1, sz=z, dF=1, fpos=0, **PE)])                                               # LDx rr, (PC+dd)
        chain(ist, [dict(wr=1, bF=1, sz=z, **PE)])                                                                # LDx (PC+dd), rr
    chain(316, [dict(rd=1, wren=1, sz=0, r8=1, fpos=0, **PE)])                                                   # LD r, (PC+dd)  (REV14: one uop)
    chain(317, [dict(wr=1, bF=1, r8b=1, sz=0, **PE)])                                                            # LD (PC+dd), r
    chain(318, [dict(alu=ADD, use_imm=1, wren=1, sz=FULL, dF=1, fpos=0, **PE)])                                  # LEAL rr, (PC+dd): rr := PC + dd
    # ---- REV14 ----
    IMM16 = dict(use_imm=1, ioff=3, isz=1)
    chain(322, [dict(aI=30, wren=1, sz=FULL, **MOV, **D1)])                                                      # RDCYC d (index 30 = clock counter)
    for i, a, z, sx in ((323, ADD, 1, 0), (324, ADD, 2, 1), (327, AND, 1, 0), (328, AND, 2, 0), (329, OR, 1, 0), (330, OR, 2, 0), (331, XOR, 1, 0), (332, XOR, 2, 0)):
        chain(i, [dict(alu=a, aF=1, wren=1, fwe=1, sz=z, sext=sx, **IMM16, **D1)])                              # op d, a, nn (L: ADD sign-, logic zero-extended)
    for i, z in ((325, 1), (326, 2)): chain(i, [dict(alu=CP, aF=1, fpos=1, fwe=1, sz=z, sext=1, **IMM16)])        # CPW / CPL a, nn
    chain(333, [dict(alu=ADD, aF=1, wren=1, sz=FULL, sext=1, **IMM16, **D1)])                                    # LEAL d, (a+dd): no flags
    chain(334, [dict(mdu=1, alu=4, aF=1, wren=1, fwe=1, sz=FULL, sext=1, **IMM16, **D1)])                        # MULL d, a, nn
    for k, (c, x) in enumerate(((2, 0), (1, 0), (4, 0), (3, 0), (6, 0), (5, 0), (0, 1), (7, 0))):              # NZ Z NC C PO PE P M
        chain(351 + k, [dict(aF=1, wren=1, sz=FULL, cond=c, condx=x, **MOV, **D1)])                              # CMOVL cc, d, a
    chain(359, [dict(rd=1, aF=1, immz=1, wren=1, sz=0, zx=1, **D1)])                                             # LDZB d, (a)
    chain(361, [dict(rd=1, aF=1, immz=1, wren=1, sz=1, zx=1, **D1)])                                             # LDZW d, (a)
    OD = [AX, BC, DE, HL, IX, IY]; RNG = [(f, l) for f in range(6) for l in range(f, 6)]
    for j, (f, l) in enumerate(RNG):                                                  # PUSHM / POPM: TMP walks the stack, SP is written last (restartable)
        ul = [dict(aI=SP, wren=1, dI=TMP, sz=FULL, **MOV)]
        for rg in OD[f:l + 1]: ul.append(dict(wr=1, aI=TMP, immc=1, isz=2, bI=rg, sz=2, wren=1, dI=TMP))
        chain(363 + j, ul + [dict(aI=TMP, wren=1, dI=SP, sz=FULL, **MOV)])
        ul = [dict(aI=SP, wren=1, dI=TMP, sz=FULL, **MOV)]
        rs = OD[f:l + 1][::-1]
        for q, rg in enumerate(rs):
            ul.append(dict(rd=1, aI=TMP, immz=1, wren=1, dI=rg, sz=2))
            ul.append(dict(alu=SUB, use_imm=1, immc=1, isz=2, aI=TMP, wren=1, dI=(SP if q == len(rs) - 1 else TMP), sz=FULL))
        chain(384 + j, ul)
    SH1 = dict(alu=SHL, aF=1, fpos=0, wren=1, dI=T2, sz=FULL); SH2 = dict(alu=SHL, aI=T2, wren=1, dI=T2, sz=FULL)  # T2 := rr << 1 (<< 2)
    for base, z, sc in ((405, 1, [SH1]), (409, 2, [SH1, SH2])):
        for q, x in enumerate((IX, IY)):
            ea = sc + [dict(alu=ADD, aI=T2, bI=x, wren=1, dI=TMP, sz=FULL)]
            chain(base + 2 * q, ea + [dict(rd=1, aI=TMP, immz=1, wren=1, sz=z, dF=1, fpos=0)])                  # LDx d, (xy+rr*k)
            chain(base + 2 * q + 1, ea + [dict(wr=1, aI=TMP, immz=1, bF=1, sz=z)])                               # LDx (xy+rr*k), d
    chain(416, [dict(alu=ADD, aI=ZERO, bF=1, wren=1, dI=29, sz=FULL)])                                           # ICINV (a): index 29 -> I-cache line
    chain(417, [dict(alu=ADD, aI=ZERO, bF=1, wren=1, dI=28, sz=FULL)])                                           # DCINV (a): index 28 -> D-cache line
    chain(418, [dict(wr=1, aI=SP, immc=1, isz=2, bpcn=1, sz=2, wren=1, dI=SP), dict(br=1, cond=0, rel=1, ioff=2, isz=1, sext=1)])                                        # CALLR nn (relative to the next instruction)
    A4 = lambda rg: dict(alu=SUB, use_imm=1, immc=1, isz=2, wren=1, dI=rg, aI=rg, sz=FULL)                       # rg += 4
    DBC = dict(alu=DEC, aI=BC, wren=1, dI=BC, sz=FULL, fwe=1, fmode=3)                                           # BC -= 1, PV := BC != 0
    RPT = dict(br=1, cond=5, tself=1, aI=ZERO)
    chain(419, [dict(rd=1, aI=HL, immz=1, wren=1, dI=TMP, sz=2, zx=1), dict(wr=1, aI=DE, immz=1, bI=TMP, sz=2), A4(HL), A4(DE), DBC, RPT])   # LDIRL
    chain(420, [dict(wr=1, aI=DE, immz=1, bI=AX, sz=2), A4(DE), DBC, RPT])                                      # FILLL
    chain(421, [dict(rd=1, aF=1, fpos=1, immz=1, wren=1, dI=T2, sz=2, zx=1), dict(alu=ADD, aF=1, fpos=0, bI=T2, wren=1, dI=TMP, fwe=1, sz=2),
                dict(wr=1, aF=1, fpos=1, immz=1, bI=TMP, sz=2), dict(aI=T2, wren=1, sz=2, **MOV, **D1)])         # XADDL d, (a)
    chain(422, [dict(alu=DEC, wren=1, aD=1, sz=FULL, tzw=1, **D0), dict(br=1, cond=2, condx=1, rel=1, ioff=3, isz=1, sext=1)])   # DJNZL r, nn
    for i, z in ((423, 1), (424, 2)):                                                  # MACW / MACL d, a, b: d := d + low(a * b)
        chain(i, [dict(mdu=1, alu=4, aF=1, fpos=1, bF=1, bb2=1, wren=1, dI=T2, sz=z, zx=1), dict(alu=ADD, aD=1, bI=T2, wren=1, fwe=1, sz=z, **D1)])
    for xr, (i1, i4) in ((IX, (425, 426)), (IY, (462, 463))):
        chain(i1, [dict(alu=ADD, aF=1, fpos=0, bI=xr, wren=1, sz=FULL, dF=1)])                                   # LDAL d, (xy+rr)
        chain(i4, [SH1, SH2, dict(alu=ADD, aI=T2, bI=xr, wren=1, sz=FULL, dF=1, fpos=0)])                        # LDAL d, (xy+rr*4)
    # REV15: moves between the 16 registers and IX / IY / SP (464 + 4k: LDL xy,a / LDL d,xy / LDL xy,n32 / LDAL xy,(xy+a))
    for k, xr in enumerate((IX, IY, SP)):
        b = 464 + 4 * k
        chain(b,     [dict(aF=1, fpos=1, wren=1, dI=xr, sz=FULL, **MOV)])                                         # LDL xy, a      (a = P0)
        chain(b + 1, [dict(aI=xr, wren=1, sz=FULL, **MOV, **D1)])                                                 # LDL d, xy      (d = P1)
        chain(b + 2, [dict(alu=ADD, use_imm=1, aI=ZERO, ioff=3, isz=2, wren=1, dI=xr, sz=FULL)])                  # LDL xy, n32    (ED 22 op n32)
        chain(b + 3, [dict(alu=ADD, aI=xr, bF=1, wren=1, dI=xr, sz=FULL)])                                        # LDAL xy, (xy+a): xy := xy + a, no flags
    # ---- REV14f: (SP+dd) (as (PC+dd) with SP), (SP+rr) (as (xy+rr) with SP), (PC+rr) (PC is read only on port A: one more uop) ----
    SE = dict(aI=SP, ioff=3, isz=1, sext=1)
    for s_, ild, ist in (('W', 433, 435), ('L', 434, 436)):
        chain(ild, [dict(rd=1, wren=1, sz=SZ[s_], dF=1, fpos=0, **SE)])                                          # LDx rr, (SP+dd)
        chain(ist, [dict(wr=1, bF=1, sz=SZ[s_], **SE)])                                                           # LDx (SP+dd), rr
    chain(437, [dict(rd=1, wren=1, sz=0, r8=1, fpos=0, **SE)])                                                   # LD r, (SP+dd)
    chain(438, [dict(wr=1, bF=1, r8b=1, sz=0, **SE)])                                                            # LD (SP+dd), r
    chain(439, [dict(alu=ADD, use_imm=1, wren=1, sz=FULL, dF=1, fpos=0, **SE)])                                  # LDAL rr, (SP+dd)
    EAS = [dict(alu=ADD, aF=1, fpos=0, bI=SP, wren=1, dI=TMP, sz=FULL)]                                          # TMP := rr + SP
    EAP = [dict(aI=PCI, wren=1, dI=TMP, sz=FULL, **MOV), dict(alu=ADD, aF=1, fpos=0, bI=TMP, wren=1, dI=TMP, sz=FULL)]   # TMP := rr + PC
    for base, ea in ((440, EAS), (448, EAP)):
        for s_, ild, ist in (('W', base, base + 2), ('L', base + 1, base + 3)):
            chain(ild, ea + [dict(rd=1, aI=TMP, immz=1, wren=1, sz=SZ[s_], dF=1, fpos=0)])                      # LDx rr, (SP/PC+rr')
            chain(ist, ea + [dict(wr=1, aI=TMP, immz=1, bF=1, sz=SZ[s_])])                                       # LDx (SP/PC+rr'), rr
        chain(base + 4, ea + [dict(rd=1, aI=TMP, immz=1, wren=1, sz=0, r8=1, fpos=0)])                          # LD r, (SP/PC+rr)
        chain(base + 5, ea + [dict(wr=1, aI=TMP, immz=1, bF=1, r8b=1, sz=0)])                                   # LD (SP/PC+rr), r
    chain(446, [dict(alu=ADD, aF=1, fpos=0, bI=SP, wren=1, sz=FULL, dF=1)])                                      # LDAL d, (SP+rr)
    chain(447, [SH1, SH2, dict(alu=ADD, aI=T2, bI=SP, wren=1, sz=FULL, dF=1, fpos=0)])                           # LDAL d, (SP+rr*4)
    chain(454, [EAP[0], dict(alu=ADD, aF=1, fpos=0, bI=TMP, wren=1, sz=FULL, dF=1)])                             # LDAL d, (PC+rr)
    chain(455, [SH1, SH2, dict(alu=ADD, aI=PCI, bI=T2, wren=1, sz=FULL, dF=1, fpos=0)])                          # LDAL d, (PC+rr*4)
    # ---- LDx: register, immediate, (rr'), (nnnn), (IX+dd), (IY+dd) ----
    for s, (rr, imm, ld, st, stabs, ldabs) in (('W', (77, 76, 75, 72, 67, 78)), ('L', (89, 88, 87, 84, 79, 90))):
        z = SZ[s]
        chain(rr,    [dict(aF=1, wren=1, sz=z, **MOV, **D1)])                                                     # LDx rr, rr'
        chain(imm,   [dict(alu=ADD, use_imm=1, aI=ZERO, ioff=3, isz=z, wren=1, sz=z, **D1)])                      # LDx rr, immediate
        chain(ld,    [dict(rd=1, aF=1, immz=1, wren=1, sz=z, **D1)])                                              # LDx rr, (rr')
        chain(st,    [dict(wr=1, aF=1, fpos=0, immz=1, bF=1, sz=z)])                                              # LDx (rr), rr'   (address b3[5:3], data b3[2:0])
        chain(stabs, [dict(aF=1, fpos=0, wren=1, dI=TMP, sz=FULL, **MOV), dict(wr=1, aI=ZERO, ioff=3, isz=2, bI=TMP, sz=z)])   # LDx (nnnn), rr    (32-bit address)
        chain(ldabs, [dict(rd=1, aI=ZERO, ioff=3, isz=2, wren=1, sz=z, **D1)])                                    # LDx rr, (nnnn)
    for s, x, (st, sti, ld) in (('W', IX, (68, 69, 73)), ('W', IY, (70, 71, 74)), ('L', IX, (80, 81, 85)), ('L', IY, (82, 83, 86))):
        z = SZ[s]; ea = dict(aI=x, ioff=3, isz=1, sext=1)                                                         # address = IX/IY + dd (signed 16 bits)
        chain(st,  [dict(aF=1, fpos=0, wren=1, dI=TMP, sz=FULL, **MOV), dict(wr=1, bI=TMP, sz=z, **ea)])          # LDx (IX+dd), rr
        chain(sti, [dict(alu=ADD, use_imm=1, aI=ZERO, ioff=5, isz=z, wren=1, dI=TMP, sz=FULL), dict(wr=1, bI=TMP, sz=z, **ea)])   # LDx (IX+dd), immediate
        chain(ld,  [dict(rd=1, wren=1, sz=z, **ea, **D1)])                                                        # LDx rr, (IX+dd)
    # ---- 32-bit stack (SP): the write to [SP-4] comes before changing SP (restartable) ----
    def spadj(z, a): return dict(alu=a, use_imm=1, immc=1, isz=z, wren=1, dI=SP, aI=SP, sz=FULL)                  # ADD: SP - n ; SUB: SP + n
    chain(103, [dict(rd=1, aI=SP, immz=1, wren=1, sz=2, **D0), spadj(2, SUB)])                                   # POPL rr
    chain(105, [dict(wr=1, aI=SP, immc=1, isz=2, bF=1, sz=2, wren=1, dI=SP)])   # OPT4: the store writes SP-4 back (one uop)                                    # PUSHL rr
    # ---- branches ----
    CCF = dict(ccf=1)
    chain(134, [dict(br=1, cond=0, rel=1, ioff=2, isz=1, sext=1)])                                                # JRW nn
    chain(133, [dict(br=1, rel=1, ioff=3, isz=1, sext=1, **CCF)])                                                 # JRW cc, nn
    chain(132, [dict(alu=DEC, wren=1, dI=BC, aD=1, sz=1, tzw=1), dict(br=1, cond=2, condx=1, rel=1, ioff=2, isz=1, sext=1)])   # DJNZW nn: BC (16 bits) := BC - 1 without flags; jumps if BC != 0
    chain(138, [dict(br=1, cond=0, tabs=1, aI=ZERO, ioff=2, isz=2)])                                              # JPL nnnn
    chain(137, [dict(br=1, tabs=1, aI=ZERO, ioff=3, isz=2, **CCF)])                                               # JPL cc, nnnn
    chain(135, [dict(br=1, cond=0, aF=1, fpos=0, immz=1)])                                                        # JPL (vv)      vv = b3[5:3]
    chain(136, [dict(br=1, aF=1, fpos=1, immz=1, **CCF)])                                                         # JPL cc, (vv)  vv = b3[2:0]
    # ---- calls and returns (4-byte return address) ----
    SKIP = dict(br=1, rel=1, immz=1, ccf=1, ccinv=1, altinv=1)                                                    # false condition: skips the rest of the chain
    push = [dict(wr=1, aI=SP, immc=1, isz=2, bpcn=1, sz=2, wren=1, dI=SP)]   # OPT4: one uop
    jreg = [dict(br=1, cond=0, aF=1, fpos=1, immz=1)]                                                             # target = register b3[2:0]
    chain(118, push + [dict(br=1, cond=0, tabs=1, aI=ZERO, ioff=2, isz=2)])                                       # CALLL nnnn
    chain(116, push + jreg)                                                                                       # CALLL (rr)
    chain(117, [SKIP] + push + jreg)                                                                              # CALLL cc, (rr)
    rseq = [dict(rd=1, aI=SP, immz=1, wren=1, dI=TMP, sz=2, zx=1), spadj(2, SUB), dict(br=1, cond=0, aI=TMP, immz=1)]
    chain(124, rseq)                                                                                              # RETL
    chain(122, [SKIP] + rseq)                                                                                     # RETL cc
    # ---- multiplication (R800 MLTUB: ED C1..F9; MLTUW HL,BC / HL,SP: ED C3 / F3; others: tt 001 rrr) and division ----
    def START(op, z, **k): return dict(mdu=1, alu=op, sz=z, fwe=1, **k)                    # op: 0 MULU, 1 MULS, 2 DIVU, 3 DIVS
    def READ(sel, d, z, **k): return dict(mdu=1, alu=8 | sel, wren=1, dI=d, sz=z, **k)  # sel: 0 low/quotient, 1 high/remainder, 2 product[31:16]
    def SETHI(a, z, **k): return dict(mdu=1, alu=16, aI=a, sz=z, **k)
    chain(25, [START(0, 0, aI=AX, r8b=1, bb2=1), READ(0, HL, 1)])                                                 # MLTUB A,u    -> HL = A * u
    chain(26, [START(0, 1, aI=HL, bI=BC), READ(0, HL, 1), READ(2, DE, 1)])                                        # MLTUW HL,BC  -> DE:HL
    chain(27, [START(0, 1, aI=HL, bI=SP), READ(0, HL, 1), READ(2, DE, 1)])                                        # MLTUW HL,SP
    for sg, (ib, iw, il) in ((0, (None, 28, 29)), (1, (21, 22, 23))):
        if ib: chain(ib, [START(sg, 0, aI=AX, r8b=1), READ(0, AX, 1)])                                            # MLTSB AL,u   -> AX (16 bits)
        chain(iw, [START(sg, 1, aI=HL, bF=1), READ(0, HL, 1), READ(2, DE, 1)])                                    # MLTxW HL,rr  -> DE:HL
        chain(il, [START(sg, 2, aI=AX, bF=1), READ(0, AX, 2), READ(1, DE, 2)])                                    # MLTxL DE:AX,rr -> DE:AX = AX * rr (64 bits)
    # REV13: MULW / MULL d, a, b: d := low half of a * b (unsigned; the flags are those of MLTUW / MLTUL); a = b3[2:0], b = b2[5:3]
    # REV14: one uop (alu = 4: low-half multiply, the triggering uop writes the result); flags S, Z of the result, C = PV = 0
    for z, i in ((1, 304), (2, 305)):
        chain(i, [dict(mdu=1, alu=4, aF=1, bF=1, bb2=1, wren=1, fwe=1, sz=z, **D1)])
    for sg, (ib, iw, il) in ((0, (14, 15, 16)), (1, (10, 11, 12))):
        chain(ib, [SETHI(AX, 0, ashr8=1), START(2 | sg, 0, aI=AX, r8b=1), READ(0, AX, 0), READ(1, AX, 0, hb=1)])  # DIVxB AX,t   -> AL = quotient, AH = remainder
        chain(iw, [SETHI(DE, 1), START(2 | sg, 1, aI=AX, bF=1), READ(0, AX, 1), READ(1, DE, 1)])                  # DIVxW DE:AX  -> AX = quotient, DE = remainder (16 bits)
        chain(il, [SETHI(DE, 2), START(2 | sg, 2, aI=AX, bF=1), READ(0, AX, 2), READ(1, DE, 2)])                  # DIVxL DE:AX  -> AX = quotient, DE = remainder (32 bits)
    # ---- control registers, TLB, swap and compare-and-swap ----
    chain(180, [dict(aF=1, fpos=1, crd=1, crk=1, wren=1, sz=FULL, priv=1, **MOV)])                                        # LDCR kk,rr : CR[kk] := rr
    chain(181, [dict(cra=1, crk=1, dF=1, fpos=0, wren=1, sz=FULL, priv=1, **MOV)])                                        # STCR rr,kk : rr := CR[kk]
    chain(186, [dict(alu=ADD, aI=ZERO, bF=1, wren=1, dI=48, sz=FULL, priv=1)])                                     # PGINV (uu) : TLB flush by address (= write CR16)
    z = 2
    chain(187, [dict(aF=1, fpos=0, wren=1, dI=T2, sz=FULL, **MOV), dict(rd=1, aF=1, fpos=1, immz=1, wren=1, dI=TMP, sz=z, zx=1),   # XCHGL rr,(rr')
               dict(wr=1, aF=1, fpos=1, immz=1, bI=T2, sz=z), dict(aI=TMP, wren=1, sz=z, **MOV, **D1)])
    chain(189, [dict(rd=1, aF=1, fpos=0, immz=1, wren=1, dI=TMP, sz=z, zx=1), dict(alu=CP, aI=AX, bI=TMP, fwe=1, sz=z),         # CASL (rr'),rr: if (rr') == AX:
               dict(aI=TMP, wren=1, dI=AX, sz=z, **MOV), dict(br=1, rel=1, immz=1, cond=2, altinv=1),                         #   (rr') := rr, Z = 1 ; else AX := (rr'), Z = 0
               dict(wr=1, aF=1, fpos=0, immz=1, bF=1, sz=z)])
    # ---- system (PRIVILEGE_MODEL.txt). CR: 10 = index 42 (IE), 13 = 45 (EPC), 14 = 46 (MMU/TE), 18 = 50 (mode) ----
    CR10, CR13, CR14, CR18 = 42, 45, 46, 50
    chain(292, [dict(alu=ADD, use_imm=1, immz=1, wren=1, dI=AX, cra=1, sz=FULL, priv=1)])                         # MFCR n (ED 0A n): AX := CR[n]
    chain(293, [dict(alu=ADD, use_imm=1, immz=1, wren=1, crd=1, aI=AX, sz=FULL, priv=1)])                         # MTCR n (ED 0C n): CR[n] := AX
    chain(182, [dict(scall=1)])                                                                                   # SCALL n: exception cause 5, CR12 = n, EPC = next instruction
    chain(183, [dict(alu=SHR, aI=CR18, wren=1, dI=CR18, sz=FULL, priv=1), dict(br=1, cond=0, aI=CR13, immz=1, misc=3)])   # SYSRT: mode := previous; IFF1 := IFF2; PC := EPC
    chain(175, [dict(alu=INC, aI=ZERO, wren=1, dI=CR18, sz=FULL, priv=1), dict(br=1, cond=0, aF=1, fpos=1, immz=1)])   # JP USER,(a): mode := user; PC := a (REV15: P0)
    chain(176, [dict(alu=AND, use_imm=1, immsel=3, ioff=1, aI=CR14, wren=1, dI=TMP, sz=FULL, priv=1),             # PROT 0 / PROT 1 (ED 00 / ED 01): turns the MMU off / on
                dict(alu=ADD, use_imm=1, aI=ZERO, ioff=1, isz=0, wren=1, dI=T2, sz=FULL), dict(alu=OR, aI=TMP, bI=T2, wren=1, dI=CR14, sz=FULL)])   #   (CR14 bit 0 := bit 0 of the opcode)
    Z0 = lambda d: dict(aI=ZERO, wren=1, dI=d, sz=FULL, **MOV)
    chain(177, [dict(priv=1, **Z0(CR14)), Z0(CR18), Z0(CR10), dict(br=1, cond=0, tabs=1, aI=ZERO, immz=1)])       # RESET: MMU off, supervisor, IE = 0, PC := 0
    chain(178, [dict(br=1, cond=0, tself=1, aI=ZERO, priv=1)])                                                    # STDBY: waits for an interrupt (repeats itself, like HALT)
    # (id 179, WAKE, removed in REV7b: single core, the opcode ED 23 is undefined)
    if False: chain(179, [dict(priv=1)])                                                                                    # WAKE: NOP (single core)
    chain(53, [dict(alu=INC, aI=ZERO, wren=1, dI=49, sz=FULL, priv=1), dict(br=1, cond=0, rel=1, immz=1)])         # FLUSH: flushes the whole TLB (CR17 := 1) and the pipeline
    # context: block of 16 4-byte words at (uu): AX BC DE HL IX IY SP F N0..N7 (the visible registers; the alternate set and EXX are not included)
    CTX = [AX, BC, DE, HL, IX, IY, SP, None] + list(range(16, 24))
    PTR = dict(alu=ADD, aI=ZERO, bF=1, wren=1, dI=TMP, sz=FULL)                                                   # TMP := uu (b3[2:0])
    NEXT = dict(alu=SUB, use_imm=1, immc=1, isz=2, wren=1, dI=TMP, aI=TMP, sz=FULL)                               # TMP := TMP + 4
    sv = [PTR]; ld = [PTR]
    for k, rg in enumerate(CTX):
        sv.append(dict(wr=1, aI=TMP, immz=1, sz=2, **(dict(bfl=1) if rg is None else dict(bI=rg))))
        if rg is None: ld += [dict(rd=1, aI=TMP, immz=1, wren=1, dI=T2, sz=2), dict(aI=T2, sz=0, fwe=1, fop=6, **MOV)]
        else: ld.append(dict(rd=1, aI=TMP, immz=1, wren=1, dI=rg, sz=2))
        if k < len(CTX) - 1: sv.append(NEXT); ld.append(NEXT)
    chain(191, sv)                                                                                                # SVCTX (uu)
    chain(192, ld)                                                                                                # LDCTX (uu)
    # ---- FPU (same commands and encodings as the R8064: an R8032 FPU program runs unchanged there). The unit (08_fpu/rtl/fpu_u32.v) does the arithmetic;
    #      the uop delivers the command (dI field), n (instruction byte at ioff) and the memory data. 32-bit datapath: a 64-bit operand is staged as
    #      FMID (bits 63:32) + the A operand of the firing uop (bits 31:0); an 80-bit one also stages FHI (bits 79:64). Results are read 32 bits at a time.
    #      Memory operands at (HL), little-endian: 4 bytes (FLD32/FST32), 8 bytes (FILD/FIST, FLD64/FST64, FLDM/FSTM), 10 bytes (FLD80/FST80). ----
    def FX(cmd, ioff=1, **k): return dict(mdu=1, fpu=1, alu=0, dI=cmd, use_imm=1, ioff=ioff, isz=0, sz=FULL, **k)  # fires and waits
    def FRD(sel, d): return dict(mdu=1, fpu=1, alu=8 | sel, wren=1, dI=d, sz=FULL)                                  # reads r0[31:0] (0), r0[63:32] (1), r1 (3)
    def FHI(a): return dict(mdu=1, fpu=1, alu=16, aI=a, sz=FULL)                                                   # stages bits 79:64
    def FMID(a): return dict(mdu=1, fpu=1, alu=17, aI=a, sz=FULL)                                                  # stages bits 63:32
    K1, K2, K3, POP = 16, 32, 48, 32 | 8
    LDM = dict(rd=1, aI=HL, immz=1, wren=1, dI=TMP, sz=FULL)                                                       # TMP := (HL)
    STM = dict(wr=1, aI=HL, immz=1, sz=FULL, bI=TMP)                                                               # (HL) := TMP
    HL4 = dict(alu=SUB, use_imm=1, immc=1, isz=2, wren=1, dI=T3, aI=HL, sz=FULL)                                   # T3 := HL + 4
    T34 = dict(alu=SUB, use_imm=1, immc=1, isz=2, wren=1, dI=T3, aI=T3, sz=FULL)                                   # T3 := T3 + 4
    RD3 = lambda d, z: dict(rd=1, aI=T3, immz=1, wren=1, dI=d, sz=z, zx=1)                                         # d := (T3)
    WR3 = lambda r, z: dict(wr=1, aI=T3, immz=1, sz=z, bI=r)                                                       # (T3) := r
    L64 = [LDM, HL4, RD3(T2, FULL), FMID(T2)]                                                                      # 8 bytes at (HL): low word in TMP, high word staged
    S64 = lambda c: [FX(c), FRD(0, TMP), STM, FRD(1, T2), HL4, WR3(T2, FULL)]                                      # converts, then writes 8 bytes at (HL)
    chain(195, [FX(0, ioff=2)]); chain(63, [FX(1)]); chain(54, [FX(2)]); chain(42, [FX(3)])                        # FADD / FSUB / FMUL / FDIV ST0,STn
    chain(302, [FX(14, ioff=2, aI=AX)]); chain(303, [FX(15, ioff=2, aI=AX)])                                       # REV12u: FADDK / FSUBK ST0,STn (k = A: din[7:0])
    chain(59, [FX(4)]); chain(203, [FX(8)]); chain(199, [FX(5, ioff=2)]); chain(40, [FX(K1 | 5)])                  # FSQRT, FRINT, FCOM STn, FCOPP
    chain(197, [FX(K2 | 0, ioff=2)]); chain(196, [FX(K2 | 1, ioff=2)]); chain(198, [FX(K2 | 2, ioff=2)])           # FLD STn, FXCH STn, FSTP STn
    chain(200, [FX(K2 | 3)]); chain(201, [FX(K2 | 4)]); chain(43, [FX(K2 | 5)])                                    # FCHS, FABS, FINIT
    chain(202, [FX(K2 | 10)]); chain(51, [FX(K2 | 11)]); chain(50, [FX(K2 | 12)])                                  # FLD1, FLDZ, FLDPI
    chain(47, [FX(K2 | 13)]); chain(48, [FX(K2 | 14)]); chain(49, [FX(K2 | 15)])                                   # FLDL2, FLDLG, FLDLN
    chain(62, [FX(K2 | 9), FRD(0, T2), dict(aI=T2, sz=0, fwe=1, fop=6, **MOV)])                                    # FSTSW: F := {0, C3, 0, 0, 0, C2, 0, C0}
    chain(204, L64 + [FX(6, aI=TMP)]); chain(205, [LDM, FX(9, aI=TMP)]); chain(206, L64 + [FX(10, aI=TMP)])        # FILD, FLD32, FLD64 (HL)
    chain(299, L64 + [FX(K1 | 8, aI=TMP)])                                                                         # FLDM (HL): MSX double
    chain(46, L64 + [T34, RD3(T2, 1), FHI(T2), FX(K2 | 6, aI=TMP)])                                                # FLD80 (HL)
    # stores: the value is converted, written and ONLY THEN the stack moves (a page fault on a write restarts the instruction with the stack intact)
    chain(44, S64(7)); chain(45, S64(7) + [FX(POP)])                                                               # FIST, FISTP (HL): 64-bit integer
    chain(207, [FX(11), FRD(0, TMP), STM]); chain(208, [FX(11), FRD(0, TMP), STM, FX(POP)])                        # FST32, FSP32
    chain(209, S64(12)); chain(210, S64(12) + [FX(POP)])                                                           # FST64, FSP64
    chain(300, S64(K1 | 9)); chain(301, S64(K1 | 9) + [FX(POP)])                                                   # FSTM, FSPM (HL): MSX double
    ST80 = S64(K2 | 7) + [FRD(3, T2), T34, WR3(T2, 1)]
    chain(60, ST80); chain(61, ST80 + [FX(POP)])                                                                   # FST80, FSTP8 (HL)
    # transcendentals, remainders, power: internal programs of the unit (08_fpu/ref/gen_fpu_prog2.py); the uop only fires
    for i, c in ((57, 4), (41, 5), (58, 6), (64, 7), (52, 8), (66, 9), (65, 10), (55, 11), (56, 12), (296, 13), (297, 14), (298, 15)):
        chain(i, [FX(K3 | c)])                                     # FSIN FCOS FSINC FTAN FLN FYL2X FYL2P FREM FREM1 FATN FEXP FPOW
    # FSAVE / FRSTR (uu): 8 bytes of state {empties [23:16], status word [15:0]} + 8 PHYSICAL 10-byte registers (88 bytes, same layout as the R8064).
    # FSAVE does not change the FPU. TMP = pointer (uu = b3[2:0]).
    PTR = dict(alu=ADD, aI=ZERO, bF=1, wren=1, dI=TMP, sz=FULL)
    P4 = dict(alu=SUB, use_imm=1, immc=1, isz=2, wren=1, dI=TMP, aI=TMP, sz=FULL)                                  # TMP += 4
    P2 = dict(alu=SUB, use_imm=1, immc=1, isz=1, wren=1, dI=TMP, aI=TMP, sz=FULL)                                  # TMP += 2
    WT = lambda r, z: dict(wr=1, aI=TMP, immz=1, sz=z, bI=r)
    RT = lambda d, z: dict(rd=1, aI=TMP, immz=1, wren=1, dI=d, sz=z, zx=1)
    sv = [PTR, FX(K3 | 0), FRD(0, T2), WT(T2, FULL), P4, FRD(1, T2), WT(T2, FULL), P4]
    ld = [PTR, RT(T2, FULL), FX(K3 | 2, aI=T2), P4, P4]
    for k in range(8):
        sv += [FX(K3 | 1), FRD(0, T2), WT(T2, FULL), P4, FRD(1, T2), WT(T2, FULL), P4, FRD(3, T2), WT(T2, 1), P2]
        ld += [RT(T3, FULL), P4, RT(T2, FULL), FMID(T2), P4, RT(T2, 1), FHI(T2), FX(K3 | 3, aI=T3), P2]
    chain(193, sv); chain(194, ld)
    # ---- 16/32-bit I/O on ONE port (C): successive bytes, least significant first (lane k in ioff = u[41:39] with immz) ----
    T2_ = 12
    for z, ii, io in ((1, 163, 166), (2, 164, 167)):
        nb = {1: 2, 2: 4}[z]
        rdk = lambda k, d: dict(iord=1, wren=1, dI=d, aI=BC, immz=1, ioff=k, sz=FULL, zx=1)
        ul = [rdk(0, T2_)]
        for k in range(1, nb): ul += [rdk(k, TMP), dict(alu=OR, aI=T2_, bI=TMP, wren=1, dI=T2_, sz=FULL)]
        ul += [dict(aI=T2_, wren=1, sz=z, **MOV, **D1)]                          # rr := accumulated (only at the end: rr may be BC)
        chain(ii, ul)                                                           # INx rr,(C)
        ol = [dict(aF=1, fpos=0, wren=1, dI=T2_, sz=z, zx=1, **MOV)]            # copies rr (b3[5:3]) to T2
        for k in range(nb): ol.append(dict(iowr=1, aI=BC, immz=1, ioff=k, bI=T2_))
        chain(io, ol)                                                           # OUTx (C),rr
    return nextfree[0]
