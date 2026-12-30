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
REG = {0: 'BC', 2: 'DE', 3: 'IY', 4: 'HL', 5: 'IX', 7: 'AX'}
R6 = [0, 2, 3, 4, 5, 7]; R4 = [0, 2, 4, 7]
FS, FZ, FY, FH, FX, FP, FN, FC = 0x80, 0x40, 0x20, 0x10, 0x08, 0x04, 0x02, 0x01
r = {n: 0 for n in ('AX', 'BC', 'DE', 'HL', 'IX', 'IY', 'SP')}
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
LDL_LEN = 7
def ldl(code_r, val):                           # LDL rr, nnnn (full 32-bit register)
    r[REG[code_r]] = val & M32; seq([0xED, 0x3A, 0x40 | code_r << 3 | 1] + le(val, 4))
def ld_sp(v):                                   # LD SP,nn (Z80): writes 16 bits
    wr_reg('SP', v, 16); seq([0x31] + le(v, 2))
def hi16(p=.3): return rnd.getrandbits(16) << 16 if rnd.random() < p else 0
def data_addr(n): return rnd.randrange(0x8000, 0xFFF0 - 8) | hi16()
ALU3 = {'ADD': (0xC0, 0), 'SUB': (0xC0, 2), 'ADC': (0xC2, 0), 'SUBC': (0xC2, 2), 'AND': (0xC6, 0), 'OR': (0xC6, 2), 'XOR': (0xC7, 0)}
def t_alu():                                    # REV13: three-operand ALU d := a op b (ED 11 bbb ccc, kk ddd aaa); CPx keeps its 2 operands (ED 02)
    op = rnd.choice(['ADD', 'ADC', 'SUB', 'SUBC', 'AND', 'OR', 'XOR', 'CP']); s = 'L' if op in ('ADC', 'SUBC') else rnd.choice('WL'); n = BITS[s]; c = st['f'] & FC   # REV14: ADCW/SUBCW removed
    if op == 'CP':
        d, sc = rnd.choice(R6), rnd.choice(R6)
        res, f = arith(r[REG[d]], r[REG[sc]], n, True, 0, xy_from_b=True); st['f'] = f; seq([0xED, 0x02, TT[s] << 6 | d << 3 | sc]); return
    d, ra, rb = rnd.choice(R6), rnd.choice(R6), rnd.choice(R6)
    if rnd.random() < .3: ra = d                                                                             # the 2-operand shorthand (ADDL HL,BC)
    a, b = r[REG[ra]], r[REG[rb]]
    if op in ('AND', 'OR', 'XOR'): res, f = logic(op, a, b, n)
    else: res, f = arith(a, b, n, op in ('SUB', 'SUBC'), c if op in ('ADC', 'SUBC') else 0)
    wr_reg(REG[d], res, n); st['f'] = f
    b2, kk = ALU3[op]; seq([0xED, b2 | rb << 3, (kk + TT[s]) << 6 | d << 3 | ra])
def t_mul3():                                   # REV13: MULW / MULL d, a, b: d := low half of a * b (unsigned), flags as MLTUW / MLTUL
    s = rnd.choice('WL'); n = BITS[s]; d, ra, rb = rnd.choice(R6), rnd.choice(R6), rnd.choice(R6)
    p = (r[REG[ra]] & msk(n)) * (r[REG[rb]] & msk(n)); mlo(p, n); wr_reg(REG[d], p, n)
    seq([0xED, 0xC7 | rb << 3, (2 + TT[s]) << 6 | d << 3 | ra])
def mlo(p, n):                                   # REV14 low-half multiply flags: S, Z of the n-bit result, H and N kept, the rest 0
    lo = p & msk(n); st['f'] = (st['f'] & (FH | FN)) | (FZ if lo == 0 else 0) | (FS if lo >> (n - 1) else 0)
# ---------- REV14 ----------
def therm(t): return msk(min(t, 32))
def bu(op, a, b, n, old=0):                     # model of r8032_bitu: (result, flags) ; a is masked to n bits, b = shift count / {len, pos}
    a &= msk(n); k = b & 31; c = 0
    if op == 'SHL': res = (a << k) & msk(n); c = 1 if (k and k <= n and (a >> (n - k)) & 1) else 0
    elif op == 'SHR': res = a >> k; c = (a >> (k - 1)) & 1 if k else 0
    elif op == 'SAR': sa = sgn(a, n); res = (sa >> k) & msk(n); c = (sa >> (k - 1)) & 1 if k else 0
    elif op == 'ROL': q = k % n; res = ((a << q) | (a >> (n - q))) & msk(n); c = res & 1 if k else 0
    elif op == 'ROR': q = k % n; res = ((a >> q) | (a << (n - q))) & msk(n); c = (res >> (n - 1)) & 1 if k else 0
    elif op == 'CLZ': res = n - a.bit_length(); c = 1 if res == n else 0
    elif op == 'POPC': res = bin(a).count('1')
    elif op == 'BSWAP': res = int.from_bytes(a.to_bytes(4, 'little'), 'big')
    elif op == 'SXB': res = sgn(a, 8) & M32
    elif op == 'SXW': res = sgn(a, 16) & M32
    else:
        pos, ln = b & 31, (b >> 8) & 63
        if op in ('BFX', 'BFS'):
            sh = a >> pos; res = sh & therm(ln)
            if op == 'BFS' and ln and (sh >> ((ln - 1) & 31)) & 1: res |= ~therm(ln) & M32
        else:
            mi = therm(ln + pos) & ~therm(pos); res = (old & ~mi | ((a << pos) & M32) & mi) & M32
    res &= msk(n)
    return res, szx(res, n) | (FP if par8(res) else 0) | (FC if c else 0)
