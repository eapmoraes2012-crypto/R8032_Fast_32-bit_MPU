# lnatan.py : REV12u, ln / atan on the R8032 mini-FPU, two ways each, measured on the full SoC (native mode); python3 gen.py fn [N] [seed]
#   lnk : ln m, m in [0.1, 1): pseudo-division with FADDK: y = m x (1+10^-k)^q stays <= 1, k = 0..7, L = sum q ln(1+10^-k); ln y = w - w^2/2 (w = y - 1)
#   lnp : ln m: m' = 10 m in [1, 10), c = d1 d2 . 5 / 10, s = (m' - c) / (m' + c), ln m = (ln c - ln 10) + 2 (s + s^3/3 + .. + s^9/9)   (90-entry table)
#   atk : atan t, t in [0, 1]: pseudo-division with FSUBK / FADDK on (x, y) = (1, t): y - x 10^-k >= 0 -> rotate, k = 0..7, then + y / x
#   atp : atan t: c = 0.d1 d2 5, u = (t - c) / (1 + t c), atan t = atan c + u - u^3/3 + u^5/5        (100-entry table)
#   lnd / atd (fpsd branch): as lnk / atk with FPSDL / FPSDV (the steps of one k inside the FPU, A := q) and a table of q x constant
#   nul : fldm (hl) only (harness overhead)
# Needs dump.vvp (see README.txt). Each routine: HL -> argument (MSX double), result in ST0. The harness runs the N inputs once (caches warm), then again between the marks.
import sys, random, subprocess, os, mpmath
import os as _os
_H = _os.path.dirname(_os.path.abspath(__file__)); _M = _os.path.normpath(_os.path.join(_H, '../../..'))
sys.path.insert(0, _os.path.join(_M, '08_fpu/bcd/ref')); import bcd_model as B
mpmath.mp.dps = 40
AS = _os.path.join(_M, '13_soc/msx/asm/asmref.py'); SIM = _os.path.join(_M, '13_soc/sim'); VVP = _os.environ.get('VVP', _os.path.join(_H, 'dump.vvp')); W = '/tmp/faddk_lnatan'
def msx(x):
    if x == 0: return 0
    s = 1 if x < 0 else 0; x = abs(mpmath.mpf(x)); e = int(mpmath.floor(mpmath.log10(x))) + 1
    d = int(mpmath.nint(x * mpmath.mpf(10) ** (14 - e)))
    if d >= 10 ** 14: d //= 10; e += 1
    if d < 10 ** 13: d *= 10; e -= 1
    return B.pack(s, e + 64, d)
def mval(v):
    q = B.value(v); return mpmath.mpf(q.numerator) / q.denominator
