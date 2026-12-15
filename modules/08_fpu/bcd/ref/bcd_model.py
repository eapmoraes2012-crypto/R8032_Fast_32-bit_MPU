# bcd_model.py - model of the R8032 mini-FPU (fpu_bcd.v): stack ST0-ST7 of MSX doubles (BCD, 14 digits), the four operations, compare,
# stack / sign operations, MSX load / store, status word and FSAVE / FRSTR. Same commands (fop / n / din / dhi -> r0 / r1) as the R8064
# unit (plus FADDK / FSUBK, kind 0 codes 14 / 15: ST0 := ST0 +- STn x 10^-k, k = din[7:0] signed; R8032 only), so the core microcode and the instruction encodings are the R8064's; commands of the instructions that the mini-FPU does not
# have are never sent. r0 / r1 are defined only for the commands whose result the microcode reads (FSTSW, FSTM, state reads) (those opcodes decode as undefined ED opcodes: cause 7 with CR14.TE = 1).
# Register = the MSX double as loaded little-endian: byte 0 = sign << 7 | E (excess 64, 0 = zero), bytes 1..7 = d1..d14 (high nibble first);
# value = 0.d1..d14 x 10^(E-64). Every result is normalized (d1 != 0) and correctly rounded to 14 digits, round half to even.
# Specials: zero = 0 (one zero, no sign); INDEF = FFFFFFFFFFFFFFFF (any invalid digit = indefinite); overflow: OE + PE, +-0.99999999999999E+63
# (as the R8064 FSTM); underflow: UE + PE, 0; x/0: ZE, +-max; 0/0: IE, INDEF; an indefinite operand gives INDEF (no flag; FCOM: unordered + IE).
from fractions import Fraction as F
M64 = (1 << 64) - 1
IE, DE, ZE, OE, UE, PE = 1, 2, 4, 8, 16, 32
INDEF = M64
P13, P14 = 10 ** 13, 10 ** 14

def pack(s, E, d):
    v = (s << 7) | E; t = str(d).zfill(14)
    for j in range(7): v |= int(t[2 * j: 2 * j + 2], 16) << (8 * (j + 1))
    return v
def unpack(v):
    """('zero'|'nan'|'num', s, e, d): value = (-1)^s * d * 10^(e - 14), d normalized in [10^13, 10^14), e unbounded (internal)."""
    E = v & 127; s = (v >> 7) & 1
    d = 0
    for j in range(1, 8):
        b = (v >> (8 * j)) & 255
        if (b >> 4) > 9 or (b & 15) > 9: return ('nan', 0, 0, 0)
        d = d * 100 + (b >> 4) * 10 + (b & 15)
    if E == 0 or d == 0: return ('zero', 0, 0, 0)
    e = E - 64
    while d < P13: d *= 10; e -= 1
    return ('num', s, e, d)
def value(v):
    k, s, e, d = unpack(v)
    if k == 'nan': return None
    return (-1 if s else 1) * F(d) * F(10) ** (e - 14)
def msx_max(s): return pack(s, 127, P14 - 1)
def round_pack(x):
    """correctly rounded MSX double of the exact rational x: (word, flags, up)."""
    if x == 0: return 0, 0, 0
    s = 1 if x < 0 else 0; x = abs(x)
    e = 0
    while x >= F(10) ** e: e += 1
    while x < F(10) ** (e - 1): e -= 1
    m = x * F(10) ** (14 - e); mi = m.numerator // m.denominator; fr = m - mi
    up = fr > F(1, 2) or (fr == F(1, 2) and mi % 2 == 1)
    if up: mi += 1
    if mi == P14: mi = P13; e += 1
    fl = PE if fr != 0 else 0
    E = e + 64
    if E > 127: return msx_max(s), OE | PE, 0
    if E < 1: return 0, UE | PE, 0
    return pack(s, E, mi), fl, int(up)
