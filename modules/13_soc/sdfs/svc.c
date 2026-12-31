/* svc.c - R8032 SD service (REV16): FatFs (FAT12/16/32 and exFAT, read and write) behind a parameter block in page 0.
   The monitor maps the service (mapper segments F9h-FBh at 4000h-FFFFh, image at physical 3E4000h), fills the parameter block and calls 4000h.
   Parameter block PB (3800h):
     +0 func      +1 handle   +2 mode     +3 FRESULT (out)
     +4 len (16)  +6 outlen (16, bytes of DATA produced)
     +8 pos (32)  +12 out (32)  +16 out2 (32)
   PATH (3820h, 992 bytes): path1, NUL, [path2, NUL]          DATA (3C00h, 1024 bytes): data in / out
   Functions: 0 MOUNT  1 OPEN(path, mode) -> handle  2 CLOSE  3 READ(len) -> DATA, out = bytes  4 WRITE(len, DATA) -> out = bytes
              5 LSEEK(pos)  6 OPENDIR(path) -> handle  7 READDIR -> DATA = entry (outlen 0 at the end)  8 CLOSEDIR  9 UNLINK(path)
              10 MKDIR(path)  11 RENAME(path1, path2)  12 STAT(path) -> DATA = entry  13 GETFREE -> out = free clusters, out2 = sectors per cluster
              14 SIZE -> out = size (low 32), out2 = position (low 32)  15 SYNC  16 TRUNCATE  17 UNMOUNT
   Entry: size (8 bytes, little endian), date (2), time (2), attr (1), name (NUL-terminated, up to 255 characters).
   OPEN mode = FatFs FA_* flags (01 READ, 02 WRITE, 00 OPEN_EXISTING, 04 CREATE_NEW, 08 CREATE_ALWAYS, 10 OPEN_ALWAYS, 30 OPEN_APPEND). */
#include <string.h>
#include "fatfs/ff.h"

#ifdef HOST
extern unsigned char HOSTMEM[];
#define PB    (HOSTMEM + 0x3800)
#define PATH  ((char *)HOSTMEM + 0x3820)
#define DATA  (HOSTMEM + 0x3C00)
#else
#define PB    ((unsigned char *)0x3800)
#define PATH  ((char *)0x3820)
#define DATA  ((unsigned char *)0x3C00)
#endif
#define NFILE 4
#define NDIR  2

static FATFS fs;
static FIL fil[NFILE];
static DIR dir[NDIR];
static BYTE fused[NFILE], dused[NDIR];
static FILINFO fno;

static void put32(BYTE *p, DWORD v) { p[0] = v; p[1] = v >> 8; p[2] = v >> 16; p[3] = v >> 24; }
static DWORD get32(const BYTE *p) { return p[0] | ((DWORD)p[1] << 8) | ((DWORD)p[2] << 16) | ((DWORD)p[3] << 24); }

static WORD entry(void)
{
    BYTE *d = DATA; WORD n;
    put32(d, (DWORD)fno.fsize);
#if FF_FS_EXFAT
    put32(d + 4, (DWORD)(fno.fsize >> 32));
#else
    put32(d + 4, 0);
#endif
    d[8] = fno.fdate; d[9] = fno.fdate >> 8; d[10] = fno.ftime; d[11] = fno.ftime >> 8; d[12] = fno.fattrib;
    n = strlen(fno.fname); memcpy(d + 13, fno.fname, n + 1);
    return 14 + n;
}

void svc(void)
{
    BYTE f = PB[0], h = PB[1], r = FR_INVALID_PARAMETER;
    WORD len = PB[4] | (PB[5] << 8), outlen = 0;
    UINT n;
    char *p2;
    put32(PB + 12, 0); put32(PB + 16, 0);
    switch (f) {
    case 0: memset(fused, 0, sizeof fused); memset(dused, 0, sizeof dused); r = f_mount(&fs, "", 1); break;
    case 17: r = f_mount(0, "", 0); break;
    case 1:
        for (h = 0; h < NFILE && fused[h]; h++) ;
        if (h == NFILE) { r = FR_TOO_MANY_OPEN_FILES; break; }
        r = f_open(&fil[h], PATH, PB[2]);
        if (r == FR_OK) { fused[h] = 1; PB[1] = h; }
        break;
    case 2: if (h < NFILE && fused[h]) { r = f_close(&fil[h]); fused[h] = 0; } break;
    case 3:
        if (h < NFILE && fused[h] && len <= 1024) { r = f_read(&fil[h], DATA, len, &n); put32(PB + 12, n); outlen = n; }
        break;
    case 4:
        if (h < NFILE && fused[h] && len <= 1024) { r = f_write(&fil[h], DATA, len, &n); put32(PB + 12, n); }
        break;
    case 5: if (h < NFILE && fused[h]) r = f_lseek(&fil[h], get32(PB + 8)); break;
    case 14:
        if (h < NFILE && fused[h]) { put32(PB + 12, (DWORD)f_size(&fil[h])); put32(PB + 16, (DWORD)f_tell(&fil[h])); r = FR_OK; }
        break;
    case 15: if (h < NFILE && fused[h]) r = f_sync(&fil[h]); break;
    case 16: if (h < NFILE && fused[h]) r = f_truncate(&fil[h]); break;
    case 6:
        for (h = 0; h < NDIR && dused[h]; h++) ;
        if (h == NDIR) { r = FR_TOO_MANY_OPEN_FILES; break; }
        r = f_opendir(&dir[h], PATH);
        if (r == FR_OK) { dused[h] = 1; PB[1] = h; }
        break;
    case 7:
        if (h < NDIR && dused[h]) { r = f_readdir(&dir[h], &fno); if (r == FR_OK && fno.fname[0]) outlen = entry(); }
        break;
    case 8: if (h < NDIR && dused[h]) { r = f_closedir(&dir[h]); dused[h] = 0; } break;
    case 9: r = f_unlink(PATH); break;
    case 10: r = f_mkdir(PATH); break;
    case 11: p2 = PATH + strlen(PATH) + 1; r = f_rename(PATH, p2); break;
    case 12: r = f_stat(PATH, &fno); if (r == FR_OK) outlen = entry(); break;
    case 13: {
        DWORD nclst; FATFS *pf;
        r = f_getfree("", &nclst, &pf);
        if (r == FR_OK) { put32(PB + 12, nclst); put32(PB + 16, pf->csize); }
        break; }
    }
    PB[3] = r; PB[6] = outlen; PB[7] = outlen >> 8;
}
