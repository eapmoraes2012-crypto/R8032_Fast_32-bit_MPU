#!/usr/bin/env python3
# build_selftest.py - builds the self-test firmware for r8032_selftest_top (Tang Nano 20K, no MSX):
#   1. computes the expected results and writes selftest_exp.inc;
#   2. assembles selftest.asm with the R8032 assembler (../msx/asm/asmref.py);
#   3. writes selftest.bin and the boot image selftest_l0..3.hex (4 lanes x 4096 bytes: byte i -> lane i % 4, line i / 4).
import os, sys, subprocess
here = os.path.dirname(os.path.abspath(__file__)); os.chdir(here)

def crc16(data):
    c = 0xFFFF
    for b in data:
        c ^= b << 8
        for _ in range(8): c = ((c << 1) ^ 0x1021) if c & 0x8000 else c << 1; c &= 0xFFFF
    return c
sys.path.insert(0, os.path.join(here, '..', '..', '08_fpu', 'bcd', 'ref'))
import bcd_model as BM
def fpu_harmonic(n):                    # T_FPU: the same operations as the firmware, on the model of the mini-FPU
    one = BM.pack(0, 65, 10 ** 13); k = s = 0
    for _ in range(n):
        k = BM.alu(0, one, k)[0]; s = BM.alu(0, BM.alu(3, one, k)[0], s)[0]
    w = [(s >> (16 * j)) & 0xFFFF for j in range(4)]
    return w[0] ^ w[1] ^ w[2] ^ w[3], s
a, b = 0x12345678, 0x9ABCDEF0
prod = a * b
divd = (0x00000123 << 32) | 0x456789AB
exp = {
    'EXP_CRC':    crc16([(i * 37 + 11) & 255 for i in range(1024)]),
    'EXP_BUB':    sum(k * k for k in range(1, 65)) & 0xFFFF,
    'EXP_MCP':    sum((i * 13 + 7) & 255 for i in range(2048)) & 0xFFFF,
    'EXP_MULT':   sum((c * 0xABC) & 0xFFFF for c in range(0x1234, 0x1334)) & 0xFFFF,
    'EXP_MUL_HI': prod >> 32, 'EXP_MUL_LO': prod & 0xFFFFFFFF,
    'EXP_DIV_Q':  divd // b,  'EXP_DIV_R':  divd % b,
    'EXP_FPU':    fpu_harmonic(200)[0],
}
# fpsd branch: test of the new FPU instructions (FADDK, FSUBK, FPSDL, FPSDV). Each case: FINIT, FLDM X, FLDM Y (ST0 = Y, ST1 = X),
# A = k, the instruction (stub 0..7 = faddk/fsubk/fpsdl/fpsdv st0,st0 / st0,st1); then ST0, ST1 and A are compared with the model.
# Entry (36 bytes): stub, class bit, k, X (8), Y (8), expected ST0 (8), ST1 (8), A (1). Result of the test = OR of the class bits that failed.
from decimal import Decimal, getcontext
getcontext().prec = 40
def msxd(t):
    x = Decimal(t)
    if x == 0: return 0
    sg = 1 if x < 0 else 0; x = abs(x); e = x.adjusted() + 1
    d = int((x.scaleb(14 - e)).to_integral_value())
    assert 10 ** 13 <= d < 10 ** 14, t
    return BM.pack(sg, e + 64, d)
