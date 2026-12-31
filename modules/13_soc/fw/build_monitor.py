#!/usr/bin/env python3
# build_monitor.py - assembles monitor.asm (zasm_mon.py) and generates monitor_l0..3.hex (4 lanes, 4096 lines) + monitor.bin + monitor.lst (label map)
import os, sys
os.environ['ZASM_ORG0'] = '1'
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import zasm_mon
def crc_tab():
    t = []
    for i in range(256):
        c = i << 8
        for _ in range(8): c = ((c << 1) ^ 0x1021) & 0xFFFF if c & 0x8000 else (c << 1) & 0xFFFF
        t.append(c)
    return t
T = crc_tab()
src = open('monitor.asm', encoding='latin-1').read()
# REV16: ".r <instruction>" lines are R8032 instructions assembled by the R8032AS host reference (asmref.py), with the equ names substituted
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'msx', 'asm'))
import re, tempfile, asmref
EQU = {m.group(1).upper(): m.group(2) for m in re.finditer(r'^(\w+)\s+equ\s+(\S+)', src, re.M | re.I)}
def r32(m):
    ins = m.group(1).split(';')[0].strip()
    ins2 = re.sub(r"\b(\w+)\b(?!')", lambda w: EQU.get(w.group(1).upper(), w.group(1)), ins)
    with tempfile.NamedTemporaryFile('w', suffix='.asm', delete=False) as f: f.write('        ' + ins2 + '\n'); p = f.name
    a = asmref.Asm(p); b = a.run(); os.unlink(p)
    if a.errors or not b: raise SystemExit('.r %s: %s' % (ins, a.errors))
    return '        db ' + ','.join('0%02Xh' % x for x in b) + '   ; ' + ins
src = re.sub(r'^\.r\s+(.*)$', r32, src, flags=re.M)
lo = '\n'.join('        db ' + ','.join('0%02Xh' % (T[i + j] & 255) for j in range(16)) for i in range(0, 256, 16))
hi = '\n'.join('        db ' + ','.join('0%02Xh' % (T[i + j] >> 8) for j in range(16)) for i in range(0, 256, 16))
src = src.replace(';@CRCTAB@', lo + '\n        org THI\n' + hi)
a = zasm_mon.Asm(src); b = a.assemble()
code_end = a.sym['codeend']
assert code_end < 0x800, 'code overruns the CRC table'
assert a.sym['sdend'] <= 0x1000, 'SD code overruns the service data (1000h)'
img = bytearray(16384); img[:len(b)] = b
open('monitor.bin', 'wb').write(img)
for g in range(4):
    with open('monitor_l%d.hex' % g, 'w') as f:
        for k in range(4096): f.write('%02X\n' % img[4 * k + g])
with open('monitor.lst', 'w') as f:
    for k, v in sorted(a.sym.items(), key=lambda x: x[1]): f.write('%04X %s\n' % (v, k))
print('monitor: code up to %04X (%d bytes), CRC tables at 0800h/0900h, SD code 0A00h-%04X, image 16384 bytes' % (code_end, code_end, a.sym['sdend'] - 1))
