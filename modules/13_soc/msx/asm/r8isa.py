# r8isa.py - R8032 instruction set for the R8032AS assembler: keywords, operand patterns and encoding templates.
# Single source of truth: gen_table.py turns it into r8tab.asm (the table used by R8032AS.COM on the MSX), asmref.py (host
# reference assembler) uses it directly, verify_rom.py checks every ED extension against the decode ROMs of the RTL and
# verify_z80.py checks the Z80/R800 base set against sjasmplus.
#
# Operand patterns (strings):
#   'A','HL','AF\'','DX:AX',...   keyword (aliases share one keyword)         '(HL)','(C)','(SP)'...  indirect keyword
#   u4     BC DE HL AX (code 0-3, JP USER)
#   r      8-bit register B C D E H L A (code 0-5,7)    r-hl  same without H and L     xh  IXH IXL IYH IYL (prefix + code 4/5)
#   ss     BC DE HL SP (Z80 code 0-3)                    qq    BC DE HL AF (code 0-3)  xy  IX or IY (prefix)
#   rr     R8032 32-bit register BC DE IY HL IX AX (code 0,2,3,4,5,7; also N0-N7, BC' DE' HL' AX'; the set is taken
#          from the decode ROM)                          (rr)  the same, indirect
#   cc     NZ Z NC C PO PE P M                           jcc   NZ Z NC C (JR)
#   n nn n32   immediate of 1/2/4 bytes                  e ee  relative 8/16 bits     (n) (nn) (a32)  absolute address 1/2/4 bytes
#   (xy+d) IX/IY + 8-bit displacement                    (qxy+dd)  IX/IY + 16-bit displacement (ED-page forms)
#   (IX+rr) (IY+rr)  IX/IY + register (REV13)             (PC+dd)   PC of the next instruction + 16-bit displacement (REV13)
#   (IX+rr*2) (IY+rr*2) (IX+rr*4) (IY+rr*4)  IX/IY + register scaled by 2 / 4 (REV14)
#   b3 b4 b5  bit number 0-7 / 0-15 / 0-31               k5   control register 0-31   rst  RST vector
# R8032: no Q-size (64-bit) forms; REV12h: mini-FPU (BCD) subset of the FPU forms; absolute ED addresses are 32 bits.
#   =N     constant expression equal to N (IM 0, PROT 1...)
# Template items:  XX literal byte | B|1<<3|2  byte B with operand codes shifted in | E  ED (+ bank prefix when banked
#   registers are used) | P1 P2 DD/FD prefix of an operand | I1:n immediate | R1:n relative | D1:n displacement
KW = {}           # name -> attributes
def kw(names, **a):
    names = names.split()
    a['id'] = names[0]
    for n in names: KW[n] = a
R8 = dict(B=0, C=1, D=2, E=3, H=4, L=5, A=7)
for n, c in R8.items(): kw(n, r8=c)
KW['C']['cc'] = 3
kw('I'); kw('R'); kw('F')
kw('IXH', xh=(0xDD, 4)); kw('IXL', xh=(0xDD, 5)); kw('IYH', xh=(0xFD, 4)); kw('IYL', xh=(0xFD, 5))
# REV15: 'rr' = 4-bit register code of the new-format extensions: AX 0, BC 1, DE 2, HL 3, AX' 4, BC' 5, DE' 6, HL' 7, R0..R7 8..15
# (R0..R7 = the former bank registers N0..N7, names kept as aliases). IX and IY are not 'rr' registers any more (only bases / xy).
kw('BC LBC', rr=1, z16=0, qq=0, u4=0); kw('DE LDE', rr=2, z16=1, qq=1, u4=1); kw('HL LHL', rr=3, z16=2, qq=2, u4=2)
kw('SP LSP', z16=3); kw('AF', qq=3); kw("AF'")
kw('IX LIX', xy=0xDD); kw('IY LIY', xy=0xFD); kw('AX LAX', rr=0, u4=3)
for i in range(8): kw('R%d N%d' % (i, i), rr=8 + i)
kw("BC'", rr=5); kw("DE'", rr=6); kw("HL'", rr=7); kw("AX'", rr=4)
for n, c in dict(NZ=0, Z=1, NC=2, PO=4, PE=5, P=6, M=7).items(): kw(n, cc=c)
kw('DE:AX DX:AX'); kw('LDE:LAX'); kw('PC'); kw('USER'); kw('AL'); kw('ON'); kw('OFF')
for i in range(8): kw('ST%d' % i, st=i)       # REV12h: mini-FPU stack registers
BANKPFX = {1: 0x0E, 2: 0x0D, 3: 0x0B}

FORMS = []        # (mnemonic, [patterns], [template items], options)
def F(mn, ops, tpl, **o):
    for m in mn.split():
        FORMS.append((m, [x for x in ops.split(',') if x] if ops else [], tpl.split(), o))