SHOPS = ['SHL', 'SHR', 'SAR', 'ROL']
SHOPS5 = SHOPS + ['ROR']
def t_bu():                                     # shifts / rotates by n (immediate: ED F0/F2 kk ddd aaa n; register: ED F6/F7 kk ddd bbb), CLZL POPCL BSWAP, bit fields
    k = rnd.randrange(4); d, a = rnd.choice(R6), rnd.choice(R6)
    if k < 2:
        s = rnd.choice('WL'); n = BITS[s]; j = rnd.randrange(5)
        if k == 0:
            cnt = rnd.randrange(32) if rnd.random() < .8 else rnd.choice([0, 1, n - 1, n])
            res, f = bu(SHOPS5[j], r[REG[a]], cnt, n); wr_reg(REG[d], res, n); st['f'] = f
            seq([0xED, 0xFB, (0 if s == 'W' else 1) << 6 | d << 3 | a, cnt] if j == 4 else [0xED, 0xF0 if s == 'W' else 0xF2, j << 6 | d << 3 | a, cnt & 0xFF])
        else:
            if rnd.random() < .7 and a != d: ldl(a, rnd.randrange(40))
            res, f = bu(SHOPS5[j], r[REG[d]], r[REG[a]] & msk(n), n); wr_reg(REG[d], res, n); st['f'] = f
            seq([0xED, 0xFB, (2 if s == 'W' else 3) << 6 | d << 3 | a] if j == 4 else [0xED, 0xF6 if s == 'W' else 0xF7, j << 6 | d << 3 | a])
    elif k == 2:
        j = rnd.randrange(3); v = r[REG[a]]
        if rnd.random() < .3: v = v >> rnd.randrange(32); ldl(a, v)
        res, f = bu(('CLZ', 'POPC', 'BSWAP')[j], r[REG[a]], 0, 32); r[REG[d]] = res
        if j < 2: st['f'] = f
        seq([0xED, 0xCB, j << 6 | d << 3 | a])
    else:
        j = rnd.randrange(3); ln = rnd.randrange(1, 33); pos = rnd.randrange(33 - ln) if rnd.random() < .85 else rnd.randrange(32)
        res, f = bu(('BFX', 'BFS', 'BFI')[j], r[REG[a]], ln << 8 | pos, 32, r[REG[d]]); r[REG[d]] = res; st['f'] = f
        seq([0xED, 0xBD, j << 6 | d << 3 | a, pos, ln])
