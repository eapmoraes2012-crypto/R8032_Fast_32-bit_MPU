# gen_vec53.py <seed> <n_per_operation> > vectors53.txt   (op rc A(80) B(64) -> res flags up cc, hex)  for fpu_d53.v
import sys, random
sys.path.insert(0, __import__('os').path.dirname(__file__))
from fpref53 import *
random.seed(int(sys.argv[1])); N = int(sys.argv[2]); R = random.getrandbits
def frac():
    c = random.random()
    if c < 0.15: return 0
    if c < 0.25: return (1 << 52) - 1
    if c < 0.35: return (1 << random.randint(1, 52)) - 1
    if c < 0.45: return 1 << random.randint(0, 51)
    return R(52)
def expo():
    c = random.random()
    if c < 0.4: return 1023 + random.randint(-70, 70)
    if c < 0.5: return random.randint(1, 6)
    if c < 0.6: return random.randint(2040, 2046)
    if c < 0.7: return random.choice([1, 2, 1023, 1024, 2046, 1023 + 63, 1023 + 62, 1023 + 64, 1023 + 52, 1023 + 53, 896, 897, 1150, 1151, 1152, 873, 874])
    return random.randint(1, 2046)
def d64(kind=None):
    s = R(1) << 63
    k = kind or random.choices(['norm', 'zero', 'den', 'inf', 'qnan', 'snan'], [70, 6, 7, 5, 3, 3])[0]
    if k == 'norm': return s | (expo() << 52) | frac()
    if k == 'zero': return s
    if k == 'den': return s | (R(52) or 1)
    if k == 'inf': return s | INF
    if k == 'qnan': return s | INF | (1 << 51) | R(51)
    return s | INF | (R(51) or 1)
def near(x):
    e = (x >> 52) & 0x7FF; s = R(1) << 63
    if e in (0, 0x7FF): return d64()
    c = random.random()
    if c < 0.3: return s | (x & ((1 << 63) - 1)) ^ R(random.randint(1, 6))
    if c < 0.6: return s | (max(1, min(2046, e + random.randint(-3, 3))) << 52) | frac()
    if c < 0.8: return s | (max(1, min(2046, e - random.randint(50, 58))) << 52) | frac()
    return s | (max(1, min(2046, e + random.randint(-60, 60))) << 52) | frac()
def emit(op, rc, A, B):
    r, fl, up, cc = alu(op, A, B, rc)
    print('%x %x %020x %016x %016x %02x %d %x' % (OPS.index(op), rc, A, B, r, fl, 1 if up else 0, cc))
rcs = lambda: random.randint(0, 3) if random.random() < 0.5 else 0
for op in ['ADD', 'SUB', 'MUL', 'DIV']:
    for i in range(N):
        A = d64(); B = near(A) if random.random() < 0.5 else d64(); emit(op, rcs(), A, B)
for i in range(N):
    A = d64(); A = A & ~(1 << 63) if random.random() < 0.85 else A; emit('SQRT', rcs(), A, 0)
for i in range(N):
    A = d64(); B = near(A) if random.random() < 0.5 else d64(); emit('CMP', 0, A, B)
for i in range(N):
    c = random.random()
    v = R(64) if c < 0.3 else R(random.randint(1, 63)) if c < 0.8 else random.choice([0, 1, 1 << 63, (1 << 63) - 1, (1 << 64) - 1, (1 << 53) + 1, (1 << 54) + 3, (1 << 64) - (1 << 63)])
    emit('FILD', rcs(), v, 0)
for i in range(N):
    A = ((R(1) << 63) | ((1023 + random.randint(-3, 66)) << 52) | frac()) if random.random() < 0.6 else d64()
    emit('FIST', random.randint(0, 3), A, 0); emit('RNDINT', random.randint(0, 3), A, 0)
for i in range(N):
    c = random.random()
    X = (R(1) << 31) | (random.choice([0, 0xFF, 1, 0xFE]) << 23) | R(23) if c < 0.25 else (R(1) << 31) | (random.randint(0, 255) << 23) | R(23)
    emit('LD32', 0, X, 0)
def e80():
    s = R(1) << 79; c = random.random()
    if c < 0.5: e = 16383 + random.randint(-1100, 1100)
    elif c < 0.7: e = random.choice([16383 - 1022, 16383 - 1023, 16383 + 1023, 16383 + 1024, 16383 - 1021, 16383 + 1022, 0, 0x7FFF, 1, 0x7FFE, 16383 - 2100, 16383 + 2100])
    else: e = random.randint(0, 0x7FFF)
    j = 0 if random.random() < 0.05 else 1
    m = (j << 63) | random.choice([R(63), (1 << 63) - 1, 0, (1 << 10) | R(10), (1 << 11) - 1, 1 << 10, (1 << 63) - (1 << 10)])
    return s | (e << 64) | m
for i in range(N):
    emit('LD80', rcs(), e80(), 0)
for i in range(N):
    c = random.random()
    if c < 0.7:
        e = random.choice([1023 + 127, 1023 - 126, 1023 + 128, 1023 - 127, 1023 - 149, 1023 - 150, 1023 + 126]) + random.randint(-2, 2)
        A = (R(1) << 63) | (e << 52) | frac()
    else: A = d64()
    emit('ST32', random.randint(0, 3), A, 0)
