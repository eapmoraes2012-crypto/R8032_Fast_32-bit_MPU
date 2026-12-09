#!/usr/bin/env python3
# make_gowin_pkg.py - builds a Gowin EDA package of one of the Tang Nano 20K tops from the sources:
#   <out>/src/r8032_<top>_all.v : all RTL listed in ../pnr/ys_<top>.ys in ONE file, with the build macros of the .ys (-D...) as `define
#                                 and the .mem/.hex paths made absolute (Gowin resolves $readmemh paths unreliably)
#   <out>/src/*.mem, *.hex      : ROM images (uop, decoder, governor) and the boot image (monitor or self-test), copied from ../pnr and ../fw
#   <out>/src/tangnano20k_<top>.cst, r8032_<top>.sdc, <out>/gowin_build.tcl (generated for the top), <out>/rodar_gowin.bat
# Usage: python3 make_gowin_pkg.py [--top=cart|selftest|sdtest] [--clk57] <out_dir> [<absolute path of out_dir/src as Gowin will see it,
#        e.g. C:/Users/me/Documents/R8032_gowin/src/>]
#   cart (default): the MSX cartridge (r8032_cart_top, V9968_Cartridge board), 42.95 MHz from clk14m (REV5: no DMA).
#   selftest: the self-test of the bare Tang Nano 20K (r8032_selftest_top: UART, LEDs, 43.2 MHz from the 27 MHz crystal).
#   sdtest: the SDRAM clock-phase sweep (r8032_sdtest_top, no CPU, 57.375 MHz).
#   --clk57: the 57.27 MHz cartridge (R8032_CLK57, CPT 16) or the 57.375 MHz self-test (R8032_ST57); --clk43: 42.95 / 43.2 MHz (CPT 12; default 35.80 / 36 MHz, CPT 10); --nofpu: core without the mini-FPU; --trans: mini-FPU with FLN / FATN (R8032_FPU_TRANS);
#   default (REV8): 28.64 MHz cartridge / 27 MHz self-test (CPT 8).
import os, re, shutil, sys

# ROMs whose width is not a multiple of 4 bits: Gowin EDA reports "Entry size .. does not match memory width" (EX2526) for their
# hex files and does not load them as iverilog does (the core then runs a wrong microcode). For Gowin they go as $readmemb files
# with exactly the memory width.
BIN_ROMS = [('uop.mem', 'uop_bin.mem', 107, '$readmemh(UOP_FILE, uopm)', '$readmemb(UOP_FILE, uopm)'),
            ('rom_ed_b.mem', 'rom_ed_b_bin.mem', 10, '$readmemh(ROM_B_FILE, rom_b, 0, 8191)', '$readmemb(ROM_B_FILE, rom_b)')]
BIN_LINES = {'rom_ed_b.mem': 8192}   # REV53c: Gowin gets only the 32 BSRAM pages (page 32 is logic, r8032_rom_b32)
def bin_roms(text, src_dir, out_dir, P):
    for hexf, binf, w, old, new in BIN_ROMS:
        assert old in text, old
        text = text.replace(old, new).replace('"%s%s"' % (P, hexf), '"%s%s"' % (P, binf))
        lines = [l.strip() for l in open(os.path.join(src_dir, hexf)) if l.strip() and not l.startswith('//')][:BIN_LINES.get(hexf)]
        with open(os.path.join(out_dir, binf), 'w', newline='\r\n') as f:
            for l in lines:
                v = int(l, 16); assert v < (1 << w), (hexf, l)
                f.write(format(v, '0%db' % w) + '\n')
    return text
HERE = os.path.dirname(os.path.abspath(__file__)); PNR = os.path.join(HERE, '..', 'pnr')
args = [a for a in sys.argv[1:] if not a.startswith('--')]; opts = [a for a in sys.argv[1:] if a.startswith('--')]
out = os.path.abspath(args[0]); src = os.path.join(out, 'src'); os.makedirs(src, exist_ok=True)
P = (args[1] if len(args) > 1 else src).replace('\\', '/').rstrip('/') + '/'   # REV12s: Verilog strings eat backslashes, so always '/'
if not P.endswith('/'): P += '/'
TOPS = {   # top: (module, frequency MHz for -global_freq, boot image prefix or None)
    'cart': ('r8032_cart_top', 35.80, 'monitor_l'), 'cart2': ('r8032_cart2_top', 35.80, 'monitor_l'), 'selftest': ('r8032_selftest_top', 36.0, 'selftest_l'), 'sdtest': ('r8032_sdtest_top', 57.375, None)}
