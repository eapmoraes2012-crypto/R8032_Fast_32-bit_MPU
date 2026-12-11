# fpu_model.py - model of the FPU unit as the core sees it (fpu_unit.v of the R8064, fpu_u32.v of the R8032): stack, empties, status word,
# commands and internal programs (gen_fpu_prog2.py). Unit(target).cmd(fop, n, din, dhi) -> (r0, r1) does what one 'go' of the RTL does.
#   target 'r8064': 80-bit registers, arithmetic fpref.alu(..., pc = 3);  target 'r8032': 64-bit doubles, arithmetic fpref53.alu.
# Specification of the commands: header of the units; the new ones (FATN, FEXP, FPOW, FLDM, FSTM) in gen_fpu_prog2.py.
import os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import fpref, fpref53
import gen_fpu_prog2 as GP
from fractions import Fraction as F
M64 = (1 << 64) - 1
IE, DE, ZE, OE, UE, PE = 1, 2, 4, 8, 16, 32
P10_13, P10_14 = 10 ** 13, 10 ** 14

def msx_pack(s, E, y):
    """MSX double as a little-endian 64-bit word: byte 0 = s<<7 | E, bytes 1..7 = the 14 digits of y (high nibble first)."""
    d = str(y).zfill(14); v = (s << 7) | E
    for j in range(7): v |= int(d[2 * j: 2 * j + 2], 16) << (8 * (j + 1))
    return v
def msx_value(v):
    """Fraction of an MSX double word (None for an invalid digit)."""
    e = v & 127; s = (v >> 7) & 1
    if e == 0: return F(0)
    d = 0
    for j in range(1, 8):
        b_ = (v >> (8 * j)) & 255
        if (b_ >> 4) > 9 or (b_ & 15) > 9: return None
        d = d * 100 + (b_ >> 4) * 10 + (b_ & 15)
    return (-1 if s else 1) * F(d) * F(10) ** (e - 78)

