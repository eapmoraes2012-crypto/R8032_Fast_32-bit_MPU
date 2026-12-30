# gen_r32_prog.py - random program of the R8032 integer instructions (16/32 bits) + reference MODEL in Python.
# No Q-size (64-bit) instructions; registers and addresses are 32 bits. The FPU instructions are modeled command by command by the unit model
# ../../08_fpu/bcd/ref/bcd_model.py (REV12h mini-FPU: MSX BCD doubles, 14 digits), which is what the RTL unit is checked against.
# Usage: python3 gen_r32_prog.py <seed> <prefix> [N]   -> <prefix>_mem.hex (64 KB), <prefix>_trace.txt, <prefix>_fim.hex
# The model was written from ../R8032_ASSUMPTIONS.txt (not from the RTL). The program is generated and executed on the model at the same time, so the generator knows
# the value of the registers: read/write pointers always fall in the data area (8000h-FFFFh; the code stays below) and the branches are forward.
# System (../PRIVILEGE_MODEL.txt): supervisor/user mode, SCALL, SYSRT, JP USER, privileged instructions, illegal / unimplemented instruction exception and
# divide error, LDCTX/SVCTX. Each exception has its handler assembled further on in the program (the CR9 vector is pointed beforehand).
# The RESERVED opcodes are also exercised: with CR14.TE = 0 they are 2-byte NOPs, with TE = 1 they raise cause 7 (aux 0).
# Each trace line = state after an instruction: pc ax bc de hl ix iy sp f (32 bits in hexadecimal; f with 2 digits) fsw femp (FPU status word, empties).
# <prefix>_fpu.hex: final FPU status word, empties and the 8 physical registers (64 bits; x = empty).
# The testbench uses a 64 KB memory (16-bit address); the model does the same (addresses may have random upper bits).
import random, sys, os
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', '08_fpu', 'bcd', 'ref'))
import bcd_model
FU = bcd_model.Unit()
seed = int(sys.argv[1]); pref = sys.argv[2]; N = int(sys.argv[3]) if len(sys.argv) > 3 else 3000
rnd = random.Random(seed)
M32 = (1 << 32) - 1
BITS = {'B': 8, 'W': 16, 'L': 32}
TT = {'W': 0, 'L': 1}                           # size field of the ED ALU/LD forms (b3[7:6]); 2 (Q) does not exist in the R8032
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'sim'))
from nfmap import enc, R16   # REV15: new-format encodings
REG = dict(enumerate(R16))                     # REV15: 4-bit register codes AX BC DE HL AX' BC' DE' HL' R0..R7
FS, FZ, FY, FH, FX, FP, FN, FC = 0x80, 0x40, 0x20, 0x10, 0x08, 0x04, 0x02, 0x01
r = {n: 0 for n in ['AX', 'BC', 'DE', 'HL', 'IX', 'IY', 'SP'] + R16[4:]}
st = {'f': 0, 'pc': 0}
mem = bytearray(65536)
trace = []
def par8(v): return bin(v & 0xFF).count('1') % 2 == 0
def msk(n): return (1 << n) - 1
def wr_reg(name, val, n):                       # writes n bits, preserves the upper ones
    r[name] = (r[name] & ~msk(n) & M32) | (val & msk(n))