# ======================================================================= Z80 / R800 base set
ALU = dict(ADD=0, ADC=1, SUB=2, SBC=3, AND=4, XOR=5, OR=6, CP=7)
for m, k in ALU.items():
    for pre in ('A,', ''):
        F(m, pre + 'r', '%02X|1' % (0x80 | k << 3) if not pre else '%02X|2' % (0x80 | k << 3))
        F(m, pre + 'xh', 'P%d %02X|%d' % ((2, 0x80 | k << 3, 2) if pre else (1, 0x80 | k << 3, 1)))
        F(m, pre + '(HL)', '%02X' % (0x86 | k << 3))
        F(m, pre + '(xy+d)', ('P2 %02X D2:1' if pre else 'P1 %02X D1:1') % (0x86 | k << 3))
        F(m, pre + 'n', ('%02X I2:1' if pre else '%02X I1:1') % (0xC6 | k << 3))
F('ADD', 'HL,ss', '09|2<<4'); F('ADC', 'HL,ss', 'E 4A|2<<4', bank=1); F('SBC', 'HL,ss', 'E 42|2<<4', bank=1)
for p, c in (('BC', 0), ('DE', 1), ('SP', 3)): F('ADD', 'xy,' + p, 'P1 %02X' % (0x09 | c << 4))
F('ADD', 'xy,xy', 'P1 29', same=1)
for m, k in (('INC', 4), ('DEC', 5)):
    F(m, 'r', '%02X|1<<3' % k); F(m, 'xh', 'P1 %02X|1<<3' % k); F(m, '(HL)', '%02X' % (0x30 | k)); F(m, '(xy+d)', 'P1 %02X D1:1' % (0x30 | k))
    F(m, 'ss', '%02X|1<<4' % (0x03 if m == 'INC' else 0x0B)); F(m, 'xy', 'P1 %02X' % (0x23 if m == 'INC' else 0x2B))
# 8-bit loads
F('LD', 'r,r', '40|1<<3|2'); F('LD', 'r-hl,xh', 'P2 40|1<<3|2'); F('LD', 'xh,r-hl', 'P1 40|1<<3|2'); F('LD', 'xh,xh', 'P1 40|1<<3|2', same=1)
F('LD', 'r,n', '06|1<<3 I2:1'); F('LD', 'xh,n', 'P1 06|1<<3 I2:1')
F('LD', 'r,(HL)', '46|1<<3'); F('LD', 'r,(xy+d)', 'P2 46|1<<3 D2:1'); F('LD', '(HL),r', '70|2'); F('LD', '(xy+d),r', 'P1 70|2 D1:1')
F('LD', '(HL),n', '36 I2:1'); F('LD', '(xy+d),n', 'P1 36 D1:1 I2:1')
F('LD', 'A,(BC)', '0A'); F('LD', 'A,(DE)', '1A'); F('LD', 'A,(nn)', '3A I2:2'); F('LD', '(BC),A', '02'); F('LD', '(DE),A', '12'); F('LD', '(nn),A', '32 I1:2')
F('LD', 'A,I', 'ED 57'); F('LD', 'A,R', 'ED 5F'); F('LD', 'I,A', 'ED 47'); F('LD', 'R,A', 'ED 4F')
# 16-bit loads
F('LD', 'ss,nn', '01|1<<4 I2:2'); F('LD', 'xy,nn', 'P1 21 I2:2')
F('LD', 'HL,(nn)', '2A I2:2'); F('LD', 'xy,(nn)', 'P1 2A I2:2'); F('LD', 'ss,(nn)', 'E 4B|1<<4 I2:2', bank=1)
F('LD', '(nn),HL', '22 I1:2'); F('LD', '(nn),xy', 'P2 22 I1:2'); F('LD', '(nn),ss', 'E 43|2<<4 I1:2', bank=1)
F('LD', 'SP,HL', 'F9'); F('LD', 'SP,xy', 'P2 F9')
F('PUSH', 'qq', 'C5|1<<4'); F('PUSH', 'xy', 'P1 E5'); F('POP', 'qq', 'C1|1<<4'); F('POP', 'xy', 'P1 E1')
# exchanges and blocks
F('EX', 'DE,HL', 'EB'); F('EX', "AF,AF'", '08'); F('EX', 'AF,AF', '08'); F('EXX', '', 'D9'); F('EX', '(SP),HL', 'E3'); F('EX', '(SP),xy', 'P2 E3')
for m, c in dict(LDI=0xA0, CPI=0xA1, INI=0xA2, OUTI=0xA3, LDD=0xA8, CPD=0xA9, IND=0xAA, OUTD=0xAB,
                 LDIR=0xB0, CPIR=0xB1, INIR=0xB2, OTIR=0xB3, LDDR=0xB8, CPDR=0xB9, INDR=0xBA, OTDR=0xBB).items():
    F(m, '', 'ED %02X' % c)