def alu(code, A, B, k=0):
    """code 0 add, 1 sub (A - B), 2 mul, 3 div (A / B), 5 compare, 14 add / 15 sub with B scaled by 10^-k (FADDK / FSUBK, k = din[7:0], signed: -128..127):
    (result, flags, up, cc = C3 C2 C0)."""
    ka, kb = unpack(A)[0], unpack(B)[0]
    if code == 5:
        if ka == 'nan' or kb == 'nan': return A, IE, 0, 7
        a, b = value(A), value(B)
        return A, 0, 0, (4 if a == b else 1 if a < b else 0)
    if ka == 'nan' or kb == 'nan': return INDEF, 0, 0, 0
    a, b = value(A), value(B)
    if code == 0: return round_pack(a + b) + (0,)
    if code == 1: return round_pack(a - b) + (0,)
    if code in (14, 15): return round_pack(a + b * F(10) ** -k if code == 14 else a - b * F(10) ** -k) + (0,)
    if code == 2: return round_pack(a * b) + (0,)
    if b == 0:
        if a == 0: return INDEF, IE, 0, 0
        return msx_max(unpack(A)[1] ^ unpack(B)[1]), ZE, 0, 0
    return round_pack(a / b) + (0,)
def chs(v):
    k = unpack(v)[0]
    return v if k != 'num' else v ^ 0x80
def absv(v):
    k = unpack(v)[0]
    return v if k != 'num' else v & ~0x80
def fldm(din):
    """MSX double from memory -> register: (word, flags); normalized, zero canonical, invalid digit -> INDEF + IE."""
    k, s, e, d = unpack(din)
    if k == 'nan': return INDEF, IE
    if k == 'zero': return 0, 0
    E = e + 64
    if E < 1: return 0, UE | PE          # unnormalized below the range
    return pack(s, E, d), 0

