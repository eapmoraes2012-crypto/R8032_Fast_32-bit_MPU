# crosstest.py - assembles test sources with R8032AS.COM (Z80 code, run in the msxsim MSX-DOS model) and with the
# host reference asmref.py, and compares the BIN files and the error lists line by line.
# Usage: python3 crosstest.py <msxsim> <R8032AS.COM> <work dir>
import sys, os, subprocess, shutil, itertools, re
from isacore import COMPILED, CANDS, C_KW, C_IND, C_R8, C_XH, C_SS, C_QQ, C_XY, C_RR, C_INDRR, C_U4, C_CC, C_IMM, C_MEM, C_REL, C_IDX8, C_IDXQ, C_BIT, C_ST, C_RST, C_VAL, C_IDXRX, C_IDXRY, C_IDXPC, C_IDXSX2, C_IDXSY2, C_IDXSX4, C_IDXSY4, C_IDXSP, C_IDXRS, C_IDXRP, C_IDXRS4, C_IDXRP4, C_IDXDX, C_IDXDY, KWNUM
from asmref import Asm
SIM, COM, W = sys.argv[1], sys.argv[2], sys.argv[3]
HERE = os.path.dirname(os.path.abspath(__file__))
os.makedirs(W, exist_ok=True); shutil.copy(COM, os.path.join(W, 'R8032AS.COM'))
NAME = {v: k for k, v in KWNUM.items()}
RRN = {0: ['AX', 'LAX'], 1: ['BC', 'LBC'], 2: ['DE', 'LDE'], 3: ['HL', 'LHL'], 4: ["AX'"], 5: ["BC'"], 6: ["DE'"], 7: ["HL'"]}   # REV15: 16 registers
RRN.update({8 + i: ['R%d' % i, 'N%d' % i] for i in range(8)})
BANKN = {1: {0: 'N0', 2: 'N1', 4: 'N2', 7: 'N3'}, 2: {0: 'N4', 2: 'N5', 4: 'N6', 7: 'N7'}, 3: {0: "BC'", 2: "DE'", 4: "HL'", 7: "AX'"}}
R8N = 'B C D E H L ? A'.split()

def ext_lines():
    out = []
    for f in COMPILED:
        if f.id is None: continue
        def vals(c, a, bank=0):
            if c == C_KW: return [NAME[a]]
            if c == C_IND: return ['(%s)' % NAME[a]]
            if c == C_R8: return [R8N[i] for i in range(8) if a >> i & 1]
            if c in (C_RR, C_INDRR):
                v = []
                for code in range(16):
                    if not a >> code & 1: continue
                    if bank and code not in (3, 5): v.append(BANKN[bank][code])
                    elif not bank: v += RRN[code][:2]
                    else: v.append(RRN[code][0])
                return ['(%s)' % x for x in v] if c == C_INDRR else v
            if c == C_U4: return ['(BC)', '(DE)', '(HL)', '(AX)']
            if c == C_CC: return [x for i, x in enumerate('NZ Z NC C PO PE P M'.split()) if a >> i & 1]
            if c == C_ST: return ['ST%d' % i for i in range(8)]
            if c == C_IMM: return {1: ['12h', '-5'], 2: ['1234h', '-2'], 4: ['12345678h', '-100000h', 'start']}[a]
            if c == C_MEM: return {4: ['(12345678h)', '(start+8)']}[a]
            if c == C_REL: return ['start', '$+300h', '$-100h']
            if c == C_IDXQ: return ['(IX+1234h)', '(IY-2)', '(IX)', '(IY+7FFFh)']
            if c in (C_IDXRX, C_IDXRY):                                   # REV13
                x = 'IX' if c == C_IDXRX else 'IY'
                return ['(%s+%s)' % (x, n) for code in range(16) if a >> code & 1 for n in RRN[code][:2]] + ['(%s + hl)' % x.lower()]
            if c in (C_IDXSX2, C_IDXSY2, C_IDXSX4, C_IDXSY4):              # REV14: scaled index
                x = 'IX' if c in (C_IDXSX2, C_IDXSX4) else 'IY'; k = 2 if c in (C_IDXSX2, C_IDXSY2) else 4
                return ['(%s+%s*%d)' % (x, n, k) for code in range(16) if a >> code & 1 for n in RRN[code][:1]] + ['(%s+bc*%d)' % (x.lower(), k)]
            if c == C_IDXPC: return ['(PC+1234h)', '(PC-2)', '(PC)', '(pc+7FFFh)', '(PC+start)']
            if c in (C_IDXDX, C_IDXDY):                                   # REV15
                x = 'IX' if c == C_IDXDX else 'IY'
                return ['(%s+1234h)' % x, '(%s-2)' % x, '(%s)' % x, '(%s+7FFFh)' % x.lower()]
            if c == C_IDXSP: return ['(SP+1234h)', '(SP-2)', '(SP)', '(sp+7FFFh)', '(SP+start)']   # REV14f
            if c in (C_IDXRS, C_IDXRP):
                x = 'SP' if c == C_IDXRS else 'PC'
                return ['(%s+%s)' % (x, n) for code in range(16) if a >> code & 1 for n in RRN[code][:2]] + ['(%s + hl)' % x.lower()]
            if c in (C_IDXRS4, C_IDXRP4):
                x = 'SP' if c == C_IDXRS4 else 'PC'
                return ['(%s+%s*4)' % (x, n) for code in range(16) if a >> code & 1 for n in RRN[code][:1]] + ['(%s+bc*4)' % x.lower()]
            if c == C_BIT: return [str(i) for i in range(a + 1)]
            if c == C_VAL: return [str(a)]
            raise KeyError(c)
        banks = [0] + ([1, 2, 3] if f.bank and any(p[0] in (C_RR, C_INDRR) for p in f.pats) else [])
        for b in banks:
            vs = [vals(c, a, b) for c, a in f.pats]
            combos = list(itertools.product(*vs))
            if b:   # banked forms need at least one banked register
                combos = [c for c in combos if any(x.strip('()') in BANKN[b].values() for x in c)]
            for cmb in combos[:400]:
                out.append('        %s %s' % (f.mn, ','.join(cmb)))
    return out