def rdm(a, n): return sum(mem[(a + i) & 0xFFFF] << (8 * i) for i in range(n // 8))
def wrm(a, v, n):
    for i in range(n // 8): mem[(a + i) & 0xFFFF] = (v >> (8 * i)) & 0xFF
def szx(res, n):
    f = 0
    if (res >> (n - 1)) & 1: f |= FS
    if res & msk(n) == 0: f |= FZ
    return f | (res & (FY | FX))
def arith(a, b, n, sub, cin, keepc=False, xy_from_b=False):
    a &= msk(n); b &= msk(n)
    res = (a - b - cin) if sub else (a + b + cin)
    carry = (res < 0) if sub else (res >> n) & 1
    res &= msk(n)
    f = szx(res, n)
    if xy_from_b: f = (f & ~(FY | FX)) | (b & (FY | FX))
    if (a ^ b ^ res) & 0x10: f |= FH
    sa, sb, sr = a >> (n - 1) & 1, b >> (n - 1) & 1, res >> (n - 1) & 1
    ov = (sa != sb and sr != sa) if sub else (sa == sb and sr != sa)
    if ov: f |= FP
    if sub: f |= FN
    if keepc: f |= st['f'] & FC
    elif carry: f |= FC
    return res, f
def logic(op, a, b, n):
    a &= msk(n); b &= msk(n)
    res = (a & b) if op == 'AND' else (a | b) if op == 'OR' else (a ^ b)
    f = szx(res, n) | (FP if par8(res) else 0) | (FH if op == 'AND' else 0)
    return res, f
def shift(op, a, n):
    a &= msk(n); top = a >> (n - 1) & 1; low = a & 1
    if op == 'SHL': res, c = (a << 1) & msk(n), top
    elif op == 'SHR': res, c = a >> 1, low
    elif op == 'SAR': res, c = (a >> 1) | (top << (n - 1)), low
    elif op == 'RLC': res, c = ((a << 1) & msk(n)) | top, top
    else: res, c = (a >> 1) | (low << (n - 1)), low
    return res, szx(res, n) | (FP if par8(res) else 0) | (FC if c else 0)
def cond(cc):
    f = st['f']
    return [not f & FZ, f & FZ, not f & FC, f & FC, not f & FP, f & FP, not f & FS, f & FS][cc] != 0
def le(v, n): return [(v >> (8 * i)) & 0xFF for i in range(n)]
code = [0]                                      # assembly position (= pc when execution is sequential)
def emit(bs):
    a = code[0]; mem[a:a + len(bs)] = bytes(bs); code[0] += len(bs); return a
def done(pc):                                   # end of an instruction in the model
    st['pc'] = pc & M32
    trace.append('%08x %08x %08x %08x %08x %08x %08x %08x %02x %04x %02x' % (st['pc'], r['AX'], r['BC'], r['DE'], r['HL'], r['IX'], r['IY'], r['SP'], st['f'], FU.sw(), FU.empties()))
def seq(bs): emit(bs); done(code[0])            # sequential instruction: executes (already done by the caller) and advances
def nops(k):                                    # k NOPs executed in sequence
    for _ in range(k): seq([0x00])
def filler(k): emit([0x00] * k)                 # k bytes skipped by a taken branch
# ---------- emitters (encode, execute in the model and record the trace) ----------
# ---------- REV15 emitters (encode with nfmap.py, execute in the model and record the trace) ----------
# 16 registers: R16 codes 0..15 = AX BC DE HL AX' BC' DE' HL' R0..R7 (no EXX in these programs: AX'..HL' are the alternate set as is)
LDL_LEN = 8                                     # LDL d,n32 = ED 22 07 d0 n32
def E(i, p1=0, p0=0, b=0): return enc(i, p1, p0, b)
def ldl(code_r, val):                           # LDL rr, nnnn (full 32-bit register)
    r[REG[code_r]] = val & M32; seq(E(88, code_r) + le(val, 4))
XYI = {'IX': 466, 'IY': 470, 'SP': 474}
def ldxy(x, val):                               # LDL IX / IY / SP, n32 (ED 22 B2 / B6 / BA n32)
    r[x] = val & M32; seq(E(XYI[x]) + le(val, 4))
def ld_sp(v):                                   # LD SP,nn (Z80): writes 16 bits
    wr_reg('SP', v, 16); seq([0x31] + le(v, 2))
def hi16(p=.3): return rnd.getrandbits(16) << 16 if rnd.random() < p else 0
def data_addr(n): return rnd.randrange(0x8000, 0xFFF0 - 8) | hi16()
def rg(): return rnd.randrange(16)
ALU3 = {'ADD': (4, 5), 'SUB': (34, 35), 'ADC': (None, 2), 'SUBC': (None, 32), 'AND': (107, 108), 'OR': (110, 111), 'XOR': (113, 114)}
def t_alu():                                    # three-operand ALU d := a op b (ED 20 oooo bbbb dddd aaaa); CPx a,b (ED 21 10/11)
    op = rnd.choice(['ADD', 'ADC', 'SUB', 'SUBC', 'AND', 'OR', 'XOR', 'CP']); s = 'L' if op in ('ADC', 'SUBC') else rnd.choice('WL'); n = BITS[s]; c = st['f'] & FC
    if op == 'CP':
        d, sc = rg(), rg()
        res, f = arith(r[REG[d]], r[REG[sc]], n, True, 0, xy_from_b=True); st['f'] = f; seq(E(37 if s == 'W' else 38, d, sc)); return
    d, ra, rb = rg(), rg(), rg()
    if rnd.random() < .3: ra = d
    a, b = r[REG[ra]], r[REG[rb]]
    if op in ('AND', 'OR', 'XOR'): res, f = logic(op, a, b, n)
    else: res, f = arith(a, b, n, op in ('SUB', 'SUBC'), c if op in ('ADC', 'SUBC') else 0)
    wr_reg(REG[d], res, n); st['f'] = f
    seq(E(ALU3[op][s == 'L'], d, ra, rb))
def t_mul3():                                   # MLTW / MLTL d, a, b: d := low half of a * b
    s = rnd.choice('WL'); n = BITS[s]; d, ra, rb = rg(), rg(), rg()
    p = (r[REG[ra]] & msk(n)) * (r[REG[rb]] & msk(n)); mlo(p, n); wr_reg(REG[d], p, n)
    seq(E(304 if s == 'W' else 305, d, ra, rb))
def mlo(p, n):                                   # REV14 low-half multiply flags: S, Z of the n-bit result, H and N kept, the rest 0
    lo = p & msk(n); st['f'] = (st['f'] & (FH | FN)) | (FZ if lo == 0 else 0) | (FS if lo >> (n - 1) else 0)
def t_aluimm():                                 # op d, a, nn (ED 21 00..0B d a nn nn): L forms sign- (ADD, CP, LDAL, MLT) or zero-extended (logic)
    j = rnd.randrange(12); d, a = rg(), rg(); v = rnd.getrandbits(16) if rnd.random() < .8 else rnd.choice([0, 1, 0x7FFF, 0x8000, 0xFFFF])
    sx = sgn(v, 16) & M32
    if j in (0, 1): n = (16, 32)[j]; res, f = arith(r[REG[a]], v if n == 16 else sx, n, False, 0); wr_reg(REG[d], res, n); st['f'] = f
    elif j in (2, 3): n = (16, 32)[j - 2]; res, f = arith(r[REG[a]], v if n == 16 else sx, n, True, 0, xy_from_b=True); st['f'] = f
    elif j < 10: op = ('AND', 'OR', 'XOR')[(j - 4) // 2]; n = (16, 32)[j & 1]; res, f = logic(op, r[REG[a]], v, n); wr_reg(REG[d], res, n); st['f'] = f
    elif j == 10: r[REG[d]] = (r[REG[a]] + sx) & M32
    else: p = r[REG[a]] * sx; mlo(p, 32); r[REG[d]] = p & M32
    seq(E(323 + j, d, a) + le(v, 2))
def t_cmov():                                   # CLDL cc, d, a (ED 21 40+cc d a)
    cc = rnd.randrange(8); d, a = rg(), rg()
    if cond(cc): r[REG[d]] = r[REG[a]]
    seq(E(351 + cc, d, a))
def t_ldext():                                  # LDZB / LDZW d, (a)
    w = rnd.random() < .5; d, p = rg(), rg(); n = 16 if w else 8
    ldl(p, data_addr(n)); v = rdm(r[REG[p]], n); r[REG[d]] = v
    seq(E(361 if w else 359, d, p))
NMS = ['AX', 'BC', 'DE', 'HL', 'IX', 'IY']
RNGJ = [(f, l) for f in range(6) for l in range(f, 6)]
def t_pushm():                                  # PUSHM / POPM first-last (order AX BC DE HL IX IY; ED 22 70+j / 90+j)
    chk_sp(); j = rnd.randrange(21); f, l = RNGJ[j]; rs = NMS[f:l + 1]
    if rnd.random() < .5:
        for nm in rs: wrm(r['SP'] - 4, r[nm], 32); r['SP'] = (r['SP'] - 4) & M32
        seq(E(363 + j))
    else:
        for nm in rs[::-1]: r[nm] = rdm(r['SP'], 32); r['SP'] = (r['SP'] + 4) & M32
        seq(E(384 + j))
def t_ldsc():                                   # LDW (xy+rr*2) / LDL (xy+rr*4) (ids 405..412); LDAL d,(xy+rr[*4]) (425/426 IX, 462/463 IY)
    x = rnd.choice(['IX', 'IY']); ix = rg(); w = rnd.random() < .5; n = 16 if w else 32; sc = 1 if w else 2
    t = data_addr(n) & ~3; idx = rnd.randrange(0, 0x400); base = (t - (idx << sc)) & M32
    ldxy(x, base); ldl(ix, idx | (rnd.getrandbits(14) << 18 if rnd.random() < .2 else 0))
    a = (r[x] + (r[REG[ix]] << sc)) & M32; o = rg(); kk = rnd.randrange(5)
    if kk == 4:
        sc4 = rnd.random() < .5; r[REG[o]] = (r[x] + (r[REG[ix]] << (2 if sc4 else 0))) & M32
        seq(E((425 if x == 'IX' else 462) + sc4, ix, o)); return
    ld = kk % 2 == 0
    if ld: wr_reg(REG[o], rdm(a, n), n)
    else: wrm(a, r[REG[o]], n)
    seq(E((405 if w else 409) + (0 if ld else 1) + (2 if x == 'IY' else 0), ix, o))
def t_xadd():                                   # EXADDL d, (a): (a) := (a) + d, d := old (a); flags of the 32-bit add
    d, p = rg(), rg(); ldl(p, data_addr(32)); a = r[REG[p]]; old = rdm(a, 32)
    res, f = arith(r[REG[d]], old, 32, False, 0); wrm(a, res, 32); r[REG[d]] = old; st['f'] = f
    seq(E(421, d, p))
def t_mac():                                    # MLTACW / MLTACL d, a, b: d := d + low(a * b)
    s = rnd.choice('WL'); n = BITS[s]; d, ra, rb = rg(), rg(), rg()
    p = ((r[REG[ra]] & msk(n)) * (r[REG[rb]] & msk(n))) & msk(n); res, f = arith(r[REG[d]], p, n, False, 0); wr_reg(REG[d], res, n); st['f'] = f
    seq(E(423 if s == 'W' else 424, d, ra, rb))
def t_br14():                                   # DJNZL r, nn (ED 23 23 0r nn nn) and CALLR nn (ED 23 24 nn nn)
    k = rnd.randrange(0, 5)
    if rnd.random() < .5:
        c = rg()
        if rnd.random() < .5: ldl(c, rnd.choice([1, 2, 0, 0x10000]))
        v = (r[REG[c]] - 1) & M32; r[REG[c]] = v; branch(E(422, 0, c) + le(k, 2), v != 0, k)
    else:
        chk_sp(); push_ret(code[0] + 5); branch(E(418) + le(k, 2), True, k)
def blkfl(): st['f'] = (st['f'] & (FS | FZ | FY | FX | FC)) | (FP if r['BC'] & 0xFFFF else 0)
def t_blk():                                    # LDIR (native word mode, REV14), LDIRL, FILLL: one trace line per iteration
    kind = rnd.randrange(3); cnt = rnd.randrange(1, 24)
    src = rnd.randrange(0x8010, 0xF000) & (~3 if rnd.random() < .6 else ~0); ov = rnd.random()
    dst = src + rnd.choice([1, 2, 3, 4, 5]) if ov < .25 else (src - rnd.randrange(1, 8)) if ov < .4 else rnd.randrange(0x8000, 0xF000) & (~3 if rnd.random() < .6 else ~0)
    hh = hi16(.2)
    if kind == 0:
        ldl(3, src | hh); ldl(2, dst | hh); ldl(1, cnt | (rnd.getrandbits(16) << 16 if rnd.random() < .3 else 0))
        x = emit([0xED, 0xB0]); wm = False
        while True:
            stp = 4 if wm else 1; hl, de = r['HL'], r['DE']
            wrm(de, rdm(hl, 8 * stp), 8 * stp)
            wr_reg('HL', hl + stp, 16); wr_reg('DE', de + stp, 16); wr_reg('BC', r['BC'] - stp, 16); blkfl()
            bc = r['BC'] & 0xFFFF; dm = (r['DE'] - r['HL']) & 0xFFFF
            wm = bc >= 4 and r['HL'] & 3 == 0 and r['DE'] & 3 == 0 and dm not in (1, 2, 3)
            if bc: done(x)
            else: done(code[0]); break
    else:
        ldl(3, src | hh); ldl(2, dst | hh); ldl(1, rnd.randrange(1, 7)); x = emit(E(419 if kind == 1 else 420))
        while True:
            if kind == 1: wrm(r['DE'], rdm(r['HL'], 32), 32); r['HL'] = (r['HL'] + 4) & M32
            else: wrm(r['DE'], r['AX'], 32)
            r['DE'] = (r['DE'] + 4) & M32; r['BC'] = (r['BC'] - 1) & M32
            st['f'] = (st['f'] & (FS | FZ | FY | FX | FC)) | (FP if r['BC'] else 0)
            if r['BC']: done(x)
            else: done(code[0]); break
def r8put(u, v): name, sh = R8[u]; r[name] = (r[name] & ~(0xFF << sh) & M32) | ((v & 0xFF) << sh)
XRI = {'IX': (306, 307, 308, 309, 310, 311), 'IY': (456, 457, 458, 459, 460, 461)}
def t_ldxr():                                   # LDW/LDL/LD with (IX+rr) / (IY+rr): address = xy + rr (ED 22 40.. / 48..: P1 = index, P0 = data)
    x = rnd.choice(['IX', 'IY']); ix = rg(); byte = rnd.random() < .3; n = 8 if byte else BITS[rnd.choice('WL')]
    t = data_addr(n) & ~1
    base = rnd.randrange(0, 1 << 32); ldxy(x, base); ldl(ix, (t - base) & M32)
    a = (r[x] + r[REG[ix]]) & M32; ld = rnd.random() < .5; ids = XRI[x]
    if byte:
        o = rnd.choice(list(R8))
        if ld: r8put(o, rdm(a, 8))
        else: wrm(a, r8get(o), 8)
        seq(E(ids[4] if ld else ids[5], ix, o))
    else:
        o = rg()
        if ld: wr_reg(REG[o], rdm(a, n), n)
        else: wrm(a, r[REG[o]], n)
        seq(E(ids[(0 if ld else 2) + (1 if n == 32 else 0)], ix, o))
def t_ldpc():                                   # (PC+dd): address = PC of the next instruction + dd (ED 22 28..2E 0r dd dd)
    pcn = code[0] + 6; t = data_addr(32); dd = (t - pcn) & 0xFFFF; a = (pcn + sgn(dd, 16)) & M32; k = rnd.randrange(7)
    if k < 4:
        n = (16, 32)[k & 1]; o = rg()
        if k < 2: wr_reg(REG[o], rdm(a, n), n)
        else: wrm(a, r[REG[o]], n)
    elif k < 6:
        o = rnd.choice(list(R8))
        if k == 4: r8put(o, rdm(a, 8))
        else: wrm(a, r8get(o), 8)
    else:
        o = rg(); r[REG[o]] = a
    seq(E(312 + k, 0, o) + le(dd, 2))
def t_ldsp():                                   # (SP+dd): address = SP + dd (ED 22 30..36 0r dd dd)
    chk_sp(); t = data_addr(32); dd = (t - r['SP']) & 0xFFFF; a = (r['SP'] + sgn(dd, 16)) & M32; k = rnd.randrange(7)
    if k < 4:
        n = (16, 32)[k & 1]; o = rg()
        if k < 2: wr_reg(REG[o], rdm(a, n), n)
        else: wrm(a, r[REG[o]], n)
    elif k < 6:
        o = rnd.choice(list(R8))
        if k == 4: r8put(o, rdm(a, 8))
        else: wrm(a, r8get(o), 8)
    else:
        o = rg(); r[REG[o]] = a
    seq(E(433 + k, 0, o) + le(dd, 2))
def t_ldbr():                                   # (SP+rr) (ED 22 50..57) and (PC+rr) (ED 22 58..5F): address = SP / next PC + rr; LDAL d,(SP/PC+rr[*4])
    pc_ = rnd.random() < .5; chk_sp(); ix = rg(); kk = rnd.randrange(6); t = data_addr(32) & ~3; base0 = 448 if pc_ else 440
    if kk == 5:                                                               # LDAL
        sc4 = rnd.random() < .5; v = rnd.getrandbits(32) if not sc4 else rnd.getrandbits(30); ldl(ix, v)
        b0 = (code[0] + 4) if pc_ else r['SP']; o = rg()
        r[REG[o]] = (b0 + (r[REG[ix]] << (2 if sc4 else 0))) & M32
        seq(E(base0 + 6 + sc4, ix, o)); return
    base = (code[0] + LDL_LEN + 4) if pc_ else r['SP']                       # after the LDL ix (8 bytes) the instruction (4 bytes) ends at code + 12
    ldl(ix, (t - base) & M32); b0 = (code[0] + 4) if pc_ else r['SP']; a = (b0 + r[REG[ix]]) & M32; ld = rnd.random() < .5
    if kk == 4:
        o = rnd.choice(list(R8))
        if ld: r8put(o, rdm(a, 8))
        else: wrm(a, r8get(o), 8)
        seq(E(base0 + (4 if ld else 5), ix, o))
    else:
        n = BITS[rnd.choice('WL')]; o = rg()
        if ld: wr_reg(REG[o], rdm(a, n), n)
        else: wrm(a, r[REG[o]], n)
        seq(E(base0 + (0 if ld else 2) + (1 if n == 32 else 0), ix, o))
def t_xymov():                                  # REV15: LDL xy,a / LDL d,xy / LDAL xy,(xy+a) with xy = IX / IY (ids 464.., 468..)
    x = rnd.choice(['IX', 'IY']); b = 464 if x == 'IX' else 468; k = rnd.randrange(3); a = rg()
    if k == 0: r[x] = r[REG[a]]; seq(E(b, 0, a))
    elif k == 1: r[REG[a]] = r[x]; seq(E(b + 1, a, 0))
    else: r[x] = (r[x] + r[REG[a]]) & M32; seq(E(b + 3, 0, a))
def t_incdec():
    inc = rnd.random() < .5; s = rnd.choice('WL'); n = BITS[s]; d = rg()
    res, f = arith(r[REG[d]], 1, n, not inc, 0, keepc=True)
    wr_reg(REG[d], res, n); st['f'] = f; seq(E((18 if inc else 7) + (s == 'L'), d))
R8 = {0: ('BC', 8), 1: ('BC', 0), 2: ('DE', 8), 3: ('DE', 0), 4: ('HL', 8), 5: ('HL', 0), 7: ('AX', 0)}
SHI = {'SAR': (143, 144, 145), 'SHL': (147, 148, 149), 'SHR': (151, 152, 153), 'RLC': (None, 156, 157), 'RRC': (None, 160, 161)}
def t_shift():                                  # SAR (P0), SHL SHR RLC RRC (P1); B forms: Z80 8-bit register
    op = rnd.choice(['SHL', 'SHR', 'SAR', 'RLC', 'RRC']); s = rnd.choice('BWL' if op in ('SHL', 'SHR', 'SAR') else 'WL'); n = BITS[s]
    if s == 'B':
        u = rnd.choice(list(R8)); name, sh = R8[u]; res, f = shift(op, r[name] >> sh, 8)
        r[name] = (r[name] & ~(0xFF << sh) & M32) | (res << sh); fld = u
    else:
        fld = rg(); res, f = shift(op, r[REG[fld]], n); wr_reg(REG[fld], res, n)
    st['f'] = f; i = SHI[op]['BWL'.index(s)]
    seq(E(i, 0, fld) if op == 'SAR' else E(i, fld, 0))
def t_bit():                                    # BITW/RESW/SETW/BITL/RESL/SETL b, rr (ED 24 bbbbb ooo 0r)
    op = rnd.choice(['BIT', 'RES', 'SET']); s = rnd.choice('WL'); n = BITS[s]; t = rg(); b = rnd.randrange(n); v = r[REG[t]]
    if op == 'BIT':
        res = v & (1 << b) & msk(n)
        st['f'] = szx(res, n) & ~(FY | FX) | (v & (FY | FX)) | FH | (FP if res == 0 else 0) | (st['f'] & FC)       # PV = Z
    elif op == 'RES': wr_reg(REG[t], v & ~(1 << b), n)
    else: wr_reg(REG[t], v | (1 << b), n)
    i = {'W': {'BIT': 126, 'RES': 128, 'SET': 130}, 'L': {'BIT': 127, 'RES': 129, 'SET': 131}}[s][op]
    seq(E(i, 0, t, b))
def t_ldrr():
    s = rnd.choice('WL'); n = BITS[s]; d, sc = rg(), rg()
    wr_reg(REG[d], r[REG[sc]], n); seq(E(77 if s == 'W' else 89, d, sc))
def t_ldimm():
    s = rnd.choice('WL'); n = BITS[s]; d = rg(); v = rnd.getrandbits(n)
    wr_reg(REG[d], v, n); seq(E(76 if s == 'W' else 88, d) + le(v, n // 8))
def t_ldmem():
    s = rnd.choice('WL'); n = BITS[s]; p, o = rg(), rg()
    ldl(p, data_addr(n)); a = r[REG[p]]
    if rnd.random() < .5: wr_reg(REG[o], rdm(a, n), n); seq(E(75 if s == 'W' else 87, o, p))               # LDx rr,(rr')
    else: wrm(a, r[REG[o]], n); seq(E(72 if s == 'W' else 84, p, o))                                         # LDx (rr),rr'
def t_ldabs():
    s = rnd.choice('WL'); n = BITS[s]; o = rg(); a = data_addr(n)
    if rnd.random() < .5: wr_reg(REG[o], rdm(a, n), n); seq(E(78 if s == 'W' else 90, o) + le(a, 4))       # LDx rr,(nnnn)   (32-bit address)
    else: wrm(a, r[REG[o]], n); seq(E(67 if s == 'W' else 79, o) + le(a, 4))                                 # LDx (nnnn),rr
IXD = {('W', 'IX'): (68, 69, 73), ('W', 'IY'): (70, 71, 74), ('L', 'IX'): (80, 81, 85), ('L', 'IY'): (82, 83, 86)}
def t_ldidx():
    s = rnd.choice('WL'); n = BITS[s]; x = rnd.choice(['IX', 'IY']); o = rg(); st_, sti, ldi = IXD[(s, x)]
    ldxy(x, rnd.randrange(0xA000, 0xE000) | hi16())
    dd = rnd.randrange(-0x1000, 0x1000); a = (r[x] + dd) & M32; d2 = le(dd & 0xFFFF, 2); k = rnd.randrange(3)
    if k == 0: wrm(a, r[REG[o]], n); seq(E(st_, o) + d2)                                                      # LDx (IX+dd),rr
    elif k == 1: v = rnd.getrandbits(n); wrm(a, v, n); seq(E(sti) + d2 + le(v, n // 8))                       # LDx (IX+dd),immediate
    else: wr_reg(REG[o], rdm(a, n), n); seq(E(ldi, o) + d2)                                                   # LDx rr,(IX+dd)
def chk_sp():
    if not 0x9000 <= r['SP'] <= 0xFFE0: ld_sp(rnd.randrange(0xC000, 0xFF00))
def t_stack():
    chk_sp(); n = 32; o = rg()
    if rnd.random() < .5: wrm(r['SP'] - 4, r[REG[o]], n); r['SP'] = (r['SP'] - 4) & M32; seq(E(105, 0, o))   # PUSHL
    else:                                                                                                    # POPL (the value read holds before SP changes)
        v = rdm(r['SP'], n); wr_reg(REG[o], v, n); r['SP'] = (r['SP'] + 4) & M32; seq(E(103, 0, o))
def branch(bs, taken, k, target=None):          # forward branch over k bytes; not taken: the k NOPs are executed
    a = emit(bs)
    if taken: filler(k); done(code[0] if target is None else target)
    else: done(code[0]); nops(k)
def t_jr():
    k = rnd.randrange(0, 5); kind = rnd.randrange(3)
    if kind == 0: branch(E(134) + le(k, 2), True, k)                                                          # JRW nn
    elif kind == 1: cc = rnd.randrange(8); branch(E(133, cc) + le(k, 2), cond(cc), k)                         # JRW cc,nn
    else:                                                                                                    # DJNZW nn: counter = BC (16 bits)
        b = (r['BC'] - 1) & 0xFFFF; wr_reg('BC', b, 16); branch(E(132) + le(k, 2), b != 0, k)
def t_jpimm():
    k = rnd.randrange(0, 5)
    if rnd.random() < .5: t = code[0] + 7 + k; branch(E(138) + le(t, 4), True, k)                            # JPL nnnn
    else: cc = rnd.randrange(8); t = code[0] + 8 + k; branch(E(137, cc) + le(t, 4), cond(cc), k)             # JPL cc,nnnn
def t_jpreg():
    k = rnd.randrange(0, 5); v = rg()
    t = code[0] + LDL_LEN + 4 + k; ldl(v, t)                                                                 # after the LDL (8 bytes) and the JP (4 bytes)
    if rnd.random() < .5: branch(E(135, v), True, k)                                                          # JPL (a)  (P1)
    else: cc = rnd.randrange(8); branch(E(136, cc, v), cond(cc), k)                                          # JPL cc,(a)
def push_ret(ret):
    wrm(r['SP'] - 4, ret, 32); r['SP'] = (r['SP'] - 4) & M32
def t_call():
    chk_sp(); k = rnd.randrange(0, 5); kind = rnd.randrange(3)
    if kind == 0:                                                                                            # CALLL nnnn
        ln = 7; t = code[0] + ln + k; push_ret(code[0] + ln)
        branch(E(118) + le(t, 4), True, k)
    else:
        v = rg(); t = code[0] + LDL_LEN + 4 + k; ldl(v, t)
        if kind == 1: push_ret(code[0] + 4); branch(E(116, 0, v), True, k)                                   # CALLL (rr)
        else:                                                                                                # CALLL cc,(rr)
            cc = rnd.randrange(8); tk = cond(cc)
            if tk: push_ret(code[0] + 4)
            branch(E(117, cc, v), tk, k)
def t_ret():
    chk_sp(); k = rnd.randrange(0, 5); v = rg(); cc = rnd.randrange(9)
    ln = 3 if cc == 8 else 4
    t = code[0] + LDL_LEN + 4 + ln + k                                                                       # LDL (8) + PUSHL (4) + RETL
    ldl(v, t)
    wrm(r['SP'] - 4, r[REG[v]], 32); r['SP'] = (r['SP'] - 4) & M32; seq(E(105, 0, v))                       # PUSHL rr
    tk = True if cc == 8 else cond(cc)
    if tk: r['SP'] = (r['SP'] + 4) & M32
    branch(E(124) if cc == 8 else E(122, cc), tk, k)                                                         # RETL / RETL cc
def sgn(v, n): v &= msk(n); return v - (1 << n) if v >> (n - 1) else v
def r8get(u): name, sh = R8[u]; return (r[name] >> sh) & 0xFF
def ldx(code_r, val, s):                        # LDW/LDL rr, immediate
    n = BITS[s]; wr_reg(REG[code_r], val, n); seq(E(76 if s == 'W' else 88, code_r) + le(val & msk(n), n // 8))
def mflags(p, n, sg):                           # MLT flags: p = product (Python integer), n = bits of each operand
    lo, hi = p & msk(n), (p >> n) & msk(n)
    c = (hi != (msk(n) if lo >> (n - 1) else 0)) if sg else (hi != 0)
    st['f'] = (st['f'] & (FH | FN)) | (FZ if p == 0 else 0) | (FC if c else 0) | ((FP if c else 0) | (FS if p < 0 else 0) if sg else 0)
MLTI = {(True, 'W'): 22, (True, 'L'): 23, (False, 'W'): 28, (False, 'L'): 29}
def t_mul():
    k = rnd.randrange(6)
    if k == 0:                                                                                               # MLTUB A,u (R800): HL = A * u
        u = rnd.choice(list(R8)); p = (r['AX'] & 0xFF) * r8get(u); mflags(p, 8, False); wr_reg('HL', p, 16); seq([0xED, 0xC1 | u << 3])
    elif k == 1:                                                                                             # MLTUW HL,BC / HL,SP (R800): DE:HL = HL * rr
        nm, b2 = rnd.choice([('BC', 0xC3), ('SP', 0xF3)]); p = (r['HL'] & 0xFFFF) * (r[nm] & 0xFFFF)
        mflags(p, 16, False); wr_reg('HL', p, 16); wr_reg('DE', p >> 16, 16); seq([0xED, b2])
    elif k == 2:                                                                                             # MLTSB AL,u: AX (16 bits) = AL * u
        u = rnd.choice(list(R8)); p = sgn(r['AX'], 8) * sgn(r8get(u), 8); mflags(p, 8, True); wr_reg('AX', p, 16); seq(E(21, 0, u))
    else:
        sg = rnd.random() < .5; s = rnd.choice('WL'); n = BITS[s]; c = rg()
        a, b = (r['HL'] if s == 'W' else r['AX']), r[REG[c]]
        p = (sgn(a, n) * sgn(b, n)) if sg else ((a & msk(n)) * (b & msk(n)))
        mflags(p, n, sg)
        if s == 'W': wr_reg('HL', p, 16); wr_reg('DE', p >> 16, 16)                                          # MLTxW HL,rr: DE:HL
        else: r['AX'] = p & M32; r['DE'] = (p >> 32) & M32                                                   # MLTxL DE:AX,rr: DE:AX = AX * rr (64 bits)
        seq(E(MLTI[(sg, s)], 0, c))
def div_calc(dd, d, n, sg):                    # dd = 2n-bit dividend, d = n-bit divisor (bit patterns) -> (error, quotient, remainder)
    if sg:
        ddv, dv = sgn(dd, 2 * n), sgn(d, n)
        if dv == 0: return True, 0, 0
        q = abs(ddv) // abs(dv) * (1 if (ddv < 0) == (dv < 0) else -1); rem = ddv - q * dv
        return not -(1 << (n - 1)) <= q < (1 << (n - 1)), q, rem
    if d == 0 or dd // d >> n: return True, 0, 0
    return False, dd // d, dd % d
def div_ops(n, sg, want_err):                   # draws dividend / divisor until it does (or does not) give an error
    while True:
        d = rnd.getrandbits(n) if rnd.random() < .7 else rnd.getrandbits(rnd.randrange(1, n))
        if want_err and rnd.random() < .4: d = 0
        k = rnd.random()
        if sg and d and k < .5:                                                                              # quotient near the edges of the range
            dv = sgn(d, n); q = rnd.choice([-(1 << (n - 1)) - 1, -(1 << (n - 1)), (1 << (n - 1)) - 1, 1 << (n - 1), rnd.randrange(-(1 << (n - 1)), 1 << (n - 1))])
            rem = rnd.randrange(abs(dv)); dd = q * dv; dd += rem if dd >= 0 else -rem; dd &= msk(2 * n)
        elif d and k < .8: dd = rnd.randrange(d << n) if not sg else rnd.getrandbits(n + rnd.randrange(1, n))
        else: dd = rnd.getrandbits(2 * n) if want_err else rnd.getrandbits(n)
        e, q, rem = div_calc(dd, d, n, sg)
        if e == want_err: return dd, d, e, q, rem
DIVI = {(True, 'B'): 10, (True, 'W'): 11, (True, 'L'): 12, (False, 'B'): 14, (False, 'W'): 15, (False, 'L'): 16}
def div_emit(s, sg, want_err, te):              # assembles the operands and the instruction; returns (instruction bytes, function that applies the result)
    n = BITS[s]
    if s == 'B': c = rnd.randrange(6)
    else: c = rnd.choice([1, 3] + list(range(4, 16)))                                                       # divisor: any register but AX and DE
    dd, d, e, q, rem = div_ops(n, sg, want_err)
    lo, hi = dd & msk(n), (dd >> n) & msk(n)
    if e: q, rem = msk(n), lo                                                                                # error without exception: quotient = all ones, remainder = low part of the dividend
    if s == 'B':
        name, sh = R8[c]; ldx({'BC': 1, 'DE': 2, 'HL': 3}[name], (rnd.getrandbits(8) << (8 - sh)) | (d << sh), 'W')   # divisor in an 8-bit register
        ldx(0, hi << 8 | lo, 'W')
    else: ldx(c, d, s); ldx(2, hi, s); ldx(0, lo, s)                                                         # dividend DE:AX (W: 32 bits, L: 64 bits)
    def apply():
        if s == 'B': wr_reg('AX', (rem & 0xFF) << 8 | (q & 0xFF), 16)                                        # AL = quotient, AH = remainder
        else: wr_reg('AX', q, n); wr_reg('DE', rem, n)                                                       # AX = quotient, DE = remainder
        st['f'] = (st['f'] & (FH | FN)) | ((FP | FC) if e else (FZ if q & msk(n) == 0 else 0) | (FS if sg and q < 0 else 0))
    return E(DIVI[(sg, s)], 0, c), apply
def t_div():                                    # 1 in 5 with error (zero divisor / out-of-range quotient): here the exception is off, only flags and fixed result
    bs, apply = div_emit(rnd.choice('BWL'), rnd.random() < .5, rnd.random() < .2, False); apply(); seq(bs)
def t_xchg():
    n = 32; p, o = rg(), rg()
    ldl(p, data_addr(n)); a = r[REG[p]]; old = rdm(a, n); wrm(a, r[REG[o]], n); wr_reg(REG[o], old, n)
    seq(E(187, o, p))                                                                                        # EXL rr,(rr')
def t_cas():
    n = 32; p, o = rnd.randrange(1, 16), rg()
    ldl(p, data_addr(n)); a = r[REG[p]]; m = rdm(a, n)
    if rnd.random() < .5: ldl(0, m)                                                                          # half of the time AX is already equal
    res, f = arith(r['AX'], m, n, True, 0, xy_from_b=True); st['f'] = f; eq = (r['AX'] & msk(n)) == m
    wr_reg('AX', m, n)
    if eq: wrm(a, r[REG[o]], n)
    seq(E(189, p, o))                                                                                        # CASL (rr'),rr
# ---------- system ----------
cr = [0] * 32                                   # CR0-CR7 free; 9 vector, 11 cause, 12 auxiliary, 13 EPC, 14 {TE [2], MMU [0]}, 18 mode {previous [1], user [0]}
def t_cr():
    k = rnd.randrange(8); c = rg(); j = rnd.randrange(4)
    if j == 0: cr[k] = r[REG[c]]; seq(E(180, 0, c, k))                                                       # LDCR kk,rr
    elif j == 1: r[REG[c]] = cr[k]; seq(E(181, 0, c, k))                                                     # STCR rr,kk
    elif j == 2: cr[k] = r['AX']; seq(E(293, 0, 0, k))                                                       # MTCR n
    else: r['AX'] = cr[k]; seq(E(292, 0, 0, k))                                                              # MFCR n
# undefined ED second bytes (2-byte NOPs with TE = 0, cause 7 with TE = 1): every byte that is not a Z80 / R800 / FPU opcode, a prefix or a
# REV15 page (the REV14 extension bytes included), and the reserved R8064 FPU opcodes
_KEEP = set(range(0x40, 0x80)) | {0xA0, 0xA1, 0xA2, 0xA3, 0xA8, 0xA9, 0xAA, 0xAB, 0xB0, 0xB1, 0xB2, 0xB3, 0xB8, 0xB9, 0xBA, 0xBB,
         0xC1, 0xC9, 0xD1, 0xD9, 0xE1, 0xE9, 0xF9, 0xC3, 0xF3, 0x14, 0x80, 0x82, 0x92, 0xAF, 0xBC} | set(range(0x18, 0x20)) | set(range(0x88, 0x90)) | set(range(0x98, 0xA0))
REMOVED2 = [[0xED, x] for x in range(256) if x not in _KEEP and x not in (0x05, 0x0B, 0x0D, 0x0E) and not 0x20 <= x <= 0x25]
NOFPU = False                                   # REV12h: mini-FPU (BCD); the FPU opcodes it does not have are 2-byte undefined ED opcodes
nrem = [0]
def t_nop2():                                   # FENCE, ISYNC, PGINV, FLUSH (no visible effect here), undefined opcodes (TE = 0: NOP), PROT 0
    if rnd.random() < .15: cr[14] &= ~1; seq(E(176)); return
    if rnd.random() < .5: nrem[0] += 1; seq(rnd.choice(REMOVED2)); return
    seq(rnd.choice([E(184), E(185), [0xED, 0xCF], [0xED, 0xED], E(186, 0, rg()), E(53)]))

# ---------- FPU: each instruction = the unit commands its microcode sends (fop, n, din, dhi), executed on the unit model ----------
M64 = (1 << 64) - 1
nfp = {}
def fcnt(k): nfp[k] = nfp.get(k, 0) + 1
def poke(a, v, nbytes):                         # writes v to memory with instructions: LDL rr,nnnn + LDx (nnnn),rr (4 bytes at a time, the 2 of an 80-bit value with LDW)
    for off in range(0, nbytes, 4):
        z = 32 if nbytes - off >= 4 else 16; c = rg(); ldl(c, (v >> (8 * off)) & M32)
        wrm(a + off, r[REG[c]], z); seq(E(79 if z == 32 else 67, c) + le(a + off, 4))
def faddr(nb=10): return rnd.randrange(0x8000, 0x10000 - nb - 8) | hi16()
def fhl(a): ldl(3, a)
def fdepth(): return 8 - sum(FU.emp)
def fx(bs, fop, n=0, din=0, dhi=0):
    r0, r1 = FU.cmd(fop, n, din, dhi); return r0, r1
def dval():
    R = rnd.getrandbits; c = rnd.random()
    if c < 0.6: return (R(1) << 63) | ((1023 + rnd.randint(-30, 30)) << 52) | R(rnd.choice([52, 52, 20, 4]))
    if c < 0.7: return (R(1) << 63) | ((1023 + rnd.randint(0, 20)) << 52) | (R(6) << 46)
    if c < 0.75: return R(1) << 63
    if c < 0.8: return (R(1) << 63) | (R(52) or 1)
    if c < 0.85: return (R(1) << 63) | (0x7FF << 52)
    if c < 0.9: return (R(1) << 63) | (0x7FF << 52) | (R(52) or 1)
    return (R(1) << 63) | (rnd.randint(1, 2046) << 52) | R(52)
def fnum(lo, hi, sg=True): return ((1023 + rnd.randint(lo, hi)) << 52 | rnd.getrandbits(52)) | ((rnd.getrandbits(1) << 63) if sg else 0)
def msxval():
    if rnd.random() < 0.08: return 0
    e = rnd.randint(55, 75) if rnd.random() < 0.85 else rnd.randint(1, 127)
    return bcd_model.pack(rnd.getrandbits(1), e, rnd.choice([rnd.randint(10 ** 13, 10 ** 14 - 1), rnd.randint(1, 99) * 10 ** 12, rnd.randint(0, 10 ** 13)]))
def fld(v=None, kind=None):                     # a value onto the stack through memory (REV12h: MSX doubles only)
    kind = 'msx'
    if kind == '64':
        v = dval() if v is None else v; a = faddr(); poke(a, v, 8); fhl(a); fx(0, 0x0A, 0, rdm(a, 64)); fcnt('FLD64'); seq([0xED, 0xBC, 0x4A])
    elif kind == '32':
        a = faddr(); poke(a, rnd.getrandbits(32), 4); fhl(a); fx(0, 0x09, 0, rdm(a, 32)); fcnt('FLD32'); seq([0xED, 0xBC, 0x49])
    elif kind == 'int':
        a = faddr(); poke(a, rnd.getrandbits(rnd.choice([64, 20, 4])) * rnd.choice([1, 1, M64]) & M64, 8); fhl(a); fx(0, 0x06, 0, rdm(a, 64)); fcnt('FILD'); seq([0xED, 0xBC, 0x48])
    elif kind == '80':
        v = fpref53.to80(dval()) if rnd.random() < .5 else (rnd.getrandbits(1) << 79 | (16383 + rnd.randint(-40, 40)) << 64 | 1 << 63 | rnd.getrandbits(63))
        a = faddr(); poke(a, v, 10); fhl(a); fx(0, 0x26, 0, rdm(a, 64), rdm(a + 8, 16)); fcnt('FLD80'); seq([0xED, 0x85])
    else:
        a = faddr(); poke(a, msxval() if rnd.random() < .9 else rnd.getrandbits(64), 8); fhl(a); fx(0, 0x18, 0, rdm(a, 64)); fcnt('FLDM'); seq([0xED, 0xBC, 0x50])
def fconst():
    k = rnd.randrange(2); fx(0, 0x2A + k); fcnt('FLDK')
    seq([[0xED, 0xBC, 0x42], [0xED, 0x92]][k])
def fstore():
    k = rnd.choice([4, 6]); pop = rnd.random() < .5; a = faddr(); fhl(a)
    if k == 6:                                                                                   # FSTSW: F := {0, C3, 0, 0, 0, C2, 0, C0}
        r0, _ = fx(0, 0x29); st['f'] = r0 & 0xFF; fcnt('FSTSW'); seq([0xED, 0x14]); return
    fop, nb, ops = [(0x0C, 8, (0x4D, 0x4E)), (0x0B, 4, (0x4B, 0x4C)), (0x07, 8, None), (0x27, 10, None), (0x19, 8, (0x51, 0x52)), (0x0C, 8, (0x4D, 0x4E))][k]
    r0, r1 = fx(0, fop)
    if r0 is None: r0 = 0
    wrm(a, r0, 64 if nb >= 8 else 32)
    if nb == 10: wrm(a + 8, r1, 16)
    if pop: fx(0, 0x28)
    fcnt(('FST64', 'FST32', 'FIST', 'FST80', 'FSTM', 'FST64')[k] + ('P' if pop else ''))
    if k == 2: seq([0xED, 0x84 if pop else 0x83])
    elif k == 3: seq([0xED, 0x13 if pop else 0x12])
    else: seq([0xED, 0xBC, ops[pop]])
def farith():
    d = fdepth(); n = rnd.randrange(8) if rnd.random() < .2 else rnd.randrange(max(1, min(8, d))); k = rnd.choice([0, 1, 2, 3, 0, 1, 2, 3, 6, 7, 8, 9])
    if k < 4: fx(0, k, n); fcnt('FARITH'); seq([[0xED, 0xBC, n], [0xED, 0x18 | n], [0xED, 0x98 | n], [0xED, 0x88 | n]][k])
    elif k == 4: fx(0, 0x04); fcnt('FSQRT'); seq([0xED, 0x11])
    elif k == 5: fx(0, 0x08); fcnt('FRINT'); seq([0xED, 0xBC, 0x43])
    elif k == 6: fx(0, 0x05, n); fcnt('FCOM'); seq([0xED, 0xBC, 0x20 | n])
    elif k == 7: fx(0, 0x15); fcnt('FCOPP'); seq([0xED, 0x80])
    elif k == 8: fx(0, 0x23); fcnt('FCHS'); seq([0xED, 0xBC, 0x40])
    else: fx(0, 0x24); fcnt('FABS'); seq([0xED, 0xBC, 0x41])
def fstack():
    n = rnd.randrange(8); k = rnd.randrange(10)
    if k < 3: fx(0, 0x20, n); fcnt('FLDST'); seq([0xED, 0xBC, 0x10 | n])
    elif k < 6: fx(0, 0x21, n); fcnt('FXCH'); seq([0xED, 0xBC, 0x08 | n])
    elif k < 9: fx(0, 0x22, n); fcnt('FSTP'); seq([0xED, 0xBC, 0x18 | n])
    else: fx(0, 0x25); fcnt('FINIT'); seq([0xED, 0x82])
TRANS = [(0x34, [0xED, 0x97]), (0x35, [0xED, 0x81]), (0x36, [0xED, 0x10]), (0x37, [0xED, 0x15]), (0x38, [0xED, 0x93]), (0x39, [0xED, 0x17]), (0x3A, [0xED, 0x16]),
         (0x3B, [0xED, 0x95]), (0x3C, [0xED, 0x96]), (0x3D, [0xED, 0xBC, 0x44]), (0x3E, [0xED, 0xBC, 0x45]), (0x3F, [0xED, 0xBC, 0x46])]
def ftrans():
    k = rnd.randrange(12)
    if rnd.random() < .85:                                                                       # operands in the useful range
        if k < 4: fld(fnum(-20, 6), '64')
        elif k == 4: fld(fnum(-40, 40, False), '64')
        elif k == 5: fld(fnum(-10, 10), '64'); fld(fnum(-40, 40, False), '64')
        elif k == 6: fld(fnum(-10, 10), '64'); fld(fnum(-30, -2), '64')
        elif k in (7, 8): fld(fnum(-8, 8), '64'); fld(fnum(-8, 30), '64')
        elif k == 9: fld(fnum(-20, 70), '64')
        elif k == 10: fld(fnum(-20, 9), '64')
        else: fld(rnd.choice([fnum(-10, 4), (1023 + rnd.randint(0, 5)) << 52 | (rnd.getrandbits(4) << 48)]), '64'); fld(rnd.choice([fnum(-10, 10, False), fnum(-3, 5)]), '64')
    fop, bs = TRANS[k]; fx(0, fop); fcnt(('FSIN', 'FCOS', 'FSINC', 'FTAN', 'FLN', 'FYL2X', 'FYL2P', 'FREM', 'FREM1', 'FATN', 'FEXP', 'FPOW')[k]); seq(bs)
def fsave():
    u = rnd.choice([0, 2, 4, 7]); q = {0: 1, 2: 2, 4: 3, 7: 0}[u]; ldl(q, rnd.randrange(0x8000, 0xFF80) & ~1 | hi16()); a = r[REG[q]]   # FSAVE (uu): old 3-bit code
    if rnd.random() < .6:
        r0, _ = fx(0, 0x30); wrm(a, r0, 64)
        for i in range(8): r0, r1 = fx(0, 0x31); wrm(a + 8 + 10 * i, r0, 64); wrm(a + 16 + 10 * i, r1, 16)
        fcnt('FSAVE'); seq([0xED, 0xAF, 0x08 | u])
    else:
        fx(0, 0x32, 0, rdm(a, 32))
        for i in range(8): fx(0, 0x33, 0, rdm(a + 8 + 10 * i, 64), rdm(a + 16 + 10 * i, 16))
        fcnt('FRSTR'); seq([0xED, 0xAF, 0x48 | u])
def t_fpu():
    d = fdepth(); k = rnd.random()
    if d < 2 and k < .7: rnd.choice([fld, fld, fconst])()
    elif d >= 6 and k < .6: fstore()
    elif k > .95: fsave()
    else: rnd.choice([fld, fconst, farith, farith, farith, fstack, fstore, fstore])()
CTXR = ['AX', 'BC', 'DE', 'HL', 'IX', 'IY', 'SP']
NRN = ['R%d' % i for i in range(8)]
def t_ctx():                                    # SVCTX (a) / LDCTX (a): 16 words of 4 bytes: AX BC DE HL IX IY SP F R0..R7
    u = rg(); ldl(u, rnd.randrange(0x8000, 0xFF80) & ~3 | hi16()); a = r[REG[u]]
    if rnd.random() < .5:
        for i, nm in enumerate(CTXR): wrm(a + 4 * i, r[nm], 32)
        wrm(a + 28, st['f'], 32)
        for i in range(8): wrm(a + 32 + 4 * i, r[NRN[i]], 32)
        seq(E(191, 0, u))
    else:
        v = [rdm(a + 4 * i, 32) for i in range(16)]
        for i, nm in enumerate(CTXR): r[nm] = v[i]
        st['f'] = v[7] & 0xFF
        for i in range(8): r[NRN[i]] = v[8 + i]
        seq(E(192, 0, u)); chk_sp()
LCR = LDL_LEN + 4                               # length of ldcr(): LDL rr,nnnn + LDCR kk,rr
def ldcr(k, val):                               # CR[k] := val (through a drawn register)
    c = rg(); ldl(c, val); cr[k] = val & M32; seq(E(180, 0, c, k))
def trap(bs, cause, aux, epc, H):               # the instruction 'bs' does not execute: enters the exception and the program continues in the handler (H)
    emit(bs); assert code[0] <= H, 'handler too far'
    ntrap[(cause, aux if cause == 7 else 0, cr[18] & 1)] = ntrap.get((cause, aux if cause == 7 else 0, cr[18] & 1), 0) + 1
    cr[12] = aux; cr[11] = cause; cr[13] = epc & M32; cr[18] = (cr[18] & 1) << 1
    code[0] = H; done(cr[9])
SYSRT = E(183)
def handler(exp, cont=True, force=None, nextvec=False):   # reads cause / auxiliary / EPC / mode into registers (checked in the trace) and returns with SYSRT
    for k in (11, 12, 13, 18):
        c = rnd.choice([0, 1, 2, 3]); r[REG[c]] = cr[k]; seq(E(181, 0, c, k))
    assert (cr[11], cr[12]) == exp
    ln = (LCR if cont else 0) + (LCR if force is not None else 0) + (LCR if nextvec else 0) + len(SYSRT)
    dest = code[0] + ln
    if nextvec: ldcr(9, dest + GAP)
    if cont: ldcr(13, dest)
    if force is not None: ldcr(18, force)
    cr[18] >>= 1; emit(SYSRT); done(cr[13])                                                                  # SYSRT: mode := previous, PC := EPC
    if cont: assert code[0] == dest
GAP = 0x80
ntrap = {}                                      # (cause, auxiliary, mode) -> how many times
PRIV = [E(180, 0, 2, 9), E(181, 0, 3, 3), E(292, 0, 0, 14), E(293, 0, 0, 18), E(186, 0, 0), SYSRT, E(175, 0, 1), E(176), [0xED, 0x23, 0x01], E(177), E(178), E(53),
        [0xF3], [0xFB], [0xD3, 0x98], [0xDB, 0x98], [0xED, 0x78], [0xED, 0x79], [0xED, 0x56], [0xED, 0x47], [0xED, 0xA2], [0xED, 0xB3]]   # Z80: DI, EI, E/S, IM, LD I,A
def one_trap(H, user, te):                      # draws and assembles ONE instruction that causes an exception; returns (cause, auxiliary)
    kinds = ['scall'] + (['priv'] * 2 if user else []) + (['ill', 'ill', 'div'] if te else [])
    k = rnd.choice(kinds)
    if k == 'scall': n = rnd.getrandbits(8); trap(E(182, n >> 4, n & 15), 5, n, code[0] + 4, H); return 5, n
    if k == 'priv': trap(rnd.choice(PRIV), 7, 2, code[0], H); return 7, 2
    if k == 'ill': trap(rnd.choice([[0xED, 0xCF], [0xED, 0xED]] + REMOVED2), 7, 0, code[0], H); return 7, 0    # undefined ED / reserved opcode
    bs, apply = div_emit(rnd.choice('BWL'), rnd.random() < .5, True, True); trap(bs, 6, 0, code[0], H); return 6, 0   # divide error with TE: nothing changes
def t_trap():                                   # exception in supervisor mode
    te = rnd.random() < .7; ldcr(14, 4 if te else 0)
    if rnd.random() < .3:                                                                                    # SCALL returning through the natural EPC (the next instruction)
        n = rnd.getrandbits(8); H = code[0] + LCR + 4 + 5; ldcr(9, H); hl = 4 * 4 + len(SYSRT)
        x = code[0]; emit(E(182, n >> 4, n & 15) + E(134) + le(hl, 2)); cr[12] = n; cr[11] = 5; cr[13] = x + 4; cr[18] = (cr[18] & 1) << 1; done(H)
        handler((5, n), cont=False); assert st['pc'] == x + 4
        done(code[0])                                                                                        # the JRW over the handler
    else:
        H = code[0] + LCR + GAP; ldcr(9, H); exp = one_trap(H, False, te); handler(exp)
    if te: ldcr(14, 0)
USERPOOL = None
def t_user():                                   # enters user mode (JP USER), runs ordinary instructions and leaves through exceptions
    te = rnd.random() < .6; ldcr(14, 4 if te else 0)
    H = code[0] + LCR + LDL_LEN + 4 + GAP; ldcr(9, H)
    u = rg(); k = rnd.randrange(3); t = code[0] + LDL_LEN + 4 + k; ldl(u, t)
    emit(E(175, 0, u)); filler(k); cr[18] = 1; done(t)                                                       # JP USER,(a)
    rounds = rnd.randrange(1, 4)
    for i in range(rounds):
        for _ in range(rnd.randrange(0, 4)): rnd.choice(USERPOOL)()
        exp = one_trap(H, True, te); assert cr[18] == 2
        if i == rounds - 1: handler(exp, force=0)                        # last: returns in supervisor mode
        else: handler(exp, nextvec=True); H = code[0] + GAP; assert cr[18] == 1                               # returns to user mode
    if te: ldcr(14, 0)
USERPOOL = [t_alu, t_mul3, t_aluimm, t_cmov, t_mac, t_ldpc, t_ldsp, t_ldbr, t_incdec, t_shift, t_bit, t_ldrr, t_ldimm, t_mul, t_ldabs, t_xymov]
io = {'n': 0, 'chk': 0}
def io_rd8(): v = ((r['BC'] & 0xFF) + 37 * io['n'] + io['chk']) & 0xFF; io['n'] = (io['n'] + 1) & 0xFF; return v
def io_wr8(d): io['chk'] = ((((io['chk'] << 1) | (io['chk'] >> 7)) & 0xFF) ^ d ^ (r['BC'] & 0xFF))
def t_io():                                      # INW/INL rr,(C) and OUTW/OUTL (C),rr: successive bytes on port C
    t = rnd.randrange(2); z = (16, 32)[t]; rr = rg()
    if rnd.random() < .5:
        v = 0
        for k in range(z // 8): v |= io_rd8() << (8 * k)
        wr_reg(REG[rr], v, z)
        seq(E(163 + t, rr))
    else:
        v = r[REG[rr]] & msk(z)
        for k in range(z // 8): io_wr8((v >> (8 * k)) & 0xFF)
        seq(E(166 + t, rr))
TESTS = [(t_io, 8), (t_fpu, 0 if NOFPU else int(os.environ.get('FPU_PESO', '14'))), (t_trap, 3), (t_user, 3), (t_ctx, 2), (t_mul, 10), (t_div, 8), (t_xchg, 3), (t_cas, 4), (t_cr, 3), (t_nop2, 3), (t_alu, 22), (t_mul3, 5), (t_aluimm, 10), (t_cmov, 6), (t_ldext, 6), (t_pushm, 5), (t_ldsc, 6), (t_xadd, 3), (t_mac, 4), (t_br14, 5), (t_blk, 4), (t_ldxr, 8), (t_ldpc, 8), (t_ldsp, 6), (t_ldbr, 8), (t_xymov, 5), (t_incdec, 6), (t_shift, 10), (t_bit, 8), (t_ldrr, 5), (t_ldimm, 8), (t_ldmem, 8), (t_ldabs, 6), (t_ldidx, 8), (t_stack, 6),
         (t_jr, 5), (t_jpimm, 4), (t_jpreg, 4), (t_call, 4), (t_ret, 4)]
pool = [t for t, w in TESTS for _ in range(w)]
ld_sp(0xF000)
for c in range(16): ldl(c, rnd.getrandbits(32))
ldxy('IX', rnd.getrandbits(32)); ldxy('IY', rnd.getrandbits(32))
init = bytearray(rnd.getrandbits(8) for _ in range(0x8000))
mem[0x8000:] = init
snapshot_data = bytes(init)
while len(trace) < N and code[0] < 0x7C00: rnd.choice(pool)()
for c in range(4, 16): wrm(0x7F80 + 4 * c, r[REG[c]], 32); seq(E(79, c) + le(0x7F80 + 4 * c, 4))   # REV15: AX'..HL', R0..R7 to memory (checked in the final image)
emit([0x18, 0xFE])                              # JR $
final = bytes(mem)
start = bytearray(final); start[0x8000:] = snapshot_data      # initial memory: final code + initial data
open(pref + '_mem.hex', 'w').write('\n'.join('%02x' % b for b in start) + '\n')
open(pref + '_fim.hex', 'w').write('\n'.join('%02x' % b for b in final) + '\n')
open(pref + '_trace.txt', 'w').write('\n'.join(trace) + '\n')
open(pref + '_fpu.hex', 'w').write('%04x\n%02x\n' % (FU.sw(), FU.empties()) + ''.join(('x' * 16 if FU.emp[i] else '%016x' % FU.st[i]) + '\n' for i in range(8)))
sys.stderr.write('%d instructions, %d bytes of code, exceptions (cause, aux, user mode): %s, removed-opcode NOPs %d\nFPU %s\n' % (len(trace), code[0], sorted(ntrap.items()), nrem[0], sorted(nfp.items())))