top = ([o.split('=', 1)[1] for o in opts if o.startswith('--top=')] or ['cart'])[0]
if top not in TOPS: sys.exit('unknown --top: ' + top)
mod, freq, img = TOPS[top]
FW = os.path.join(HERE, '..', 'fw')
first = [l for l in open(os.path.join(PNR, 'ys_%s.ys' % top), encoding='utf-8').read().split('\n') if l.startswith('read_verilog')][0]
defs = re.findall(r'-D(\w+)', first)
if '--clk57' in opts and top in ('cart', 'cart2'): defs += ['R8032_CLK57']; freq = 57.27
if '--clk57' in opts and top == 'selftest': defs += ['R8032_ST57']; freq = 57.375
if '--clk28' in opts and top in ('cart', 'cart2'): defs += ['R8032_CLK28']; freq = 28.64
if '--clk28' in opts and top == 'selftest': defs += ['R8032_ST27']; freq = 27.0
if '--clk43' in opts and top in ('cart', 'cart2'): defs += ['R8032_CLK43']; freq = 42.95
if '--clk43' in opts and top == 'selftest': defs += ['R8032_ST43']; freq = 43.2
if '--nofpu' in opts: defs += ['R8032_NO_FPU']
if '--trans' in opts: defs += ['R8032_FPU_TRANS']                              # REV12s: compact mini-FPU with FLN / FATN (does not fit the self-test / cartridge)
if '--fpuf' in opts: defs += ['R8032_FPU_FAST']                                 # REV12o: fast (16-digit) mini-FPU; the compact one is the default (--fpuc accepted, no effect)
defs += [o.split('=', 1)[1] for o in opts if o.startswith('--def=')]          # extra macros: --def=R8032_NO_FUSE (repeatable)
defs = list(dict.fromkeys(defs))
files = [f for f in first.split() if f.endswith('.v')]
if 'R8032_FPU_TRANS' not in defs: files = [f for f in files if not f.endswith('fpu_bcd_trans.v')]   # REV12s: only with --trans
MEMS = ['gov_rom.mem', 'uop.mem', 'mainctrl.mem', 'rom_ed_a.mem', 'rom_ed_b.mem', 'amb_idx.mem', 'ctrl_b.mem']
o = ['// r8032_%s_all.v - GENERATED by modulos/13_soc/gowin/make_gowin_pkg.py: all RTL of the top %s in one file' % (top, mod),
     '// for Gowin EDA, with the build macros of ys_%s.ys and absolute paths for the .mem/.hex files. Regenerate from the sources; do not edit.' % top]
o += ['`define ' + d for d in defs] + ['']
for f in files:
    s = open(os.path.join(PNR, f), encoding='utf-8').read().replace('\r\n', '\n')
    for n in MEMS: s = s.replace('"%s"' % n, '"%s%s"' % (P, n))
    s = s.replace('INIT_PFX = "monitor_l"', 'INIT_PFX = "%smonitor_l"' % P).replace('INIT_PFX = "selftest_l"', 'INIT_PFX = "%sselftest_l"' % P)
    o += ['// ===================== %s =====================' % os.path.normpath(f).replace(os.sep, '/'), s]
text = '\n'.join(o)
open(os.path.join(src, 'r8032_%s_all.v' % top), 'w', newline='\r\n').write(bin_roms(text, PNR, src, P) if img else text)
if img:
    for n in MEMS: shutil.copy(os.path.join(PNR, n), src)
    for i in range(4): shutil.copy(os.path.join(PNR if img == 'monitor_l' else FW, '%s%d.hex' % (img, i)), src)
shutil.copy(os.path.join(PNR, 'tangnano20k_%s.cst' % top), src)
shutil.copy(os.path.join(HERE, 'r8032_%s.sdc' % top), src)
tcl = open(os.path.join(HERE, 'gowin_build.tcl'), encoding='utf-8').read()
for a, b in (('r8032_cart_all.v', 'r8032_%s_all.v' % top), ('tangnano20k_cart.cst', 'tangnano20k_%s.cst' % top), ('r8032_cart.sdc', 'r8032_%s.sdc' % top),
             ('-top_module r8032_cart_top', '-top_module ' + mod), ('-name r8032_cart ', '-name r8032_%s ' % top), ('-output_base_name r8032_cart', '-output_base_name r8032_' + top),
             ('-global_freq 28.64', '-global_freq %g' % freq), ('of the R8032 cartridge (r8032_cart_top)', 'of the R8032 top %s' % mod), ('pnr\\r8032_cart.fs', 'pnr\\r8032_%s.fs' % top)):
    assert a in tcl, a; tcl = tcl.replace(a, b)
# --popt=N / --ropt=N / --retime: Gowin place option, route option, synthesis retiming
xo = ''.join('set_option -place_option %s\n' % o.split('=', 1)[1] for o in opts if o.startswith('--popt='))
xo += ''.join('set_option -route_option %s\n' % o.split('=', 1)[1] for o in opts if o.startswith('--ropt='))
if '--retime' in opts: xo += 'set_option -retiming 1\n'
if xo: assert 'run all' in tcl; tcl = tcl.replace('run all', xo + 'run all', 1)
open(os.path.join(out, 'gowin_build.tcl'), 'w', newline='\r\n').write(tcl)
shutil.copy(os.path.join(HERE, 'rodar_gowin.bat'), out)
print('package', top, '(%s, %g MHz) in' % (mod, freq), out, '| macros:', ' '.join(defs) or '-', '| files:', len(files), '| ROM path:', P)
