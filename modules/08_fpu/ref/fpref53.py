# fpref53.py - EXACT reference model (Fraction) of the arithmetic core of the R8032 FPU (fpu_d53.v): IEEE double registers, 53-bit precision.
# Same operation codes and the same rounding conventions as the R8064 model (fpref.py), so a program gets the same behaviour on both machines
# except for the precision (53 bits here, 64 there) and the simplifications listed below (decisions of the R8032 reduced FPU):
#   * denormal operands are read as zero (with their sign) and raise DE; results below 2^-1022 after rounding become zero with UE + PE ("flush");
#   * a NaN operand gives the INDEFINITE (FFF8000000000000) in the arithmetic, with IE only if it is signaling (no payload propagation);
#   * the rounding is to 53 bits with an unbounded exponent, then the double range is applied (overflow as in the x87: infinity or the largest
#     finite number by the rounding mode, OE + PE).
# rc: 0 nearest-even 1 toward -inf 2 toward +inf 3 toward zero.  flags: bit0 IE, bit1 DE, bit2 ZE, bit3 OE, bit4 UE, bit5 PE.  up = C1.
# Operation codes: 0 ADD 1 SUB 2 MUL 3 DIV 4 SQRT 5 CMP 6 FILD(int64) 7 FIST(int64) 8 RNDINT 9 LD32 10 LD80 11 ST32 (12 is ST64 in the R8064: here a copy).
from fractions import Fraction as F
M52 = (1 << 52) - 1; M64 = (1 << 64) - 1
INDEF = 0xFFF8000000000000
INF = 0x7FF << 52
IE, DE, ZE, OE, UE, PE = 1, 2, 4, 8, 16, 32
OPS = ['ADD', 'SUB', 'MUL', 'DIV', 'SQRT', 'CMP', 'FILD', 'FIST', 'RNDINT', 'LD32', 'LD80', 'ST32']
EMIN, EMAX = -1022, 1023

def classify(x):
    s = (x >> 63) & 1; e = (x >> 52) & 0x7FF; f = x & M52
    if e == 0: return ('zero', s, 0) if f == 0 else ('denorm', s, f)
    if e == 0x7FF: return ('inf', s, 0) if f == 0 else ('nan', s, f)
    return ('norm', s, f)

def value(x):
    k, s, f = classify(x); e = (x >> 52) & 0x7FF
    return (F((1 << 52) | f) * F(2) ** (e - 1023 - 52)) if k == 'norm' else F(0)

def flog2(v):
    E = v.numerator.bit_length() - v.denominator.bit_length()
    if F(2) ** E > v: E -= 1
    elif F(2) ** (E + 1) <= v: E += 1
    return E

def rnd(sign, v, rc, p):
    """v > 0: rounds to p bits, unbounded exponent. Returns (res, inexact, inc)."""
    E = flog2(v); q = F(2) ** (E - (p - 1)); n = v / q; k = n.numerator // n.denominator; rem = n - k
    inex = rem != 0
    if rc == 0: inc = rem > F(1, 2) or (rem == F(1, 2) and (k & 1))
    elif rc == 1: inc = inex and sign == 1
    elif rc == 2: inc = inex and sign == 0
    else: inc = False
    return (k + (1 if inc else 0)) * q, inex, bool(inc)

def pack(sign, r, fmt=64):
    if fmt == 64: eb, fb, ew = 1023, 52, 11
    else: eb, fb, ew = 127, 23, 8
    if r == 0: return sign << (fb + ew)
    E = flog2(r); fr = (r / F(2) ** E - 1) * F(2) ** fb; assert fr.denominator == 1
    return (sign << (fb + ew)) | ((E + eb) << fb) | int(fr)

def round_to(sign, v, rc, fmt=64):
    """v > 0 exact: (packed, flags, up)."""
    p, emin, emax = (53, -1022, 1023) if fmt == 64 else (24, -126, 127)
    r, inex, inc = rnd(sign, v, rc, p)
    fl = PE if inex else 0; up = inc and inex
    if r >= F(2) ** (emax + 1):
        fl |= OE | PE
        if (rc == 0) or (rc == 2 and sign == 0) or (rc == 1 and sign == 1):
            return ((sign << 63) | INF) if fmt == 64 else ((sign << 31) | (0xFF << 23)), fl, True
        return pack(sign, (F(2) ** p - 1) * F(2) ** (emax - p + 1), fmt), fl, False
    if r < F(2) ** emin:
        return (sign << (63 if fmt == 64 else 31)), fl | UE | PE, False
    return pack(sign, r, fmt), fl, up

