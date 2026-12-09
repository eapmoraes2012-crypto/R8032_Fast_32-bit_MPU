# bcd_trans.py - FLN and FATN of the R8032 mini-FPU (REV12r, compact unit only), digit-exact model of the hardware algorithm
# (rtl/fpu_bcd_compact.v). The unit has 16-digit registers and a 4-digit BCD adder; these functions repeat its register operations
# (truncating shifts with a rounding digit, adds / subtracts modulo 10^16) so that the testbench can compare the result bit for bit.
#
# Register formats (16 BCD digits, integer R in [0, 10^16)):
#   fx  = d0.d1..d15      value R / 10^15        (X of FATN, the Horner sum T, the constants)
#   uf  = 0.d1..d16       value R / 10^16        (U of FLN and FATN, mantissa operands of the final add)
# shr(R, s): R shifted right s digits (zeros in) and the highest digit shifted out (the rounding digit; >= 5 rounds the operand up).
#
# FLN x (x = 0.M x 10^xa, M normalized):
#   M >= 0.27: v = M, e' = xa; otherwise v = 10 M, e' = xa - 1 (v in [0.27, 2.7): ln v never cancels against e' ln 10, v is never far from 1
#   on the side where the result is small, and every Horner partial sum stays below 10). u = |v - 1| scaled by 10^j so that U = u 10^j is in [0.1, 1) (j = 0 when u >= 0.1).
#   Pseudo-division, stages k = j .. j+8: v < 1: v := v (1 + 10^-k), i.e. U := U + U 10^-k - 10^(j-k), while U stays >= 0;
#   v >= 1: v := v (1 - 10^-k), i.e. U := U - U 10^-k - 10^(j-k). q_k = number of steps (0..15) of stage k.
#   Then |ln v| = 10^-j [sum q_k K_k 10^(j-k) + U_end] (U_end < 1.1e-8: ln(1 +- r) = +-r with error r^2/2 < 6e-17, scaled),
#   K_k = 10^k ln(1 + 10^-k) (v < 1) or -10^k ln(1 - 10^-k) (v >= 1), summed by Horner from k = j+8 down to k = j (T := T/10 + q_k K_k):
#   the scale 10^-j keeps the full relative precision near x = 1. With v >= 1 a partial sum can reach 10.05 (K_k > 1): the carry out of the
#   adds is kept and shifted in as the top digit by the next T/10 (the final sum is below 10).
#   ln x = ln v + e' ln 10: e' ln 10 from two tables (units: u ln 10 x 10^-1 for u <= 4, x 10^-2 above; tens: 10 t ln 10 x 10^-3; 16 digits
#   each; |e'| >= 10: tens + units aligned to 10^-3), then the unit's FADD (correctly rounded sum of the two 16-digit operands).
# FATN x: |x| < 1e-8: x (PE); |x| >= 1e14: +-pi/2 (PE). |x| < 1: vectoring of (X, Y) = (1, |x|), scaled: X in fx, U = Y 10^j in uf
#   (j = -xa), stages k = j+1 .. j+16 (s = k - j): while U >= X 10^-s: U := U - X 10^-s, X := X + U_old 10^-(j+k);
#   atan = sum q_k A_k 10^-k (A_k = 10^k atan 10^-k, Horner from the last stage) + the residual U_end 10^-j / X (U_end <= 1 unit of
#   10^-16, X = 1 + O(x^2): taken as U_end). |x| >= 1: pi/2 - atan(1/|x|): 1 <= |x| < 5: vector (X, Y) = (|x|, 1), X in fx, U = Y in uf
#   (the starting 1.0 is register 0 plus a flag: the first step, always taken, gives 1 - X/10), stages k = 1 .. 16; |x| >= 5: vector
#   (M, 10^-xa), stages 1 .. 15 (X >= 0.5, or the result >= 1.47 needs only absolute precision); residual dropped (< 1e-15); then the
#   unit's FSUB from the 16-digit pi/2.
from fractions import Fraction as F
import bcd_model as B

P16, P15 = 10 ** 16, 10 ** 15
def shr(R, s):
    if s <= 0: return R, 0
    if s > 16: return 0, 0
    return R // 10 ** s, (R // 10 ** (s - 1)) % 10