# general purpose
for m, c in dict(DAA='27', CPL='2F', CCF='3F', SCF='37', NOP='00', HALT='76', DI='F3', EI='FB', RLCA='07', RLA='17', RRCA='0F', RRA='1F').items():
    F(m, '', c)
F('NEG', '', 'ED 44'); F('IM', '=0', 'ED 46'); F('IM', '=1', 'ED 56'); F('IM', '=2', 'ED 5E')
F('RLD', '', 'ED 6F'); F('RRD', '', 'ED 67'); F('RETI', '', 'ED 4D'); F('RETN', '', 'ED 45')
# rotations, shifts and bits (CB page)
for m, k in dict(RLC=0, RRC=1, RL=2, RR=3, SLA=4, SRA=5, SLL=6, SLI=6, SRL=7).items():
    F(m, 'r', 'CB %02X|1' % (k << 3)); F(m, '(HL)', 'CB %02X' % (k << 3 | 6)); F(m, '(xy+d)', 'P1 CB D1:1 %02X' % (k << 3 | 6))
    F(m, '(xy+d),r', 'P1 CB D1:1 %02X|2' % (k << 3))
for m, k in dict(BIT=1, RES=2, SET=3).items():
    F(m, 'b3,r', 'CB %02X|1<<3|2' % (k << 6)); F(m, 'b3,(HL)', 'CB %02X|1<<3' % (k << 6 | 6)); F(m, 'b3,(xy+d)', 'P2 CB D2:1 %02X|1<<3' % (k << 6 | 6))
    if m != 'BIT': F(m, 'b3,(xy+d),r', 'P2 CB D2:1 %02X|1<<3|3' % (k << 6))
# jumps, calls, returns
F('JP', 'nn', 'C3 I1:2'); F('JP', 'cc,nn', 'C2|1<<3 I2:2'); F('JP', '(HL)', 'E9'); F('JP', '(xy)', 'P1 E9')
F('JR', 'e', '18 R1:1'); F('JR', 'jcc,e', '20|1<<3 R2:1'); F('DJNZ', 'e', '10 R1:1')
F('CALL', 'nn', 'CD I1:2'); F('CALL', 'cc,nn', 'C4|1<<3 I2:2'); F('RET', '', 'C9'); F('RET', 'cc', 'C0|1<<3'); F('RST', 'rst', 'C7|1<<3')
# I/O
F('IN', 'A,(n)', 'DB I2:1'); F('IN', 'r,(C)', 'ED 40|1<<3'); F('IN', 'F,(C)', 'ED 70'); F('IN', '(C)', 'ED 70')
F('OUT', '(n),A', 'D3 I1:1'); F('OUT', '(C),r', 'ED 41|2<<3'); F('OUT', '(C),=0', 'ED 71')
# R800 multiplications (also with their R8032 names, below)
F('MULUB MLTUB', 'A,r', 'ED C1|2<<3'); F('MULUW MLTUW', 'HL,BC', 'ED C3'); F('MULUW MLTUW', 'HL,SP', 'ED F3')

# ======================================================================= R8032 extensions (ED page; id = instr_ids.csv)
def X(mn, ops, tpl, id, **o): F(mn, ops, tpl, id=id, **o)
SZ = ((0, 'W'), (1, 'L'))
# REV13: three-operand ALU d,a,b (ED 11 bbb ccc, kk ddd aaa: d = op1 -> b3[5:3], a = op2 -> b3[2:0], b = op3 -> b2[5:3]).
# The 2-operand forms were removed from the ISA; "ADDL HL,BC" is still accepted and assembled as ADDL HL,HL,BC (same length and time).
for base, b2, kk, ids in (('ADD', 0xC0, 0, (4, 5)), ('SUB', 0xC0, 2, (34, 35)), ('ADC', 0xC2, 0, (1, 2)), ('SBC', 0xC2, 2, (31, 32)),
                          ('AND', 0xC6, 0, (107, 108)), ('OR', 0xC6, 2, (110, 111)), ('XOR', 0xC7, 0, (113, 114)), ('MLT', 0xC7, 2, (304, 305))):
    for (s, L), i in zip(SZ, ids):
        if i in (1, 31): continue                                    # REV14: ADCW / SUBCW removed (their slots are MACW / MACL)
        mn = base + L                                                # REV14e: SBCW/L (was SUBCx), MLTW/L (was MULx)
        X(mn, 'rr,rr,rr', 'E %02X|3<<3 %02X|1<<3|2' % (b2, (kk + s) << 6), i)
        X(mn, 'rr,rr', 'E %02X|2<<3 %02X|1<<3|1' % (b2, (kk + s) << 6), i)
for (s, L), i in zip(SZ, (37, 38)): X('CMP%s CP%s' % (L, L), 'rr,rr', 'E 02 %02X|1<<3|2' % (s << 6), i)
for base, b2, ids in (('INC', 0x3E, (18, 19)), ('DEC', 0x3C, (7, 8))):
    for (s, L), i in zip(SZ, ids): X(base + L, 'rr', 'E %02X %02X|1<<3' % (b2, s << 6 | 1), i)
