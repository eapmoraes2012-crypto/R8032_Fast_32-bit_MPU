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
print('harmonic H(200) =', float(BM.value(fpu_harmonic(200)[1])), '(%016X)' % fpu_harmonic(200)[1])
# REV16: two images: selftest_l* (all the tests) and selftest_sd_l* (SDONLY = 1: only the SD card tests, for the simulation)
for sdonly, pfx in ((1, 'selftest_sd'), (0, 'selftest')):
    with open('SELFTEST.INC', 'w') as f:   # (asmref.py looks for include files in upper case, as on MSX-DOS)
        f.write('; SELFTEST.INC - written by build_selftest.py (expected results of the self-tests)\n')
        for k, v in exp.items(): f.write('%-12s equ 0%Xh\n' % (k, v))
        f.write('%-12s equ %d\n' % ('SDONLY', sdonly))
    r = subprocess.run([sys.executable, os.path.join('..', 'msx', 'asm', 'asmref.py'), 'selftest.asm', pfx + '.bin'], capture_output=True, text=True)
    sys.stdout.write(r.stdout); sys.stderr.write(r.stderr)
    if r.returncode != 0 or not os.path.exists(pfx + '.bin'): sys.exit('assembly failed')
    img = open(pfx + '.bin', 'rb').read()
    if len(img) > 0x4000: sys.exit('image larger than 16 KB')
    n = len(img); img = img + bytes(0x4000 - len(img))
    for g in range(4):
        with open('%s_l%d.hex' % (pfx, g), 'w') as f:
            f.write('\n'.join('%02x' % img[i] for i in range(g, 0x4000, 4)) + '\n')
    print('%s: %d bytes' % (pfx, n))
print('expected %s' % {k: hex(v) for k, v in exp.items()})
