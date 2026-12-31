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
