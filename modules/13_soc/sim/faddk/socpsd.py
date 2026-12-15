# socpsd.py seed N : fpsd branch, FPSDL / FPSDV on the full SoC against bcd_model (A = q, ST0, ST1 stored per case at B000h + 24*i)
import os as _os
_H = _os.path.dirname(_os.path.abspath(__file__)); _M = _os.path.normpath(_os.path.join(_H, '../../..'))
import sys, random, subprocess
sys.path.insert(0, _os.path.join(_M, '08_fpu/bcd/ref')); import bcd_model as B
AS = _os.path.join(_M, '13_soc/msx/asm/asmref.py'); SIM = _os.path.join(_M, '13_soc/sim')
seed, N = int(sys.argv[1]), int(sys.argv[2]); R = random.Random(seed)
def d14(): return R.choice([R.randrange(10 ** 13, 10 ** 14), 10 ** 14 - 1, 10 ** 13])
HDR = open(_os.path.join(_H, 'hdr.asm')).read()
body, data, exp = [], [], []
for i in range(N):
    v = R.randrange(2); k = R.choice([0, 1, 2, 3, R.randrange(8), R.randrange(-2, 1) & 255])
    if v == 0: y = B.pack(0, R.choice([64, 64, 63]), d14()); x = y
    else: x = B.pack(0, R.choice([65, 64]), d14()); y = B.pack(0, R.choice([64, 63, 61]), d14())
    u = B.Unit(); u.cmd(0x25, 0, 0); u.cmd(0x18, 0, x); u.cmd(0x18, 0, y); q, _ = u.cmd(0x07 if v else 0x06, v, k)
    exp.append((u.st[u.top], u.st[(u.top + 1) & 7], q))
    data.append('        db ' + ','.join(str((w >> (8 * j)) & 255) for w in (y, x) for j in range(8)))
    o = 0xB000 + 24 * i
    body += ['finit', 'ld hl,%d' % (0x9000 + 16 * i + 8), 'fldm (hl)', 'ld hl,%d' % (0x9000 + 16 * i), 'fldm (hl)', 'ld a,%d' % k,
             ('fpsdv st0,st1' if v else 'fpsdl st0,st0'), 'ld (%d),a' % (o + 16), 'ld hl,%d' % o, 'fstm (hl)', 'fld st1', 'ld hl,%d' % (o + 8), 'fstm (hl)']
src = HDR.replace('%BODY%', '\n'.join('        ' + l for l in body)).replace('%DATA%', '\n'.join(data))
d = '/tmp/faddk_soc/p%d' % seed; os.makedirs(d, exist_ok=True) if False else _os.makedirs(d, exist_ok=True); open(d + '/t.asm', 'w').write(src)
r = subprocess.run([sys.executable, AS, d + '/t.asm', d + '/t.bin'], capture_output=True, text=True); assert ' 0 errors' in r.stdout + r.stderr, r.stdout + r.stderr
b = open(d + '/t.bin', 'rb').read(); b += b'\0' * (-len(b) % 4)
open(d + '/t.hex', 'w').write('\n'.join('%08x' % int.from_bytes(b[j:j + 4], 'little') for j in range(0, len(b), 4)) + '\n')
o = subprocess.run(['vvp', '-n', _os.path.join(_H, 'dump.vvp'), '+hex=' + d + '/t.hex', '+words=%d' % (len(b) // 4), '+exp=600d', '+nd=%d' % (6 * N)], capture_output=True, text=True, cwd=SIM).stdout
l = [x for x in o.split('\n') if x.startswith('bench')]; print(l[0] if l else o[-400:])
D = {}
for x in o.split('\n'):
    if x.startswith('D '): _, k_, v_ = x.split(); D[int(k_)] = int(v_, 16)
bad = 0
for i in range(N):
    w = [D[6 * i + j] for j in range(6)]
    got = (w[0] | w[1] << 32, w[2] | w[3] << 32, w[4] & 255)
    if got != exp[i]: bad += 1; print('MISMATCH', i, got, exp[i])
print('cases %d mismatches %d' % (N, bad))
