#!/bin/sh
# mk_sdt.sh - REV16: inputs of tb_soc_sd.v: SDFS.BIN and natsd.bin as 32-bit word hex files, FAT32 and exFAT images with HELLO.TXT
set -e
D=$(cd $(dirname $0) && pwd); cd $D
python3 ../../msx/asm/asmref.py natsd.asm natsd.bin >/dev/null
python3 - <<'PY'
for src, dst in (('../../sdfs/SDFS.BIN', 'sdfs.hex'), ('natsd.bin', 'natsd.hex')):
    b = open(src, 'rb').read(); b += bytes(-len(b) % 4)
    open(dst, 'w').write(''.join('%08X\n' % int.from_bytes(b[i:i + 4], 'little') for i in range(0, len(b), 4)))
PY
printf 'Hello from the SD card\r\n' > HELLO.TXT
rm -f fat32.img exfat.img
truncate -s 34M fat32.img; mkfs.vfat -F 32 -s 1 -n R8032 fat32.img >/dev/null; mcopy -i fat32.img HELLO.TXT ::/
truncate -s 8M exfat.img; mkfs.exfat -L R8032 exfat.img >/dev/null
# REV16 self-test: images with an MBR (first partition at sector 2048), so the write test on sector 1 runs
python3 - <<'PY'
import subprocess
def mbr(ptype, nsect):
    m = bytearray(512); e = 0x1BE
    m[e + 4] = ptype; m[e + 8:e + 12] = (2048).to_bytes(4, 'little'); m[e + 12:e + 16] = nsect.to_bytes(4, 'little')
    m[510:512] = b'\x55\xAA'; return bytes(m) + bytes(2047 * 512)
for name, ptype, size, cmd in (('mbr_fat32.img', 0x0C, 40, ['mkfs.vfat', '-F', '32', '-s', '1', '-n', 'R8032ST']), ('mbr_exfat.img', 0x07, 8, ['mkfs.exfat', '-L', 'R8032ST'])):
    p = 'part.tmp'; open(p, 'wb').truncate(size << 20)
    subprocess.run(cmd + [p], check=True, stdout=subprocess.DEVNULL)
    d = open(p, 'rb').read(); open(name, 'wb').write(mbr(ptype, len(d) // 512) + d)
import os; os.remove('part.tmp')
PY