def db(v): return '        db ' + ','.join('%d' % ((v >> (8 * j)) & 255) for j in range(8))
K = 7
LNK = """
FN:     fld1                    ; one
        fldm (hl)               ; y one
        ld hl,CT
        fldm (hl)               ; c0 y one
        fldz                    ; L c y one
        ld b,0
LVL:    ld a,b
TRY:    fld st2                 ; t = y
        faddk st0,st0           ; t = y (1 + 10^-k)
        fcom st4                ; t : 1
        fstsw
        jr c,OK
        jr z,OK
        fstp st0                ; t > 1: next k
        inc b
        ld a,b
        cp %d
        jr z,FIN
        ld de,8
        add hl,de
        fldm (hl)               ; c' L c y one
        fstp st2                ; L c' y one
        jr LVL
OK:     fstp st3                ; y := t           L c y one
        fadd st0,st1            ; L += ln(1 + 10^-k)
        jr TRY
FIN:    fxch st2                ; y c L one
        fsub st0,st3            ; w = y - 1
        fld st0
        fmul st0,st0            ; w^2 w
        ld hl,HALF
        fldm (hl)
        fmul st0,st1            ; w^2/2 w^2 w c L one
        fxch st2                ; w w^2 w^2/2
        fsub st0,st2            ; ln y = w - w^2/2
        fsub st0,st4            ; - L
        ret
""" % (K + 1)
ATK = """
FN:     push hl
        fldz                    ; 0
        ld hl,CT
        fldm (hl)               ; a0 0
        fldz                    ; A a 0
        fld1                    ; x A a 0
        ex (sp),hl
        fldm (hl)               ; y x A a 0
        pop hl
        ld b,0
LVL:    ld a,b
TRY:    fld st0                 ; y' y x A a 0
        fsubk st0,st2           ; y' = y - x 10^-k
        fcom st5
        fstsw
        jr c,NO                 ; y' < 0
        fxch st2                ; x y y'
        faddk st0,st1           ; x' = x + y 10^-k
        fstp st1                ; x' y' A a 0
        fxch st2                ; A y' x'
        fadd st0,st3            ; A += atan(10^-k)
        fxch st2
        fxch st1                ; y' x' A a 0
        jr TRY
NO:     fstp st0
        inc b
        ld a,b
        cp %d
        jr z,FIN
        ld de,8
        add hl,de
        fldm (hl)               ; a' y x A a 0
        fstp st4                ; y x A a' 0
        jr LVL
FIN:    fdiv st0,st1            ; y / x
        fadd st0,st2
        ret
""" % (K + 1)
LNP = """
FN:     ld de,MP                ; MP = m x 10 (exponent byte 65), CC = d1.d2 5 (exponent 65)
        ldl bc,8
        push hl
        ldir
        pop hl
        ld a,65
        ld (MP),a
        ld (CC),a
        inc hl
        ld a,(hl)
        ld (CC+1),a
        ld c,a                  ; index = 10 d1 + d2 - 10
        and 0F0h
        rrca
        ld b,a                  ; 8 d1
        rrca
        rrca                    ; 2 d1
        add a,b
        ld b,a
        ld a,c
        and 0Fh
        add a,b
        sub 10
        ld l,a
        ld h,0
        add hl,hl
        add hl,hl
        add hl,hl
        ld de,LT
        add hl,de
        push hl
        ld hl,MP
        fldm (hl)               ; m'
        ld hl,CC
        fldm (hl)               ; c m'
        fld st1                 ; m' c m'
        fadd st0,st1            ; m'+c c m'
        fxch st2                ; m' c m'+c
        fsub st0,st1            ; m'-c
        fdiv st0,st2            ; s c m'+c
        fld st0
        fmul st0,st0            ; s2 s
        ld hl,C9
        fldm (hl)               ; P = 1/9
        fmul st0,st1
        ld hl,C7
        fldm (hl)
        fadd st0,st1
        fstp st1                ; P = 1/7 + s2/9
        fmul st0,st1
        ld hl,C5
        fldm (hl)
        fadd st0,st1
        fstp st1
        fmul st0,st1
        ld hl,C3
        fldm (hl)
        fadd st0,st1
        fstp st1
        fmul st0,st1
        fld1
        fadd st0,st1
        fstp st1                ; P = 1 + s2/3 + ...
        fmul st0,st2            ; s P
        fadd st0,st0            ; 2 s P
        pop hl
        fldm (hl)               ; ln c - ln 10
        fadd st0,st1
        ret
MP:     ds 8
CC:     db 0,0,50h,0,0,0,0,0
"""
ATP = """
FN:     ld a,64
        ld (CC),a
        ld a,(hl)               ; index ij = first two digits after the point (t = 1.0: 99)
        inc hl
        ld c,(hl)
        dec hl
        cp 64
        jr z,AT1
        jr c,AT2
        ld c,99h
        jr AT1
AT2:    cp 63
        jr z,AT3
        xor a                   ; t < 0.01: c = 0, u = t
        ld (CC),a
        ld c,0A0h               ; table entry 100 (= 0)
        jr AT1
AT3:    ld c,0
        inc hl
        ld a,(hl)
        dec hl
        rrca
        rrca
        rrca
        rrca
        and 0Fh
        ld c,a
AT1:    ld a,(CC)
        or a
        ld a,c
        jr z,AT4
        ld (CC+1),a
AT4:    and 0F0h
        rrca
        ld b,a
        rrca
        rrca
        add a,b
        ld b,a
        ld a,c
        and 0Fh
        add a,b
        ld e,a
        ld d,0
        ex de,hl
        add hl,hl
        add hl,hl
        add hl,hl
        ld bc,AT
        add hl,bc
        push hl
        ex de,hl
        fldm (hl)               ; t
        ld hl,CC
        fldm (hl)               ; c t
        fld st0
        fmul st0,st2            ; c t (multiplier c: 3 digits) c t
        fld1
        fadd st0,st1            ; 1+ct ct c t
        fxch st3                ; t ct c 1+ct
        fsub st0,st2            ; t - c
        fdiv st0,st3            ; u
        fld st0
        fmul st0,st0            ; u2 u
        ld hl,C5
        fldm (hl)               ; 0.2 u2 u
        fmul st0,st1            ; u2/5 u2 u
        ld hl,C3
        fldm (hl)
        fsub st0,st1            ; P = 1/3 - u2/5    u2/5 u2 u
        fmul st0,st2            ; P u2
        fmul st0,st3            ; P u3
        fxch st3                ; u u2/5 u2 P u3
        fsub st0,st3            ; u - P u3
        pop hl
        fldm (hl)               ; atan c
        fadd st0,st1
        ret
CC:     db 64,0,50h,0,0,0,0,0
"""