# multiply / divide: optional implicit first operand
X('DIVSB', 'r', 'E 3D 08|1', 10); X('DIVSB', 'AX,r', 'E 3D 08|2', 10); X('DIVUB', 'r', 'E 3C 08|1', 14); X('DIVUB', 'AX,r', 'E 3C 08|2', 14)
X('MLTSB', 'r', 'E 3F 08|1', 21); X('MLTSB', 'A,r', 'E 3F 08|2', 21); X('MLTSB', 'AL,r', 'E 3F 08|2', 21)
X('MLTUB', 'r', 'E C1|1<<3', 25); X('MLTUB', 'HL,r', 'E C1|2<<3', 25)
for m, b2, b3, impl, i in (('DIVSW', 0x3D, 0x48, 'DE:AX', 11), ('DIVUW', 0x3C, 0x48, 'DE:AX', 15), ('MLTSW', 0x3F, 0x48, 'HL', 22), ('MLTUW', 0x3E, 0x48, 'HL', 28),
                           ('DIVSL', 0x3D, 0x88, 'DE:AX', 12), ('DIVUL', 0x3C, 0x88, 'DE:AX', 16), ('MLTSL', 0x3F, 0x88, 'LAX', 23), ('MLTUL', 0x3E, 0x88, 'LAX', 29)):
    X(m, 'rr', 'E %02X %02X|1' % (b2, b3), i); X(m, impl + ',rr', 'E %02X %02X|2' % (b2, b3), i)
    if b3 == 0x88: X(m, 'LDE:LAX,rr', 'E %02X %02X|2' % (b2, b3), i)                                 # DIVxL / MLTxL: explicit 64-bit pair LDE:LAX
# loads W/L
for (s, L), (ld_ind, st_ind, rr_, imm, ldabs, stabs) in zip(SZ, ((75, 72, 77, 76, 78, 67), (87, 84, 89, 88, 90, 79))):
    b2 = 0x3B - s; isz = (2, 4)[s]; ni = ('nn', 'n32')[s]
    X('LD' + L, 'rr,(rr)', 'E %02X 00|1<<3|2' % b2, ld_ind); X('LD' + L, '(rr),rr', 'E %02X C0|1<<3|2' % b2, st_ind)
    X('LD' + L, 'rr,rr', 'E %02X 40|1<<3|2' % b2, rr_); X('LD' + L, 'rr,' + ni, 'E %02X 41|1<<3 I2:%d' % (b2, isz), imm)
    X('LD' + L, 'rr,(a32)', 'E %02X 81|1<<3 I2:4' % b2, ldabs); X('LD' + L, '(a32),rr', 'E %02X 01|2<<3 I1:4' % b2, stabs)
for (s, L), ids in zip(SZ, ((68, 69, 73, 70, 71, 74), (80, 81, 85, 82, 83, 86))):
    c = ((0x01, 0x41, 0x81), (0x06, 0x46, 0x86))[s]; isz = (2, 4)[s]; ni = ('nn', 'n32')[s]
    X('LD' + L, '(qxy+dd),rr', 'E P1 %02X|2<<3 D1:2' % c[0], ids[0]); X('LD' + L, '(qxy+dd),' + ni, 'E P1 %02X D1:2 I2:%d' % (c[1], isz), ids[1])
    X('LD' + L, 'rr,(qxy+dd)', 'E P2 %02X|1<<3 D2:2' % c[2], ids[2])
# REV13: (IX+rr) / (IY+rr): ED 11 xxx 100 (W/L) / 11 xxx 011 (8-bit), b3 = kk bbb ddd (bbb = rr, ddd = data register)
for x, xb in (('IX', 5), ('IY', 3)):
    for (s, L), (ild, ist) in zip(SZ, ((306, 308), (307, 309))):
        X('LD' + L, 'rr,(%s+rr)' % x, 'E %02X %02X|1|2<<3' % (0xC4 | xb << 3, s << 6), ild)
        X('LD' + L, '(%s+rr),rr' % x, 'E %02X %02X|2|1<<3' % (0xC4 | xb << 3, (2 + s) << 6), ist)
    X('LD', 'r,(%s+rr)' % x, 'E %02X 00|1|2<<3' % (0xC3 | xb << 3), 310); X('LD', '(%s+rr),r' % x, 'E %02X 40|2|1<<3' % (0xC3 | xb << 3), 311)
# REV13: (PC+dd), dd = signed 16-bit displacement from the address of the NEXT instruction: ED A7 kk mmm rrr dd dd
for (s, L), (ild, ist) in zip(SZ, ((312, 314), (313, 315))):
    X('LD' + L, 'rr,(PC+dd)', 'E A7 %02X|1 D2:2' % (s << 6), ild); X('LD' + L, '(PC+dd),rr', 'E A7 %02X|2 D1:2' % ((2 + s) << 6), ist)
