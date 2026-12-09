# gen.py - clocks of each mini-FPU instruction on the full SoC (native mode, compact unit), REV12s.
# For every instruction X a block "setup; K x X; ret" is timed with K = 0 and K = K; (clocks(K) - clocks(0)) / K = clocks of X.
# warm: the block runs once before the measured call (I-cache and D-cache hit); cold: measured on the first call (lines from the SDRAM).
# Run from this folder: python3 gen.py  (needs ../tb_bench.v compiled as /tmp/bench_ft.vvp, see the end of the file)
import os, subprocess, sys
AS = os.path.join('..', '..', 'msx', 'asm', 'asmref.py')
PI = 'db 041h,031h,041h,059h,026h,053h,059h,000h'      # 3.1415926535900
E_ = 'db 041h,027h,018h,028h,018h,028h,045h,090h'      # 2.7182818284590
L2 = 'fld1\n fld1'
L8 = '\n'.join([' fld1'] * 8)
LD2 = ' ld hl,VPI\n fldm (hl)\n ld hl,VE\n fldm (hl)'    # ST0 = e, ST1 = pi
T = [  # name, setup (after FINIT), body, K  (REV12s: K = 48; push / pop instructions measured in neutral pairs)
    ('FADD ST0,ST1', LD2, 'fadd st0,st1', 48), ('FSUB ST0,ST1', LD2, 'fsub st0,st1', 48),
    ('FMUL ST0,ST1', LD2, 'fmul st0,st1', 48), ('FDIV ST0,ST1', LD2, 'fdiv st0,st1', 48),
    ('FCOM ST1', LD2, 'fcom st1', 48), ('FXCH ST1', LD2, 'fxch st1', 48),
    ('FCHS', LD2, 'fchs', 48), ('FABS', LD2, 'fabs', 48), ('FINIT', LD2, 'finit', 48), ('FSTSW', LD2, 'fstsw', 48),
    ('FLD ST1+FSTP ST0', LD2, 'fld st1\n        fstp st0', 48), ('FLD1+FSTP ST0', LD2, 'fld1\n        fstp st0', 48),
    ('FLDZ+FSTP ST0', LD2, 'fldz\n        fstp st0', 48), ('FLD ST1+FSTP ST1', LD2, 'fld st1\n        fstp st1', 48),
    ('FLD ST1+FLD ST1+FCOPP', LD2, 'fld st1\n        fld st1\n        fcopp', 32),
    ('FLDM+FSPM (HL)', ' ld hl,VPI\n ld de,9000h', 'fldm (hl)\n        ex de,hl\n        fspm (hl)\n        ex de,hl', 32),
    ('FSTM (HL)', LD2 + '\n ld hl,9000h', 'fstm (hl)', 48), ('EX DE,HL x2', LD2, 'ex de,hl\n        ex de,hl', 48),
]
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
RESULT: dw 600Dh
        org 80h
MARK:   ret
        org 100h
start:
%s        call MARK
        call BLK
        jp DONE
VPI:    %s
VE:     %s
        org 200h
BLK:    finit
%s
%s
        ret
"""
def build(setup, body, k, warm):
    src = HDR % ('        call BLK\n' if warm else '', PI, E_, setup, '\n'.join(['        ' + body] * k))
    open('t.asm', 'w').write(src)
    r = subprocess.run([sys.executable, AS, 't.asm', 't.bin'], capture_output=True, text=True)
    if r.returncode or ' 0 errors' not in r.stdout + r.stderr: sys.exit(r.stdout + r.stderr)
    b = open('t.bin', 'rb').read(); b += b'\0' * (-len(b) % 4)
    open('t.hex', 'w').write('\n'.join('%08x' % int.from_bytes(b[i:i + 4], 'little') for i in range(0, len(b), 4)) + '\n')
    return len(b) // 4
def run(n):
    o = subprocess.run(['vvp', '-n', '/tmp/bench_ft.vvp', '+hex=fputime/t.hex', '+words=%d' % n, '+exp=600d'], capture_output=True, text=True, cwd='..').stdout
    l = [x for x in o.split('\n') if x.startswith('bench')][0]
    assert 'OK' in l, l
    return int(l.split('clocks=')[1].split()[0])
res = []
for name, setup, body, k in T:
    r = {}
    for warm in (1, 0):
        c0 = run(build(setup, body, 0, warm)); c1 = run(build(setup, body, k, warm))
        r[warm] = (c1 - c0) / k
    res.append((name, r[1], r[0])); print('%-14s warm %6.1f   cold %6.1f' % (name, r[1], r[0]), flush=True)
open('fputime2.txt', 'w').write(''.join('%s;%.1f;%.1f\n' % x for x in res))
# compile: cd .. && iverilog -g2012 -o /tmp/bench_ft.vvp tb_bench.v <SoC files> (see rt_core.sh, SOC)