LND = """
FN:     fldz                    ; L
        fldm (hl)               ; y L
        ld de,QT
        ld b,0
LVL:    ld a,b
        fpsdl st0,st0           ; y := y (1 + 10^-k)^q, A := q
        or a
        jr z,NX
        add a,a
        add a,a
        add a,a
        ld l,a
        ld h,0
        add hl,de
        fldm (hl)               ; q ln(1 + 10^-k)
        fadd st0,st2
        fstp st2                ; y L
NX:     ld hl,128
        add hl,de
        ex de,hl
        inc b
        ld a,b
        cp %d
        jr nz,LVL
        fld1
        fsub st0,st1            ; z = 1 - y
        fld st0
        fmul st0,st0            ; z2 z y L
        ld hl,HALF
        fldm (hl)
        fmul st0,st1            ; z2/2
        fadd st0,st2            ; + z
        fadd st0,st4            ; + L
        fchs                    ; ln m = -(L + z + z2/2)
        ret
""" % (K + 1)
ATD = """
FN:     fldz                    ; Ang
        fld1                    ; x Ang
        fldm (hl)               ; y x Ang
        ld de,QT
        ld b,0
LVL:    ld a,b
        fpsdv st0,st1           ; rotate while y - x 10^-k >= 0, A := q
        or a
        jr z,NX
        add a,a
        add a,a
        add a,a
        ld l,a
        ld h,0
        add hl,de
        fldm (hl)               ; q atan(10^-k)
        fadd st0,st3
        fstp st3
NX:     ld hl,128
        add hl,de
        ex de,hl
        inc b
        ld a,b
        cp %d
        jr nz,LVL
        fdiv st0,st1            ; y / x
        fadd st0,st2
        ret
""" % (K + 1)
IDX = 'FN:     ld a,64\n        ld (CC),a\n        ld a,(hl)               ; index ij = first two digits after the point (t = 1.0: 99)\n        inc hl\n        ld c,(hl)\n        dec hl\n        cp 64\n        jr z,AT1\n        jr c,AT2\n        ld c,99h\n        jr AT1\nAT2:    cp 63\n        jr z,AT3\n        xor a                   ; t < 0.01: c = 0, u = t\n        ld (CC),a\n        ld c,0A0h               ; table entry 100 (= 0)\n        jr AT1\nAT3:    ld c,0\n        inc hl\n        ld a,(hl)\n        dec hl\n        rrca\n        rrca\n        rrca\n        rrca\n        and 0Fh\n        ld c,a\nAT1:    ld a,(CC)\n        or a\n        ld a,c\n        jr z,AT4\n        ld (CC+1),a\nAT4:    and 0F0h\n        rrca\n        ld b,a\n        rrca\n        rrca\n        add a,b\n        ld b,a\n        ld a,c\n        and 0Fh\n        add a,b\n        ld e,a\n        ld d,0\n        ex de,hl\n        add hl,hl\n        add hl,hl\n        add hl,hl\n        ld bc,ST\n        add hl,bc\n        push hl\n        ex de,hl\n'