X('LD', 'r,(PC+dd)', 'E A7 08|1 D2:2', 316); X('LD', '(PC+dd),r', 'E A7 48|2 D1:2', 317); X('LDAL', 'rr,(PC+dd)', 'E A7 10|1 D2:2', 318)
# REV14f: (SP+dd) (ED A7 kk mmm rrr dd dd, mmm = 011 W/L, 100 8-bit, 101 LDAL); (SP+rr) ED CC / D3 and (PC+rr) ED CD / FB (layouts of ED DC / DB)
for (s, L), ild, ist in zip(SZ, (433, 434), (435, 436)):
    X('LD' + L, 'rr,(SP+dd)', 'E A7 %02X|1 D2:2' % (s << 6 | 0x18), ild); X('LD' + L, '(SP+dd),rr', 'E A7 %02X|2 D1:2' % ((2 + s) << 6 | 0x18), ist)
X('LD', 'r,(SP+dd)', 'E A7 20|1 D2:2', 437); X('LD', '(SP+dd),r', 'E A7 60|2 D1:2', 438); X('LDAL', 'rr,(SP+dd)', 'E A7 28|1 D2:2', 439)
for bx, bw, b8, base in (('SP', 0xCC, 0xD3, 440), ('PC', 0xCD, 0xFB, 448)):
    for (s, L) in SZ:
        X('LD' + L, 'rr,(%s+rr)' % bx, 'E %02X %02X|1|2<<3' % (bw, s << 6), base + s)
        X('LD' + L, '(%s+rr),rr' % bx, 'E %02X %02X|2|1<<3' % (bw, (2 + s) << 6), base + 2 + s)
    X('LD', 'r,(%s+rr)' % bx, 'E %02X 00|1|2<<3' % b8, base + 4); X('LD', '(%s+rr),r' % bx, 'E %02X 40|2|1<<3' % b8, base + 5)
    X('LDAL', 'rr,(%s+rr)' % bx, 'E %02X 80|1|2<<3' % b8, base + 6)
    X('LDAL', 'rr,(%s+rr*4)' % bx, 'E %02X C0|1|2<<3' % b8, base + 7)
X('POPL', 'rr', 'E 38 08|1', 103); X('PUSHL', 'rr', 'E 38 88|1', 105)
# CPL / NEG by size (ED 26)
X('CPLB', 'rr', 'E 26 08|1', 294); X('NEGB', 'rr', 'E 26 01|1<<3', 295)
for (s, L), (ic, ineg) in zip(SZ, ((169, 172), (170, 173))):
    X('CPL' + L, 'rr', 'E 26 %02X|1' % ((s + 1) << 6 | 8), ic); X('NEG' + L, 'rr', 'E 26 %02X|1<<3' % ((s + 1) << 6 | 1), ineg)
# shifts and rotations (1 bit)
X('SARB', 'r', 'E 29 30|1', 143); X('SLAB SHLB', 'r', 'E 29 06|1<<3', 147); X('SRLB SHRB', 'r', 'E 28 06|1<<3', 151)
for (s, L), (sar, sla, srl, rlc, rrc) in zip(SZ, ((144, 148, 152, 156, 160), (145, 149, 153, 157, 161))):
    c = (s + 1) << 6
    X('SAR' + L, 'rr', 'E 29 %02X|1' % (c | 0x30), sar); X('SLA%s SHL%s' % (L, L), 'rr', 'E 29 %02X|1<<3' % (c | 6), sla)
    X('SRL%s SHR%s' % (L, L), 'rr', 'E 28 %02X|1<<3' % (c | 6), srl)
    X('RLC' + L, 'rr', 'E 06 %02X|1<<3' % (c | 6), rlc); X('RRC' + L, 'rr', 'E 07 %02X|1<<3' % (c | 6), rrc)
# bits
X('BITW', 'b4,rr', 'E 30 00|1<<3|2', 126); X('RESW', 'b4,rr', 'E 30 80|1<<3|2', 128); X('SETW', 'b4,rr', 'E 2F 00|1<<3|2', 130)
X('BITL', 'b5,rr', 'E 33 00|1<<3|2', 127); X('RESL', 'b5,rr', 'E 32 00|1<<3|2', 129); X('SETL', 'b5,rr', 'E 31 00|1<<3|2', 131)
# jumps, calls, returns
X('JRW', 'ee', 'E 2D R1:2', 134); X('JRW', 'cc,ee', 'E 2A 01|1<<3 R2:2', 133); X('DJNZW', 'ee', 'E 2E R1:2', 132)
X('JPL', 'n32', 'E 2C I1:4', 138); X('JPL', 'cc,n32', 'E 2A 81|1<<3 I2:4', 137); X('JPL', '(rr)', 'E 2A 41|1<<3', 135); X('JPL', 'cc,(rr)', 'E 2A 00|1<<3|2', 136)
X('CALLL', 'n32', 'E 35 I1:4', 118); X('CALLL', '(rr)', 'E 37 08|1', 116); X('CALLL', 'cc,(rr)', 'E 37 C0|1<<3|2', 117)
X('RETL', '', 'E 04', 124); X('RETL', 'cc', 'E 03 40|1<<3', 122)
X('JP', 'USER,(rr)', 'E B4|2', 175)
# I/O by size on port (C)
for (s, L), (i_, o_) in zip(SZ, ((163, 166), (164, 167))):
    X('IN' + L, 'rr,(C)', 'E 27 %02X|1<<3' % (s << 6 | 1), i_); X('OUT' + L, '(C),rr', 'E 27 %02X|2<<3' % (s << 6 | 6), o_)
