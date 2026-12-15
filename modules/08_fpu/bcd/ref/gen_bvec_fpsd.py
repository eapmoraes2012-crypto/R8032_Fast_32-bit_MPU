# gen_bvec_fpsd.py seed n > vec.txt : FPSDL / FPSDV (fpsd branch) for tb_bcd.v: FINIT, FLDM x, FLDM y, FPSD ST0,STn (n = 0 or 1), k = din[7:0]
import sys, random, os
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import bcd_model as B
seed, N = int(sys.argv[1]), int(sys.argv[2]); R = random.Random(seed)
def d14(): return R.choice([R.randrange(10 ** 13, 10 ** 14), 10 ** 14 - 1, 10 ** 13, R.randrange(1, 10) * 10 ** 13])
u = B.Unit(); out = []
def emit(fop, n, din):
    r0, r1 = u.cmd(fop, n, din, 0)
    st = ' '.join('%020x' % u.st[k] for k in range(8))
    out.append('%02x %x %016x %04x %d %016x %d %04x %04x %02x %s' % (fop, n, din & B.M64, 0, r0 is not None, (r0 or 0) & B.M64, r1 is not None, (r1 or 0), u.sw(), u.empties(), st))
for i in range(N):
    op = R.choice([6, 7]); k = R.choice([0, 1, 2, 3, R.randrange(8), R.randrange(15), R.randrange(-2, 1) & 255, R.randrange(256)])
    if op == 6:
        y = B.pack(0, R.choice([64, 64, 64, 63, 62, 65, R.randrange(1, 128)]), d14()) if R.random() > .03 else R.choice([0, B.pack(1, 64, d14())])
        x = y if R.random() < .7 else B.pack(R.randrange(2), R.choice([64, 63, R.randrange(1, 128)]), d14())
        n = 0 if x == y and R.random() < .8 else 1
    else:
        x = B.pack(0, R.choice([65, 65, 64, R.randrange(60, 70)]), d14())
        y = B.pack(0, R.choice([64, 64, 63, 60, R.randrange(55, 66)]), d14()) if R.random() > .05 else R.choice([0, B.pack(1, 64, d14())])
        n = 1
    if R.random() < .02: x = R.getrandbits(64)                    # garbage (indefinite) operand
    emit(0x25, 0, 0); emit(0x18, 0, x); emit(0x18, 0, y)
    if R.random() < .02: emit(0x28, 0, 0)                          # pop: empty operand
    emit(op, n, k)
print('\n'.join(out))
