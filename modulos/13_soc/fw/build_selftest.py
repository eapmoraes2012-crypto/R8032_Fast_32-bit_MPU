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
# REV12r: FLN / FATN test: 8 x FLN then 8 x FATN on these values (FTRV.INC), HL = XOR of the 16-bit words of the 16 results
FLN_IN = [(0, 65, 2 * 10 ** 13), (0, 66, 10 ** 13), (0, 64, 5 * 10 ** 13), (0, 65, 10000001000000), (0, 70, 12345678900000),
          (0, 35, 10 ** 13), (0, 65, 3 * 10 ** 13), (0, 64, 10 ** 13)]                  # 2, 10, 0.5, 1.0000001, 123456.789, 1E-30, 3, 0.1
FATN_IN = [(0, 65, 10 ** 13), (0, 64, 5 * 10 ** 13), (0, 65, 2 * 10 ** 13), (0, 60, 10 ** 13), (0, 66, 10 ** 13), (0, 85, 10 ** 13),
           (1, 64, 99999000000000), (0, 65, 15 * 10 ** 12)]                              # 1, 0.5, 2, 1E-5, 10, 1E20, -0.99999, 1.5
def fpu_trans():
    u = BM.Unit(); acc = 0; res = []
    for i, v in enumerate(FLN_IN + FATN_IN):
        u.cmd(0x18, 0, BM.pack(*v)); u.cmd(0x38 if i < 8 else 0x3D, 0, 0); r0, _ = u.cmd(0x19, 0, 0); u.cmd(0x28, 0, 0)
        res.append(r0)
        for j in range(4): acc ^= (r0 >> (16 * j)) & 0xFFFF
    return acc, res
with open('FTRV.INC', 'w') as f:
    f.write('; FTRV.INC - written by build_selftest.py: inputs of the FLN / FATN test (MSX doubles)\n')
    for v in FLN_IN + FATN_IN: f.write('        db ' + ','.join('0%02Xh' % ((BM.pack(*v) >> (8 * j)) & 255) for j in range(8)) + '\n')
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
    'EXP_FTR':    fpu_trans()[0],
}
for i, (v, r) in enumerate(zip(FLN_IN + FATN_IN, fpu_trans()[1])): print('  %s(%s) = %s' % ('ln' if i < 8 else 'atan', float(BM.value(BM.pack(*v))), float(BM.value(r))))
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