TRIGC = """%s        fldm (hl)               ; x in [0, pi/4]
        ld hl,CC
        fldm (hl)               ; c x
        fxch st1
        fsub st0,st1            ; d = x - c   (|d| <= 0.005)
        fld st0
        fmul st0,st0            ; d2 d c
        ld hl,K24
        fldm (hl)               ; 1/24 (9 digits: short multiplier)
        fmul st0,st1            ; d2/24
        ld hl,HALF
        fldm (hl)
        fsub st0,st1            ; 1/2 - d2/24
        fmul st0,st2            ; d2 (1/2 - d2/24)
        fld1
        fsub st0,st1            ; cos d
        fstp st1
        fstp st1                ; cosd d2 d c
        ld hl,K120
        fldm (hl)
        fmul st0,st2            ; d2/120
        ld hl,K6
        fldm (hl)
        fsub st0,st1            ; 1/6 - d2/120
        fmul st0,st3            ; d2 (1/6 - d2/120)
        fld1
        fsub st0,st1
        fmul st0,st5            ; sin d
        fstp st1
        fstp st1                ; sind cosd d2 d c
        pop hl                  ; -> sin c (table ST), cos c at +808
""" % IDX
SIN = TRIGC + """        fldm (hl)               ; sc
        fmul st0,st2            ; sc cosd
        ld de,808
        add hl,de
        fldm (hl)               ; cc
        fmul st0,st2            ; cc sind
        fadd st0,st1
        ret
CC:     db 64,0,50h,0,0,0,0,0
"""
COS = TRIGC + """        ld de,808
        add hl,de
        fldm (hl)               ; cc
        fmul st0,st2            ; cc cosd
        or a
        sbc hl,de
        fldm (hl)               ; sc
        fmul st0,st2            ; sc sind
        fchs
        fadd st0,st1
        ret
CC:     db 64,0,50h,0,0,0,0,0
"""
TAN = TRIGC + """        fldm (hl)               ; sc
        fmul st0,st2            ; sc cosd
        ld de,808
        add hl,de
        fldm (hl)               ; cc
        fmul st0,st2            ; cc sind
        fadd st0,st1            ; sin x
        fstp st1                ; sinx sind cosd
        fldm (hl)               ; cc
        fmul st0,st3            ; cc cosd
        or a
        sbc hl,de
        fldm (hl)               ; sc
        fmul st0,st3            ; sc sind
        fchs
        fadd st0,st1            ; cos x
        fxch st2                ; sinx . cosx
        fdiv st0,st2
        ret
CC:     db 64,0,50h,0,0,0,0,0
"""
HDR = """        org 0
        xor a
        out (0FCh),a
        inc a
        out (0FDh),a
        inc a
        out (0FEh),a
        inc a
        out (0FFh),a
        ld a,0FFh
        out (0A8h),a
        ld a,0A5h
        out (3Dh),a
        ld a,1
        out (3Eh),a
        ld sp,8000h
        jp start
        org 40h
DONE:   jr DONE
        org 50h
RESULT: dw 0
        org 80h
MARK:   ret
        org 100h
start:  call RUN
        call MARK
        call RUN
        ld hl,600Dh
        ld (RESULT),hl
        jp DONE
RUN:
%s
        ret
%s
"""
def build(fn, N=24, seed=1):
    R = random.Random(seed)
    if fn.startswith('ln') or fn == 'nul':
        xs = [msx(R.choice([R.uniform(0.1, 1), R.uniform(0.9, 1), R.uniform(0.1, 0.2), 1 - 10 ** -R.uniform(2, 12)])) for _ in range(N)]
        ref = [mpmath.log(mval(x)) for x in xs]
    elif fn in ('sin', 'cos', 'tan'):
        xs = [msx(R.choice([R.uniform(0, 0.785), R.uniform(0, 0.05), R.uniform(0.7, 0.785), 10 ** -R.uniform(2, 9)])) for _ in range(N)]
        ref = [{'sin': mpmath.sin, 'cos': mpmath.cos, 'tan': mpmath.tan}[fn](mval(x)) for x in xs]
    else:
        xs = [msx(R.choice([R.uniform(0, 1), R.uniform(0, 0.05), R.uniform(0.9, 1), 10 ** -R.uniform(2, 9)])) for _ in range(N)]
        ref = [mpmath.atan(mval(x)) if x else mpmath.mpf(0) for x in xs]
    run = []
    for i in range(N): run += ['ld hl,IN+%d' % (8 * i), 'finit', 'call FN', 'ld hl,0B000h+%d' % (8 * i), 'fstm (hl)']
    body = {'lnk': LNK, 'atk': ATK, 'lnp': LNP, 'atp': ATP, 'lnd': LND, 'atd': ATD, 'sin': SIN, 'cos': COS, 'tan': TAN, 'nul': '\nFN:     fldm (hl)\n        ret\n'}[fn]
    data = ['IN:'] + [db(x) for x in xs]
    if fn in ('sin', 'cos', 'tan'):
        g = [(mpmath.mpf(j) / 100 + mpmath.mpf(5) / 1000) for j in range(100)]
        data += ['ST:'] + [db(msx(mpmath.sin(c))) for c in g] + [db(0)] + [db(msx(mpmath.cos(c))) for c in g] + [db(msx(1))]
        data += ['K24:', db(msx(mpmath.mpf('0.0416666667'))), 'K6:', db(msx(mpmath.mpf('0.166666667'))), 'K120:', db(msx(mpmath.mpf('0.00833333333'))), 'HALF:', db(msx(0.5))]
    if fn == 'lnk': data += ['CT:'] + [db(msx(mpmath.log(1 + mpmath.mpf(10) ** -k))) for k in range(K + 1)] + ['HALF:', db(msx(0.5))]
    if fn == 'lnd': data += ['QT:'] + [db(msx(q * mpmath.log(1 + mpmath.mpf(10) ** -k))) for k in range(K + 1) for q in range(16)] + ['HALF:', db(msx(0.5))]
    if fn == 'atd': data += ['QT:'] + [db(msx(q * mpmath.atan(mpmath.mpf(10) ** -k))) for k in range(K + 1) for q in range(16)]
    if fn == 'atk': data += ['CT:'] + [db(msx(mpmath.atan(mpmath.mpf(10) ** -k))) for k in range(K + 1)]
    if fn == 'lnp':
        data += ['LT:'] + [db(msx(mpmath.log((j + mpmath.mpf(0.5)) / 100))) for j in range(10, 100)]   # ln(c / 10), c = d1.d2 5
        data += ['C9:', db(msx(mpmath.mpf(1) / 9)), 'C7:', db(msx(mpmath.mpf(1) / 7)), 'C5:', db(msx(mpmath.mpf(1) / 5)), 'C3:', db(msx(mpmath.mpf(1) / 3))]
    if fn == 'atp':
        data += ['AT:'] + [db(msx(mpmath.atan(mpmath.mpf(j) / 100 + mpmath.mpf(5) / 1000))) for j in range(100)] + [db(0)]
        data += ['C5:', db(msx(mpmath.mpf(1) / 5)), 'C3:', db(msx(mpmath.mpf(1) / 3))]
    src = HDR % ('\n'.join('        ' + l for l in run), body + '\n'.join(data))
    return src, xs, ref