# atomics
X('EXL', 'rr,(rr)', 'E AC 00|1<<3|2', 187)
X('CASL', '(rr),rr', 'E AD 00|1<<3|2', 189)
# system
X('EXINI', '', 'E 09', 291); X('MFCR', 'k5', 'E 0A I1:1', 292); X('MTCR', 'k5', 'E 0C I1:1', 293)
X('LDCR', 'k5,rr', 'E 20 00|1<<3|2', 180); X('STCR', 'rr,k5', 'E 21 00|2<<3|1', 181)
X('SCALL', 'n', 'E 22 I1:1', 182); X('SYSRT', '', 'E A4', 183); X('FENCE', '', 'E A5', 184); X('ISYNC', '', 'E A6', 185)
X('PGINV', '(rr)', 'E C4|1<<3', 186); X('PROT', '=0', 'E 00', 176); X('PROT', '=1', 'E 01', 176); X('PROT', 'OFF', 'E 00', 176); X('PROT', 'ON', 'E 01', 176)
X('RESET', '', 'E 25', 177); X('STDBY', '', 'E 24', 178); X('FLUSH', '', 'E 94', 53)   # (WAKE removed in REV7b)
X('SVCTX', '(rr)', 'E AE 08|1', 191); X('LDCTX', '(rr)', 'E AE 48|1', 192)
# REV12h: mini-FPU (MSX BCD doubles, 14 digits; same encodings as the R8064: such a program runs unchanged there). Only the instructions the
# mini-FPU has; the other FPU opcodes are undefined ED opcodes in the R8032 (the R8064 assembler has them)
for nm, c in (('BC', 0), ('DE', 2), ('HL', 4), ('AX', 7)): X('FSAVE', '(%s)' % nm, 'E AF %02X' % (0x08 | c), 193); X('FRSTR', '(%s)' % nm, 'E AF %02X' % (0x48 | c), 194)
for m, c, i in (('FCOPP', '80', 40), ('FINIT', '82', 43), ('FLDZ', '92', 51), ('FSTSW', '14', 62)):
    X(m, '', 'E ' + c, i)
X('FCOPP', 'ST0,ST1', 'E 80', 40)
for m, b2, i in (('FDIV', 0x88, 42), ('FMUL', 0x98, 54), ('FSUB', 0x18, 63)):
    X(m, 'st', 'E %02X|1' % b2, i); X(m, 'ST0,st', 'E %02X|2' % b2, i)
X('FADD', 'st', 'E BC 00|1', 195); X('FADD', 'ST0,st', 'E BC 00|2', 195)
# REV12u (R8032 only): FADDK / FSUBK ST0,STn: ST0 := ST0 +- STn x 10^-k, k = register A (shift-and-add step of the calculator log / atan / exp algorithms)
X('FADDK', 'st', 'E BC 28|1', 302); X('FADDK', 'ST0,st', 'E BC 28|2', 302); X('FSUBK', 'st', 'E BC 30|1', 303); X('FSUBK', 'ST0,st', 'E BC 30|2', 303)
for m, c, i in (('FXCH', 0x08, 196), ('FLD', 0x10, 197), ('FSTP', 0x18, 198), ('FCOM', 0x20, 199)): X(m, 'st', 'E BC %02X|1' % c, i)
for m, c, i in (('FCHS', 0x40, 200), ('FABS', 0x41, 201), ('FLD1', 0x42, 202)): X(m, '', 'E BC %02X' % c, i)
for m, c, i in (('FLDM', 0x50, 299), ('FSTM', 0x51, 300), ('FSPM', 0x52, 301)): X(m, '(HL)', 'E BC %02X' % c, i)

