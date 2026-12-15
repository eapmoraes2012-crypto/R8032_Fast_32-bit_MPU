# gen_bvec.py seed n > vec.txt : random command sequences for the mini-FPU testbench (sim/tb_bcd.v), expected values from bcd_model.py
import sys, random, os
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import bcd_model as B
seed, N = int(sys.argv[1]), int(sys.argv[2]); R = random.Random(seed)
def rdig():
    k = R.randrange(10)
    if k == 0: return 10 ** 13                                  # 0.1
    if k == 1: return 10 ** 14 - 1                              # 0.999...
    if k == 2: return int(str(R.randrange(1, 10)) + '9' * 13)
    if k == 3: return int(str(R.randrange(1, 10)) + '0' * 12 + str(R.randrange(10)))
    if k == 4: return R.randrange(1, 100) * 10 ** 12
    return R.randrange(10 ** 13, 10 ** 14)
def rnum():
    k = R.randrange(40)
    if k == 0: return 0
    if k == 1 and R.random() < .05: return R.getrandbits(64)                         # garbage (often invalid digits)
    if k == 2: return B.pack(R.randrange(2), R.randrange(1, 128), R.randrange(0, 10 ** 13))   # unnormalized
    if k < 6: E = R.choice([1, 2, 3, 126, 127, 125])
    else: E = R.randrange(55, 75)
    return B.pack(R.randrange(2), E, rdig())
def near(v):                                                    # a value close to v (cancellation)
    k, s, e, d = B.unpack(v)
    if k != 'num': return rnum()
    d2 = d + R.randrange(-3, 4) * R.choice([1, 10, 1000])
    if d2 < 10 ** 13 or d2 >= 10 ** 14: d2 = d
    E = e + 64 + R.choice([0, 0, 0, -1, 1])
    if E < 1 or E > 127: E = e + 64
    return B.pack(R.choice([s, s ^ 1]), E, d2)
u = B.Unit(); out = []
ARITH = [0x00, 0x01, 0x02, 0x03]
last = 0
for i in range(N):
    depth = 8 - sum(u.emp)
    r = R.randrange(100)
    din = dhi = 0; n = R.randrange(8)
    stv = u.st[u.top] if not u.emp[u.top] else 0
    if stv == B.INDEF and R.random() < .9: r = 200
    if r == 200: fop = 0x28
    elif r < 25 or depth < 2:
        fop = 0x18; din = rnum() if R.random() < .7 else near(last)
        if depth >= 7 and R.random() < .8: fop = 0x22                    # FSTP: keep room
    elif r < 50: fop = R.choice(ARITH); n = R.choice([1, 1, 1, R.randrange(8)])
    elif r < 60:                                                         # FADDK / FSUBK: k = din[7:0] (register A), upper bits ignored
        fop = R.choice([0x0E, 0x0F]); n = R.choice([0, 1, 1, R.randrange(8)])
        din = (R.getrandbits(56) << 8) | R.choice([0, 1, 2, 255, 254, R.randrange(16), 256 - R.randrange(16), R.randrange(256)])
    elif r < 66: fop = R.choice([0x05, 0x15]); n = R.choice([1, R.randrange(8)])
    elif r < 74: fop = R.choice([0x19, 0x19, 0x22, 0x28])
    elif r < 86: fop = R.choice([0x20, 0x21, 0x22, 0x23, 0x24, 0x28, 0x29, 0x2A, 0x2B, 0x19])
    elif r < 90: fop = 0x30
    elif r < 92: fop = 0x31
    elif r < 93: fop = 0x25
    elif r < 95:
        fop = 0x32; din = (R.getrandbits(8) << 16) | (R.getrandbits(16) & 0x7F7F)
    elif r < 97: fop = 0x33; din = rnum() if R.random() < .5 else B.pack(R.randrange(2), R.randrange(1, 128), rdig())
    else: fop = 0x20
    if fop == 0x18: last = din
    r0, r1 = u.cmd(fop, n, din, dhi)
    st = ' '.join('%020x' % u.st[k] for k in range(8))
    out.append('%02x %x %016x %04x %d %016x %d %04x %04x %02x %s' % (fop, n, din & B.M64, dhi, r0 is not None, (r0 or 0) & B.M64, r1 is not None, (r1 or 0), u.sw(), u.empties(), st))
print('\n'.join(out))
