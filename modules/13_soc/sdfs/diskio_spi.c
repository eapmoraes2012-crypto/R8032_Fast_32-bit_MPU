/* diskio_spi.c - FatFs disk I/O for the TF card of the R8032 (REV16): SPI master r8032_sdspi at ports 60h-62h.
   SD v1/v2 (SDSC and SDHC/SDXC) in SPI mode; single-block read/write (CMD17/CMD24). Compiled with SDCC for the Z80 (runs in native mode).
   For the PC test build (HOST defined) see host_disk.c. */
#include "fatfs/ff.h"
#include "fatfs/diskio.h"

__sfr __at 0x60 SPI_DATA;
__sfr __at 0x61 SPI_CTRL;
__sfr __at 0x62 SPI_DIV;

static BYTE card_hc;        /* 1: block addressing (SDHC/SDXC) */
static DSTATUS stat = STA_NOINIT;

static BYTE xchg(BYTE b) { SPI_DATA = b; while (SPI_CTRL & 2) ; return SPI_DATA; }
static void cs_on(void)  { SPI_CTRL = 1; }
static void cs_off(void) { SPI_CTRL = 0; xchg(0xFF); }

static BYTE wait_ready(void) { WORD n = 50000; BYTE r; do { r = xchg(0xFF); } while (r != 0xFF && --n); return r == 0xFF; }

static BYTE send_cmd(BYTE cmd, DWORD arg)
{
    BYTE r, n;
    if (cmd & 0x80) { cmd &= 0x7F; r = send_cmd(55, 0); if (r > 1) return r; }
    cs_off(); cs_on();
    if (cmd != 0 && !wait_ready()) return 0xFF;
    xchg(0x40 | cmd);
    xchg((BYTE)(arg >> 24)); xchg((BYTE)(arg >> 16)); xchg((BYTE)(arg >> 8)); xchg((BYTE)arg);
    xchg(cmd == 0 ? 0x95 : cmd == 8 ? 0x87 : 0x01);
    n = 10; do { r = xchg(0xFF); } while ((r & 0x80) && --n);
    return r;
}

DSTATUS disk_initialize(BYTE pdrv)
{
    BYTE n, ty = 0, ocr[4]; WORD tmr;
    if (pdrv) return STA_NOINIT;
    SPI_DIV = 59; SPI_CTRL = 0;                      /* ~300 kHz */
    for (n = 20; n; n--) xchg(0xFF);                 /* 160 clocks with CS high (at least 74) */
    for (n = 10; n && send_cmd(0, 0) != 1; n--) ;    /* CMD0 up to 10 times: some cards answer only to a later one */
    if (n) {
        if (send_cmd(8, 0x1AA) == 1) {               /* SD v2 */
            for (n = 0; n < 4; n++) ocr[n] = xchg(0xFF);
            if (ocr[2] == 0x01 && ocr[3] == 0xAA) {
                for (tmr = 20000; tmr && send_cmd(0x80 | 41, 1UL << 30); tmr--) ;
                if (tmr && send_cmd(58, 0) == 0) {
                    for (n = 0; n < 4; n++) ocr[n] = xchg(0xFF);
                    ty = (ocr[0] & 0x40) ? 2 : 1;
                }
            }
        } else {                                     /* SD v1 */
            for (tmr = 20000; tmr && send_cmd(0x80 | 41, 0); tmr--) ;
            if (tmr && send_cmd(16, 512) == 0) ty = 1;
        }
    }
    cs_off();
    if (ty) { card_hc = (ty == 2); stat = 0; SPI_DIV = 0; }   /* clk / 2 (18 MHz at 36 MHz) */
    else stat = STA_NOINIT;
    return stat;
}

DSTATUS disk_status(BYTE pdrv) { return pdrv ? STA_NOINIT : stat; }

DRESULT disk_read(BYTE pdrv, BYTE *buff, LBA_t sector, UINT count)
{
    BYTE t; WORD n, tmr;
    if (pdrv || !count) return RES_PARERR;
    if (stat & STA_NOINIT) return RES_NOTRDY;
    if (!card_hc) sector *= 512;
    do {
        if (send_cmd(17, sector) != 0) break;
        tmr = 50000; do { t = xchg(0xFF); } while (t == 0xFF && --tmr);
        if (t != 0xFE) break;
        for (n = 512; n; n--) *buff++ = xchg(0xFF);
        xchg(0xFF); xchg(0xFF);
        sector += card_hc ? 1 : 512;
    } while (--count);
    cs_off();
    return count ? RES_ERROR : RES_OK;
}

DRESULT disk_write(BYTE pdrv, const BYTE *buff, LBA_t sector, UINT count)
{
    BYTE r; WORD n;
    if (pdrv || !count) return RES_PARERR;
    if (stat & STA_NOINIT) return RES_NOTRDY;
    if (!card_hc) sector *= 512;
    do {
        if (send_cmd(24, sector) != 0) break;
        xchg(0xFF); xchg(0xFE);
        for (n = 512; n; n--) xchg(*buff++);
        xchg(0xFF); xchg(0xFF);
        r = xchg(0xFF);
        if ((r & 0x1F) != 0x05) break;
        if (!wait_ready()) break;
        sector += card_hc ? 1 : 512;
    } while (--count);
    cs_off();
    return count ? RES_ERROR : RES_OK;
}

DRESULT disk_ioctl(BYTE pdrv, BYTE cmd, void *buff)
{
    (void)buff;
    if (pdrv) return RES_PARERR;
    if (stat & STA_NOINIT) return RES_NOTRDY;
    if (cmd == CTRL_SYNC) { cs_on(); if (!wait_ready()) { cs_off(); return RES_ERROR; } cs_off(); return RES_OK; }
    return RES_PARERR;
}
