# gen_fpu_prog2.py - ONE source for the internal "programs" of the R8064 FPU (80 bits) and of the R8032 FPU (53-bit doubles): transcendentals,
# remainders, power, and the MSX number conversions. build(target) returns the steps, the constants (exact Fractions) and the entry points;
# write_rtl(target, file) puts the ROM image between the GENERATED marks of the unit. The test models execute the SAME steps.
#   target 'r8064': constants rounded to the 64-bit significand, series sized for 64 bits; ROM 1024 x 36: steps 0..255, constant i at
#                   512 + 4*i (36 + 36 + 8 bits).
#   target 'r8032': constants rounded to doubles, series sized for 53 bits; ROM 1024 x 36: steps 0..255, constant i at 512 + 2*i (2 x 32 bits).
# A step is one operation of the arithmetic core between registers (relative ST, temporaries T0-T7) and constants, or one of the step types below.
# Step word (36 bits): [3:0] type, [7:4] operation, [9:8] rounding, [14:10] destination, [19:15] A, [21:20] type of B (0 register, 1 constant b,
#   2 constant cidx), [28:22] b (register / constant / jump target, low 7 bits), [29] q (ALU: saves res[1:0] in q instead of writing dst),
#   [30] b bit 7 (jump targets 128..255), [31] cmpf (ALU CMP: writes "equal" into the flag pint[dst & 1] instead of dst), [32] chk (type 13).
# Types: 0 ALU, 1 load constant, 2 split (mantissa -> dst, exponent -> integer dq), 3 choose by quadrant, 4 push A, 5 loop, 6 prepare loop,
#   7 end (a & 1: pops), 8 branch by variant, and (new, for FATN / FEXP / FPOW / FLDM / FSTM):
#   9  SCALE: dst := A * 2^k, k = the integer value of register B (|k| >= 2^15 or out of range: +infinity with OE+PE / +0 with UE+PE)
#   10 ABS: dst := |A|, psg := sign of A
#   11 BCD2I: dq := the signed binary integer of the 14 BCD digits of the MSX double in dq; n := exponent byte - 78 (value = dq * 10^n)
#   12 P10SEL: cidx := K_P10L + (n mod 16) (b = 0) or K_P10H + floor(n / 16) + 5 (b = 1)
#   13 DEXP (chk = 0): from |x| in register A: n := 13 - floor(e2 * log10 2), and jumps to b if x is out of the MSX range (rng);
#      CHK (chk = 1): the integer y in register A (raw 64-bit): y >= 10^14 -> n := n - 1, jumps to b; y < 10^13 -> n := n + 1, jumps to b
#      (at most 3 corrections)
#   14 PACK: r0 := MSX double {psg, 78 - n, 14 BCD digits of the integer in register A} (out of range: largest with OE+PE / zero with UE+PE); end
#   15 PFIX: dst := A, or -A (x < 0 and y odd integer), or INDEFINITE + IE (x < 0 and y not an integer)   [x^y]
# Algorithms (results NOT correctly rounded; a few units in the last place):
#   sine/cosine: k = round(x*2/pi); r = x - k*pi/2 (pi/2 in 3 pieces); Taylor polynomials in r and swap by quadrant.
#   logarithm: x = m*2^e; f = (m-1)/(m+1) (|f| <= 1/3); ln m = f * sum 2/(2i+1) f^2i. FYL2P uses f = x/(2+x).
#   remainder: ST0 - ST1*int(ST0/ST1) with the division rounded (the requested formula, not the exact IEEE remainder).
#   FEXP: k = round(x/ln2), r = x - k*ln2 (ln2 in 2 pieces), e^r by Taylor, scaled by 2^k.
#   FATN: 4 halvings t := t / (1 + sqrt(1 + t^2)) (|t| <= tan(pi/32) for any x), atan t = t * sum (-1)^i t^2i/(2i+1), times 16.
#   FPOW: x^y = e^(y ln|x|), with the sign of x for an odd integer y (x < 0 and y not an integer: INDEFINITE).
#   FLDM: (MSX double -> binary) the 14 digits as an integer D, D * 10^(E-78) with 10^n = 10^(n mod 16) * 10^(16 floor(n/16)).
#   FSTM: (binary -> MSX double) n = 13 - floor(log10 |x|), y = round(|x| * 10^n), corrected until 10^13 <= y < 10^14; digits of y.
from fractions import Fraction as F
import math, os
def atan_inv(n, bits=360): return sum(F((-1) ** k, (2 * k + 1) * n ** (2 * k + 1)) for k in range(bits // 4))
PI = 16 * atan_inv(5) - 4 * atan_inv(239)
LN2 = 2 * sum(F(1, (2 * k + 1) * 3 ** (2 * k + 1)) for k in range(130))
def chop(fr, bits):
    e = fr.numerator.bit_length() - fr.denominator.bit_length()
    if F(2) ** e > fr: e -= 1
    sc = F(2) ** (e - bits + 1); return (fr / sc).numerator // (fr / sc).denominator * sc
hp = PI / 2
P1 = chop(hp, 33); P2 = chop(hp - P1, 33); P3 = hp - P1 - P2
LN2H = chop(LN2, 32); LN2L = LN2 - LN2H
ADD, SUB, MUL, DIV, SQRT, CMP, FILD, FIST, RND = 0, 1, 2, 3, 4, 5, 6, 7, 8
T = lambda i: 8 + i
ST = lambda i: 16 + i
TERMS = {'r8064': dict(NS=11, NC=12, NL=20, NE=18, NA=10), 'r8032': dict(NS=8, NC=9, NL=17, NE=15, NA=9)}

def build(target):
    t = TERMS[target]; NS, NC, NL, NE, NA = t['NS'], t['NC'], t['NL'], t['NE'], t['NA']
    S = [F((-1) ** (i + 1), math.factorial(2 * i + 3)) for i in range(NS)]
    C = [F((-1) ** (i + 1), math.factorial(2 * i + 2)) for i in range(NC)]
    L = [F(2, 2 * i + 1) for i in range(NL)]
    E = [F(1, math.factorial(i)) for i in range(NE)]
    A = [F((-1) ** i, 2 * i + 1) for i in range(NA)]
    P10L = [F(10) ** i for i in range(16)]
    P10H = [F(10) ** (16 * h) for h in range(-5, 6)]
    K = {}; CONST = []
    def addc(name, vals):
        K[name] = len(CONST); CONST.extend(vals if isinstance(vals, list) else [vals])
    addc('ONE', F(1)); addc('TWO', F(2)); addc('2OPI', 2 / PI); addc('P1', P1); addc('P2', P2); addc('P3', P3); addc('L2E', 1 / LN2); addc('LN2', LN2)
    addc('S', S); addc('C', C); addc('L', L); addc('LN2H', LN2H); addc('LN2L', LN2L)
    addc('E', E); addc('A', A); addc('HALF', F(1, 2)); addc('16', F(16)); addc('HP', hp); addc('P10L', P10L); addc('P10H', P10H)
    assert len(CONST) <= 128, len(CONST)
    PROG = []; ENTRY = {}
    def st(k, **kw): PROG.append(dict(dict(k=k, aop=0, rc=0, dst=0, a=0, bsel=0, b=0, q=0, cmpf=0, chk=0), **kw))
    def alu(dst, a, aop, b=0, rc=0, c=None, cdec=False, q=0, cmpf=0):
        st(0, aop=aop, rc=rc, dst=dst, a=a, bsel=2 if cdec else (1 if c is not None else 0), b=K[c] if c is not None else b, q=q, cmpf=cmpf)
    def horner(dst, z, base, n):                                  # dst = sum CONST[K[base] + i] * z^i, i = 0..n-1
        st(6, a=n - 2, b=K[base] + n - 1); st(1, dst=dst, bsel=2); top = len(PROG)
        alu(dst, dst, MUL, b=z); alu(dst, dst, ADD, cdec=True); st(5, b=top)
    # ---- trigonometric (variants 0 FSIN, 1 FCOS, 2 FSINC, 3 FTAN: 4 steps each after the branch) ----
    ENTRY['trig'] = len(PROG)
    alu(T(0), ST(0), MUL, c='2OPI'); alu(T(0), T(0), RND); alu(0, T(0), FIST, q=1)
    alu(T(1), T(0), MUL, c='P1'); alu(T(2), ST(0), SUB, b=T(1)); alu(T(1), T(0), MUL, c='P2'); alu(T(2), T(2), SUB, b=T(1)); alu(T(1), T(0), MUL, c='P3'); alu(T(2), T(2), SUB, b=T(1))
    alu(T(3), T(2), MUL, b=T(2))
    horner(T(4), T(3), 'S', NS); alu(T(4), T(4), MUL, b=T(3)); alu(T(4), T(4), MUL, b=T(2)); alu(T(4), T(4), ADD, b=T(2))      # T4 = sin r
    horner(T(5), T(3), 'C', NC); alu(T(5), T(5), MUL, b=T(3)); alu(T(5), T(5), ADD, c='ONE')                                  # T5 = cos r
    st(8)
    st(3, dst=ST(0), b=0); st(7); st(7); st(7)
    st(3, dst=ST(0), b=1); st(7); st(7); st(7)
    st(3, dst=T(6), b=0); st(3, dst=ST(0), b=1); st(4, a=T(6)); st(7)
    st(3, dst=T(6), b=0); st(3, dst=T(7), b=1); alu(ST(0), T(6), DIV, b=T(7)); st(7)
    def lnpoly(f, z, dst): alu(z, f, MUL, b=f); horner(dst, z, 'L', NL); alu(dst, dst, MUL, b=f)        # ln m = f * sum L_i f^2i
    def split(src): st(2, dst=T(2), a=src); alu(T(0), 0, FILD); alu(T(3), T(2), SUB, c='ONE'); alu(T(4), T(2), ADD, c='ONE'); alu(T(3), T(3), DIV, b=T(4))
    ENTRY['fln'] = len(PROG); split(ST(0)); lnpoly(T(3), T(4), T(5)); alu(T(6), T(0), MUL, c='LN2H'); alu(T(0), T(0), MUL, c='LN2L'); alu(T(5), T(5), ADD, b=T(6)); alu(ST(0), T(5), ADD, b=T(0)); st(7)
    ENTRY['fyl2x'] = len(PROG); split(ST(0)); lnpoly(T(3), T(4), T(5)); alu(T(5), T(5), MUL, c='L2E'); alu(T(5), T(5), ADD, b=T(0)); alu(ST(1), ST(1), MUL, b=T(5)); st(7, a=1)
    ENTRY['fyl2p'] = len(PROG); alu(T(4), ST(0), ADD, c='TWO'); alu(T(3), ST(0), DIV, b=T(4)); lnpoly(T(3), T(4), T(5)); alu(T(5), T(5), MUL, c='L2E'); alu(ST(1), ST(1), MUL, b=T(5)); st(7, a=1)
    for nm, rc in (('frem', 3), ('frem1', 0)):
        ENTRY[nm] = len(PROG); alu(T(0), ST(0), DIV, b=ST(1)); alu(T(0), T(0), RND, rc=rc); alu(T(0), ST(1), MUL, b=T(0)); alu(ST(0), ST(0), SUB, b=T(0)); st(7)
    # ---- FATN ----
    ENTRY['fatn'] = len(PROG)
    for i in range(4):
        s_ = ST(0) if i == 0 else T(0)
        alu(T(1), s_, MUL, b=s_); alu(T(1), T(1), ADD, c='ONE'); alu(T(1), T(1), SQRT); alu(T(1), T(1), ADD, c='ONE'); alu(T(0), s_, DIV, b=T(1))
    alu(T(2), T(0), MUL, b=T(0)); horner(T(3), T(2), 'A', NA); alu(T(3), T(3), MUL, b=T(0)); alu(ST(0), T(3), MUL, c='16'); st(7)
    # ---- exp of register x into dst (uses T0-T3 and dst) ----
    def expo(x, dst):
        alu(T(0), x, MUL, c='L2E'); alu(T(0), T(0), RND)                                              # k
        alu(T(2), T(0), MUL, c='LN2H'); alu(T(3), x, SUB, b=T(2)); alu(T(2), T(0), MUL, c='LN2L'); alu(T(3), T(3), SUB, b=T(2))   # r
        horner(dst, T(3), 'E', NE); st(9, dst=dst, a=dst, b=T(0))                                     # e^r * 2^k
    ENTRY['fexp'] = len(PROG); expo(ST(0), T(4)); alu(ST(0), T(4), MUL, c='ONE'); st(7)
    # ---- FPOW: ST0 := ST0 ^ ST1 ----
    ENTRY['fpow'] = len(PROG)
    st(10, dst=T(5), a=ST(0))                                                                         # T5 = |x|, psg = sign of x
    alu(T(1), ST(1), RND); alu(0, ST(1), CMP, b=T(1), cmpf=1)                                         # pint0: y is an integer
    alu(T(2), ST(1), MUL, c='HALF'); alu(T(3), T(2), RND); alu(1, T(2), CMP, b=T(3), cmpf=1)            # pint1: y/2 is an integer
    st(2, dst=T(4), a=T(5)); alu(T(5), 0, FILD)                                                       # T4 = m, T5 = e
    alu(T(6), T(4), SUB, c='ONE'); alu(T(7), T(4), ADD, c='ONE'); alu(T(6), T(6), DIV, b=T(7))        # T6 = f
    lnpoly(T(6), T(7), T(4))                                                                          # T4 = ln m
    alu(T(6), T(5), MUL, c='LN2H'); alu(T(5), T(5), MUL, c='LN2L'); alu(T(4), T(4), ADD, b=T(6)); alu(T(4), T(4), ADD, b=T(5))   # ln|x|
    alu(T(4), T(4), MUL, b=ST(1))                                                                     # y ln|x|
    expo(T(4), T(5)); st(15, dst=ST(0), a=T(5)); st(7)
    # ---- FLDM: pushes the MSX double in dq ----
    ENTRY['fldm'] = len(PROG)
    st(11); alu(T(0), 0, FILD); st(12, b=0); alu(T(0), T(0), MUL, cdec=True); st(12, b=1); alu(T(0), T(0), MUL, cdec=True); st(4, a=T(0)); st(7)
    # ---- FSTM: r0 := ST0 as an MSX double ----
    ENTRY['fstm'] = len(PROG)
    st(10, dst=T(0), a=ST(0)); i_dexp = len(PROG); st(13, a=T(0))                                     # (jump target filled below)
    lp = len(PROG); st(12, b=0); alu(T(1), T(0), MUL, cdec=True); st(12, b=1); alu(T(1), T(1), MUL, cdec=True); alu(T(2), T(1), FIST)
    st(13, a=T(2), b=lp, chk=1)
    pk = len(PROG); st(14, a=T(2)); PROG[i_dexp]['b'] = pk
    assert len(PROG) <= 256, len(PROG)
    return PROG, CONST, ENTRY, K

def word(p):
    return (p['k'] | p['aop'] << 4 | p['rc'] << 8 | p['dst'] << 10 | (p['a'] & 31) << 15 | p['bsel'] << 20 | (p['b'] & 127) << 22 |
            p['q'] << 29 | ((p['b'] >> 7) & 1) << 30 | p['cmpf'] << 31 | p['chk'] << 32)

def ext80(fr):                                    # Fraction -> 80 bits, nearest
    if fr == 0: return 0
    s = 1 if fr < 0 else 0; fr = abs(fr); e = fr.numerator.bit_length() - fr.denominator.bit_length()
    if F(2) ** e > fr: e -= 1
    m = fr / F(2) ** (e - 63); mi = m.numerator // m.denominator; rem = m - mi
    if rem > F(1, 2) or (rem == F(1, 2) and mi & 1): mi += 1
    if mi >> 64: mi >>= 1; e += 1
    return s << 79 | (e + 16383) << 64 | mi
def dbl(fr):                                      # Fraction -> double, nearest (no constant is outside the normal range)
    if fr == 0: return 0
    s = 1 if fr < 0 else 0; fr = abs(fr); e = fr.numerator.bit_length() - fr.denominator.bit_length()
    if F(2) ** e > fr: e -= 1
    m = fr / F(2) ** (e - 52); mi = m.numerator // m.denominator; rem = m - mi
    if rem > F(1, 2) or (rem == F(1, 2) and mi & 1): mi += 1
    if mi >> 53: mi >>= 1; e += 1
    assert -1022 <= e <= 1023
    return s << 63 | (e + 1023) << 52 | (mi & ((1 << 52) - 1))
def consts(target):
    P, C, E, K = build(target); return [ext80(v) if target == 'r8064' else dbl(v) for v in C]

def rtl_block(target):
    PROG, CONST, ENTRY, K = build(target)
    cv = consts(target)
    o = ['// step: see 08_fpu/ref/gen_fpu_prog2.py (type, operation, rounding, destination, A, type of B, b, q, b7, cmpf, chk)',
         'initial begin', "    for (ii = 0; ii < 1024; ii = ii + 1) rom[ii] = 36'd7;"]
    o += ["    rom[%d] = 36'h%09x;" % (i, word(p)) for i, p in enumerate(PROG)]
    for i, v in enumerate(cv):
        if target == 'r8064': o += ["    rom[%d] = 36'h%09x; rom[%d] = 36'h%09x; rom[%d] = 36'h%09x;" % (512 + 4 * i, v & (2 ** 36 - 1), 513 + 4 * i, (v >> 36) & (2 ** 36 - 1), 514 + 4 * i, v >> 72)]
        else: o += ["    rom[%d] = 36'h%09x; rom[%d] = 36'h%09x;" % (512 + 2 * i, v & 0xFFFFFFFF, 513 + 2 * i, v >> 32)]
    o += ['end']
    names = ('trig', 'fln', 'fyl2x', 'fyl2p', 'frem', 'frem1', 'fatn', 'fexp', 'fpow', 'fldm', 'fstm')
    o += ["localparam [7:0] " + ', '.join("UE_%s = 8'd%d" % (n.upper(), ENTRY[n]) for n in names) + ';']
    o += ["localparam [6:0] K_P10L = 7'd%d, K_P10H = 7'd%d, K_HP = 7'd%d;" % (K['P10L'], K['P10H'], K['HP'])]
    return o, len(PROG), len(CONST)

def write_rtl(target, fn):
    o, np_, nc = rtl_block(target)
    t = open(fn).read()
    i = t.index('// >>> GENERATED'); i = t.index('\n', i) + 1; j = t.index('    // <<< GENERATED')
    open(fn, 'w').write(t[:i] + ''.join('    ' + l + '\n' for l in o) + t[j:])
    return np_, nc

if __name__ == '__main__':
    import sys
    for tg in ('r8064', 'r8032'):
        P, C, E, K = build(tg); print(tg, len(P), 'steps,', len(C), 'constants', {k: v for k, v in E.items()})
