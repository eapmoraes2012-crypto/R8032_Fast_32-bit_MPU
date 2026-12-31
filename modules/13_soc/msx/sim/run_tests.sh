#!/bin/sh
# run_tests.sh - builds R8032.COM and the simulator, then runs R8032.COM against the cartridge model.
# Needs: sjasmplus (or SJASM=/path/to/sjasmplus), gcc, python3.   Use: sh run_tests.sh
set -e
H=$(cd "$(dirname "$0")" && pwd); SJ=${SJASM:-sjasmplus}; W=${TMPDIR:-/tmp}/r8032_msx_test; rm -rf "$W"; mkdir -p "$W"
cd "$H/.." && $SJ --raw="$W/R8032.COM" r8032.asm >/dev/null
cd "$H" && $SJ --raw="$W/TPROG.BIN" tprog.asm >/dev/null
FF=$H/../../sdfs; python3 mk_core.py ../../../12_z80/ref/z80ref.c "$W/z80core.c" && cp msxsim.c "$W/" && gcc -O2 -w -DHOST -I"$FF/fatfs" -o "$W/msxsim" "$W/msxsim.c" "$FF/svc.c" "$FF/fatfs/ff.c" "$FF/fatfs/ffunicode.c"
cd "$W"; python3 -c "import random; random.seed(7); open('DATA.BIN','wb').write(bytes(random.randrange(256) for _ in range(5000)))"
M="./msxsim -sd sd.img"; F=0
ok() { if grep -q "$2" out.txt; then echo "PASS  $1"; else echo "FAIL  $1"; cat out.txt; F=1; fi; }
$M R8032.COM I > out.txt 2>&1;                       ok "HELLO"                 "Features: EXEC CRC"
$M R8032.COM P > out.txt 2>&1;                       ok "PING"                  "PING ok"
$M -nocard R8032.COM I > out.txt 2>&1;               ok "no card"               "No R8032 cartridge"
$M R8032.COM S 5000 DATA.BIN > out.txt 2>&1;         ok "send 5000 bytes + CRC" "CRC ok: 5C4D"
$M R8032.COM G 5000 1388 BACK.BIN > out.txt 2>&1;    cmp -s DATA.BIN BACK.BIN && echo "File identical" >> out.txt; ok "get 5000 bytes" "File identical"
$M R8032.COM S 600003 DATA.BIN > out.txt 2>&1;       ok "send unaligned"        "CRC check skipped"
$M R8032.COM G 600003 1388 BACK2.BIN > out.txt 2>&1; cmp -s DATA.BIN BACK2.BIN && echo "File identical" >> out.txt; ok "get unaligned" "File identical"
$M R8032.COM D 5000 13 > out.txt 2>&1;               ok "dump"                  "005010 D9 1E 3F"
$M R8032.COM R 4000 TPROG.BIN 1 1000 > out.txt 2>&1; ok "send + exec"           "exit code 0000D4BCh"
$M R8032.COM D 4100 2 > out.txt 2>&1;                ok "program result"        "004100 BC D4"
$M R8032.COM X 4000 3 10 > out.txt 2>&1;             ok "exec R800 DRAM mode"   "exit code 0000062Dh"
$M -lose 2 R8032.COM S 5000 DATA.BIN > out.txt 2>&1; ok "lost message, retry"   "CRC ok: 5C4D"
$M -evt 2 R8032.COM D 5000 4 > out.txt 2>&1;         ok "unsolicited EVT"       "005000 A5 4D CA 18"
$M R8032.COM B > out.txt 2>&1;                       ok "restart"               "monitor answering"
$M -dead R8032.COM P > out.txt 2>&1;                 ok "timeout after retries" "does not answer"
$M R8032.COM X 10000 > out.txt 2>&1;                 ok "entry check"           "below 10000h"
$M R8032.COM S 800000 DATA.BIN > out.txt 2>&1;       ok "address check"         "outside the 8 MB"
# REV16: SD card commands (the service runs on the host: sdfs/svc.c + FatFs; the card is a FAT32 image)
if command -v mkfs.vfat >/dev/null && command -v mcopy >/dev/null; then
  cp "$FF/SDFS.BIN" . ; truncate -s 34M card.img; mkfs.vfat -F 32 -s 1 -n R8032 card.img >/dev/null
  printf 'Hello from the SD card\r\n' > HELLO.TXT; mcopy -i card.img HELLO.TXT ::/
  C="$M -card card.img"
  $C R8032.COM SDDIR > out.txt 2>&1;                          ok "SD: load service + dir"  "1 entries, 24 bytes"
  grep -q "Loading the SD service" out.txt && echo "PASS  SD: auto-load of SDFS.BIN" || { echo "FAIL  SD: auto-load"; F=1; }
  $C R8032.COM I > out.txt 2>&1;                              ok "SD: HELLO feature"       "CRC SD"
  $C R8032.COM SDMKD '"/R8032 files"' > out.txt 2>&1;           ok "SD: mkdir"               "OK"
  $C R8032.COM SDPUT DATA.BIN '"/R8032 files/Data file.bin"' > out.txt 2>&1; ok "SD: put 5000 bytes" "5000 bytes copied"
  mcopy -n -i card.img "::/R8032 files/Data file.bin" HOST.BIN && cmp -s DATA.BIN HOST.BIN && echo "PASS  SD: file on the image (mtools)" || { echo "FAIL  SD: file on the image"; F=1; }
  $C R8032.COM SDGET '"/R8032 files/Data file.bin"' BACK3.BIN > out.txt 2>&1; cmp -s DATA.BIN BACK3.BIN && echo "File identical" >> out.txt; ok "SD: get" "File identical"
  $C R8032.COM SDREN '"/R8032 files/Data file.bin"' /renamed.bin > out.txt 2>&1; ok "SD: rename / move" "OK"
  $C R8032.COM SDDIR / > out.txt 2>&1;                        ok "SD: dir after move"      "5000  renamed.bin"
  $C R8032.COM SDGET /nothere.txt X.BIN > out.txt 2>&1;       ok "SD: missing file"        "SD error 4: no such file"
  $C R8032.COM SDDEL /renamed.bin > out.txt 2>&1;             ok "SD: delete"              "OK"
  $C R8032.COM SDDEL '"/R8032 files"' > out.txt 2>&1;           ok "SD: delete dir"          "OK"
  $C R8032.COM SDDIR > out.txt 2>&1;                          ok "SD: dir after delete"    "1 entries"
  fsck.vfat -n card.img > out.txt 2>&1 && echo "fsck clean" >> out.txt; ok "SD: fsck of the image"   "fsck clean"
fi
[ $F = 0 ] && echo "ALL TESTS PASSED" || { echo "SOME TESTS FAILED"; exit 1; }