# ======================================================================= REV14: modern instructions
# REV14b: the bit unit (shifts by n, CLZL, POPCL, BSWAP, bit fields, LDSB/LDSW, SEXB/SEXW) was removed for area; RDCYC d remains
X('LDCYC', 'rr', 'E CB C0|1<<3', 322)   # REV14c: page CB = LDZB 00, EXADDL 01, LDZW 10, LDCYC / ICINV / DCINV 11 (REV14e names)
# ALU with a 16-bit immediate (L: ADD / CP / LEAL / MUL sign-extend it, AND / OR / XOR zero-extend it); "op d,nn" = "op d,d,nn"
for mn, b2, kk, i in (('ADDW', 0xC8, 0, 323), ('ADDL', 0xC8, 1, 324), ('ANDW', 0xCA, 0, 327), ('ANDL', 0xCA, 1, 328), ('ORW', 0xCA, 2, 329),
                      ('ORL', 0xCA, 3, 330), ('XORW', 0xCE, 0, 331), ('XORL', 0xCE, 1, 332), ('LDAL', 0xCE, 2, 333), ('MLTL', 0xCE, 3, 334)):
    X(mn, 'rr,rr,nn', 'E %02X %02X|1<<3|2 I3:2' % (b2, kk << 6), i)
    if mn != 'LDAL': X(mn, 'rr,nn', 'E %02X %02X|1<<3|1 I2:2' % (b2, kk << 6), i)
X('CMPW CPW', 'rr,nn', 'E C8 80|1 I2:2', 325); X('CMPL CPL', 'rr,nn', 'E C8 C0|1 I2:2', 326)
X('ZEXB', 'rr,rr', 'E CA 40|1<<3|2 FF 00', 328); X('ZEXW', 'rr,rr', 'E CA 40|1<<3|2 FF FF', 328)          # = ANDL d,a,00FFh / 0FFFFh
X('ZEXB', 'rr', 'E CA 40|1<<3|1 FF 00', 328); X('ZEXW', 'rr', 'E CA 40|1<<3|1 FF FF', 328)
# conditional load (32 bits): CLDL cc,d,a (REV14e; was CMOVL)
for c, ccn in enumerate(('NZ', 'Z', 'NC', 'C', 'PO', 'PE', 'P', 'M')):
    X('CLDL', ccn + ',rr,rr', 'E %02X %02X|2<<3|3' % (0xBE + (c >> 2), (c & 3) << 6), 351 + c)
# loads with zero extension to 32 bits
for k, mn in ((0, 'LDZB'), (2, 'LDZW')): X(mn, 'rr,(rr)', 'E CB %02X|1<<3|2' % (k << 6), 359 + k)
# PUSHM / POPM first,last (order AX BC DE HL IX IY; first <= last), or one register
NMS = ['AX', 'BC', 'DE', 'HL', 'IX', 'IY']; ODC = [7, 0, 2, 4, 5, 3]; j = 0
for f in range(6):
    for l in range(f, 6):
        for mn, b2, base in (('PUSHM', 0x00, 363), ('POPM', 0x40, 384)):
            X(mn, '%s,%s' % (NMS[f], NMS[l]), 'E E3 %02X' % (b2 | ODC[f] << 3 | ODC[l]), base + j)
            if f == l: X(mn, NMS[f], 'E E3 %02X' % (b2 | ODC[f] << 3 | ODC[l]), base + j)
        j += 1
# scaled index: LDW (IX+rr*2) / LDL (IX+rr*4), b3 = kk bbb ddd (kk: ld IX, st IX, ld IY, st IY); LEAL d,(xy+rr) / (xy+rr*4)
for x, q in (('IX', 0), ('IY', 2)):
    X('LDW', 'rr,(%s+rr*2)' % x, 'E F4 %02X|1|2<<3' % (q << 6), 405 + q); X('LDW', '(%s+rr*2),rr' % x, 'E F4 %02X|2|1<<3' % ((q + 1) << 6), 406 + q)
    X('LDL', 'rr,(%s+rr*4)' % x, 'E F5 %02X|1|2<<3' % (q << 6), 409 + q); X('LDL', '(%s+rr*4),rr' % x, 'E F5 %02X|2|1<<3' % ((q + 1) << 6), 410 + q)
for x, xb in (('IX', 5), ('IY', 3)):
    X('LDAL', 'rr,(%s+rr)' % x, 'E %02X 80|1|2<<3' % (0xC3 | xb << 3), 425); X('LDAL', 'rr,(%s+rr*4)' % x, 'E %02X C0|1|2<<3' % (0xC3 | xb << 3), 426)
# cache lines, relative call, block word copy / fill, atomic add, DJNZ on any register, multiply-accumulate
X('ICINV', '(rr)', 'E CB C8|1', 416); X('DCINV', '(rr)', 'E CB F0|1', 417)
X('CALLR', 'ee', 'E 08 R1:2', 418); X('LDIRL', '', 'E 0F', 419); X('FILLL', '', 'E 36', 420)
X('EXADDL', 'rr,(rr)', 'E CB 40|1<<3|2', 421); X('DJNZL', 'rr,ee', 'E 2A C0|1 R2:2', 422)
X('MLTACW', 'rr,rr,rr', 'E C2|3<<3 00|1<<3|2', 423); X('MLTACL', 'rr,rr,rr', 'E C2|3<<3 80|1<<3|2', 424)