def nan_res(cs):
    """NaN operands -> INDEFINITE; IE if any is signaling (quiet bit = fraction bit 51 clear)."""
    ie = any(c[0] == 'nan' and not (c[2] >> 51) & 1 for c in cs)
    return INDEF, IE if ie else 0

def alu(op, A, B, rc):
    """Returns (res, flags, up, cc)."""
    name = OPS[op] if isinstance(op, int) else op
    ca = classify(A); cb = classify(B)
    used = {'ADD': [ca, cb], 'SUB': [ca, cb], 'MUL': [ca, cb], 'DIV': [ca, cb], 'CMP': [ca, cb], 'SQRT': [ca], 'RNDINT': [ca],
            'FIST': [ca], 'ST32': [ca]}.get(name, [])
    fl = DE if any(c[0] == 'denorm' for c in used) else 0
    z = lambda c: c[0] in ('zero', 'denorm')                      # a denormal operand is a zero
    if name in ('ADD', 'SUB', 'MUL', 'DIV', 'SQRT', 'RNDINT') and any(c[0] == 'nan' for c in used):
        r, ie = nan_res(used); return r, fl | ie, False, 0
    if name in ('ADD', 'SUB'):
        sa = ca[1]; sb = cb[1] ^ (1 if name == 'SUB' else 0)
        if ca[0] == 'inf' and cb[0] == 'inf':
            return (INDEF, fl | IE, False, 0) if sa != sb else ((sa << 63) | INF, fl, False, 0)
        if ca[0] == 'inf': return (sa << 63) | INF, fl, False, 0
        if cb[0] == 'inf': return (sb << 63) | INF, fl, False, 0
        if z(ca) and z(cb): return ((sa if sa == sb else (1 if rc == 1 else 0)) << 63), fl, False, 0
        r = (-value(A) if sa else value(A)) + (-value(B) if sb else value(B))
        if z(ca): r = -value(B) if sb else value(B)
        if z(cb): r = -value(A) if sa else value(A)
        if r == 0: return (1 if rc == 1 else 0) << 63, fl, False, 0
        s = 1 if r < 0 else 0; o, f2, up = round_to(s, abs(r), rc); return o, fl | f2, up, 0
    if name == 'MUL':
        s = ca[1] ^ cb[1]
        if (ca[0] == 'inf' and z(cb)) or (z(ca) and cb[0] == 'inf'): return INDEF, fl | IE, False, 0
        if ca[0] == 'inf' or cb[0] == 'inf': return (s << 63) | INF, fl, False, 0
        if z(ca) or z(cb): return s << 63, fl, False, 0
        o, f2, up = round_to(s, value(A) * value(B), rc); return o, fl | f2, up, 0
    if name == 'DIV':
        s = ca[1] ^ cb[1]
        if (ca[0] == 'inf' and cb[0] == 'inf') or (z(ca) and z(cb)): return INDEF, fl | IE, False, 0
        if z(cb): return (s << 63) | INF, fl | ZE, False, 0
        if ca[0] == 'inf': return (s << 63) | INF, fl, False, 0
        if cb[0] == 'inf' or z(ca): return s << 63, fl, False, 0
        o, f2, up = round_to(s, value(A) / value(B), rc); return o, fl | f2, up, 0
    if name == 'SQRT':
        s = ca[1]
        if z(ca): return s << 63, fl, False, 0
        if s: return INDEF, fl | IE, False, 0
        if ca[0] == 'inf': return INF, fl, False, 0
        v = value(A); K = 60 - flog2(v) // 2
        from math import isqrt
        Nn = v * F(4) ** K; Ni = Nn.numerator // Nn.denominator
        r = isqrt(Ni); exact = (r * r == Ni) and Nn.denominator == 1
        rv = F(r) if exact else F(r) + F(1, 2)
        o, f2, up = round_to(0, rv / F(2) ** K, rc); return o, fl | f2, up, 0
    if name == 'CMP':
        if ca[0] == 'nan' or cb[0] == 'nan': return 0, fl | IE, False, 7
        def key(c, X):
            if c[0] == 'inf': return (-2 if c[1] else 2, F(0))
            return (0, -value(X) if c[1] else value(X))
        ka, kb = key(ca, A), key(cb, B)
        return 0, fl, False, (4 if ka == kb else (0 if ka > kb else 1))
    if name == 'FILD':
        iv = A & M64
        if iv >> 63: iv -= 1 << 64
        if iv == 0: return 0, 0, False, 0
        s = 1 if iv < 0 else 0; o, f2, up = round_to(s, F(abs(iv)), rc); return o, f2, up, 0
    if name in ('FIST', 'RNDINT'):
        s = ca[1]
        if name == 'FIST':
            if ca[0] in ('nan', 'inf'): return 0x8000000000000000, fl | IE, False, 0
            if z(ca): return 0, fl, False, 0
        else:
            if ca[0] == 'inf': return A, fl, False, 0
            if z(ca): return s << 63, fl, False, 0
        v = value(A); n = v.numerator // v.denominator; rem = v - n; inex = rem != 0
        if rc == 0: inc = rem > F(1, 2) or (rem == F(1, 2) and (n & 1))
        elif rc == 1: inc = inex and s == 1
        elif rc == 2: inc = inex and s == 0
        else: inc = False
        k = n + (1 if inc else 0); f2 = PE if inex else 0; up = bool(inc and inex)
        if name == 'FIST':
            if (s == 0 and k > (1 << 63) - 1) or (s == 1 and k > (1 << 63)): return 0x8000000000000000, fl | IE, False, 0
            return (-k if s else k) & M64, fl | f2, up, 0
        if k == 0: return s << 63, fl | f2, up, 0
        return pack(s, F(k)), fl | f2, up, 0
    if name == 'LD32':
        X = A & 0xFFFFFFFF; s = X >> 31; e = (X >> 23) & 0xFF; f = X & 0x7FFFFF
        if e == 0xFF:
            if f == 0: return (s << 63) | INF, 0, False, 0
            return (s << 63) | INF | (1 << 51) | (f << 29), (0 if (f >> 22) & 1 else IE), False, 0
        if e == 0: return s << 63, (DE if f else 0), False, 0
        return (s << 63) | ((e - 127 + 1023) << 52) | (f << 29), 0, False, 0
    if name == 'LD80':                                            # 80-bit extended -> double (rounded)
        X = A & ((1 << 80) - 1); s = X >> 79; e = (X >> 64) & 0x7FFF; m = X & M64
        if e == 0x7FFF:
            if not (m >> 63): return INDEF, IE, False, 0          # pseudo-infinity / pseudo-NaN: unsupported
            if (m & ((1 << 63) - 1)) == 0: return (s << 63) | INF, 0, False, 0
            return (s << 63) | INF | (1 << 51) | ((m >> 11) & M52), (0 if (m >> 62) & 1 else IE), False, 0
        if e == 0:
            if m == 0: return s << 63, 0, False, 0
            if m >> 63: return INDEF, IE, False, 0                 # pseudo-denormal: unsupported
            return s << 63, DE | UE | PE, False, 0                 # extended denormal: far below the double range
        if not (m >> 63): return INDEF, IE, False, 0              # unnormal
        o, f2, up = round_to(s, F(m) * F(2) ** (e - 16383 - 63), rc); return o, f2, up, 0
    if name == 'ST32':
        s = ca[1]
        if ca[0] == 'nan': return (s << 31) | (0xFF << 23) | (1 << 22) | ((ca[2] >> 29) & 0x3FFFFF), fl | (0 if (ca[2] >> 51) & 1 else IE), False, 0
        if ca[0] == 'inf': return (s << 31) | (0xFF << 23), fl, False, 0
        if z(ca): return s << 31, fl, False, 0
        o, f2, up = round_to(s, value(A), rc, 32); return o, fl | f2, up, 0
    raise ValueError(name)

def to80(x):
    """double -> 80-bit extended, exact (FST80 / FSAVE). A denormal double keeps its bit pattern meaning zero in this FPU: it is written as zero."""
    k, s, f = classify(x); e = (x >> 52) & 0x7FF
    if k in ('zero', 'denorm'): return s << 79
    if k == 'inf': return (s << 79) | (0x7FFF << 64) | (1 << 63)
    if k == 'nan': return (s << 79) | (0x7FFF << 64) | (1 << 63) | (f << 11)
    return (s << 79) | ((e - 1023 + 16383) << 64) | (1 << 63) | (f << 11)
