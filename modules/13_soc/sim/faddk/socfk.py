# socfk.py seed N : REV12u, FADDK / FSUBK on the full SoC (native mode) against bcd_model: N random cases, result of each stored with FSTM at B000h + 8*i
import sys, random, subprocess, os
import os as _os
_H = _os.path.dirname(_os.path.abspath(__file__)); _M = _os.path.normpath(_os.path.join(_H, '../../..'))
sys.path.insert(0, _os.path.join(_M, '08_fpu/bcd/ref')); import bcd_model as B
AS = _os.path.join(_M, '13_soc/msx/asm/asmref.py'); SIM = _os.path.join(_M, '13_soc/sim')
seed, N = int(sys.argv[1]), int(sys.argv[2]); R = random.Random(seed)
def num():
    E = R.choice([R.randrange(55, 75), R.randrange(1, 128)]); d = R.choice([R.randrange(10 ** 13, 10 ** 14), 10 ** 14 - 1, 10 ** 13, 5 * 10 ** 13])
    return B.pack(R.randrange(2), E, d) if R.random() > .05 else 0
HDR = open(_os.path.join(_H, 'hdr.asm')).read()
body, data, exp = [], [], []
for i in range(N):
    a, b = num(), num(); k = R.choice([0, 1, 2, R.randrange(16), R.randrange(16), R.randrange(256)]); sub = R.randrange(2)
    if R.random() < .4:     # b close to a x 10^k: cancellation / ties
        ka, sa, ea, da = B.unpack(a)
        if ka == 'num' and 1 <= ea + 64 + k <= 127: b = B.pack(sa ^ R.randrange(2), ea + 64 + k, max(10 ** 13, min(10 ** 14 - 1, da + R.randrange(-5, 6))))
    u = B.Unit(); u.cmd(0x25, 0, 0); u.cmd(0x18, 0, b); u.cmd(0x18, 0, a); u.cmd(0x0F if sub else 0x0E, 1, k)
    exp.append(u.st[u.top])
    data.append('        db ' + ','.join(str((x >> (8 * j)) & 255) for x in (a, b) for j in range(8)))
    body += ['finit', 'ld hl,%d' % (0x9000 + 16 * i + 8), 'fldm (hl)', 'ld hl,%d' % (0x9000 + 16 * i), 'fldm (hl)',
             'ld a,%d' % k, ('fsubk' if sub else 'faddk') + ' st0,st1', 'ld hl,%d' % (0xB000 + 8 * i), 'fstm (hl)']
src = HDR.replace('%BODY%', '\n'.join('        ' + l for l in body)).replace('%DATA%', '\n'.join(data))
d = '/tmp/faddk_soc/r%d' % seed; os.makedirs(d, exist_ok=True); open(d + '/t.asm', 'w').write(src)
r = subprocess.run([sys.executable, AS, d + '/t.asm', d + '/t.bin'], capture_output=True, text=True); assert ' 0 errors' in r.stdout + r.stderr, r.stdout + r.stderr
b = open(d + '/t.bin', 'rb').read(); b += b'\0' * (-len(b) % 4)
open(d + '/t.hex', 'w').write('\n'.join('%08x' % int.from_bytes(b[j:j + 4], 'little') for j in range(0, len(b), 4)) + '\n')
o = subprocess.run(['vvp', '-n', _os.path.join(_H, 'dump.vvp'), '+hex=' + d + '/t.hex', '+words=%d' % (len(b) // 4), '+exp=600d', '+nd=%d' % (2 * N)], capture_output=True, text=True, cwd=SIM).stdout
l = [x for x in o.split('\n') if x.startswith('bench')]; print(l[0] if l else o[-400:])
D = {}
for x in o.split('\n'):
    if x.startswith('D '): _, k_, v = x.split(); D[int(k_)] = int(v, 16)
bad = 0
for i in range(N):
    got = D[2 * i] | (D[2 * i + 1] << 32)
    if got != exp[i]: bad += 1; print('MISMATCH', i, '%016x %016x' % (got, exp[i]))
print('cases %d mismatches %d' % (N, bad))