class Unit:
    def __init__(self): self.st = [0] * 8; self.reset()
    def reset(self):
        self.top = 0; self.emp = [True] * 8; self.exc = 0; self.sf = 0; self.c3 = self.c2 = self.c1 = self.c0 = 0; self.pidx = 0
    def sw(self): return (self.c3 << 14) | (self.top << 11) | (self.c2 << 10) | (self.c1 << 9) | (self.c0 << 8) | (self.sf << 6) | (self.exc & 63)
    def empties(self): return sum((1 << i) for i in range(8) if self.emp[i])
    def push(self, v):
        im1 = (self.top - 1) & 7; full = not self.emp[im1]
        self.st[im1] = INDEF if full else v; self.top = im1; self.emp[im1] = False
        if full: self.exc |= IE; self.sf = 1; self.c1 = 1
    def under(self): self.exc |= IE; self.sf = 1; self.c1 = 0
    def pop(self, k=1):
        for _ in range(k): self.emp[self.top] = True; self.top = (self.top + 1) & 7
    SUPPORTED = {0x06, 0x07, 0x0E, 0x0F, 0x00, 0x01, 0x02, 0x03, 0x05, 0x15, 0x18, 0x19, 0x20, 0x21, 0x22, 0x23, 0x24, 0x25, 0x28, 0x29, 0x2A, 0x2B, 0x30, 0x31, 0x32, 0x33}
    def cmd(self, fop, n, din, dhi=0):
        assert fop in self.SUPPORTED, hex(fop)
        kind, code = fop >> 4, fop & 15; r0 = r1 = None
        nn = 1 if kind in (1, 3) else n
        t = self.top; ib = (t + nn) & 7; ea, eb = self.emp[t], self.emp[ib]; full = not self.emp[(t - 1) & 7]
        ra, rb = self.st[t], self.st[ib]
        if kind == 3:
            if code == 0: r0 = (self.empties() << 16) | self.sw(); self.pidx = 0
            elif code == 1: v = self.st[self.pidx]; r0, r1 = v, 0; self.pidx = (self.pidx + 1) & 7
            elif code == 2:
                self.c3 = din >> 14 & 1; self.top = din >> 11 & 7; self.c2 = din >> 10 & 1; self.c1 = din >> 9 & 1; self.c0 = din >> 8 & 1
                self.sf = din >> 6 & 1; self.exc = din & 63; self.emp = [bool(din >> (16 + i) & 1) for i in range(8)]; self.pidx = 0
            else: self.st[self.pidx] = din & M64; self.pidx = (self.pidx + 1) & 7       # FRSTR: raw (dhi ignored)
            return r0, r1
        if kind == 2:
            if code == 0:
                self.c1 = 0
                if eb: self.under()
                self.push(INDEF if eb else rb)
            elif code == 1:
                self.c1 = 0
                if ea or eb: self.under()
                va, vb = (INDEF if ea else ra), (INDEF if eb else rb)
                self.st[t] = vb; self.emp[t] = False; self.st[ib] = va; self.emp[ib] = False
            elif code == 2:
                self.c1 = 0
                if ea: self.under()
                self.st[ib] = INDEF if ea else ra; self.emp[ib] = False; self.pop()
            elif code in (3, 4):
                self.c1 = 0
                if ea: self.under()
                self.st[t] = INDEF if ea else (chs(ra) if code == 3 else absv(ra)); self.emp[t] = False
            elif code == 5: self.reset()
            elif code == 8: self.pop()
            elif code == 9: r0 = (self.c3 << 6) | (self.c2 << 2) | self.c0
            else: self.c1 = 0; self.push(pack(0, 65, P13) if code == 10 else 0)
            return r0, r1
        if kind == 1 and code == 8:                       # FLDM
            self.c1 = 0
            if full: self.push(INDEF); return r0, r1
            v, fl = fldm(din); self.exc |= fl; self.push(v); return r0, r1
        if kind == 1 and code == 9:                       # FSTM: r0 := ST0
            self.c1 = 0
            if ea: self.exc |= IE; self.sf = 1; return 0, None
            if unpack(ra)[0] == 'nan': self.exc |= IE; return 0, None
            return ra, None
        if kind == 0 and code in (6, 7):                 # FPSDL / FPSDV (pseudo-division steps; r0 = q)
            if ea or eb: self.under(); return 0, None
            if unpack(ra)[0] == 'nan' or unpack(rb)[0] == 'nan': self.exc |= IE; self.c1 = 0; return 0, None
            k = ((din & 255) ^ 128) - 128; q = 0
            while q < 255:
                y, x = self.st[t], self.st[ib]
                if code == 6:                             # FPSDL: t = ST0 + STn x 10^-k; commit while 0 < t <= 1
                    r, fl, up, _ = alu(14, y, x, k); kr, sr, er, dr = unpack(r)
                    if not (kr == 'num' and sr == 0 and value(r) <= 1): break
                    self.st[t] = r
                else:                                     # FPSDV: y' = ST0 - STn x 10^-k, x' = STn + ST0 x 10^-k; commit while y' >= 0
                    xp = alu(14, x, y, k)[0]; r, fl, up, _ = alu(15, y, x, k)
                    if unpack(r)[1] == 1 and unpack(r)[0] == 'num': break
                    self.st[t] = r; self.st[ib] = xp
                self.exc |= fl; self.c1 = up; q += 1
            return q, None
        # kind 0 (arithmetic, FCOM) / 1 code 5 (FCOPP)
        if ea or eb:
            self.under()
            if code <= 3 or code >= 14: self.st[t] = INDEF; self.emp[t] = False
            if code == 5: self.c3 = self.c2 = self.c0 = 1
            if kind == 1: self.pop(2)
            return r0, r1
        res, fl, up, cc = alu(code, ra, rb, ((din & 255) ^ 128) - 128)
        self.exc |= fl; self.c1 = up
        if code <= 3 or code >= 14: self.st[t] = res
        if code == 5: self.c3, self.c2, self.c0 = cc >> 2 & 1, cc >> 1 & 1, cc & 1
        if kind == 1: self.pop(2)
        return r0, r1