def t_aluimm():                                 # REV14: op d, a, nn (ED C8 / CA / CE kk ddd aaa nn nn): L forms sign- (ADD, CP, LEAL, MUL) or zero-extended (logic)
    j = rnd.randrange(12); d, a = rnd.choice(R6), rnd.choice(R6); v = rnd.getrandbits(16) if rnd.random() < .8 else rnd.choice([0, 1, 0x7FFF, 0x8000, 0xFFFF])
    b2, kk = (0xC8, 0xCA, 0xCE)[j // 4], j % 4; sx = sgn(v, 16) & M32
    if j in (0, 1): n = (16, 32)[j]; res, f = arith(r[REG[a]], v if n == 16 else sx, n, False, 0); wr_reg(REG[d], res, n); st['f'] = f
    elif j in (2, 3): n = (16, 32)[j - 2]; d = 0; res, f = arith(r[REG[a]], v if n == 16 else sx, n, True, 0, xy_from_b=True); st['f'] = f
    elif j < 10: op = ('AND', 'OR', 'XOR')[(j - 4) // 2]; n = (16, 32)[j & 1]; res, f = logic(op, r[REG[a]], v, n); wr_reg(REG[d], res, n); st['f'] = f
    elif j == 10: r[REG[d]] = (r[REG[a]] + sx) & M32
    else: p = r[REG[a]] * sx; mlo(p, 32); r[REG[d]] = p & M32
    seq([0xED, b2, kk << 6 | d << 3 | a] + le(v, 2))
CCN = [(0xBE, 0), (0xBE, 1), (0xBE, 2), (0xBE, 3), (0xBF, 0), (0xBF, 1), (0xBF, 2), (0xBF, 3)]
def t_cmov():                                   # REV14: CMOVL cc, d, a (ED BE / BF kk ddd aaa): NZ Z NC C / PO PE P M
    cc = rnd.randrange(8); d, a = rnd.choice(R6), rnd.choice(R6)
    if cond(cc): r[REG[d]] = r[REG[a]]
    b2, kk = CCN[cc]; seq([0xED, b2, kk << 6 | d << 3 | a])
def t_ldext():                                  # REV14: LDZB / LDSB / LDZW / LDSW d, (a) (ED CB kk ddd aaa, REV14c): 32-bit result
    j = rnd.choice([0, 2]); d, p = rnd.choice(R6), rnd.choice(R6); n = (8, 8, 16, 16)[j]   # REV14b: LDSB / LDSW removed
    ldl(p, data_addr(n)); v = rdm(r[REG[p]], n)
    r[REG[d]] = (sgn(v, n) & M32) if j & 1 else v
    seq([0xED, 0xCB, j << 6 | d << 3 | p])
OD = [7, 0, 2, 4, 5, 3]
def t_pushm():                                  # REV14: PUSHM / POPM first-last (order AX BC DE HL IX IY; ED E3 0k fff lll, REV14c)
    chk_sp(); f = rnd.randrange(6); l = rnd.randrange(f, 6); rs = [REG[c] for c in OD[f:l + 1]]
    if rnd.random() < .5:
        for nm in rs: wrm(r['SP'] - 4, r[nm], 32); r['SP'] = (r['SP'] - 4) & M32
        seq([0xED, 0xE3, OD[f] << 3 | OD[l]])
    else:
        for nm in rs[::-1]: r[nm] = rdm(r['SP'], 32); r['SP'] = (r['SP'] + 4) & M32
        seq([0xED, 0xE3, 0x40 | OD[f] << 3 | OD[l]])
def t_ldsc():                                   # REV14: LDW (xy+rr*2) / LDL (xy+rr*4) (ED F4 / F5 kk bbb ddd: kk = ld IX, st IX, ld IY, st IY); LEAL d,(xy+rr[*4]) (ED DB/EB 1k bbb ddd)
    x = rnd.choice([5, 3]); ix = rnd.choice([c for c in R6 if c != x]); w = rnd.random() < .5; n = 16 if w else 32; sc = 1 if w else 2
    t = data_addr(n) & ~3; idx = rnd.randrange(0, 0x400); base = (t - (idx << sc)) & M32
    ldl(x, base); ldl(ix, idx | (rnd.getrandbits(14) << 18 if rnd.random() < .2 else 0))
    a = (r[REG[x]] + (r[REG[ix]] << sc)) & M32; o = rnd.choice(R6); kk = rnd.randrange(5)
    if kk == 4:
        sc4 = rnd.random() < .5; r[REG[o]] = (r[REG[x]] + (r[REG[ix]] << (2 if sc4 else 0))) & M32
        seq([0xED, 0xC3 | x << 3, (3 if sc4 else 2) << 6 | ix << 3 | o]); return
    ld = kk % 2 == 0
    if ld: wr_reg(REG[o], rdm(a, n), n)
    else: wrm(a, r[REG[o]], n)
    seq([0xED, 0xF4 if w else 0xF5, ((0 if ld else 1) + (2 if x == 3 else 0)) << 6 | ix << 3 | o])
def t_xadd():                                   # REV14: XADDL d, (a) (ED CB 01 ddd aaa, REV14c): (a) := (a) + d, d := old (a); flags of the 32-bit add
    d, p = rnd.choice(R6), rnd.choice(R6); ldl(p, data_addr(32)); a = r[REG[p]]; old = rdm(a, 32)
    res, f = arith(r[REG[d]], old, 32, False, 0); wrm(a, res, 32); r[REG[d]] = old; st['f'] = f
    seq([0xED, 0xCB, 0x40 | d << 3 | p])
def t_mac():                                    # REV14: MACW / MACL d, a, b (ED C2+b, kk = 00 W / 10 L): d := d + low(a * b), flags of the add
    s = rnd.choice('WL'); n = BITS[s]; d, ra, rb = rnd.choice(R6), rnd.choice(R6), rnd.choice(R6)
    p = ((r[REG[ra]] & msk(n)) * (r[REG[rb]] & msk(n))) & msk(n); res, f = arith(r[REG[d]], p, n, False, 0); wr_reg(REG[d], res, n); st['f'] = f
    seq([0xED, 0xC2 | rb << 3, (0 if s == 'W' else 2) << 6 | d << 3 | ra])
def t_br14():                                   # REV14: DJNZL r, nn (ED 2A 11 000 rrr nn nn, REV14c) and CALLR nn (ED 08 nn nn)
    k = rnd.randrange(0, 5)
    if rnd.random() < .5:
        c = rnd.choice(R6)
        if rnd.random() < .5: ldl(c, rnd.choice([1, 2, 0, 0x10000]))
        v = (r[REG[c]] - 1) & M32; r[REG[c]] = v; branch([0xED, 0x2A, 0xC0 | c] + le(k, 2), v != 0, k)
    else:
        chk_sp(); push_ret(code[0] + 4); branch([0xED, 0x08] + le(k, 2), True, k)
def blkfl(): st['f'] = (st['f'] & (FS | FZ | FY | FX | FC)) | (FP if r['BC'] & 0xFFFF else 0)
def t_blk():                                    # LDIR (native word mode, REV14), LDIRL, FILLL: one trace line per iteration
    kind = rnd.randrange(3); cnt = rnd.randrange(1, 24)
    src = rnd.randrange(0x8010, 0xF000) & (~3 if rnd.random() < .6 else ~0); ov = rnd.random()
    dst = src + rnd.choice([1, 2, 3, 4, 5]) if ov < .25 else (src - rnd.randrange(1, 8)) if ov < .4 else rnd.randrange(0x8000, 0xF000) & (~3 if rnd.random() < .6 else ~0)
    hh = hi16(.2)
    if kind == 0:
        ldl(4, src | hh); ldl(2, dst | hh); ldl(0, cnt | (rnd.getrandbits(16) << 16 if rnd.random() < .3 else 0))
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
        ldl(4, src | hh); ldl(2, dst | hh); ldl(0, rnd.randrange(1, 7)); x = emit([0xED, 0x0F if kind == 1 else 0x36])
        while True:
            if kind == 1: wrm(r['DE'], rdm(r['HL'], 32), 32); r['HL'] = (r['HL'] + 4) & M32
            else: wrm(r['DE'], r['AX'], 32)
            r['DE'] = (r['DE'] + 4) & M32; r['BC'] = (r['BC'] - 1) & M32
            st['f'] = (st['f'] & (FS | FZ | FY | FX | FC)) | (FP if r['BC'] else 0)
            if r['BC']: done(x)
            else: done(code[0]); break
def r8put(u, v): name, sh = R8[u]; r[name] = (r[name] & ~(0xFF << sh) & M32) | ((v & 0xFF) << sh)
def t_ldxr():                                   # REV13: LDW/LDL/LD with (IX+rr) / (IY+rr): address = xy + rr (ED 11 xxx 100 / 011, kk bbb ddd)
    x = rnd.choice([5, 3]); ix = rnd.choice(R6); byte = rnd.random() < .3; n = 8 if byte else BITS[rnd.choice('WL')]
    t = data_addr(n) & ~1
    if ix == x: ldl(x, (t >> 1) | (rnd.getrandbits(15) << 16 if rnd.random() < .3 else 0))
    else: base = rnd.randrange(0, 1 << 32); ldl(x, base); ldl(ix, (t - base) & M32)
    a = (r[REG[x]] + r[REG[ix]]) & M32; ld = rnd.random() < .5
    if byte:
        o = rnd.choice(list(R8))
        if ld: r8put(o, rdm(a, 8))
        else: wrm(a, r8get(o), 8)
        seq([0xED, 0xC3 | x << 3, (0 if ld else 1) << 6 | ix << 3 | o])
    else:
        o = rnd.choice(R6)
        if ld: wr_reg(REG[o], rdm(a, n), n)
        else: wrm(a, r[REG[o]], n)
        seq([0xED, 0xC4 | x << 3, ((0 if ld else 2) + (1 if n == 32 else 0)) << 6 | ix << 3 | o])
def t_ldpc():                                   # REV13: (PC+dd): address = PC of the next instruction + dd (ED A7 kk mmm rrr dd dd); LEAL rr,(PC+dd)
    pcn = code[0] + 5; t = data_addr(32); dd = (t - pcn) & 0xFFFF; a = (pcn + sgn(dd, 16)) & M32; k = rnd.randrange(7)
    if k < 4:
        n = (16, 32)[k & 1]; o = rnd.choice(R6)
        if k < 2: wr_reg(REG[o], rdm(a, n), n)
        else: wrm(a, r[REG[o]], n)
        b3 = k << 6 | o
    elif k < 6:
        o = rnd.choice(list(R8))
        if k == 4: r8put(o, rdm(a, 8))
        else: wrm(a, r8get(o), 8)
        b3 = (k - 4) << 6 | 1 << 3 | o
    else:
        o = rnd.choice(R6); r[REG[o]] = a; b3 = 2 << 3 | o
    seq([0xED, 0xA7, b3] + le(dd, 2))
def t_ldsp():                                   # REV14f: (SP+dd): address = SP + dd (ED A7 kk mmm rrr dd dd, mmm = 011 W/L, 100 8-bit, 101 LDAL)
    chk_sp(); t = data_addr(32); dd = (t - r['SP']) & 0xFFFF; a = (r['SP'] + sgn(dd, 16)) & M32; k = rnd.randrange(7)
    if k < 4:
        n = (16, 32)[k & 1]; o = rnd.choice(R6)
        if k < 2: wr_reg(REG[o], rdm(a, n), n)
        else: wrm(a, r[REG[o]], n)
        b3 = k << 6 | 3 << 3 | o
    elif k < 6:
        o = rnd.choice(list(R8))
        if k == 4: r8put(o, rdm(a, 8))
        else: wrm(a, r8get(o), 8)
        b3 = (k - 4) << 6 | 4 << 3 | o
    else:
        o = rnd.choice(R6); r[REG[o]] = a; b3 = 5 << 3 | o
    seq([0xED, 0xA7, b3] + le(dd, 2))
def t_ldbr():                                   # REV14f: (SP+rr) (ED CC / D3) and (PC+rr) (ED CD / FB): address = SP / next PC + rr; LDAL d,(SP/PC+rr[*4])
    pc_ = rnd.random() < .5; chk_sp(); ix = rnd.choice(R6); kk = rnd.randrange(6); byte = kk >= 4 and kk < 5; t = data_addr(32) & ~3
    base = lambda: (code[0] + 7 + 3) if pc_ else r['SP']                   # after the LDL ix (7 bytes) the instruction (3 bytes) ends at code + 10
    if kk == 5:                                                               # LDAL
        sc4 = rnd.random() < .5; v = rnd.getrandbits(32) if not sc4 else rnd.getrandbits(30); ldl(ix, v)
        b0 = (code[0] + 3) if pc_ else r['SP']; o = rnd.choice(R6)
        r[REG[o]] = (b0 + (r[REG[ix]] << (2 if sc4 else 0))) & M32
        seq([0xED, 0xFB if pc_ else 0xD3, (3 if sc4 else 2) << 6 | ix << 3 | o]); return
    ldl(ix, (t - base()) & M32); b0 = (code[0] + 3) if pc_ else r['SP']; a = (b0 + r[REG[ix]]) & M32; ld = rnd.random() < .5
    if kk == 4:
        o = rnd.choice(list(R8))
        if ld: r8put(o, rdm(a, 8))
        else: wrm(a, r8get(o), 8)
        seq([0xED, 0xFB if pc_ else 0xD3, (0 if ld else 1) << 6 | ix << 3 | o])
    else:
        n = BITS[rnd.choice('WL')]; o = rnd.choice(R6)
        if ld: wr_reg(REG[o], rdm(a, n), n)
        else: wrm(a, r[REG[o]], n)
        seq([0xED, 0xCD if pc_ else 0xCC, ((0 if ld else 2) + (1 if n == 32 else 0)) << 6 | ix << 3 | o])
def t_incdec():
    inc = rnd.random() < .5; s = rnd.choice('WL'); n = BITS[s]; d = rnd.choice(R6)
    res, f = arith(r[REG[d]], 1, n, not inc, 0, keepc=True)
    wr_reg(REG[d], res, n); st['f'] = f; seq([0xED, 0x3E if inc else 0x3C, TT[s] << 6 | d << 3 | 1])
LDB2 = {'W': 0x3B, 'L': 0x3A}
R8 = {0: ('BC', 8), 1: ('BC', 0), 2: ('DE', 8), 3: ('DE', 0), 4: ('HL', 8), 5: ('HL', 0), 7: ('AX', 0)}
def t_shift():
    op = rnd.choice(['SHL', 'SHR', 'SAR', 'RLC', 'RRC']); s = rnd.choice('BWL' if op in ('SHL', 'SHR', 'SAR') else 'WL'); n = BITS[s]; tt = 'BWL'.index(s)
    if s == 'B':
        u = rnd.choice(list(R8)); name, sh = R8[u]; res, f = shift(op, r[name] >> sh, 8)
        r[name] = (r[name] & ~(0xFF << sh) & M32) | (res << sh); fld = u
    else:
        fld = rnd.choice(R6); res, f = shift(op, r[REG[fld]], n); wr_reg(REG[fld], res, n)
    st['f'] = f
    if op == 'SAR': seq([0xED, 0x29, tt << 6 | 6 << 3 | fld])
    else: seq([0xED, {'SHL': 0x29, 'SHR': 0x28, 'RLC': 0x06, 'RRC': 0x07}[op], tt << 6 | fld << 3 | 6])
def t_bit():
    op = rnd.choice(['BIT', 'RES', 'SET']); s = rnd.choice('WL'); n = BITS[s]; t = rnd.choice(R4); b = rnd.randrange(n); v = r[REG[t]]
    if op == 'BIT':
        res = v & (1 << b) & msk(n)
        st['f'] = szx(res, n) & ~(FY | FX) | (v & (FY | FX)) | FH | (FP if res == 0 else 0) | (st['f'] & FC)       # PV = Z
    elif op == 'RES': wr_reg(REG[t], v & ~(1 << b), n)
    else: wr_reg(REG[t], v | (1 << b), n)
    if s == 'W': seq([0xED, 0x2F if op == 'SET' else 0x30, (0x80 if op == 'RES' else 0) | b << 3 | t])
    else: seq([0xED, {'BIT': 0x33, 'RES': 0x32, 'SET': 0x31}[op], b << 3 | t])
def t_ldrr():
    s = rnd.choice('WL'); n = BITS[s]; d, sc = rnd.choice(R6), rnd.choice(R6)
    wr_reg(REG[d], r[REG[sc]], n); seq([0xED, LDB2[s], 0x40 | d << 3 | sc])
def t_ldimm():
    s = rnd.choice('WL'); n = BITS[s]; d = rnd.choice(R6); v = rnd.getrandbits(n)
    wr_reg(REG[d], v, n); seq([0xED, LDB2[s], 0x40 | d << 3 | 1] + le(v, n // 8))
def t_ldmem():
    s = rnd.choice('WL'); n = BITS[s]; p, o = rnd.choice(R6), rnd.choice(R6)
    ldl(p, data_addr(n)); a = r[REG[p]]
    if rnd.random() < .5: wr_reg(REG[o], rdm(a, n), n); seq([0xED, LDB2[s], o << 3 | p])                     # LDx rr,(rr')
    else: wrm(a, r[REG[o]], n); seq([0xED, LDB2[s], 0xC0 | p << 3 | o])                                     # LDx (rr),rr'
def t_ldabs():
    s = rnd.choice('WL'); n = BITS[s]; o = rnd.choice(R6); a = data_addr(n)
    if rnd.random() < .5: wr_reg(REG[o], rdm(a, n), n); seq([0xED, LDB2[s], 0x80 | o << 3 | 1] + le(a, 4))  # LDx rr,(nnnn)   (32-bit address)
    else: wrm(a, r[REG[o]], n); seq([0xED, LDB2[s], o << 3 | 1] + le(a, 4))                                 # LDx (nnnn),rr
def t_ldidx():
    s = rnd.choice('WL'); n = BITS[s]; x = rnd.choice([5, 3]); o = rnd.choice(R6); pfx = 0xDD if x == 5 else 0xFD
    ldl(x, rnd.randrange(0xA000, 0xE000) | hi16())
    dd = rnd.randrange(-0x1000, 0x1000); a = (r[REG[x]] + dd) & M32; d2 = le(dd & 0xFFFF, 2); k = rnd.randrange(3)
    low = {'W': 1, 'L': 6}[s]
    if k == 0: wrm(a, r[REG[o]], n); seq([0xED, pfx, o << 3 | low] + d2)                                    # LDx (IX+dd),rr
    elif k == 1: v = rnd.getrandbits(n); wrm(a, v, n); seq([0xED, pfx, 0x40 | o << 3 | low] + d2 + le(v, n // 8))   # LDx (IX+dd),immediate
    else: wr_reg(REG[o], rdm(a, n), n); seq([0xED, pfx, 0x80 | o << 3 | low] + d2)                         # LDx rr,(IX+dd)
def chk_sp():
    if not 0x9000 <= r['SP'] <= 0xFFE0: ld_sp(rnd.randrange(0xC000, 0xFF00))
def t_stack():
    chk_sp(); n = 32; o = rnd.choice(R6)
    if rnd.random() < .5: wrm(r['SP'] - 4, r[REG[o]], n); r['SP'] = (r['SP'] - 4) & M32; seq([0xED, 0x38, 0x80 | 1 << 3 | o])   # PUSHL
    else:                                                                                                    # POPL (the value read holds before SP changes)
        v = rdm(r['SP'], n); wr_reg(REG[o], v, n); r['SP'] = (r['SP'] + 4) & M32; seq([0xED, 0x38, 1 << 3 | o])
def branch(bs, taken, k, target=None):          # forward branch over k bytes; not taken: the k NOPs are executed
    a = emit(bs)
    if taken: filler(k); done(code[0] if target is None else target)
    else: done(code[0]); nops(k)
def t_jr():
    k = rnd.randrange(0, 5); kind = rnd.randrange(3)
    if kind == 0: branch([0xED, 0x2D] + le(k, 2), True, k)                                                   # JRW nn
    elif kind == 1: cc = rnd.randrange(8); branch([0xED, 0x2A, cc << 3 | 1] + le(k, 2), cond(cc), k)         # JRW cc,nn
    else:                                                                                                    # DJNZW nn: counter = BC (16 bits)
        b = (r['BC'] - 1) & 0xFFFF; wr_reg('BC', b, 16); branch([0xED, 0x2E] + le(k, 2), b != 0, k)
def t_jpimm():
    k = rnd.randrange(0, 5)
    if rnd.random() < .5: t = code[0] + 6 + k; branch([0xED, 0x2C] + le(t, 4), True, k)                     # JPL nnnn
    else: cc = rnd.randrange(8); t = code[0] + 7 + k; branch([0xED, 0x2A, 0x80 | cc << 3 | 1] + le(t, 4), cond(cc), k)   # JPL cc,nnnn
def t_jpreg():
    k = rnd.randrange(0, 5); v = rnd.choice(R6)
    t = code[0] + LDL_LEN + 3 + k; ldl(v, t)                                                                 # after the LDL (7 bytes) and the JP (3 bytes)
    if rnd.random() < .5: branch([0xED, 0x2A, 0x40 | v << 3 | 1], True, k)                                   # JPL (vv)
    else: cc = rnd.randrange(8); branch([0xED, 0x2A, cc << 3 | v], cond(cc), k)                              # JPL cc,(vv)
def push_ret(ret):
    wrm(r['SP'] - 4, ret, 32); r['SP'] = (r['SP'] - 4) & M32
def t_call():
    chk_sp(); k = rnd.randrange(0, 5); kind = rnd.randrange(3)
    if kind == 0:                                                                                            # CALLL nnnn
        ln = 6; t = code[0] + ln + k; push_ret(code[0] + ln)
        branch([0xED, 0x35] + le(t, 4), True, k)
    else:
        v = rnd.choice(R4); t = code[0] + LDL_LEN + 3 + k; ldl(v, t)
        if kind == 1: push_ret(code[0] + 3); branch([0xED, 0x37, 1 << 3 | v], True, k)                       # CALLL (rr)
        else:                                                                                                # CALLL cc,(rr)
            cc = rnd.randrange(8); tk = cond(cc)
            if tk: push_ret(code[0] + 3)
            branch([0xED, 0x37, 0xC0 | cc << 3 | v], tk, k)
def t_ret():
    chk_sp(); k = rnd.randrange(0, 5); v = rnd.choice(R6); cc = rnd.randrange(9)
    ln = 2 if cc == 8 else 3
    t = code[0] + LDL_LEN + 3 + ln + k                                                                       # LDL (7) + PUSHL (3) + RETL
    ldl(v, t)
    wrm(r['SP'] - 4, r[REG[v]], 32); r['SP'] = (r['SP'] - 4) & M32; seq([0xED, 0x38, 0x80 | 1 << 3 | v])     # PUSHL rr
    tk = True if cc == 8 else cond(cc)
    if tk: r['SP'] = (r['SP'] + 4) & M32
    bs = [0xED, 0x04] if cc == 8 else [0xED, 0x03, 0x40 | cc << 3]
    branch(bs, tk, k)                                                                                        # RETL / RETL cc
def sgn(v, n): v &= msk(n); return v - (1 << n) if v >> (n - 1) else v
def r8get(u): name, sh = R8[u]; return (r[name] >> sh) & 0xFF
def ldx(code_r, val, s):                        # LDW/LDL rr, immediate
    n = BITS[s]; wr_reg(REG[code_r], val, n); seq([0xED, LDB2[s], 0x40 | code_r << 3 | 1] + le(val & msk(n), n // 8))
def mflags(p, n, sg):                           # MLT flags: p = product (Python integer), n = bits of each operand
    lo, hi = p & msk(n), (p >> n) & msk(n)
    c = (hi != (msk(n) if lo >> (n - 1) else 0)) if sg else (hi != 0)
    st['f'] = (st['f'] & (FH | FN)) | (FZ if p == 0 else 0) | (FC if c else 0) | ((FP if c else 0) | (FS if p < 0 else 0) if sg else 0)
def t_mul():
    k = rnd.randrange(6)
    if k == 0:                                                                                               # MLTUB A,u (R800): HL = A * u
        u = rnd.choice(list(R8)); p = (r['AX'] & 0xFF) * r8get(u); mflags(p, 8, False); wr_reg('HL', p, 16); seq([0xED, 0xC1 | u << 3])
    elif k == 1:                                                                                             # MLTUW HL,BC / HL,SP (R800): DE:HL = HL * rr
        nm, b2 = rnd.choice([('BC', 0xC3), ('SP', 0xF3)]); p = (r['HL'] & 0xFFFF) * (r[nm] & 0xFFFF)
        mflags(p, 16, False); wr_reg('HL', p, 16); wr_reg('DE', p >> 16, 16); seq([0xED, b2])
    elif k == 2:                                                                                             # MLTSB AL,u: AX (16 bits) = AL * u
        u = rnd.choice(list(R8)); p = sgn(r['AX'], 8) * sgn(r8get(u), 8); mflags(p, 8, True); wr_reg('AX', p, 16); seq([0xED, 0x3F, 0x08 | u])
    else:
        sg = rnd.random() < .5; s = rnd.choice('WL'); n = BITS[s]; c = rnd.choice(R6); b2 = 0x3F if sg else 0x3E
        a, b = (r['HL'] if s == 'W' else r['AX']), r[REG[c]]
        p = (sgn(a, n) * sgn(b, n)) if sg else ((a & msk(n)) * (b & msk(n)))
        mflags(p, n, sg)
        if s == 'W': wr_reg('HL', p, 16); wr_reg('DE', p >> 16, 16)                                          # MLTxW HL,rr: DE:HL
        else: r['AX'] = p & M32; r['DE'] = (p >> 32) & M32                                                   # MLTxL DE:AX,rr: DE:AX = AX * rr (64 bits)
        seq([0xED, b2, 'BWL'.index(s) << 6 | 1 << 3 | c])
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
def div_emit(s, sg, want_err, te):              # assembles the operands and the instruction; returns (instruction bytes, function that applies the result)
    n = BITS[s]; b2 = 0x3D if sg else 0x3C
    if s == 'B': c = rnd.randrange(6)
    else: c = rnd.choice([0, 3, 4, 5])                                                                       # divisor: BC, IY, HL ou IX
    dd, d, e, q, rem = div_ops(n, sg, want_err)
    lo, hi = dd & msk(n), (dd >> n) & msk(n)
    if e: q, rem = msk(n), lo                                                                                # error without exception: quotient = all ones, remainder = low part of the dividend
    if s == 'B':
        name, sh = R8[c]; ldx({'BC': 0, 'DE': 2, 'HL': 4}[name], (rnd.getrandbits(8) << (8 - sh)) | (d << sh), 'W')   # divisor in an 8-bit register
        ldx(7, hi << 8 | lo, 'W')
    else: ldx(c, d, s); ldx(2, hi, s); ldx(7, lo, s)                                                         # dividend DE:AX (W: 32 bits, L: 64 bits)
    def apply():
        if s == 'B': wr_reg('AX', (rem & 0xFF) << 8 | (q & 0xFF), 16)                                        # AL = quotient, AH = remainder
        else: wr_reg('AX', q, n); wr_reg('DE', rem, n)                                                       # AX = quotient, DE = remainder
        st['f'] = (st['f'] & (FH | FN)) | ((FP | FC) if e else (FZ if q & msk(n) == 0 else 0) | (FS if sg and q < 0 else 0))
    return [0xED, b2, 'BWL'.index(s) << 6 | 1 << 3 | c], apply
def t_div():                                    # 1 in 5 with error (zero divisor / out-of-range quotient): here the exception is off, only flags and fixed result
    bs, apply = div_emit(rnd.choice('BWL'), rnd.random() < .5, rnd.random() < .2, False); apply(); seq(bs)
def t_xchg():
    n = 32; p, o = rnd.choice(R6), rnd.choice(R6)
    ldl(p, data_addr(n)); a = r[REG[p]]; old = rdm(a, n); wrm(a, r[REG[o]], n); wr_reg(REG[o], old, n)
    seq([0xED, 0xAC, o << 3 | p])                                                                            # XCHGL rr,(rr')
def t_cas():
    n = 32; p, o = rnd.choice([0, 2, 3, 4, 5]), rnd.choice(R6)
    ldl(p, data_addr(n)); a = r[REG[p]]; m = rdm(a, n)
    if rnd.random() < .5: ldl(7, m)                                                                          # half of the time AX is already equal
    res, f = arith(r['AX'], m, n, True, 0, xy_from_b=True); st['f'] = f; eq = (r['AX'] & msk(n)) == m
    wr_reg('AX', m, n)
    if eq: wrm(a, r[REG[o]], n)
    seq([0xED, 0xAD, p << 3 | o])                                                                            # CASL (rr'),rr
# ---------- system ----------
cr = [0] * 32                                   # CR0-CR7 free; 9 vector, 11 cause, 12 auxiliary, 13 EPC, 14 {TE [2], MMU [0]}, 18 mode {previous [1], user [0]}
nreg = [0] * 8                                  # N0-N7 (only appear in the test through LDCTX / SVCTX)
def t_cr():
    k = rnd.randrange(8); c = rnd.choice(R6); j = rnd.randrange(4)
    if j == 0: cr[k] = r[REG[c]]; seq([0xED, 0x20, k << 3 | c])                                              # LDCR kk,rr
    elif j == 1: r[REG[c]] = cr[k]; seq([0xED, 0x21, k << 3 | c])                                            # STCR rr,kk
    elif j == 2: cr[k] = r['AX']; seq([0xED, 0x0C, k])                                                       # MTCR n
    else: r['AX'] = cr[k]; seq([0xED, 0x0A, k])                                                              # MFCR n
# reserved opcodes that decode as 2-byte undefined ED opcodes whatever the next byte is (whole ED page row removed)
REMOVED2 = [[0xED, 0x39], [0xED, 0x2B], [0xED, 0x34], [0xED, 0x05], [0xED, 0x23], [0xED, 0xF1], [0xED, 0xCF], [0xED, 0xF0], [0xED, 0xBD], [0xED, 0xC5], [0xED, 0xE5], [0xED, 0xD5]]   # REV14c: CC CD C5 E5 D5 free (compaction)   # REV14 (b: bit-unit opcodes F0 BD FB undefined again): ED 36 / C8 / F7 are used now   # REV13: ED 36 (was XORW/XORL) and the unused codes of the 3-operand columns   # ED 23: WAKE, removed in REV7b          # (the FPU opcodes are implemented since the R8032 FPU)
NOFPU = False                                   # REV12h: mini-FPU (BCD); the FPU opcodes it does not have are 2-byte undefined ED opcodes
REMOVED2 += [[0xED, x] for x in (0x81, 0x83, 0x84, 0x85, 0x86, 0x87, 0x90, 0x91, 0x93, 0x95, 0x96, 0x97, 0x10, 0x11, 0x12, 0x13, 0x15, 0x16, 0x17)]
nrem = [0]
def t_nop2():                                   # FENCE, ISYNC, illegal ED, PGINV, ED 23 (was WAKE), FLUSH (no visible effect here), reserved opcodes (TE = 0: NOP), PROT 0
    if rnd.random() < .15: cr[14] &= ~1; seq([0xED, 0x00]); return
    if rnd.random() < .5: nrem[0] += 1; seq(rnd.choice(REMOVED2)); return
    seq(rnd.choice([[0xED, 0xA5], [0xED, 0xA6], [0xED, 0xCF], [0xED, 0xED], [0xED, 0xC4], [0xED, 0xFC], [0xED, 0x23], [0xED, 0x94]]))
# ---------- FPU: each instruction = the unit commands its microcode sends (fop, n, din, dhi), executed on the unit model ----------
M64 = (1 << 64) - 1
nfp = {}
def fcnt(k): nfp[k] = nfp.get(k, 0) + 1
def poke(a, v, nbytes):                         # writes v to memory with instructions: LDL rr,nnnn + LDx (nnnn),rr (4 bytes at a time, the 2 of an 80-bit value with LDW)
    for off in range(0, nbytes, 4):
        z = 32 if nbytes - off >= 4 else 16; c = rnd.choice(R6); ldl(c, (v >> (8 * off)) & M32)
        wrm(a + off, r[REG[c]], z); seq([0xED, LDB2['L' if z == 32 else 'W'], c << 3 | 1] + le(a + off, 4))
def faddr(nb=10): return rnd.randrange(0x8000, 0x10000 - nb - 8) | hi16()
def fhl(a): ldl(4, a)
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
    u = rnd.choice([0, 2, 4, 7]); ldl(u, rnd.randrange(0x8000, 0xFF80) & ~1 | hi16()); a = r[REG[u]]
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
def t_ctx():                                    # SVCTX (uu) / LDCTX (uu): 16 words of 4 bytes: AX BC DE HL IX IY SP F N0..N7
    u = rnd.choice([0, 2, 4, 7]); ldl(u, rnd.randrange(0x8000, 0xFF80) & ~3 | hi16()); a = r[REG[u]]
    if rnd.random() < .5:
        for i, nm in enumerate(CTXR): wrm(a + 4 * i, r[nm], 32)
        wrm(a + 28, st['f'], 32)
        for i in range(8): wrm(a + 32 + 4 * i, nreg[i], 32)
        seq([0xED, 0xAE, 0x08 | u])
    else:
        v = [rdm(a + 4 * i, 32) for i in range(16)]
        for i, nm in enumerate(CTXR): r[nm] = v[i]
        st['f'] = v[7] & 0xFF; nreg[:] = v[8:]
        seq([0xED, 0xAE, 0x48 | u]); chk_sp()
LCR = LDL_LEN + 3                               # length of ldcr(): LDL rr,nnnn + LDCR kk,rr
def ldcr(k, val):                               # CR[k] := val (through a drawn register)
    c = rnd.choice(R6); ldl(c, val); cr[k] = val & M32; seq([0xED, 0x20, k << 3 | c])
def trap(bs, cause, aux, epc, H):               # the instruction 'bs' does not execute: enters the exception and the program continues in the handler (H)
    emit(bs); assert code[0] <= H, 'handler too far'
    ntrap[(cause, aux if cause == 7 else 0, cr[18] & 1)] = ntrap.get((cause, aux if cause == 7 else 0, cr[18] & 1), 0) + 1
    cr[12] = aux; cr[11] = cause; cr[13] = epc & M32; cr[18] = (cr[18] & 1) << 1
    code[0] = H; done(cr[9])
def handler(exp, cont=True, force=None, nextvec=False):   # reads cause / auxiliary / EPC / mode into registers (checked in the trace) and returns with SYSRT
    for k in (11, 12, 13, 18):
        c = rnd.choice(R6); r[REG[c]] = cr[k]; seq([0xED, 0x21, k << 3 | c])
    assert (cr[11], cr[12]) == exp
    ln = (LCR if cont else 0) + (LCR if force is not None else 0) + (LCR if nextvec else 0) + 2
    dest = code[0] + ln
    if nextvec: ldcr(9, dest + GAP)
    if cont: ldcr(13, dest)
    if force is not None: ldcr(18, force)
    cr[18] >>= 1; emit([0xED, 0xA4]); done(cr[13])                                                          # SYSRT: mode := previous, PC := EPC
    if cont: assert code[0] == dest
GAP = 0x70
ntrap = {}                                      # (cause, auxiliary, mode) -> how many times
PRIV = [[0xED, 0x20, 0x4A], [0xED, 0x21, 0x58], [0xED, 0x0A, 0x0E], [0xED, 0x0C, 0x12], [0xED, 0xC4], [0xED, 0xA4], [0xED, 0xB5], [0xED, 0x00], [0xED, 0x01], [0xED, 0x25], [0xED, 0x24], [0xED, 0x94],
        [0xF3], [0xFB], [0xD3, 0x98], [0xDB, 0x98], [0xED, 0x78], [0xED, 0x79], [0xED, 0x56], [0xED, 0x47], [0xED, 0xA2], [0xED, 0xB3]]   # Z80: DI, EI, E/S, IM, LD I,A
def one_trap(H, user, te):                      # draws and assembles ONE instruction that causes an exception; returns (cause, auxiliary)
    kinds = ['scall'] + (['priv'] * 2 if user else []) + (['ill', 'ill', 'div'] if te else [])
    k = rnd.choice(kinds)
    if k == 'scall': n = rnd.getrandbits(8); trap([0xED, 0x22, n], 5, n, code[0] + 3, H); return 5, n
    if k == 'priv': trap(rnd.choice(PRIV), 7, 2, code[0], H); return 7, 2
    if k == 'ill': trap(rnd.choice([[0xED, 0xCF], [0xED, 0xED]] + REMOVED2), 7, 0, code[0], H); return 7, 0    # undefined ED / reserved opcode
    bs, apply = div_emit(rnd.choice('BWL'), rnd.random() < .5, True, True); trap(bs, 6, 0, code[0], H); return 6, 0   # divide error with TE: nothing changes
def t_trap():                                   # exception in supervisor mode
    te = rnd.random() < .7; ldcr(14, 4 if te else 0)
    if rnd.random() < .3:                                                                                    # SCALL returning through the natural EPC (the next instruction)
        n = rnd.getrandbits(8); H = code[0] + LCR + 3 + 4; ldcr(9, H); hl = 12 + 2
        x = code[0]; emit([0xED, 0x22, n, 0xED, 0x2D] + le(hl, 2)); cr[12] = n; cr[11] = 5; cr[13] = x + 3; cr[18] = (cr[18] & 1) << 1; done(H)
        handler((5, n), cont=False); assert st['pc'] == x + 3
        done(code[0])                                                                                        # the JRW over the handler
    else:
        H = code[0] + LCR + GAP; ldcr(9, H); exp = one_trap(H, False, te); handler(exp)
    if te: ldcr(14, 0)
USERPOOL = None
def t_user():                                   # enters user mode (JP USER), runs ordinary instructions and leaves through exceptions
    te = rnd.random() < .6; ldcr(14, 4 if te else 0)
    H = code[0] + LCR + LDL_LEN + 2 + GAP; ldcr(9, H)
    j = rnd.randrange(4); u = [0, 2, 4, 7][j]; k = rnd.randrange(3); t = code[0] + LDL_LEN + 2 + k; ldl(u, t)
    emit([0xED, 0xB4 | j]); filler(k); cr[18] = 1; done(t)                                                   # JP USER,(uu): BC / DE / HL / AX
    rounds = rnd.randrange(1, 4)
    for i in range(rounds):
        for _ in range(rnd.randrange(0, 4)): rnd.choice(USERPOOL)()
        exp = one_trap(H, True, te); assert cr[18] == 2
        if i == rounds - 1: handler(exp, force=0)                        # last: returns in supervisor mode
        else: handler(exp, nextvec=True); H = code[0] + GAP; assert cr[18] == 1                               # returns to user mode
    if te: ldcr(14, 0)
USERPOOL = [t_alu, t_mul3, t_aluimm, t_cmov, t_mac, t_ldpc, t_ldsp, t_ldbr, t_incdec, t_shift, t_bit, t_ldrr, t_ldimm, t_mul, t_ldabs]
io = {'n': 0, 'chk': 0}
def io_rd8(): v = ((r['BC'] & 0xFF) + 37 * io['n'] + io['chk']) & 0xFF; io['n'] = (io['n'] + 1) & 0xFF; return v
def io_wr8(d): io['chk'] = ((((io['chk'] << 1) | (io['chk'] >> 7)) & 0xFF) ^ d ^ (r['BC'] & 0xFF))
def t_io():                                      # INW/INL rr,(C) and OUTW/OUTL (C),rr: successive bytes on port C
    t = rnd.randrange(2); z = (16, 32)[t]; rr = rnd.choice(R6)
    if rnd.random() < .5:
        v = 0
        for k in range(z // 8): v |= io_rd8() << (8 * k)
        wr_reg(REG[rr], v, z)
        seq([0xED, 0x27, t << 6 | rr << 3 | 1])
    else:
        v = r[REG[rr]] & msk(z)
        for k in range(z // 8): io_wr8((v >> (8 * k)) & 0xFF)
        seq([0xED, 0x27, t << 6 | rr << 3 | 6])
TESTS = [(t_io, 8), (t_fpu, 0 if NOFPU else int(os.environ.get('FPU_PESO', '14'))), (t_trap, 3), (t_user, 3), (t_ctx, 2), (t_mul, 10), (t_div, 8), (t_xchg, 3), (t_cas, 4), (t_cr, 3), (t_nop2, 3), (t_alu, 22), (t_mul3, 5), (t_aluimm, 10), (t_cmov, 6), (t_ldext, 6), (t_pushm, 5), (t_ldsc, 6), (t_xadd, 3), (t_mac, 4), (t_br14, 5), (t_blk, 4), (t_ldxr, 8), (t_ldpc, 8), (t_ldsp, 6), (t_ldbr, 8), (t_incdec, 6), (t_shift, 10), (t_bit, 8), (t_ldrr, 5), (t_ldimm, 8), (t_ldmem, 8), (t_ldabs, 6), (t_ldidx, 8), (t_stack, 6),
         (t_jr, 5), (t_jpimm, 4), (t_jpreg, 4), (t_call, 4), (t_ret, 4)]
pool = [t for t, w in TESTS for _ in range(w)]
ld_sp(0xF000)
for c in R6: ldl(c, rnd.getrandbits(32))
init = bytearray(rnd.getrandbits(8) for _ in range(0x8000))
mem[0x8000:] = init
snapshot_data = bytes(init)
while len(trace) < N and code[0] < 0x7F00: rnd.choice(pool)()
emit([0x18, 0xFE])                              # JR $
final = bytes(mem)
start = bytearray(final); start[0x8000:] = snapshot_data      # initial memory: final code + initial data
open(pref + '_mem.hex', 'w').write('\n'.join('%02x' % b for b in start) + '\n')
open(pref + '_fim.hex', 'w').write('\n'.join('%02x' % b for b in final) + '\n')
open(pref + '_trace.txt', 'w').write('\n'.join(trace) + '\n')
open(pref + '_fpu.hex', 'w').write('%04x\n%02x\n' % (FU.sw(), FU.empties()) + ''.join(('x' * 16 if FU.emp[i] else '%016x' % FU.st[i]) + '\n' for i in range(8)))
sys.stderr.write('%d instructions, %d bytes of code, exceptions (cause, aux, user mode): %s, removed-opcode NOPs %d\nFPU %s\n' % (len(trace), code[0], sorted(ntrap.items()), nrem[0], sorted(nfp.items())))