class Unit:
    def __init__(self, target):
        self.t = target; self.w = 80 if target == 'r8064' else 64
        self.PROG, C, self.ENTRY, self.K = GP.build(target); self.CONST = GP.consts(target)
        self.INDEF = fpref.INDEF if self.w == 80 else fpref53.INDEF
        self.st = [0] * 8; self.tmp = [0] * 8; self.reset()
    def reset(self):
        self.top = 0; self.emp = [True] * 8; self.exc = 0; self.sf = 0; self.c3 = self.c2 = self.c1 = self.c0 = 0; self.pidx = 0
    # ---- helpers ----
    def sgn(self, v): return (v >> (self.w - 1)) & 1
    def neg(self, v): return v ^ (1 << (self.w - 1))
    def absv(self, v): return v & ~(1 << (self.w - 1))
    def alu(self, op, A, B, rc):
        if self.w == 80: return fpref.alu(op, A, B, rc, 3)
        return fpref53.alu(op, A, B, rc)
    def kind(self, v):
        return fpref.classify(v)[0] if self.w == 80 else fpref53.classify(v)[0]
    def ufexp(self, v):                       # unbiased binary exponent of a normal value
        return ((v >> 64) & 0x7FFF) - 16383 if self.w == 80 else ((v >> 52) & 0x7FF) - 1023
    def value(self, v): return fpref.value(v) if self.w == 80 else fpref53.value(v)
    def sw(self): return (self.c3 << 14) | (self.top << 11) | (self.c2 << 10) | (self.c1 << 9) | (self.c0 << 8) | (self.sf << 6) | (self.exc & 63)
    def empties(self): return sum((1 << i) for i in range(8) if self.emp[i])
    def push(self, v):
        im1 = (self.top - 1) & 7; full = not self.emp[im1]
        self.st[im1] = self.INDEF if full else v; self.top = im1; self.emp[im1] = False
        if full: self.exc |= IE; self.sf = 1; self.c1 = 1
    def under(self): self.exc |= IE; self.sf = 1; self.c1 = 0
    def pop(self, k=1):
        for _ in range(k): self.emp[self.top] = True; self.top = (self.top + 1) & 7
    def kval(self, code):
        if self.w == 80:
            return [0x3FFF << 64 | 1 << 63, 0, 0x4000 << 64 | 0xC90FDAA22168C235, 0x4000 << 64 | 0xD49A784BCD1B8AFE, 0x3FFD << 64 | 0x9A209A84FBCFF799, 0x3FFE << 64 | 0xB17217F7D1CF79AC][code - 10]
        return [0x3FF0000000000000, 0, 0x400921FB54442D18, 0x400A934F0979A371, 0x3FD34413509F79FF, 0x3FE62E42FEFA39EF][code - 10]
    # 80-bit <-> register format (the R8032 keeps doubles)
    def to80(self, v): return v if self.w == 80 else fpref53.to80(v)
    def from80(self, v, flags=True):          # FLD80 / FRSTR
        if self.w == 80: return v, 0, False
        r, fl, up, cc = fpref53.alu('LD80', v, 0, 0); return r, fl, up
    # ---- one command ----
    def cmd(self, fop, n, din, dhi=0):
        kind, code = fop >> 4, fop & 15; r0 = r1 = None
        nn = 1 if kind in (1, 3) else n
        t = self.top; ib = (t + nn) & 7; ea, eb = self.emp[t], self.emp[ib]; full = not self.emp[(t - 1) & 7]
        ra, rb = self.st[t], self.st[ib]
        if kind == 3 and code <= 3:
            if code == 0: r0 = (self.empties() << 16) | self.sw(); self.pidx = 0
            elif code == 1:
                v = self.to80(self.st[self.pidx]); r0, r1 = v & M64, v >> 64; self.pidx = (self.pidx + 1) & 7
            elif code == 2:
                self.c3 = din >> 14 & 1; self.top = din >> 11 & 7; self.c2 = din >> 10 & 1; self.c1 = din >> 9 & 1; self.c0 = din >> 8 & 1
                self.sf = din >> 6 & 1; self.exc = din & 63; self.emp = [bool(din >> (16 + i) & 1) for i in range(8)]; self.pidx = 0
            else:
                self.st[self.pidx] = self.from80((dhi << 64) | din)[0]; self.pidx = (self.pidx + 1) & 7
            return r0, r1
        if kind == 3 or (kind == 1 and code >= 8): return self.program(kind, code, din)
        if kind == 2:
            if code == 0:
                self.c1 = 0
                if eb: self.under()
                self.push(self.INDEF if eb else rb)
            elif code == 1:
                self.c1 = 0
                if ea or eb: self.under()
                va, vb = (self.INDEF if ea else ra), (self.INDEF if eb else rb)
                self.st[t] = vb; self.emp[t] = False; self.st[ib] = va; self.emp[ib] = False; r0, r1 = va & M64, va >> 64
            elif code == 2:
                self.c1 = 0
                if ea: self.under()
                self.st[ib] = self.INDEF if ea else ra; self.emp[ib] = False; self.pop()
            elif code in (3, 4):
                self.c1 = 0
                if ea: self.under()
                self.st[t] = self.INDEF if ea else (self.neg(ra) if code == 3 else self.absv(ra)); self.emp[t] = False
            elif code == 5: self.reset(); self.pidx = self.pidx
            elif code == 6:
                self.c1 = 0
                v, fl, up = self.from80((dhi << 64) | din)
                if self.w == 64 and not full: self.exc |= fl; self.c1 = int(bool(up))
                self.push(v)
            elif code == 7:
                self.c1 = 0
                if ea: self.under()
                v = self.to80(self.INDEF if ea else ra); r0, r1 = v & M64, v >> 64
            elif code == 8: self.pop()
            elif code == 9: r0 = (self.c3 << 6) | (self.c2 << 2) | self.c0
            else: self.c1 = 0; self.push(self.kval(code))
            return r0, r1
        # kind 0 / 1: arithmetic core
        memsrc = code in (6, 9, 10); needb = code <= 3 or code == 5; wr0 = code <= 4 or code == 8
        if self.w == 64 and code == 10 and kind == 0:                 # FLD64: copy
            self.c1 = 0; self.push(din & M64); return r0, r1
        if self.w == 64 and code == 12 and kind == 0:                 # FST64: copy
            if ea: self.under(); r0 = 0xFFF8000000000000
            else: r0 = ra
            return r0, r1
        if memsrc and full: self.c1 = 0; self.push(self.INDEF); return r0, r1
        if not memsrc and (ea or (needb and eb)):
            self.under()
            if wr0: self.st[t] = self.INDEF; self.emp[t] = False
            if code == 5: self.c3 = self.c2 = self.c0 = 1
            r0 = 0x8000000000000000 if code == 7 else 0xFFC00000 if code == 11 else 0xFFF8000000000000
            if kind == 1: self.pop(2)
            return r0, r1
        A = din if memsrc else ra
        res, fl, up, cc = self.alu(code, A, rb, 0)
        self.exc |= fl; self.c1 = int(bool(up))
        if wr0: self.st[t] = res
        if code == 5: self.c3, self.c2, self.c0 = cc >> 2 & 1, cc >> 1 & 1, cc & 1
        if memsrc: self.push(res)
        r0 = res & M64
        if kind == 1: self.pop(2)
        return r0, r1
    # ---- programs ----
    def program(self, kind, code, din):
        t = self.top; ib = (t + 1) & 7; ea, eb = self.emp[t], self.emp[ib]; A, B = self.st[t], self.st[ib]
        W = self.w; INDEF = self.INDEF
        if kind == 1:
            name = 'fldm' if code == 8 else 'fstm'
        else:
            name = 'trig' if code <= 7 else {8: 'fln', 9: 'fyl2x', 10: 'fyl2p', 11: 'frem', 12: 'frem1', 13: 'fatn', 14: 'fexp', 15: 'fpow'}[code]
        p2 = name in ('fyl2x', 'fyl2p', 'frem', 'frem1', 'fpow'); pst1 = name in ('fyl2x', 'fyl2p')
        ka, kb = self.kind(A), self.kind(B)
        if name in ('fln', 'fyl2x'):
            bad = self.sgn(A) or ka != 'norm'
        else: bad = False
        if name != 'fldm' and (ea or (p2 and eb) or bad):
            if name == 'fstm':
                self.exc |= IE; self.c1 = 0
                if ea: self.sf = 1
                return 0, None
            self.exc |= IE; self.c1 = 0
            if ea or (p2 and eb): self.sf = 1
            d = ib if pst1 else t; self.st[d] = INDEF; self.emp[d] = False
            if pst1: self.pop()
            return None, None
        # entry checks of the new programs
        def isnan(k): return k in ('nan', 'unsup')
        def setst0(v, fl=0): self.st[t] = v; self.emp[t] = False; self.exc |= fl; self.c1 = 0
        one = self.kval(10); inf = (0x7FFF << 64 | 1 << 63) if W == 80 else (0x7FF << 52)
        zero_like = lambda k: k in ('zero', 'denorm')
        if name == 'fatn':
            if isnan(ka): setst0(INDEF, IE if (ka == 'unsup' or self.signaling(A)) else 0); return None, None
            if ka == 'inf' or (ka == 'norm' and self.ufexp(A) >= 66):
                setst0(self.CONST[self.K['HP']] | (self.sgn(A) << (W - 1)), PE); return None, None
        if name == 'fexp':
            if isnan(ka): setst0(INDEF, IE if (ka == 'unsup' or self.signaling(A)) else 0); return None, None
            if ka == 'inf': setst0(0 if self.sgn(A) else inf); return None, None
            if ka == 'norm' and self.ufexp(A) >= 14:
                setst0(0, UE | PE) if self.sgn(A) else setst0(inf, OE | PE); return None, None
        if name == 'fpow':
            if isnan(ka) or isnan(kb) or ka == 'inf' or kb == 'inf':
                setst0(INDEF, IE); return None, None
            if zero_like(ka):
                fl = DE if ka == 'denorm' else 0
                if zero_like(kb): setst0(one, fl | (DE if kb == 'denorm' else 0))
                elif self.sgn(B): setst0(inf, fl | ZE)
                else: setst0(0, fl)
                return None, None
        if name == 'fstm':
            if isnan(ka): self.exc |= IE; self.c1 = 0; return 0, None
            if ka == 'inf': self.exc |= OE | PE; self.c1 = 0; return self.msx_max(self.sgn(A)), None
            if zero_like(ka):
                self.c1 = 0
                if ka == 'denorm': self.exc |= (DE if W == 64 else UE | PE)
                return 0, None
        if name == 'fldm' and not self.emp[(t - 1) & 7]:
            self.c1 = 0; self.push(INDEF); return None, None
        return self.run(name, code & 3, din)
    def signaling(self, v):
        return not ((v >> 62) & 1) if self.w == 80 else not ((v >> 51) & 1)
    def msx_max(self, s): return msx_pack(s, 127, 99999999999999)
    def run(self, name, var, din):
        W = self.w; INDEF = self.INDEF; tmp = self.tmp
        q = lc = cidx = 0; dq = din & M64; n = 0; psg = 0; pint = [0, 0]; rng = 0; nchk = 0
        def rd(x): return self.st[(self.top + x - 16) & 7] if x >= 16 else tmp[x - 8]
        def wr(x, v):
            if x >= 16: i = (self.top + x - 16) & 7; self.st[i] = v; self.emp[i] = False
            else: tmp[x - 8] = v
        pc = self.ENTRY[name]; r0 = None
        while True:
            p = self.PROG[pc]; k = p['k']; pc += 1
            if k == 0:
                Bv = self.CONST[cidx] if p['bsel'] == 2 else self.CONST[p['b']] if p['bsel'] == 1 else rd(p['b'] & 31)
                Av = dq if p['aop'] == 6 else rd(p['a'])
                res, fl, up, cc = self.alu(p['aop'], Av, Bv, p['rc'])
                self.exc |= fl; self.c1 = int(bool(up))
                if p['cmpf']: pint[p['dst'] & 1] = int(cc == 4)
                elif p['q']: q = res & 3
                else: wr(p['dst'], res)
                if p['bsel'] == 2: cidx = (cidx - 1) & 127
            elif k == 1:
                wr(p['dst'], self.CONST[cidx if p['bsel'] == 2 else p['b']])
                if p['bsel'] == 2: cidx = (cidx - 1) & 127
            elif k == 2:
                v = rd(p['a'])
                if W == 80: wr(p['dst'], 0x3FFF << 64 | v & M64); dq = (((v >> 64) & 0x7FFF) - 16383) & M64
                else: wr(p['dst'], 0x3FF << 52 | v & ((1 << 52) - 1)); dq = (((v >> 52) & 0x7FF) - 1023) & M64
            elif k == 3:
                c = p['b'] & 1; src = tmp[5] if c ^ (q & 1) else tmp[4]; ng = ((q >> 1) ^ (q & 1)) & 1 if c else (q >> 1) & 1
                wr(p['dst'], src ^ (ng << (W - 1)))
            elif k == 4: self.push(rd(p['a']))
            elif k == 5:
                if lc: lc -= 1; pc = p['b']
            elif k == 6: lc = p['a']; cidx = p['b']
            elif k == 7:
                if p['a'] & 1: self.pop()
                return r0, None
            elif k == 8: pc += 4 * var
            elif k == 9: wr(p['dst'], self.scale(rd(p['a']), rd(p['b'] & 31)))
            elif k == 10: v = rd(p['a']); psg = self.sgn(v); wr(p['dst'], self.absv(v))
            elif k == 11:
                d = 0                                   # MSX double as loaded little-endian: byte 0 = sign | exponent, bytes 1..7 = digits (high nibble first)
                for j in range(1, 8): b_ = (dq >> (8 * j)) & 255; d = d * 100 + (b_ >> 4) * 10 + (b_ & 15)
                e = dq & 127
                if e == 0: d = 0
                n = e - 78; dq = (-d if (dq >> 7) & 1 else d) & M64
            elif k == 12:
                cidx = (self.K['P10L'] + (n % 16)) if p['b'] == 0 else (self.K['P10H'] + (n // 16) + 5)
            elif k == 13:
                if not p['chk']:
                    e2 = self.ufexp(rd(p['a'])); e10 = (e2 * 1233) >> 12
                    n = 13 - e10; nchk = 0
                    if e10 > 63: rng = 1; pc = p['b']
                    elif e10 < -66: rng = 2; pc = p['b']
                else:
                    y = rd(p['a']) & M64
                    if nchk < 3 and y >= P10_14: n -= 1; nchk += 1; pc = p['b']
                    elif nchk < 3 and y < P10_13: n += 1; nchk += 1; pc = p['b']
            elif k == 14:
                y = rd(p['a']) & M64; E = 78 - n
                if rng == 1 or (rng == 0 and E > 127): self.exc |= OE | PE; r0 = self.msx_max(psg)
                elif rng == 2 or E < 1: self.exc |= UE | PE; r0 = 0
                else: r0 = msx_pack(psg, E, y)
                return r0, None
            elif k == 15:
                v = rd(p['a'])
                if psg and not pint[0]: wr(p['dst'], INDEF); self.exc |= IE
                elif psg and pint[0] and not pint[1]: wr(p['dst'], self.neg(v))
                else: wr(p['dst'], v)
            else: raise ValueError(k)
    def scale(self, a, kreg):
        """a * 2^k, k = the integer value of register kreg (a float holding an integer); saturates."""
        W = self.w; inf = (0x7FFF << 64 | 1 << 63) if W == 80 else (0x7FF << 52)
        ka = self.kind(a)
        if ka in ('nan', 'unsup'): return self.INDEF
        if ka in ('zero', 'denorm', 'inf'): return a
        kv = self.value(kreg) * (-1 if self.sgn(kreg) else 1) if self.kind(kreg) == 'norm' else F(0)
        if self.kind(kreg) not in ('norm', 'zero', 'denorm') or abs(kv) >= 2 ** 15:
            big = self.kind(kreg) == 'inf' and not self.sgn(kreg) or (self.kind(kreg) == 'norm' and kv > 0)
            if big: self.exc |= OE | PE; return inf
            self.exc |= UE | PE; return 0
        kk = int(kv)
        if W == 80:
            e = ((a >> 64) & 0x7FFF) + kk
            if e >= 0x7FFF: self.exc |= OE | PE; return inf
            if e <= 0: self.exc |= UE | PE; return 0
            return (a & ~(0x7FFF << 64)) | (e << 64)
        e = ((a >> 52) & 0x7FF) + kk
        if e >= 0x7FF: self.exc |= OE | PE; return inf
        if e <= 0: self.exc |= UE | PE; return 0
        return (a & ~(0x7FF << 52)) | (e << 52)
