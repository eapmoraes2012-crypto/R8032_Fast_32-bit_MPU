#!/usr/bin/env python3
# build_sdfs.py - builds the R8032 SD service (REV16): FatFs R0.16 + diskio_spi.c + svc.c + crt0.s with SDCC (-mz80) -> SDFS.BIN
# Code at 4000h-FFFFh (mapper segments F9h-FBh = physical 3E4000h-3EFFFFh), data in page 0 at 1000h (zeroed by crt0 on the first call),
# stack below 2100h (set by the monitor). SDFS.BIN = the bytes 4000h..end of code (multiple of 4); it is loaded at physical 3E4000h.
import os, subprocess, sys, re
D = os.path.dirname(os.path.abspath(__file__)); B = os.path.join(D, 'build'); os.makedirs(B, exist_ok=True)
CODE, DATA, DATA_END = 0x4040, 0x1000, 0x1C00          # 1C00h-20FFh: at least 1.25 KB of stack
def run(*a): subprocess.run(a, cwd=B, check=True)
for src in ('fatfs/ff.c', 'fatfs/ffunicode.c', 'diskio_spi.c', 'svc.c'):
    run('sdcc', '-mz80', '--opt-code-size', '-c', os.path.join(D, src), '-o', os.path.splitext(os.path.basename(src))[0] + '.rel')
run('sdasz80', '-o', 'crt0.rel', os.path.join(D, 'crt0.s'))
run('sdcc', '-mz80', '--no-std-crt0', '--code-loc', hex(CODE), '--data-loc', hex(DATA),
    'crt0.rel', 'ff.rel', 'ffunicode.rel', 'diskio_spi.rel', 'svc.rel', '-o', 'sdfs.ihx')
sym = {m.group(2): int(m.group(1), 16) for m in re.finditer(r'^\s+([0-9A-F]{8})\s+(\S+)', open(os.path.join(B, 'sdfs.map')).read(), re.M)}
end = sym['s__GSFINAL'] + sym.get('l__GSFINAL', 0)
dend = sym['s__DATA'] + sym['l__DATA']
assert end <= 0x10000, 'code beyond FFFFh'
assert dend <= DATA_END, 'data beyond %04Xh' % DATA_END
mem = bytearray(0x10000)
for ln in open(os.path.join(B, 'sdfs.ihx')):
    n, a, t = int(ln[1:3], 16), int(ln[3:7], 16), int(ln[7:9], 16)
    if t == 0: mem[a:a + n] = bytes.fromhex(ln[9:9 + 2 * n])
img = bytes(mem[0x4000:(end + 3) & ~3])
assert img[3:7] == b'SDFS'
open(os.path.join(D, 'SDFS.BIN'), 'wb').write(img)
print('SDFS.BIN: %d bytes (code 4000h-%04Xh, %d bytes free), data %04Xh-%04Xh, stack %04Xh-20FFh'
      % (len(img), end - 1, 0x10000 - end, DATA, dend - 1, dend))
