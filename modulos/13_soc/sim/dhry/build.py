#!/usr/bin/env python3
# build.py [runs] - Dhrystone 2.1 for the R8032 SoC testbench (../tb_bench.v): SDCC 4.2 (-mz80), three images that differ only in the
# mode the startup code selects: dn.hex (native), dz.hex (Z80 mode, governed: Z80 timing), dr.hex (R800 mode, governed).
# The testbench counts clocks from mark_start (80h) to the end (40h); RESULT (50h) = 600Dh when the final values are right.
import os, subprocess, sys
HERE = os.path.dirname(os.path.abspath(__file__)); os.chdir(HERE)
RUNS = {'n': 200, 'r': 50, 'z': 10}            # values used for the results in LEIA-ME.md
for a in sys.argv[1:]: RUNS[a[0]] = int(a[2:])          # e.g. python3 build.py n=50 z=5
MODE = {
 'n': "\tld a,#0xA5\n\tout (0x3D),a\n\tld a,#1\n\tout (0x3E),a\n",
 'z': "\tld a,#6\n\tout (0xE4),a\n\tld a,#0x20\n\tout (0xE5),a\n\tld a,#0xA5\n\tout (0x3D),a\n\txor a\n\tout (0x3E),a\nmw:\tin a,(0x3E)\n\tand #8\n\tjr nz,mw\n",
 'r': "\tld a,#6\n\tout (0xE4),a\n\txor a\n\tout (0xE5),a\n\tld a,#0xA5\n\tout (0x3D),a\n\txor a\n\tout (0x3E),a\nmw:\tin a,(0x3E)\n\tand #8\n\tjr nz,mw\n",
}
CRT0 = """\t.module crt0
\t.globl _main\n\t.globl l__DATA
\t.area _HEADER (ABS)
\t.org 0
\txor a
\tout (0xFC),a
\tinc a
\tout (0xFD),a
\tinc a
\tout (0xFE),a
\tinc a
\tout (0xFF),a
\tld a,#0xFF
\tout (0xA8),a
\tjp setup
\t.org 0x40
done:\tjr done
\t.org 0x50
_result::\t.dw 0
\t.org 0x80
_mark_start::\tret
\t.org 0x90
setup:\tld sp,#0xF000
%s\tld hl,#0x8000
\tld de,#0x8001
\tld bc,#l__DATA-1          ; zero only _DATA (BSS-like statics; 24 KB clear was too slow in simulation)
\tld (hl),#0
\tldir                      ; after the mode switch (in Z80 mode it is 10x slower)
\tcall gsinit
\tcall _main
\tjp done
\t.area _HOME
\t.area _CODE
\t.area _INITIALIZER
\t.area _GSINIT
\t.area _GSFINAL
\t.area _DATA
\t.area _INITIALIZED
\t.area _BSEG
\t.area _BSS
\t.area _HEAP
\t.area _GSINIT
gsinit::
\tld bc,#l__INITIALIZER
\tld a,b
\tor a,c
\tjr z,gs_end
\tld de,#s__INITIALIZED
\tld hl,#s__INITIALIZER
\tldir
gs_end:
\t.area _GSFINAL
\tret
"""
os.makedirs('out', exist_ok=True)
def run(c):
    r = subprocess.run(c, capture_output=True, text=True)
    if r.returncode: print(' '.join(c)); print(r.stdout, r.stderr); sys.exit(1)
    return r.stdout + r.stderr
for m in 'nzr':
    d = 'out/' + m
    os.makedirs(d, exist_ok=True)
    open(d + '/crt0.s', 'w').write(CRT0 % MODE[m])
    run(['sdasz80', '-plosgff', d + '/crt0.rel', d + '/crt0.s'])
    for f in ('dhry_1', 'dhry_2'):
        run(['sdcc', '-mz80', '-c', '--opt-code-speed', '-DTIME', '-DNRUNS=%d' % RUNS[m], '-o', d + '/' + f + '.rel', f + '.c'])
    run(['sdcc', '-mz80', '--no-std-crt0', '--code-loc', '0x0200', '--data-loc', '0x8000', '-o', d + '/dhry.ihx',
         d + '/crt0.rel', d + '/dhry_1.rel', d + '/dhry_2.rel'])
    run(['makebin', '-s', '32768', d + '/dhry.ihx', d + '/dhry.bin'])
    b = open(d + '/dhry.bin', 'rb').read()
    mp = {l.split()[1]: int(l.split()[0], 16) for l in open(d + '/dhry.map') if len(l.split()) == 2 and l.split()[1].startswith(('s__', 'l__'))}
    end = max(mp['s__GSFINAL'] + mp['l__GSFINAL'], mp['s__INITIALIZER'] + mp['l__INITIALIZER']); end = (end + 3) // 4 * 4   # makebin pads with FFh
    assert mp['s__DATA'] >= 0x8000
    open('d%s.hex' % m, 'w').write('\n'.join('%08x' % int.from_bytes(b[i:i + 4], 'little') for i in range(0, end, 4)) + '\n')
    print('d%s.hex: %d bytes (%d words: +words=%d), %d runs' % (m, end, end // 4, end // 4, RUNS[m]))