def run(fn, N=24, seed=1):
    src, xs, ref = build(fn, N, seed)
    d = W + '/%s_%d' % (fn, seed); os.makedirs(d, exist_ok=True); open(d + '/t.asm', 'w').write(src)
    r = subprocess.run([sys.executable, AS, d + '/t.asm', d + '/t.bin'], capture_output=True, text=True)
    if ' 0 errors' not in r.stdout + r.stderr: print(r.stdout + r.stderr); sys.exit(1)
    b = open(d + '/t.bin', 'rb').read(); b += b'\0' * (-len(b) % 4)
    open(d + '/t.hex', 'w').write('\n'.join('%08x' % int.from_bytes(b[j:j + 4], 'little') for j in range(0, len(b), 4)) + '\n')
    o = subprocess.run(['vvp', '-n', VVP, '+hex=' + d + '/t.hex', '+words=%d' % (len(b) // 4), '+exp=600d', '+nd=%d' % (2 * N)],
                       capture_output=True, text=True, cwd=SIM).stdout
    l = [x for x in o.split('\n') if x.startswith('bench')]
    if not l or 'OK' not in l[0]: print(o[-600:]); sys.exit(1)
    clk = int(l[0].split('clocks=')[1].split()[0])
    D = {}
    for x in o.split('\n'):
        if x.startswith('D '): _, k_, v = x.split(); D[int(k_)] = int(v, 16)
    errs = []
    for i in range(N):
        got = D[2 * i] | (D[2 * i + 1] << 32); g = mval(got) if B.unpack(got)[0] != 'nan' else None
        if g is None: errs.append(1e99); continue
        if ref[i] == 0: errs.append(0 if g == 0 else 1e99); continue
        e = int(mpmath.floor(mpmath.log10(abs(ref[i])))) + 1
        if fn.startswith('ln'): e = 0
        errs.append(float(abs(g - ref[i]) / mpmath.mpf(10) ** (e - 14)))     # in units of the last (14th) digit
    return clk, errs
if __name__ == '__main__':
    N = 24; base = run('nul', N)[0]
    for fn in sys.argv[1:]:
        clk, errs = run(fn, N)
        print('%s: %.0f clocks per call (harness removed), error max %.2f / mean %.2f %s'  % (fn, (clk - base) / N, max(errs), sum(errs) / N, 'x 1e-14 (absolute)' if fn.startswith('ln') else 'units of the 14th digit (relative)'))