FN_CASES = [   # (instruction, n, X = ST1, Y = ST0, k)
    ('faddk', 1, '2.25', '1.5', 0), ('faddk', 1, '3', '1', 1), ('faddk', 1, '7', '123.456', 3), ('faddk', 1, '1', '1', -2),
    ('faddk', 1, '5', '0.00001', 14), ('faddk', 1, '1', '0.99999999999999', 13), ('faddk', 0, '9', '0.3', 1), ('faddk', 1, '1', '-2.5', 1),
    ('faddk', 1, '3.1415926535898', '0', -3), ('faddk', 1, '9.9999999999999', '0', 100),
    ('fsubk', 1, '1', '1', 0), ('fsubk', 1, '1', '1', 1), ('fsubk', 1, '2', '5', -1), ('fsubk', 1, '1', '1.0000000000001', 0),
    ('fsubk', 1, '1', '100', 14), ('fsubk', 0, '7', '0.25', 2), ('fsubk', 1, '-4', '-1', 0), ('fsubk', 1, '6.6666666666667', '0', 5),
    ('fpsdl', 0, '1', '0.3', 0), ('fpsdl', 0, '1', '0.3', 1), ('fpsdl', 0, '1', '0.1', 0), ('fpsdl', 0, '1', '0.95', 2),
    ('fpsdl', 0, '1', '0.99999', 5), ('fpsdl', 0, '1', '0.5', 0), ('fpsdl', 0, '1', '1.5', 0), ('fpsdl', 1, '0.01', '0.123', 0),
    ('fpsdl', 0, '1', '0.7', 3),
    ('fpsdv', 1, '1', '1', 0), ('fpsdv', 1, '1', '0.5', 1), ('fpsdv', 1, '1', '0.5', 0), ('fpsdv', 1, '1.4142135623731', '0.123', 1),
    ('fpsdv', 1, '1', '0.0012345', 3), ('fpsdv', 1, '1', '-0.5', 0), ('fpsdv', 1, '2', '0.9999', 2), ('fpsdv', 1, '1', '0.01', -1),
]
FOPS = {'faddk': (0x0E, 0), 'fsubk': (0x0F, 2), 'fpsdl': (0x06, 4), 'fpsdv': (0x07, 6)}
def fn_cases():
    out = []
    for ins, n, xs, ys, k in FN_CASES:
        fop, stub = FOPS[ins]; x, y = msxd(xs), msxd(ys)
        u = BM.Unit(); u.cmd(0x25, 0, 0); u.cmd(0x18, 0, x); u.cmd(0x18, 0, y)
        r0, _ = u.cmd(fop, n, k & 255)
        a = (k & 255) if fop >= 0x0E else (r0 or 0) & 255
        s0, s1 = u.st[u.top], u.st[(u.top + 1) & 7]
        out.append((stub + n, 1 << (stub // 2), k & 255, x, y, s0, s1, a, ins, xs, ys, k))
    return out
with open('FNEW.INC', 'w') as f:
    f.write('; FNEW.INC - written by build_selftest.py: cases of the test of FADDK / FSUBK / FPSDL / FPSDV (expected values from bcd_model.py)\n')
    for c in fn_cases():
        b = [c[0], c[1], c[2]] + [(w >> (8 * j)) & 255 for w in c[3:7] for j in range(8)] + [c[7]]
        f.write('        db %s   ; %s n=%d X=%s Y=%s k=%d -> A=%d\n' % (','.join('%d' % v for v in b), c[8], c[0] & 1, c[9], c[10], c[11], c[7]))
    f.write('        db 0FFh\n')
print('new FPU instructions:', len(FN_CASES), 'cases, q of FPSDL/FPSDV:', [c[7] for c in fn_cases() if c[8].startswith('fpsd')])
print('harmonic H(200) =', float(BM.value(fpu_harmonic(200)[1])), '(%016X)' % fpu_harmonic(200)[1])
with open('SELFTEST.INC', 'w') as f:   # (asmref.py looks for include files in upper case, as on MSX-DOS)
    f.write('; SELFTEST.INC - written by build_selftest.py (expected results of the self-tests)\n')
    for k, v in exp.items(): f.write('%-12s equ 0%Xh\n' % (k, v))
r = subprocess.run([sys.executable, os.path.join('..', 'msx', 'asm', 'asmref.py'), 'selftest.asm', 'selftest.bin'], capture_output=True, text=True)
sys.stdout.write(r.stdout); sys.stderr.write(r.stderr)
if r.returncode != 0 or not os.path.exists('selftest.bin'): sys.exit('assembly failed')
img = open('selftest.bin', 'rb').read()
if len(img) > 0x4000: sys.exit('image larger than 16 KB')
img = img + bytes(0x4000 - len(img))
for g in range(4):
    with open('selftest_l%d.hex' % g, 'w') as f:
        f.write('\n'.join('%02x' % img[i] for i in range(g, 0x4000, 4)) + '\n')
print('selftest: %d bytes, expected %s' % (len(open('selftest.bin', 'rb').read()), {k: hex(v) for k, v in exp.items()}))