def run(name, src, files={}):
    d = os.path.join(W, name); os.makedirs(d, exist_ok=True)
    shutil.copy(COM, os.path.join(d, 'R8032AS.COM'))
    open(os.path.join(d, 'TEST.ASM'), 'w').write(src)
    for fn, t in files.items(): open(os.path.join(d, fn), 'w').write(t)
    for fn in ('TEST.BIN',):
        if os.path.exists(os.path.join(d, fn)): os.remove(os.path.join(d, fn))
    r = subprocess.run([SIM, 'R8032AS.COM', 'TEST', '/L'], cwd=d, capture_output=True, text=True)
    zerr = [l.strip() for l in r.stdout.splitlines() if re.match(r'^[A-Z0-9_]+\.[A-Z]*\(\d+\): ', l.strip())]
    zbin = open(os.path.join(d, 'TEST.BIN'), 'rb').read() if os.path.exists(os.path.join(d, 'TEST.BIN')) else b''
    a = Asm(os.path.join(d, 'TEST.ASM')); pbin = bytes(a.run())
    perr = [e.replace('test.asm', 'TEST.ASM').upper().replace('TEST.ASM', 'TEST.ASM') for e in a.errors]
    perr = [re.sub(r'^([^(]*)\((\d+)\): (.*)$', lambda m: '%s(%s): %s' % (m.group(1).upper(), m.group(2), m.group(3).lower()), e) for e in a.errors]
    zerr2 = [re.sub(r'^([^(]*)\((\d+)\): (.*)$', lambda m: '%s(%s): %s' % (m.group(1), m.group(2), m.group(3).lower()), e) for e in zerr]
    ok = (zbin == pbin) and (zerr2 == perr)
    t = re.search(r'([\d.]+) s at 3.58', r.stderr)
    print('%-12s %-4s lines %5d  bytes %6d  errors %3d  MSX time %s s' % (name, 'OK' if ok else 'FAIL', src.count('\n'), len(pbin), len(perr), t.group(1) if t else '?'))
    if not ok:
        if zbin != pbin:
            n = next((i for i in range(min(len(zbin), len(pbin))) if zbin[i] != pbin[i]), min(len(zbin), len(pbin)))
            print('   BIN differs at offset %d (Z80 %d bytes, ref %d bytes)' % (n, len(zbin), len(pbin)))
            print('   Z80:', zbin[n:n + 16].hex(' ')); print('   ref:', pbin[n:n + 16].hex(' '))
        for x, y in itertools.zip_longest(zerr2, perr):
            if x != y: print('   err Z80: %s\n       ref: %s' % (x, y))
        print(r.stdout[-1500:])
    return ok

if __name__ == '__main__':
    allok = True
    z80 = open(os.path.join(HERE, 'z80_all.asm')).read()
    allok &= run('z80', z80)
    allok &= run('ext', '        org 4000h\nstart:\n' + '\n'.join(ext_lines()) + '\n')
    for fn in sorted(os.listdir(os.path.join(HERE, 'tests'))):
        if fn.endswith('.asm'):
            inc = {}
            for g in os.listdir(os.path.join(HERE, 'tests')):
                if g.endswith('.inc'): inc[g.upper()] = open(os.path.join(HERE, 'tests', g)).read()
            allok &= run(fn[:-4], open(os.path.join(HERE, 'tests', fn)).read(), inc)
    print('ALL TESTS PASSED' if allok else 'SOME TESTS FAILED')
    sys.exit(0 if allok else 1)
