# gen_uvec.py <target> <seed> <n_commands> > file : random command sequences for the FPU unit and the expected outputs from fpu_model.py.
# Line: fop n din dhi | hr0 r0 hr1 r1 sw empties | st0..st7 (physical registers, compared where not empty)
import sys, random, os
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from fpu_model import *
import fpref, fpref53
tg, seed, N = sys.argv[1], int(sys.argv[2]), int(sys.argv[3])
random.seed(seed); R = random.getrandbits
u = Unit(tg); W = u.w
def dval():
    c = random.random()
    if c < 0.6: return (R(1) << 63) | ((1023 + random.randint(-30, 30)) << 52) | R(random.choice([52, 52, 20, 4]))
    if c < 0.7: return (R(1) << 63) | ((1023 + random.randint(0, 20)) << 52) | (R(6) << 46)
    if c < 0.75: return R(1) << 63
    if c < 0.8: return (R(1) << 63) | (R(52) or 1)
    if c < 0.85: return (R(1) << 63) | (0x7FF << 52)
    if c < 0.9: return (R(1) << 63) | (0x7FF << 52) | (R(52) or 1)
    return (R(1) << 63) | (random.randint(1, 2046) << 52) | R(52)
def e80val():
    c = random.random(); s = R(1) << 79
    if c < 0.6: return s | ((16383 + random.randint(-40, 40)) << 64) | (1 << 63) | R(63)
    if c < 0.7: return s
    if c < 0.75: return s | (0x7FFF << 64) | (1 << 63)
    if c < 0.8: return s | (0x7FFF << 64) | (1 << 63) | (R(63) or 1)
    if c < 0.85: return s | (R(63) or 1)
    if c < 0.9: return s | (random.randint(1, 32766) << 64) | R(63)
    return s | (random.randint(1, 32766) << 64) | (1 << 63) | R(63)
def msxval():
    c = random.random()
    if c < 0.08: return 0
    if c < 0.85: e = random.randint(55, 75)
    else: e = random.randint(1, 127)
    return msx_pack(R(1), e, random.randint(10 ** 13, 10 ** 14 - 1) if random.random() < 0.9 else random.randint(0, 10 ** 14 - 1))
def num(lo, hi, sg=True):
    x = (1023 + random.randint(lo, hi)) << 52 | R(52)
    if sg: x |= R(1) << 63
    return x
out = []
def emit(fop, n=0, din=0, dhi=0):
    r0, r1 = u.cmd(fop, n, din, dhi)
    st = ' '.join('%020x' % u.st[i] for i in range(8))
    out.append('%02x %x %016x %04x %d %016x %d %04x %04x %02x %s' % (fop, n, din & M64, dhi, r0 is not None, (r0 or 0) & M64, r1 is not None, (r1 or 0), u.sw(), u.empties(), st))
def ldv(v): emit(0x0A, 0, v) if W == 64 else emit(0x26, 0, fpref53.to80(v) & M64, fpref53.to80(v) >> 64)
def depth(): return 8 - sum(u.emp)
for it in range(N):
    d = depth(); c = random.random()
    if d < 2 and c < 0.7 or c < 0.18:
        k = random.randrange(9)
        if k < 3: ldv(dval())
        elif k == 3: emit(0x09, 0, (R(1) << 31) | (random.choice([127 + random.randint(-30, 30), 0, 0xFF, random.randrange(256)]) << 23) | R(23))
        elif k == 4: emit(0x06, 0, R(random.choice([64, 20, 4])) * random.choice([1, 1, M64]) & M64)
        elif k == 5: v = e80val(); emit(0x26, 0, v & M64, v >> 64)
        elif k == 6: emit(0x18, 0, msxval())
        elif k == 7 and random.random() < 0.2: emit(0x18, 0, R(64))                      # FLDM with any bits
        else: emit(0x2A + random.randrange(6))
    elif d >= 6 and c < 0.5:
        emit(random.choice([0x07, 0x0B, 0x0C, 0x27, 0x19, 0x28]))
    elif c < 0.45:
        k = random.randrange(8); n = random.randrange(8) if random.random() < 0.3 else random.randrange(max(1, min(8, d)))
        if k < 4: emit(k, n)
        elif k == 4: emit(0x04)
        elif k == 5: emit(0x08)
        elif k == 6: emit(0x05, n)
        else: emit(0x15)
        if random.random() < 0.4: emit(0x29)
    elif c < 0.6:
        k = random.randrange(6); n = random.randrange(8)
        emit([0x20, 0x21, 0x22, 0x23, 0x24, 0x29][k], n)
        if random.random() < 0.03: emit(0x25)
    elif c < 0.72:
        emit(random.choice([0x07, 0x0B, 0x0C, 0x27, 0x19, 0x19, 0x28]))
    elif c < 0.95:
        k = random.randrange(13); esp = random.random() < 0.1
        if not esp:
            if k < 4: ldv(num(-20, 6))
            elif k == 4: ldv(num(-40, 40, False))
            elif k == 5: ldv(num(-10, 10)); ldv(num(-40, 40, False))
            elif k == 6: ldv(num(-10, 10)); ldv(num(-30, -2))
            elif k in (7, 8): ldv(num(-8, 8)); ldv(num(-8, 30))
            elif k == 9: ldv(num(-20, 70) if random.random() < 0.8 else dval())             # FATN
            elif k == 10: ldv(num(-20, 9) if random.random() < 0.9 else dval())              # FEXP
            elif k == 11:                                                                    # FPOW: y, x
                ldv(random.choice([num(-10, 4), (1023 + random.randint(0, 5)) << 52 | (R(4) << 48), 0, dval()]))
                ldv(random.choice([num(-10, 10, False), num(-3, 5), dval(), 0]))
            else:                                                                            # FSTM of computed / loaded values
                ldv(random.choice([num(-200, 200), num(-30, 30), dval()])); emit(0x19); continue
        emit([0x34, 0x35, 0x36, 0x37, 0x38, 0x39, 0x3A, 0x3B, 0x3C, 0x3D, 0x3E, 0x3F, 0x19][k])
        if random.random() < 0.5: emit(random.choice([0x0C, 0x19, 0x27]))
    else:                                                                                    # FSAVE / FRSTR
        if random.random() < 0.5:
            emit(0x30); [emit(0x31) for i in range(8)]
        else:
            v = (R(8) << 16) | (R(1) << 14) | (R(3) << 11) | (R(3) << 8) | (R(1) << 6) | R(6); emit(0x32, 0, v)
            for i in range(8): e = e80val() if random.random() < 0.5 else fpref53.to80(dval()); emit(0x33, 0, e & M64, e >> 64)
print('\n'.join(out))