# ======================================================================= REV15: new format (09_core_min/sim/nfmap.py)
# Every extension above is rewritten from its REV14 template into  ED pp op [P1 P0] [immediates]: the fields of the old 3rd byte go to
# the register byte (shift 3 -> 4, shift 0 -> 0), the field of the old 2nd byte (3rd register of the ALU) to op[3:0]; BIT: the bit number
# stays in op[7:3]; LDCR / STCR / MFCR / MTCR: the control register in op[4:0]. (qxy+dd) splits into (IX+dd) / (IY+dd) (one id each).
import os as _os, sys as _sys
_sys.path.insert(0, _os.path.join(_os.path.dirname(_os.path.abspath(__file__)), '..', '..', '..', '09_core_min', 'sim'))
import nfmap as _nf
_IYID = {306: 456, 307: 457, 308: 458, 309: 459, 310: 460, 311: 461, 425: 462, 426: 463, 68: 70, 69: 71, 73: 74, 80: 82, 81: 83, 85: 86}
def _fields(item):
    parts = item.split('|'); return int(parts[0], 16), [(int((x.split('<<') + ['0'])[0]), int((x.split('<<') + ['0'])[1])) for x in parts[1:]]
def _fmt(v, f): return '%02X' % v + ''.join('|%d' % k + ('<<%d' % sh if sh else '') for k, sh in f)
def _nf_form(mn, ops, tpl, o):
    i = o['id']; t = list(tpl)
    if i in (175, 186, 292, 293):                                          # register in P0 / control register in op
        t2 = {175: 'ED 23 09 00|2', 186: 'ED 23 0A 00|1', 292: 'ED 25 40|1', 293: 'ED 25 60|1'}[i]
        return [(mn, ops, t2.split(), dict(o))]
    assert t[0] == 'E', (mn, tpl)
    out = []
    bases = [None]
    if any('(qxy+dd)' == x for x in ops): bases = ['IX', 'IY']
    for bx in bases:
        k = 1; t1 = t[1:]
        hadp = any(len(x) == 2 and x[0] == 'P' and x[1].isdigit() for x in t1)
        t1 = [x for x in t1 if not (len(x) == 2 and x[0] == 'P' and x[1].isdigit())]      # DD/FD prefix of (qxy+dd): the base is in the id
        if hadp: t1 = ['00'] + t1                                          # (the prefix was the 2nd byte: the fields are in the next one)
        ops2 = [('(%s+dd)' % bx if x == '(qxy+dd)' else x) for x in ops]
        id2 = i
        if bx == 'IY' or any(x.startswith('(IY+rr') for x in ops): id2 = _IYID.get(i, i)
        pp, op, kind, ln = _nf.NF[id2]
        b2 = t1[0]; rest = t1[1:]
        b2v, b2f = _fields(b2) if '|' in b2 else (int(b2, 16), [])
        b3 = rest[0] if rest and (rest[0][:2].isalnum() and ':' not in rest[0] and len(rest[0].split('|')[0]) == 2) else None
        if b3 is not None: rest = rest[1:]
        opf = []; b4f = []
        if kind == 'R3': opf += [(k_, 0) for k_, sh in b2f]
        if i == 176: op = b2v                                              # PROT 0 / PROT 1
        if b3 is not None:
            v3, f3 = _fields(b3) if '|' in b3 else (int(b3, 16), [])
            for k_, sh in f3:
                if kind == 'BIT' and sh == 3: opf.append((k_, 3))
                elif kind == 'CR' and sh == 3: opf.append((k_, 0))
                else: b4f.append((k_, 4 if sh == 3 else 0))
        nt = ['ED', '%02X' % pp, _fmt(op, opf)]
        if _nf.has_b4(id2) and b3 is not None: nt.append(_fmt(0, b4f))
        nt += rest
        o2 = dict(o); o2['id'] = id2; o2.pop('bank', None)
        out.append((mn, ops2, nt, o2))
    return out
_new = []
for (mn, ops, tpl, o) in FORMS:
    if o.get('id') in _nf.NF and o['id'] not in (193, 194): _new += _nf_form(mn, ops, tpl, o)
    else: _new.append((mn, ops, tpl, o))
FORMS[:] = _new
# REV15: moves between the 16 registers and IX / IY / SP, (IY+rr) LDAL forms come from the IX ones above
for k, x in enumerate(('IX', 'IY', 'SP')):
    b = 464 + 4 * k; ob = 0xB0 + 4 * k
    F('LDL', '%s,rr' % x, 'ED 22 %02X 00|2' % ob, id=b); F('LDL', 'rr,%s' % x, 'ED 22 %02X 00|1<<4' % (ob + 1), id=b + 1)
    F('LDL', '%s,n32' % x, 'ED 22 %02X I2:4' % (ob + 2), id=b + 2); F('LDAL', '%s,(%s+rr)' % (x, x), 'ED 22 %02X 00|2' % (ob + 3), id=b + 3)
