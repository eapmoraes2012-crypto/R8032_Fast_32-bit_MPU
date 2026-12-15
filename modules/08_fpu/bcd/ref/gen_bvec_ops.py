# gen_bvec_ops.py seed n > vec.txt : arithmetic stress for tb_bcd.v: FINIT, FLDM b, FLDM a, FADD/FSUB/FMUL/FDIV/FCOM ST0,ST1 with tricky
# operand pairs (ties for round half to even, cancellation, carries, range limits)
import sys, random, os
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import bcd_model as B
seed, N = int(sys.argv[1]), int(sys.argv[2]); R = random.Random(seed)
def d14(): return R.choice([R.randrange(10 ** 13, 10 ** 14), 10 ** 14 - 1, 10 ** 13, R.randrange(1, 10) * 10 ** 13 + R.randrange(10)])
def num(E=None): return B.pack(R.randrange(2), E if E else R.randrange(1, 128), d14())
u = B.Unit(); out = []
def emit(fop, n, din):
    r0, r1 = u.cmd(fop, n, din, 0)
    st = ' '.join('%020x' % u.st[k] for k in range(8))
    out.append('%02x %x %016x %04x %d %016x %d %04x %04x %02x %s' % (fop, n, din & B.M64, 0, r0 is not None, (r0 or 0) & B.M64, r1 is not None, (r1 or 0), u.sw(), u.empties(), st))
for i in range(N):
    k = R.randrange(12); op = R.choice([0, 1, 2, 3, 5])
    E = R.randrange(2, 127)
    if k == 0:                                        # add tie: a + 0.5 ulp
        a = num(E); s = R.randrange(2); b = B.pack(s, max(1, E - 14), 5 * 10 ** 13); op = R.choice([0, 1])
    elif k == 1:                                      # cancellation
        a = num(E); ka, s, e, d = B.unpack(a); b = B.pack(s ^ R.randrange(2), E + R.choice([0, 0, -1]), min(10 ** 14 - 1, max(10 ** 13, d + R.randrange(-50, 50)))); op = R.choice([0, 1])
    elif k == 2:                                      # mul tie: (odd 14 digits) x 0.5
        a = B.pack(R.randrange(2), E, R.randrange(10 ** 13, 10 ** 14) | 1); b = B.pack(R.randrange(2), R.randrange(40, 90), 5 * 10 ** 13); op = 2
    elif k == 3:                                      # div tie: (2q / 10) / 0.2, q = 15 digits ending in 5
        q = R.randrange(10 ** 13, 10 ** 14) * 10 + 5; a = B.pack(R.randrange(2), E, 2 * q // 10); b = B.pack(R.randrange(2), R.randrange(40, 90), 2 * 10 ** 13); op = 3
    elif k == 4:                                      # range limits
        a = num(R.choice([1, 2, 126, 127])); b = num(R.choice([1, 2, 126, 127, 64]))
    elif k == 5:                                      # big alignment
        a = num(E); b = num(max(1, min(127, E - R.randrange(12, 20))))
    elif k == 6: a = num(E); b = a if R.random() < .5 else a ^ 0x80
    else: a = num(); b = num(R.randrange(40, 90)) if R.random() < .5 else num()
    if R.random() < .5: a, b = b, a
    kk = 0
    if R.random() < .3:                               # FADDK / FSUBK: b scaled by 10^-k; k chosen to land near a (ties, cancellation) or far
        op = R.choice([14, 15]); kk = R.choice([0, 1, 255, R.randrange(16), R.randrange(-16, 16) & 255, R.randrange(256)])
        if R.random() < .5:                           # b's exponent raised by k, so b x 10^-k is the tricky operand built above
            kb, sb, eb, db = B.unpack(b)
            ks = (kk ^ 128) - 128
            if kb == 'num' and 1 <= eb + 64 + ks <= 127: b = B.pack(sb, eb + 64 + ks, db)
    emit(0x25, 0, 0); emit(0x18, 0, b); emit(0x18, 0, a); emit(op, 1, kk)
print('\n'.join(out))
