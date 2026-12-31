/* host_test.c - PC test of the R8032 SD service (svc.c + FatFs) on a disk image: same parameter block as on the R8032.
   gcc -DHOST -o host_test host_test.c svc.c fatfs/ff.c fatfs/ffunicode.c ; ./host_test image.img */
#include <stdio.h>
#include <string.h>
#include <stdlib.h>
#include "fatfs/ff.h"
#include "fatfs/diskio.h"

unsigned char HOSTMEM[65536];
static FILE *img;
DSTATUS disk_initialize(BYTE d) { return d ? STA_NOINIT : 0; }
DSTATUS disk_status(BYTE d) { return d ? STA_NOINIT : 0; }
DRESULT disk_read(BYTE d, BYTE *b, LBA_t s, UINT n) { fseek(img, (long)s * 512, SEEK_SET); return fread(b, 512, n, img) == n ? RES_OK : RES_ERROR; }
DRESULT disk_write(BYTE d, const BYTE *b, LBA_t s, UINT n) { fseek(img, (long)s * 512, SEEK_SET); return fwrite(b, 512, n, img) == n ? RES_OK : RES_ERROR; }
DRESULT disk_ioctl(BYTE d, BYTE c, void *b) { fflush(img); return RES_OK; }
void svc(void);
#define PB (HOSTMEM + 0x3800)
static int call(int f, int h, int mode, int len, unsigned pos, const char *p1, const char *p2)
{
    memset(PB, 0, 32); PB[0] = f; PB[1] = h; PB[2] = mode; PB[4] = len; PB[5] = len >> 8;
    PB[8] = pos; PB[9] = pos >> 8; PB[10] = pos >> 16; PB[11] = pos >> 24;
    if (p1) { strcpy((char *)HOSTMEM + 0x3820, p1); if (p2) strcpy((char *)HOSTMEM + 0x3820 + strlen(p1) + 1, p2); }
    svc();
    return PB[3];
}
static unsigned out32(void) { return PB[12] | PB[13] << 8 | PB[14] << 16 | PB[15] << 24; }
#define CHK(x) do { int r_ = (x); if (r_) { printf("FAIL line %d: %s = %d\n", __LINE__, #x, r_); return 1; } } while (0)
int main(int argc, char **argv)
{
    int h, i, n, tot; unsigned char *D = HOSTMEM + 0x3C00;
    img = fopen(argv[1], "r+b"); if (!img) return 2;
    CHK(call(0, 0, 0, 0, 0, 0, 0));
    if (argc > 2) {                                             /* prepares HELLO.TXT (exFAT images: no mtools) */
        strcpy((char *)D, "Hello from the SD card\r\n");
        CHK(call(1, 0, 0x02 | 0x08, 0, 0, "/HELLO.TXT", 0)); h = PB[1];
        CHK(call(4, h, 0, strlen((char *)D), 0, 0, 0)); CHK(call(2, h, 0, 0, 0, 0, 0));
    }
    CHK(call(10, 0, 0, 0, 0, "/R8032 test dir", 0));
    CHK(call(1, 0, 0x02 | 0x08, 0, 0, "/R8032 test dir/Long file name.bin", 0)); h = PB[1];
    for (tot = 0; tot < 5000; tot += n) {                       /* 5000 bytes, pattern i*7+3 */
        n = 5000 - tot > 1000 ? 1000 : 5000 - tot;
        for (i = 0; i < n; i++) D[i] = (unsigned char)((tot + i) * 7 + 3);
        CHK(call(4, h, 0, n, 0, 0, 0)); if (out32() != (unsigned)n) { printf("FAIL short write\n"); return 1; }
    }
    CHK(call(2, h, 0, 0, 0, 0, 0));
    CHK(call(1, 0, 0x01, 0, 0, "/R8032 test dir/Long file name.bin", 0)); h = PB[1];
    CHK(call(14, h, 0, 0, 0, 0, 0)); if (out32() != 5000) { printf("FAIL size %u\n", out32()); return 1; }
    CHK(call(5, h, 0, 0, 4000, 0, 0));
    CHK(call(3, h, 0, 1024, 0, 0, 0)); if (out32() != 1000) { printf("FAIL read %u\n", out32()); return 1; }
    for (i = 0; i < 1000; i++) if (D[i] != (unsigned char)((4000 + i) * 7 + 3)) { printf("FAIL data %d\n", i); return 1; }
    CHK(call(2, h, 0, 0, 0, 0, 0));
    CHK(call(11, 0, 0, 0, 0, "/R8032 test dir/Long file name.bin", "/R8032 test dir/renamed.bin"));
    CHK(call(12, 0, 0, 0, 0, "/R8032 test dir/renamed.bin", 0)); printf("stat: size %u name %s\n", D[0] | D[1] << 8, D + 13);
    CHK(call(6, 0, 0, 0, 0, "/", 0)); h = PB[1];
    for (;;) { CHK(call(7, h, 0, 0, 0, 0, 0)); if (!(PB[6] | PB[7])) break; printf("dir: %-30s %8u attr %02X\n", D + 13, D[0] | D[1] << 8 | D[2] << 16 | D[3] << 24, D[12]); }
    CHK(call(8, h, 0, 0, 0, 0, 0));
    CHK(call(1, 0, 0x01, 0, 0, "/HELLO.TXT", 0)); h = PB[1];
    CHK(call(3, h, 0, 1024, 0, 0, 0)); D[out32()] = 0; printf("HELLO.TXT: %s", D);
    CHK(call(2, h, 0, 0, 0, 0, 0));
    CHK(call(13, 0, 0, 0, 0, 0, 0)); printf("free clusters %u\n", out32());
    CHK(call(17, 0, 0, 0, 0, 0, 0));
    fclose(img); printf("HOST TEST OK\n"); return 0;
}
