# gen_bvec_trans.py seed n > vec.txt : FLN / FATN stress for the compact unit (REV12r): FLDM of a chosen value, then FLN or FATN, then pop
# (values across the whole range, near 1, near the scale limits, x = 10^n, tiny / huge, negative, zero, unnormalized, invalid digits)
import sys, random, os
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import bcd_model as B
seed, N = int(sys.argv[1]), int(sys.argv[2]); R = random.Random(seed)
def val():
    k = R.randrange(20)
    s = R.randrange(2) if R.random() < .3 else 0
    if k == 0: return 0
    if k == 1: return B.pack(s, R.randrange(1, 128), 10 ** 13)                                          # 10^n
    if k == 2:                                                                                         # 1 +- small
        j = R.randrange(1, 14)
        return B.pack(s, 65, 10 ** 13 + R.randrange(1, 10 ** (14 - j))) if R.random() < .5 else B.pack(s, 64, 10 ** 14 - R.randrange(1, 10 ** (14 - j)))
    if k == 3: return B.pack(s, R.choice([1, 2, 127, 126, 56, 57, 78, 79, 50, 49]), R.randrange(10 ** 13, 10 ** 14))
    if k == 4: return B.pack(s, R.randrange(1, 128), R.randrange(1, 10 ** 13))                           # unnormalized
    if k == 5 and R.random() < .3: return R.getrandbits(64)
    if k == 6: return B.pack(s, R.choice([64, 65]), R.choice([2 * 10 ** 13, 2 * 10 ** 13 - 1, 5 * 10 ** 13, 5 * 10 ** 13 - 1, 9 * 10 ** 13, 10 ** 14 - 1]))
    return B.pack(s, R.randrange(50, 80) if R.random() < .7 else R.randrange(1, 128), R.randrange(10 ** 13, 10 ** 14))
u = B.Unit(); out = []
def emit(fop, n=0, din=0):
    r0, r1 = u.cmd(fop, n, din, 0)
    st = ' '.join('%020x' % u.st[k] for k in range(8))
    out.append('%02x %x %016x %04x %d %016x %d %04x %04x %02x %s' % (fop, n, din & B.M64, 0, r0 is not None, (r0 or 0) & B.M64, r1 is not None, (r1 or 0), u.sw(), u.empties(), st))
for i in range(N):
    if R.random() < .02: emit(0x25)                       # FINIT (clears the sticky flags)
    emit(0x18, 0, val())
    emit(R.choice([0x38, 0x3D]))
    if R.random() < .1: emit(R.choice([0x38, 0x3D]))       # twice (ln ln x, atan atan x, ...)
    if R.random() < .02: emit(0x28); emit(0x38)            # empty ST0 (stack fault)
    elif 8 - sum(u.emp) > 4: emit(0x28)
print('\n'.join(out))