def clz16(R):
    c = 0
    for i in range(15, -1, -1):
        if (R // 10 ** i) % 10: return c
        c += 1
    return 16

# ---- constants (the hardware ROM), all rounded half up to 16 digits ----
def _mp():
    import mpmath
    mpmath.mp.dps = 60
    return mpmath
def _r16(v, scale):                                 # round v * 10^scale to an integer (half up)
    mp = _mp(); x = mp.mpf(v) * mp.mpf(10) ** scale
    return int(mp.floor(x + mp.mpf('0.5')))
def build_rom():
    mp = _mp()
    rom = [0] * 64
    for k in range(15): rom[k] = _r16(mp.mpf(10) ** k * mp.log(1 + mp.mpf(10) ** -k), 15)          # C_k (fx), k = 0..14
    rom[15] = P15                                                                                  # 1.0
    for k in range(1, 16): rom[15 + k] = _r16(-mp.mpf(10) ** k * mp.log(1 - mp.mpf(10) ** -k), 15)  # D_k (fx), k = 1..15
    for k in range(8): rom[31 + k] = _r16(mp.mpf(10) ** k * mp.atan(mp.mpf(10) ** -k), 15)         # A_k (fx), k = 0..7
    for u in range(1, 10): rom[38 + u] = _r16(u * mp.log(10) / (10 if u <= 4 else 100), 16)        # u ln 10 (uf, x 10^1 for u <= 4, else x 10^2)
    for t in range(1, 8): rom[47 + t] = _r16(10 * t * mp.log(10) / 1000, 16)                       # 10 t ln 10 (uf, x 10^3; t = 7: unnormalized inputs)
    rom[55] = _r16(mp.pi / 20, 16)                                                                 # pi/2 (uf, x 10^1)
    for i, v in enumerate(rom): assert 0 <= v < P16, (i, v)
    return rom
try:
    ROM = build_rom()
except ImportError:                                  # mpmath missing: the values as generated (kept in sync by gen_trans_rom.py)
    ROM = None
I_ONE, I_C, I_D, I_A, I_EU, I_ET, I_PI2 = 15, 0, 15, 31, 38, 47, 55
def kc(mode_lt1, k): return ROM[k] if (mode_lt1 and k <= 14) else ROM[15 + k] if (not mode_lt1 and 1 <= k <= 15) else ROM[I_ONE]
def ka(k): return ROM[I_A + k] if k <= 7 else ROM[I_ONE]

def fln(d, e):
    """x = 0.d x 10^e (d: 14 digits, normalized, x > 0) -> (a, b, st): ln x = a + b before the final rounding (b = None: no e' term)."""
    A = d * 100                                      # {d1..d14, 0, 0}
    lt1 = (A // 10 ** 14) >= 20
    if lt1: ep = e; U = P16 - A                      # v = M in [0.2, 1): U = 1 - v (uf)
    else: ep = e - 1; U = A * 10 % P16               # v = 10 M in [1, 2): U = v - 1 (uf: the digits after d1)
    st = {'trials': 0, 'acc': 0}
    j = 0; T = 0
    if U != 0:
        j = clz16(U); U = U * 10 ** j               # U in [0.1, 1)
        ks = 0 if (lt1 and j == 0) else j + 1
        qs = {}
        for k in range(ks, j + 9):
            q = 0
            while True:
                st['trials'] += 1
                Bv, rd = shr(U, k); r = 1 if rd >= 5 else 0
                if k == 0:                                   # x 2: U := 2U - 1, i.e. accept when U + U carries out
                    t = U + Bv + r
                    if t < P16: break
                    U = t - P16; q += 1; continue
                t = (U + Bv + r) if lt1 else (U - Bv - r)   # v < 1: the sum may carry out (U near 1); the step result is below 1
                assert 0 <= t < 2 * P16
                t2 = t - 10 ** (16 - (k - j))                # 10^(j-k) in uf: digit at position k - j - 1
                assert t2 < P16
                if t2 < 0: break
                U = t2; q += 1
            assert q <= 15; qs[k] = q; st['acc'] += q
        assert U < 11 * 10 ** 7, U
        T = U * 10 ** 7                                     # U_end 10^8 in fx
        for k in range(j + 8, j - 1, -1):      # the carry out of the adds (T >= 10, only when v >= 1) is the digit shifted in by T/10
            T += qs.get(k, 0) * kc(lt1, k); assert T < 2 * P16, T
            if k > j: T //= 10
        assert T < P16
    a = (-1 if lt1 else 1) * F(T, P15) * F(10) ** (-j)
    if ep == 0: return a, None, st
    t, u = divmod(abs(ep), 10)
    if t == 0: Mv = F(ROM[I_EU + u], P16) * (10 if u <= 4 else 100)
    else:
        Cm = ROM[I_ET + t]
        if u:
            Bu, rd = shr(ROM[I_EU + u], 2 if u <= 4 else 1); Cm = Cm + Bu + (1 if rd >= 5 else 0)
        assert Cm < P16
        Mv = F(Cm, P16) * 1000
    return a, (Mv if ep > 0 else -Mv), st

def fatn(d, e):
    """|x| = 0.d x 10^e -> ('x', None) | (value, None, st) | (pi/2 constant, theta, st): result = constant - theta (the final FSUB)."""
    if e <= -8: return 'x', None, None
    if e >= 15: return F(ROM[I_PI2], P16) * 10, None, None
    st = {'trials': 0, 'acc': 0}
    one = False
    if e == 1 and d < 5 * 10 ** 13:   # 1 <= |x| < 5: (X, Y) = (|x|, 1): X in [1, 5] (fx), U = Y = 1.0 is register 0 + the flag 'one'
        j = 0; X = d * 100; U = 0; one = True; kstart, kend = 1, 16
    elif e >= 1:    # |x| >= 5: (X, Y) = (M, 10^-e), X >= 0.5 or the result >= 1.47 (only absolute precision is needed)
        j = 0; X = d * 10; U = 10 ** (16 - e); kstart, kend = 1, 15
    else:
        j = -e; X = P15; U = d * 100; kstart, kend = j + 1, j + 16
    qs = {}
    for k in range(kstart, kend + 1):
        s = k - j; q = 0
        while True:
            st['trials'] += 1
            Bv, rd = shr(X, s - 1)
            t = (P16 if one else U) - Bv - (1 if rd >= 5 else 0)
            if t < 0: break
            if one: B2, rd2 = 10 ** (15 - (j + k)), 0            # the old U is 1.0: 10^-(j+k) exactly
            else: B2, rd2 = shr(U, j + k + 1)
            X = X + B2 + (1 if rd2 >= 5 else 0); assert X < P16
            U = t; q += 1; one = False
        assert q <= 15; qs[k] = q; st['acc'] += q
    if e >= 1: T = 0                                 # residual angle < 1e-15 (absolute) / < 5e-16 (1 <= |x| < 5): dropped
    else: assert U < 10, U; T = U * P15              # residual U_end / X with X = 1 + O(x^2): taken as U_end
    for k in range(kend, kstart - 1, -1):
        T += qs[k] * ka(k); assert T < 2 * P16, T     # carry digit as in FLN (last stages: q up to ~15 with A_k = 1)
        if k > kstart: T //= 10
    assert T < P16
    th = F(T, P15) * F(10) ** (-kstart)
    if e >= 1: return F(ROM[I_PI2], P16) * 10, th, st
    return th, None, st

def ln_word(v):
    """register word -> (word, flags, up) as the unit writes ST0 (INDEF / zero / negative handled as the hardware)."""
    k, s, e, dd = B.unpack(v)
    if k == 'nan': return B.INDEF, 0, 0
    if k == 'zero': return B.msx_max(1), B.ZE, 0
    if s: return B.INDEF, B.IE, 0
    d = dd // 10 ** 0; ex = e                     # unpack: value = d * 10^(e-14), d in [10^13, 10^14) -> 0.d x 10^e
    a, b, _ = fln(d, ex)
    x = a if b is None else a + b
    return B.round_pack(x)
def atn_word(v):
    k, s, e, d = B.unpack(v)
    if k == 'nan': return B.INDEF, 0, 0
    if k == 'zero': return 0, 0, 0
    a, b, _ = fatn(d, e)
    if a == 'x': return B.pack(s, e + 64, d), B.PE, 0
    val = a if b is None else a - b
    return B.round_pack(-val if s else val)
