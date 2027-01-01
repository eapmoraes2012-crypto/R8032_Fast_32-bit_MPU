; selftest.asm - R8032 self-test firmware for the bare Tang Nano 20K (r8032_selftest_top). Boot image: selftest_l0..3.hex (build_selftest.py).
; Runs after the boot copy in Z80-in-ROM mode at address 0, sets up the MSX mapper (segments 0..3 = physical 0..FFFFh, all pages in slot 3),
; enters native 32-bit mode and runs the tests. One line per test on the UART (115200 8N1): name, OK/FAIL, 16-bit result, clocks (43.2 MHz, or 57.375 MHz in the R8032_ST57 build).
; I/O (r8032_st_io): 20h UART TX, 21h status (b0 TX full, b1 TX idle, b2 KEY2, b7 simulation), 22h LEDs (b0 running, b1 OK, b2 fail),
; 24h clock counter (INL rr,(C) with C = 24h; OUT (24h) first restarts the byte sequence).
; Note on native mode: Z80 instructions keep the upper 16 bits of the registers, and addresses are 32 bits, so the 32-bit registers are
; cleared (CLR32) before Z80 code runs after 32-bit code.
        include "SELFTEST.INC"            ; expected values, written by build_selftest.py

UTX     equ 20h
UST     equ 21h
ULED    equ 22h
UCNT    equ 24h
STACK   equ 0F000h
FLAGS   equ 8000h                       ; sieve: 8190 flags
BDATA   equ 8000h                       ; bubble sort: 64 bytes
MSRC    equ 8000h                       ; memory copy: 4 KB source -> 9000h, 2 KB loop copy 9000h -> 0A000h, sum of 0A000h..0A7FFh
CRCBUF  equ 0B000h                      ; CRC-16: 1 KB
VARS    equ 0E000h
T0      equ VARS                        ; 32-bit start count
TEL     equ VARS+4                      ; 32-bit elapsed clocks of the last test
DVAL    equ VARS+8                      ; 32-bit value for PUTDEC
NFAIL   equ VARS+12
NTEST   equ VARS+13
TTAB    equ VARS+64                     ; 32-bit clocks of every test (index = test number)
TNAT    equ TTAB+5*4                    ; native sieve (test 5)
TZ80    equ TTAB+13*4                   ; Z80-mode sieve (test 13; REV12n: after the FPU test)
TR800   equ TTAB+14*4                   ; R800-mode sieve (test 14)
SDERR   equ VARS+28                     ; 32-bit SDRAM error count
VEC     equ VARS+32                     ; routine of the current test
; REV16: SD card (TF slot, SPI master at ports 60h DATA, 61h CTRL (b0 CS, b1 BUSY), 62h DIV)
SPID    equ 60h
SPIC    equ 61h
SPIV    equ 62h
SDBUF   equ 0C000h                      ; sector buffer (512)
SDSAV   equ 0C200h                      ; saved sector of the write test (512)
SDV     equ VARS+128
SFREQ   equ SDV                         ; 32-bit clock in kHz
SARG    equ SDV+4                       ; 32-bit command argument
SLBA    equ SDV+8                       ; 32-bit sector number
SVBR    equ SDV+12                      ; 32-bit first sector of the volume
SDOCR   equ SDV+16                      ; OCR (4)
SDCSD   equ SDV+20                      ; CSD (16)
SDTY    equ SDV+36                      ; 1 SD v1, 2 SD v2 (SDSC), 3 SDHC/SDXC
SDLR    equ SDV+50                      ; last R1 (diagnostic; SCMD = its command)
SDHC    equ SDV+37                      ; 1 = block addressing
SGPT    equ SDV+38                      ; 1 = GPT disk
SCMD    equ SDV+39
SCMD2   equ SDV+40
SDCNT   equ SDV+41
SBUF    equ SDV+42                      ; (2)
SDTMR   equ SDV+44                      ; (2)
SFST    equ SDV+46                      ; file system: 1 FAT12/16, 2 FAT32, 3 exFAT
SDRES   equ SDV+48                      ; (2) write test: 0 or the reason

        org 0
        di
        xor a
        out (0FCh),a
        inc a
        out (0FDh),a
        inc a
        out (0FEh),a
        inc a
        out (0FFh),a                    ; mapper segments 0..3 = physical 0..FFFFh
        ld a,0FFh
        out (0A8h),a                    ; all pages in slot 3 (mapper RAM)
        ld sp,STACK
        call NATIVE
        jp MAIN

; ---- mode changes (port 3EH, unlocked by A5H on 3DH; S1990 register 6 through E4H/E5H: bit 5 1 = Z80, bit 6 1 = ROM)
NATIVE: ld a,0A5h
        out (3Dh),a
        ld a,1
        out (3Eh),a
        jr MWAIT
GOVERN: push af                         ; A = S1990 register 6 (20h Z80 DRAM, 00h R800 DRAM)
        ld a,6
        out (0E4h),a
        pop af
        out (0E5h),a
        ld a,0A5h
        out (3Dh),a
        xor a
        out (3Eh),a
MWAIT:  in a,(3Eh)
        and 8                           ; BUSY
        jr nz,MWAIT
        ret

CLR32:  ldl bc,0
        ldl de,0
        ldl hl,0
        ldl ix,0
        ldl iy,0
        ldl ax,0
        ret

; ---- UART output
PUTC:   push af
PUTC1:  in a,(UST)
        and 1
        jr nz,PUTC1
        pop af
        out (UTX),a
        ret
PUTS:   ld a,(hl)                       ; HL -> zero-terminated string
        or a
        ret z
        call PUTC
        inc hl
        jr PUTS
CRLF:   ld a,13
        call PUTC
        ld a,10
        jr PUTC
PHEX16: ld a,h
        call PHEX8
        ld a,l
PHEX8:  push af
        rrca
        rrca
        rrca
        rrca
        call PNIB
        pop af
PNIB:   and 0Fh
        add a,90h
        daa
        adc a,40h
        daa
        jr PUTC
; PUTDEC: prints the 32-bit value at DVAL in decimal (DIVUL LDE:LAX,LBC: LDE:LAX / LBC -> LAX quotient, LDE remainder)
PUTDEC: ldl ax,(DVAL)
        ld l,0
PD1:    ldl de,0
        ldl bc,10
        divul lde:lax,lbc
        push de
        inc l
        ldl bc,0
        cmpl ax,bc
        jrw nz,PD1
PD2:    pop de
        ld a,e
        add a,30h
        call PUTC
        dec l
        jr nz,PD2
        jp CLR32
; PUT2: A = 0..99 as two digits
PUT2:   ld b,30h
P2A:    cp 10
        jr c,P2B
        sub 10
        inc b
        jr P2A
P2B:    push af
        ld a,b
        call PUTC
        pop af
        add a,30h
        jp PUTC

; ---- clock counter
TSTART: out (UCNT),a
        ld c,UCNT
        inl de,(c)
        ldl (T0),de
        jp CLR32
TSTOP:  out (UCNT),a
        ld c,UCNT
        inl de,(c)
        ldl bc,(T0)
        subl de,bc
        ldl (TEL),de
        jp CLR32

; ---- test runner: IX -> entry {name, routine, expected}; prints "name  OK/FAIL  result=XXXX  clocks=N"
RUNT:   ld l,(ix+0)
        ld h,(ix+1)
        call PUTS
        ld l,(ix+2)
        ld h,(ix+3)
        ld (VEC),hl
        push ix
        call TSTART
        call CALLV
        push hl
        call TSTOP
        ld a,(NTEST)                    ; TTAB[NTEST] = clocks
        ld l,a
        ld h,0
        add hl,hl
        add hl,hl
        ld de,TTAB
        add hl,de
        ldl bc,(TEL)
        ldl (hl),bc
        call CLR32
        pop hl
        pop ix
        ld a,(NTEST)
        inc a
        ld (NTEST),a
        ld e,(ix+4)
        ld d,(ix+5)
        or a
        push hl
        sbc hl,de
        pop hl
        push hl
        ld hl,S_OK
        jr z,RUNT1
        ld a,(NFAIL)
        inc a
        ld (NFAIL),a
        ld hl,S_FAIL
RUNT1:  call PUTS
        ld hl,S_RES
        call PUTS
        pop hl
        call PHEX16
        ld hl,S_CLK
        call PUTS
        ldl hl,(TEL)
        ldl (DVAL),hl
        call PUTDEC
        jp CRLF
CALLV:  call CLR32
        ld hl,(VEC)
        jp (hl)

; ======================================================================== main
MAIN:   ld a,1
        out (ULED),a                    ; running
        call CLR32
        xor a
        ld (NFAIL),a
        ld (NTEST),a
        ld hl,S_BAN
        call PUTS
        in a,(UST)            ; bit 6: 57.375 MHz build (CPT 16), bit 5: 27 MHz (CPT 8, REV8 default), otherwise 43.2 MHz (CPT 12)
        ld hl,S_F27
        bit 5,a
        jr nz,MAINF
        ld hl,S_F36
        bit 4,a
        jr nz,MAINF
        ld hl,S_F43
        bit 6,a
        jr z,MAINF
        ld hl,S_F57
MAINF:  call PUTS
        in a,(UST)
        bit 7,a
        jr z,MAIN1
        ld hl,S_SIM
        call PUTS
MAIN1:
        IF SDONLY                       ; (simulation build selftest_sd: only the SD card tests)
        call SDTEST
        ld a,(NFAIL)
        or a
        ld hl,S_NF+10
        jp nz,MNF
        ld hl,S_ALL+10
        jp MALL
        ENDIF
        ld ix,TESTS
MLOOP:  ld a,(ix+0)
        or (ix+1)
        jr z,MDONE
        push ix                         ; (RUNT ends in CLR32, which clears IX)
        call RUNT
        pop ix
        ld de,6
        add ix,de
        jr MLOOP
MDONE:  call SDTEST                     ; REV16: SD card (skipped without a card)
        ld hl,S_RAT1                    ; speed of the native mode against the Z80 and R800 modes (same sieve)
        call PUTS
        ldl bc,(TZ80)
        call RATIO
        ld hl,S_RAT2
        call PUTS
        ldl bc,(TR800)
        call RATIO                      ; (S_ALL / S_NF continue the line)
        ld a,(NFAIL)
        or a
        jr nz,MFAIL
        ld hl,S_ALL
MALL:   call PUTS
        ld a,(NTEST)
        ld l,a
        ld h,0
        ldl (DVAL),hl
        call PUTDEC
        ld hl,S_ALL2
        call PUTS
        ld a,2                          ; LED: all OK
        jr MEND
MFAIL:  ld hl,S_NF
MNF:    call PUTS
        ld a,(NFAIL)
        ld l,a
        ld h,0
        ldl (DVAL),hl
        call PUTDEC
        ld hl,S_NF2
        call PUTS
        ld a,4                          ; LED: failure
MEND:   out (ULED),a
        ld hl,S_KEY
        call PUTS
        in a,(UST)
        and 4
        ld b,a
MKEY:   in a,(UST)                      ; KEY2: any change of level runs the tests again
        and 4
        cp b
        jr z,MKEY
        ld hl,0
MDEB:   dec hl                          ; debounce
        ld a,h
        or l
        jr nz,MDEB
        jp MAIN
; RATIO: prints BC * 100 / TNAT as "N.NNx" (BC = clocks of the governed run)
RATIO:  ldl ax,bc
        ldl bc,100
        mltul lax,bc
        ldl bc,(TNAT)
        divul lde:lax,lbc
        ldl de,0
        ldl bc,100
        divul lde:lax,lbc
        ldl (DVAL),ax
        ld a,e
        push af
        call PUTDEC
        ld a,2Eh
        call PUTC
        pop af
        call PUT2
        ld a,78h
        jp PUTC

; ======================================================================== tests (return HL = result; CLR32 was called)
TESTS:  dw N_ID, T_ID, 0032h
        dw N_ALU, T_ALU, 0001h
        dw N_MUL, T_MUL, 0001h
        dw N_DIV, T_DIV, 0001h
        dw N_SDR, T_SDR, 0000h
        dw N_SIEVE, T_SIEVE, 1899
        dw N_CRC, T_CRC, EXP_CRC
        dw N_BUB, T_BUB, EXP_BUB
        dw N_FIB, T_FIB, 987
        dw N_MCP, T_MCP, EXP_MCP
        dw N_MULT, T_MULT, EXP_MULT
        dw N_MEGA, T_MEGA, 0B5Ah
        dw N_FPU, T_FPU, EXP_FPU
        dw N_Z80, T_Z80, 1899
        dw N_R800, T_R800, 1899
        dw 0

T_ID:   in a,(3Dh)
        ld l,a
        ld h,0
        ret

; 32-bit ALU: ADDL, SUBL, XORL, ANDL, ORL, shifts, compare (HL = 1 if all match)
T_ALU:  ldl hl,12345678h
        ldl bc,9ABCDEF0h
        addl hl,bc
        ldl de,0ACF13568h
        cmpl hl,de
        jrw nz,TFAIL
        subl hl,bc
        ldl de,12345678h
        cmpl hl,de
        jrw nz,TFAIL
        xorl hl,bc
        ldl de,88888888h
        cmpl hl,de
        jrw nz,TFAIL
        ldl hl,0F0F0F0F0h
        andl hl,bc
        ldl de,90B0D0F0h
        cmpl hl,de
        jrw nz,TFAIL
        orl hl,bc
        ldl de,9ABCDEF0h
        cmpl hl,de
        jrw nz,TFAIL
        shll hl
        ldl de,3579BDE0h
        cmpl hl,de
        jrw nz,TFAIL
        jr TOK
TFAIL:  call CLR32
        ld hl,0
        ret
TOK:    call CLR32
        ld hl,1
        ret

; MLTUL: DE:AX = AX * BC (64-bit product)
T_MUL:  ldl ax,12345678h
        ldl bc,9ABCDEF0h
        mltul lax,bc
        ldl hl,EXP_MUL_HI
        cmpl de,hl
        jrw nz,TFAIL
        ldl hl,EXP_MUL_LO
        cmpl ax,hl
        jrw nz,TFAIL
        jr TOK

; DIVUL LDE:LAX,LBC: LDE:LAX (64 bits) / LBC -> LAX quotient, LDE remainder
T_DIV:  ldl de,00000123h
        ldl ax,456789ABh
        ldl bc,9ABCDEF0h
        divul lde:lax,lbc
        ldl hl,EXP_DIV_Q
        cmpl ax,hl
        jrw nz,TFAIL
        ldl hl,EXP_DIV_R
        cmpl de,hl
        jrw nz,TFAIL
        jp TOK

; SDRAM: 32-bit words from 100000h to 800000h (7 MB; 64 KB in simulation), pattern address XOR 5A3C96E1h; HL = 0 if no error, else FFFFh
T_SDR:  ldl de,800000h
        in a,(UST)
        bit 7,a
        jr z,SDR1
        ldl de,110000h
SDR1:   ldl r0,5A3C96E1h
        ldl hl,100000h
SDRW:   ldl bc,hl
        xorl bc,r0
        ldl (hl),bc
        incl hl
        incl hl
        incl hl
        incl hl
        cmpl hl,de
        jrw nz,SDRW
        ldl r1,0
        ldl hl,100000h
SDRR:   ldl bc,(hl)
        ldl ax,hl
        xorl ax,r0
        cmpl bc,ax
        jrw z,SDRO
        incl r1
SDRO:   incl hl
        incl hl
        incl hl
        incl hl
        cmpl hl,de
        jrw nz,SDRR
        ldl (SDERR),r1
        ldl bc,0
        cmpl r1,bc
        jrw nz,TFAIL1
        call CLR32
        ld hl,0
        ret
TFAIL1: call CLR32
        ld hl,0FFFFh
        ret

; ---- benchmark programs (the same algorithms as sim/bench/bench.asm)
; sieve of Eratosthenes, 8190 flags, 1 pass: HL = 1899
T_SIEVE:
        ld hl,FLAGS
        ld de,FLAGS+1
        ld bc,8190
        ld (hl),1
        ldir
        ld ix,0
        ld hl,0
SLOOP:  ld de,FLAGS
        push hl
        add hl,de
        ld a,(hl)
        pop hl
        or a
        jr z,SNEXT
        push hl
        add hl,hl
        ld de,3
        add hl,de
        ex de,hl
        pop hl
        push hl
        add hl,de
SKILL:  ld a,h
        cp 20h
        jr nc,SKEND
        push hl
        ld bc,FLAGS
        add hl,bc
        ld (hl),0
        pop hl
        add hl,de
        jr SKILL
SKEND:  pop hl
        inc ix
SNEXT:  inc hl
        ld a,h
        cp 1Fh
        jr nz,SLOOP
        ld a,l
        cp 0FEh
        jr nz,SLOOP
        push ix
        pop hl
        ret

; CRC-16 CCITT (bitwise) of 1 KB at CRCBUF (byte i = i*37+11)
T_CRC:  ld hl,CRCBUF
        ld bc,1024
        ld e,11
CF:     ld (hl),e
        ld a,e
        add a,37
        ld e,a
        inc hl
        dec bc
        ld a,b
        or c
        jr nz,CF
        ld hl,CRCBUF
        ld bc,1024
        ld de,0FFFFh
CBYTE:  ld a,(hl)
        xor d
        ld d,a
        push bc
        ld b,8
CBIT:   sla e
        rl d
        jr nc,CNX
        ld a,d
        xor 10h
        ld d,a
        ld a,e
        xor 21h
        ld e,a
CNX:    djnz CBIT
        pop bc
        inc hl
        dec bc
        ld a,b
        or c
        jr nz,CBYTE
        ex de,hl
        ret

; bubble sort of 64 bytes (64 down to 1) + checksum sum(data[i] * (i+1))
T_BUB:  ld hl,BDATA
        ld b,64
        ld a,64
BI:     ld (hl),a
        inc hl
        dec a
        djnz BI
        ld c,63
BO:     ld hl,BDATA
        ld b,c
BN:     ld a,(hl)
        inc hl
        cp (hl)
        jr c,BOK
        jr z,BOK
        ld d,(hl)
        ld (hl),a
        dec hl
        ld (hl),d
        inc hl
BOK:    djnz BN
        dec c
        jr nz,BO
        ld hl,0
        ld ix,BDATA
        ld b,64
        ld de,0
BCK:    inc de
        ld a,(ix+0)
        push bc
        ld b,a
BMUL:   add hl,de
        djnz BMUL
        pop bc
        inc ix
        djnz BCK
        ret

; recursive Fibonacci fib(16) = 987
T_FIB:  ld hl,16
FIB:    ld a,h
        or a
        jr nz,FREC
        ld a,l
        cp 2
        ret c
FREC:   dec hl
        push hl
        call FIB
        ex (sp),hl
        dec hl
        call FIB
        pop de
        add hl,de
        ret

; memory copy: 4 KB pattern (byte i = i*13+7) LDIR 8000h -> 9000h, byte loop 2 KB 9000h -> 0A000h, 16-bit sum of 0A000h..0A7FFh
T_MCP:  ld hl,MSRC
        ld bc,4096
        ld e,7
MF:     ld (hl),e
        ld a,e
        add a,13
        ld e,a
        inc hl
        dec bc
        ld a,b
        or c
        jr nz,MF
        ld hl,MSRC
        ld de,9000h
        ld bc,4096
        ldir
        ld hl,9000h
        ld de,0A000h
        ld bc,2048
MCP1:   ld a,(hl)
        ld (de),a
        inc hl
        inc de
        dec bc
        ld a,b
        or c
        jr nz,MCP1
        ld hl,0A000h
        ld bc,2048
        ld de,0
MSUM:   ld a,(hl)
        add a,e
        ld e,a
        jr nc,MSN
        inc d
MSN:    inc hl
        dec bc
        ld a,b
        or c
        jr nz,MSUM
        ex de,hl
        ret

; 16 x 16 shift-and-add multiply, 256 products: HL = low 16 bits of the sum
T_MULT: ld ix,0
        ld bc,1234h
        ld iy,256
PLP:    push bc
        ld de,0ABCh
        ld hl,0
        ld a,16
PBIT:   add hl,hl
        rl c
        rl b
        jr nc,PN
        add hl,de
PN:     dec a
        jr nz,PBIT
        ex de,hl
        add ix,de
        pop bc
        inc bc
        dec iy
        ld a,iyh
        or iyl
        jr nz,PLP
        push ix
        pop hl
        ret

; code fetched from MegaRAM bank 5 (physical 400000h + 5 * 2000h = 40A000h), page 1 in slot 2, bank register at 6000h: HL = 0B5Ah
T_MEGA: ldl hl,40A000h
        ld de,MCODE
        ld b,MCODEN
MG1:    ld a,(de)
        ld (hl),a
        incl hl
        inc de
        djnz MG1
        ldl ax,4
        mtcr 17                         ; invalidate both caches
        call CLR32
        ld a,0FBh
        out (0A8h),a                    ; page 1 (4000h-7FFFh): slot 2 (MegaRAM); pages 0, 2, 3: slot 3
        ld a,5
        ld (6000h),a                    ; MegaRAM bank of 4000h-5FFFh = 5
        call 4000h
        ld a,0FFh
        out (0A8h),a
        ret
MCODE:  ld hl,0B5Ah
        ret
MCODEN  equ $ - MCODE

; REV12h mini-FPU (MSX BCD doubles): harmonic sum 1/1 + 1/2 + ... + 1/200, 14 digits; HL = XOR of the 4 words of the MSX double
T_FPU:  finit
        fldz                            ; sum
        fldz                            ; k
        ld b,200
FPL:    fld1                            ; [1, k, sum]
        fadd st0,st1                    ; [k+1, k, sum]
        fxch st1                        ; [k, k+1, sum]
        fstp st0                        ; [k+1, sum]
        fld1                            ; [1, k, sum]
        fdiv st0,st1                    ; [1/k, k, sum]
        fadd st0,st2                    ; [sum + 1/k, k, sum]
        fstp st2                        ; [k, sum']
        djnz FPL
        fstp st0                        ; [sum]
        ld hl,FBUF
        fspm (hl)                       ; 8 bytes, pops
        ld hl,(FBUF)
        ld de,(FBUF+2)
        call XORHD
        ld de,(FBUF+4)
        call XORHD
        ld de,(FBUF+6)
XORHD:  ld a,h
        xor d
        ld h,a
        ld a,l
        xor e
        ld l,a
        ret
FBUF:   db 0,0,0,0,0,0,0,0

; the sieve in Z80 mode and in R800 mode (governed: the original instruction timing at 3.6 MHz)
T_Z80:  ld a,20h                        ; Z80, DRAM
        call GOVERN
        call T_SIEVE
        push hl
        call NATIVE
        pop hl
        ret
T_R800: ld a,00h                        ; R800, DRAM
        call GOVERN
        call T_SIEVE
        push hl
        call NATIVE
        pop hl
        ret

; ======================================================================== SD card (REV16)
; Not counted as a failure when no card answers. With a card: initialization (type, capacity, OCR), file system (MBR / GPT /
; no partition table; FAT12/16, FAT32, exFAT), read of 64 sectors (32 KB) with its speed, and a write test on sector 1 (saved,
; written with a pattern, read back, restored, checked) only on an MBR card whose first partition starts after sector 1.
SDTEST: in a,(UST)                      ; clock in kHz (as the banner)
        ld hl,27000
        bit 5,a
        jr nz,SDF1
        ld hl,36000
        bit 4,a
        jr nz,SDF1
        ld hl,57375
        bit 6,a
        jr nz,SDF1
        ld hl,43200
SDF1:   ld (SFREQ),hl
        ld hl,0
        ld (SFREQ+2),hl
        ld hl,N_SDC
        call PUTS
        call SDINIT
        cp 0FFh
        jr nz,SDT1
        ld hl,S_SDNO
        call PUTS
        call CRLF
        jp SDDIAG                       ; no answer: show what the pins do
SDT1:   or a
        jr nz,SDT1A
        ld hl,S_FAIL                    ; does not initialize: the command and R1 that stopped it
        call PUTS
        ld hl,S_SP2
        call PUTS
        ld hl,S_SDFI
        call PUTS
        ld a,(SCMD)
        call PUT2
        ld hl,S_R1
        call PUTS
        ld a,(SDLR)
        call PHEX8
        ld a,68h
        call PUTC
        call CRLF
        ld hl,NFAIL
        inc (hl)
        ld hl,NTEST
        inc (hl)
        ret
SDT1A:
        call SDOK
        ld a,(SDTY)
        ld hl,S_TV1
        cp 1
        jr z,SDT2
        ld hl,S_TV2
        cp 2
        jr z,SDT2
        ld hl,S_THC
SDT2:   call PUTS
        call SDCSDR
        jr nz,SDT3
        call SDCAP
        ld hl,S_COM
        call PUTS
        call PUTDEC
        ld hl,S_MB
        call PUTS
SDT3:   ld hl,S_OCR
        call PUTS
        ld hl,SDOCR
        ld b,4
SDT4:   ld a,(hl)
        call PHEX8
        inc hl
        djnz SDT4
        call CRLF
        ld hl,NTEST
        inc (hl)
; ---- file system
        ld hl,N_SDF
        call PUTS
        call SDFSD
        or a
        jp z,SDFAIL
        ld (SFST),a
        call SDOK
        ld a,(SFST)
        ld hl,S_EXF2
        cp 3
        jr z,SDT6
        ld hl,S_F32N
        cp 2
        jr z,SDT5
        ld hl,S_F16N
        call PUTS
        ld hl,SDBUF+2Bh
        jr SDT5A
SDT5:   call PUTS
        ld hl,SDBUF+47h
SDT5A:  ld a,22h
        call PUTC
        ld b,11
SDT5B:  ld a,(hl)
        call PUTC
        inc hl
        djnz SDT5B
        ld a,22h
        call PUTC
        jr SDT7
SDT6:   call PUTS
SDT7:   ld hl,S_LBA
        call PUTS
        ldl hl,(SVBR)
        ldl (DVAL),hl
        call PUTDEC
        ld hl,S_NOPT
        ld a,(SVBR)
        ld b,a
        ld a,(SVBR+1)
        or b
        ld b,a
        ld a,(SVBR+2)
        or b
        ld b,a
        ld a,(SVBR+3)
        or b
        jr z,SDT8
        ld hl,S_MBR
        ld a,(SGPT)
        or a
        jr z,SDT8
        ld hl,S_GPT
SDT8:   call PUTS
        call CRLF
        ld hl,NTEST
        inc (hl)
; ---- read speed: 64 sectors from the first one of the volume
        ld hl,N_SDR2
        call PUTS
        ld hl,(SVBR)
        ld (SLBA),hl
        ld hl,(SVBR+2)
        ld (SLBA+2),hl
        call TSTART
        ld a,64
        ld (SDCNT),a
SDRL:   ld hl,SDBUF
        call SDRD
        ld hl,S_ERD
        jp nz,SDFAIL
        ldl hl,(SLBA)
        incl hl
        ldl (SLBA),hl
        call CLR32
        ld a,(SDCNT)
        dec a
        ld (SDCNT),a
        jr nz,SDRL
        call TSTOP
        call SDOK
        ld hl,S_CLK+2
        call PUTS
        ldl hl,(TEL)
        ldl (DVAL),hl
        call PUTDEC
        ld hl,S_SPD
        call PUTS
        ldl ax,(SFREQ)                  ; KB/s = 32 KB x f(kHz) x 1000 / clocks
        ldl bc,32000
        mltul lax,bc
        ldl bc,(TEL)
        divul lde:lax,lbc
        ldl (DVAL),ax
        call PUTDEC
        ld hl,S_KBS
        call PUTS
        call CRLF
        ld hl,NTEST
        inc (hl)
; ---- write test on sector 1 (MBR card, first partition after sector 1)
        ld hl,N_SDW
        call PUTS
        ld a,(SGPT)
        or a
        jr nz,SDWS
        ld hl,(SVBR+2)
        ld a,h
        or l
        jr nz,SDW1
        ld hl,(SVBR)
        ld de,2
        or a
        sbc hl,de
        jr nc,SDW1
SDWS:   ld hl,S_SKIP
        call PUTS
        jp CRLF
SDW1:   ld hl,1
        ld (SLBA),hl
        ld hl,0
        ld (SLBA+2),hl
        ld hl,SDSAV                     ; save
        call SDRD
        ld hl,S_ERD
        jp nz,SDFAIL
        ld hl,SDBUF                     ; pattern
        ld bc,512
        ld e,5Ah
SDW2:   ld (hl),e
        ld a,e
        add a,7
        ld e,a
        inc hl
        dec bc
        ld a,b
        or c
        jr nz,SDW2
        ld hl,SDBUF
        call SDWR
        ld hl,S_EWR
        jp nz,SDWRS
        ld hl,SDBUF                     ; clear, read back, compare
        ld bc,512
SDW3:   ld (hl),0
        inc hl
        dec bc
        ld a,b
        or c
        jr nz,SDW3
        ld hl,SDBUF
        call SDRD
        ld hl,S_ERD
        jp nz,SDWRS
        ld hl,SDBUF
        ld bc,512
        ld e,5Ah
SDW4:   ld a,(hl)
        cp e
        jr nz,SDW5
        ld a,e
        add a,7
        ld e,a
        inc hl
        dec bc
        ld a,b
        or c
        jr nz,SDW4
        ld hl,0                         ; HL = 0: pattern ok
        jr SDW6
SDW5:   ld hl,S_ECMP
SDW6:   ld (SDRES),hl
        call SDREST                     ; restore sector 1 and check it
        jr z,SDW7
        ld hl,S_EREST
        jp SDFAIL
SDW7:   ld hl,(SDRES)
        ld a,h
        or l
        jp nz,SDFAIL
        call SDOK
        ld hl,S_WOK
        call PUTS
        call CRLF
        ld hl,NTEST
        inc (hl)
        ret
SDWRS:  push hl                         ; error after the save: restore, then report
        call SDREST
        pop hl
        jp SDFAIL
SDREST: ld hl,1                         ; Z = sector 1 restored from SDSAV and read back equal
        ld (SLBA),hl
        ld hl,0
        ld (SLBA+2),hl
        ld hl,SDSAV
        call SDWR
        ret nz
        ld hl,SDBUF
        call SDRD
        ret nz
        ld hl,SDBUF
        ld de,SDSAV
        ld bc,512
SDRS1:  ld a,(de)
        cp (hl)
        ret nz
        inc hl
        inc de
        dec bc
        ld a,b
        or c
        jr nz,SDRS1
        ret
SDOK:   ld hl,S_OK
        jp PUTS
SDFAIL: push hl                         ; HL = reason
        ld hl,S_FAIL
        call PUTS
        ld hl,S_SP2
        call PUTS
        pop hl
        call PUTS
        call CRLF
        ld hl,NFAIL
        inc (hl)
        ld hl,NTEST
        inc (hl)
        ret

; SDDIAG: diagnostics when CMD0 gets no answer: MISO level with CS high / low (CTRL b6), and the 16 bytes that follow CMD0
; at 300 kHz, at 70 kHz and with CS low during the initial clocks
SDDIAG: ld hl,S_DG6                     ; the SPI registers answer?
        call PUTS
        ld a,0A5h
        out (SPIV),a
        in a,(SPIV)
        call PHEX8
        ld hl,S_DG7
        call PUTS
        ld a,81h
        out (SPIC),a
        in a,(SPIC)
        call PHEX8
        xor a
        out (SPIC),a
        ld hl,S_DG8                     ; one byte at DIV 255: 8 x 2 x 256 = 4,096 clocks if the SPI master runs
        call PUTS
        ld a,0FFh
        out (SPIV),a
        call TSTART
        call SPIFF
        call TSTOP
        ldl hl,(TEL)
        ldl (DVAL),hl
        call PUTDEC
        ld hl,S_DG9
        call PUTS
        call CRLF
        ld hl,S_DG1
        call PUTS
        xor a
        out (SPIC),a
        call DGWAIT
        call DGMISO
        ld hl,S_DG2
        call PUTS
        ld a,1
        out (SPIC),a
        call DGWAIT
        call DGMISO
        xor a
        out (SPIC),a
        call CRLF
        ld hl,S_DG3                     ; 300 kHz
        ld a,59
        ld c,0
        call DGCMD0
        ld hl,S_DG4                     ; 70 kHz
        ld a,0FFh
        ld c,0
        call DGCMD0
        ld hl,S_DG5                     ; CS low during the clocks
        ld a,59
        ld c,1
        call DGCMD0
        xor a
        out (SPIC),a
        ret
DGWAIT: ld b,0
DGW1:   djnz DGW1
        ret
DGMISO: in a,(SPIC)
        and 40h
        ld a,30h
        jr z,DGM1
        inc a
DGM1:   jp PUTC
; DGCMD0: HL = label, A = DIV, C = CS during the 160 clocks
DGCMD0: push af
        push bc
        call PUTS
        pop bc
        pop af
        out (SPIV),a
        ld a,c
        out (SPIC),a
        ld b,20
DGC1:   call SPIFF
        djnz DGC1
        call CSON
        call SPIFF
        ld a,40h
        call SPIX
        xor a
        call SPIX
        xor a
        call SPIX
        xor a
        call SPIX
        xor a
        call SPIX
        ld a,95h
        call SPIX
        ld b,16
DGC2:   call SPIFF
        call PHEX8
        ld a,20h
        call PUTC
        djnz DGC2
        xor a
        out (SPIC),a
        call SPIFF
        jp CRLF

; SDFSD: A = file system of the card (1 FAT12/16, 2 FAT32, 3 exFAT; SVBR, SGPT, SDBUF = boot sector) or A = 0 and HL = reason
SDFSD:  xor a
        ld (SGPT),a
        ld hl,0
        ld (SVBR),hl
        ld (SVBR+2),hl
        ld (SLBA),hl
        ld (SLBA+2),hl
        ld hl,SDBUF
        call SDRD
        ld hl,S_ERD
        jp nz,SFF
        call SIG55
        ld hl,S_ESIG
        jp nz,SFF
        call FSCHK                      ; a boot sector at 0: no partition table
        or a
        ret nz
        ld a,(SDBUF+1C2h)
        or a
        ld hl,S_EPART
        jr z,SFF
        cp 0EEh
        jr z,SFG
        ld hl,(SDBUF+1C6h)
        ld (SVBR),hl
        ld hl,(SDBUF+1C8h)
        ld (SVBR+2),hl
        jr SFV
SFG:    ld a,1                          ; GPT: header at LBA 1, first entry of the partition array
        ld (SGPT),a
        ld hl,1
        ld (SLBA),hl
        ld hl,SDBUF
        call SDRD
        ld hl,S_ERD
        jr nz,SFF
        ld hl,(SDBUF+48h)
        ld (SLBA),hl
        ld hl,(SDBUF+4Ah)
        ld (SLBA+2),hl
        ld hl,SDBUF
        call SDRD
        ld hl,S_ERD
        jr nz,SFF
        ld hl,(SDBUF+20h)
        ld (SVBR),hl
        ld hl,(SDBUF+22h)
        ld (SVBR+2),hl
SFV:    ld hl,(SVBR)
        ld (SLBA),hl
        ld hl,(SVBR+2)
        ld (SLBA+2),hl
        ld hl,SDBUF
        call SDRD
        ld hl,S_ERD
        jr nz,SFF
        call SIG55
        ld hl,S_ESIG
        jr nz,SFF
        call FSCHK
        or a
        ret nz
        ld hl,S_EFS
SFF:    xor a
        ret
SIG55:  ld a,(SDBUF+1FEh)
        cp 55h
        ret nz
        ld a,(SDBUF+1FFh)
        cp 0AAh
        ret
FSCHK:  ld hl,SDBUF+3
        ld de,S_EXFS
        ld b,8
        call MEMCMP
        ld a,3
        ret z
        ld hl,SDBUF+52h
        ld de,S_F32S
        ld b,8
        call MEMCMP
        ld a,2
        ret z
        ld hl,SDBUF+36h
        ld de,S_F16S
        ld b,4
        call MEMCMP
        ld a,1
        ret z
        xor a
        ret
MEMCMP: ld a,(de)
        cp (hl)
        ret nz
        inc hl
        inc de
        djnz MEMCMP
        ret

; SDCAP: DVAL = capacity in MB, from the CSD
SDCAP:  ld hl,0
        ld (DVAL+2),hl
        ld a,(SDCSD)
        and 0C0h
        jr z,SDC1
        ld a,(SDCSD+9)                  ; CSD v2: (C_SIZE + 1) x 512 KB
        ld (DVAL),a
        ld a,(SDCSD+8)
        ld (DVAL+1),a
        ld a,(SDCSD+7)
        and 3Fh
        ld (DVAL+2),a
        ldl hl,(DVAL)
        incl hl
        shrl hl
        ldl (DVAL),hl
        jp CLR32
SDC1:   ld a,(SDCSD+6)                  ; CSD v1: (C_SIZE + 1) << (C_SIZE_MULT + 2 + READ_BL_LEN) bytes
        and 3
        ld h,a
        ld a,(SDCSD+7)
        ld l,a
        add hl,hl
        add hl,hl
        ld a,(SDCSD+8)
        rlca
        rlca
        and 3
        or l
        ld l,a
        inc hl
        ld a,(SDCSD+9)
        and 3
        add a,a
        ld b,a
        ld a,(SDCSD+10)
        rlca
        and 1
        or b
        add a,2
        ld b,a
        ld a,(SDCSD+5)
        and 0Fh
        add a,b
        ld b,a
        ld a,20
        sub b                           ; MB = (C_SIZE + 1) >> (20 - shift)
        jr z,SDC3
        jr c,SDC3
        ld b,a
SDC2:   srl h
        rr l
        djnz SDC2
SDC3:   ld (DVAL),hl
        ret

; ---- SD card in SPI mode (as sdfs/diskio_spi.c)
SPIFF:  ld a,0FFh
SPIX:   out (SPID),a                    ; A out, A in
SPIW:   in a,(SPIC)
        and 2
        jr nz,SPIW
        in a,(SPID)
        ret
CSON:   ld a,1
        out (SPIC),a
        ret
CSOFF:  xor a
        out (SPIC),a
        jr SPIFF
WREADY: ld bc,0                         ; Z = the card answers FFh (not busy)
WRY1:   call SPIFF
        cp 0FFh
        ret z
        dec bc
        ld a,b
        or c
        jr nz,WRY1
        inc a
        ret
ARG0:   ld hl,0
        ld (SARG),hl
        ld (SARG+2),hl
        ret
TMRDEC: ld hl,(SDTMR)
        dec hl
        ld (SDTMR),hl
        ld a,h
        or l
        ret
GET4:   ld b,4
GT1:    call SPIFF
        ld (hl),a
        inc hl
        djnz GT1
        ret
; SDCMD: A = command, SARG = argument -> A = R1 (FFh: no answer)
SDCMD:  ld (SCMD),a
        call CSOFF
        call CSON
        ld a,(SCMD)
        or a
        jr z,SC0
        call WREADY
        ld a,0FFh
        ld (SDLR),a
        ret nz
SC0:    ld a,(SCMD)
        or 40h
        call SPIX
        ld a,(SARG+3)
        call SPIX
        ld a,(SARG+2)
        call SPIX
        ld a,(SARG+1)
        call SPIX
        ld a,(SARG)
        call SPIX
        ld a,(SCMD)
        ld c,95h
        or a
        jr z,SC1
        ld c,87h
        cp 8
        jr z,SC1
        ld c,1
SC1:    ld a,c
        call SPIX
        ld b,10
SC2:    call SPIFF
        ld (SDLR),a
        bit 7,a
        ret z
        djnz SC2
        ret
; SDACMD: A = command (bit 7 set): CMD55, then the command
SDACMD: and 7Fh
        ld (SCMD2),a
        ld hl,(SARG)
        push hl
        ld hl,(SARG+2)
        push hl
        call ARG0
        ld a,55
        call SDCMD
        pop hl
        ld (SARG+2),hl
        pop hl
        ld (SARG),hl
        cp 2
        ret nc
        ld a,(SCMD2)
        jp SDCMD
; SDINIT: A = card type (1 SD v1, 2 SD v2, 3 SDHC/SDXC), 0 = the card does not initialize, FFh = no card
SDINIT: ld a,59                         ; about 300 kHz
        out (SPIV),a
        xor a
        out (SPIC),a
        ld b,20
SDI1:   call SPIFF                      ; 160 clocks with CS high (at least 74)
        djnz SDI1
        ld a,10                         ; CMD0 up to 10 times (some cards answer only to a later one)
        ld (SDCNT),a
SDI0:   call ARG0
        xor a
        call SDCMD
        cp 1
        jr z,SDI2
        ld a,(SDCNT)
        dec a
        ld (SDCNT),a
        jr nz,SDI0
        ld a,(SDLR)
        cp 0FFh
        jp z,SDIX
        jp SDIF
SDI2:   ld hl,01AAh
        ld (SARG),hl
        ld a,8
        call SDCMD
        cp 1
        jp nz,SDIV1
        ld hl,SDOCR
        call GET4
        ld a,(SDOCR+2)
        cp 1
        jp nz,SDIF
        ld a,(SDOCR+3)
        cp 0AAh
        jp nz,SDIF
        ld hl,20000
        ld (SDTMR),hl
SDIA:   call ARG0                       ; ACMD41 with HCS
        ld a,40h
        ld (SARG+3),a
        ld a,80h+41
        call SDACMD
        or a
        jr z,SDI3
        call TMRDEC
        jr nz,SDIA
        jp SDIF
SDI3:   call ARG0
        ld a,58
        call SDCMD
        or a
        jp nz,SDIF
        ld hl,SDOCR
        call GET4
        ld a,(SDOCR)
        and 40h
        ld a,2
        jp z,SDI5
        ld a,3
        jp SDI5
SDIV1:  ld hl,20000
        ld (SDTMR),hl
SDIB:   call ARG0
        ld a,80h+41
        call SDACMD
        or a
        jr z,SDI4
        call TMRDEC
        jr nz,SDIB
        jp SDIF
SDI4:   ld hl,512
        ld (SARG),hl
        ld a,16
        call SDCMD
        or a
        jp nz,SDIF
        ld hl,0
        ld (SDOCR),hl
        ld (SDOCR+2),hl
        ld a,1
SDI5:   ld (SDTY),a
        ld b,0
        cp 3
        jr nz,SDI6
        inc b
SDI6:   ld a,b
        ld (SDHC),a
        xor a
        out (SPIV),a                    ; clk / 2
        call CSOFF
        ld a,(SDTY)
        ret
SDIF:   xor a
SDIX:   push af
        call CSOFF
        pop af
        ret
; SDTOK: waits for the data token; HL = destination, BC = bytes; Z = ok (then 2 CRC bytes are skipped and CS released)
SDTOK:  push bc
        ld bc,0
STK1:   call SPIFF
        cp 0FFh
        jr nz,STK2
        dec bc
        ld a,b
        or c
        jr nz,STK1
        pop bc
        jp SDE
STK2:   pop bc
        cp 0FEh
        jp nz,SDE
STK3:   call SPIFF
        ld (hl),a
        inc hl
        dec bc
        ld a,b
        or c
        jr nz,STK3
        call SPIFF
        call SPIFF
        call CSOFF
        xor a
        ret
SDE:    call CSOFF
        ld a,1
        or a
        ret
SDCSDR: call ARG0                       ; CSD -> SDCSD; Z = ok
        ld a,9
        call SDCMD
        or a
        jr nz,SDE
        ld hl,SDCSD
        ld bc,16
        jr SDTOK
SDLBA:  ldl de,(SLBA)                   ; SARG = sector (SDHC) or byte address
        ld a,(SDHC)
        or a
        jp nz,SDL1
        mltl de,de,512
SDL1:   ldl (SARG),de
        jp CLR32
SDRD:   ld (SBUF),hl                    ; reads sector SLBA to HL; Z = ok
        call SDLBA
        ld a,17
        call SDCMD
        or a
        jr nz,SDE
        ld hl,(SBUF)
        ld bc,512
        jr SDTOK
SDWR:   ld (SBUF),hl                    ; writes HL to sector SLBA; Z = ok
        call SDLBA
        ld a,24
        call SDCMD
        or a
        jr nz,SDE
        call SPIFF
        ld a,0FEh
        call SPIX
        ld hl,(SBUF)
        ld bc,512
SW1:    ld a,(hl)
        call SPIX
        inc hl
        dec bc
        ld a,b
        or c
        jp nz,SW1
        call SPIFF
        call SPIFF
        call SPIFF
        and 1Fh
        cp 5
        jp nz,SDE
        call WREADY
        jp nz,SDE
        call CSOFF
        xor a
        ret

; ---- strings
S_BAN:  db 13,10,"R8032 self-test (R8032-REV16) - Tang Nano 20K, ",0
S_F27:  db "27 MHz",13,10,0
S_F36:  db "36 MHz",13,10,0
S_F43:  db "43.2 MHz",13,10,0
S_F57:  db "57.4 MHz",13,10,0
S_SIM:  db "(simulation: short SDRAM test)",13,10,0
S_OK:   db "  OK  ",0
S_FAIL: db "  FAIL",0
S_RES:  db "  result=",0
S_CLK:  db "  clocks=",0
S_RAT1: db "native sieve speed: ",0
S_RAT2: db " Z80 mode, ",0
S_ALL:  db " R800 mode",13,10,"RESULT: ALL OK (",0
S_ALL2: db " tests)",13,10,0
S_NF:   db " R800 mode",13,10,"RESULT: ",0
S_NF2:  db " FAILED",13,10,0
S_KEY:  db "Press KEY2 to run again, KEY1 to restart.",13,10,0
N_ID:   db "ID port 3DH (32H)   ",0
N_ALU:  db "ALU 32-bit          ",0
N_MUL:  db "MLTUL 32x32->64     ",0
N_DIV:  db "DIVUL 64/32         ",0
N_SDR:  db "SDRAM 7 MB          ",0
N_SIEVE: db "sieve (native)      ",0
N_CRC:  db "CRC-16 1 KB         ",0
N_BUB:  db "bubble sort 64      ",0
N_FIB:  db "fib(16) recursive   ",0
N_MCP:  db "memory copy 6 KB    ",0
N_MULT: db "multiply 16x16 x256 ",0
N_MEGA: db "MegaRAM code fetch  ",0
N_Z80:  db "sieve (Z80 mode)    ",0
N_R800: db "sieve (R800 mode)   ",0
N_FPU:  db "BCD FPU sum 1/k x200",0
N_SDC:  db "SD card             ",0
N_SDF:  db "SD file system      ",0
N_SDR2: db "SD read 32 KB       ",0
N_SDW:  db "SD write sector 1   ",0
S_SDNO: db "  --    no card (no answer to CMD0, MISO = FFh; SD tests skipped)",0
S_SDFI: db "the card does not initialize: CMD",0
S_R1:   db " R1=",0
S_DG6:  db "SD diag             SPI DIV A5h -> ",0
S_DG7:  db "h, CTRL 81h -> ",0
S_DG8:  db "h, 1 byte at DIV 255: ",0
S_DG9:  db " clocks (~4100)",0
S_DG1:  db "SD diag             MISO pin: CS high ",0
S_DG2:  db ", CS low ",0
S_DG3:  db "SD diag  CMD0 300 kHz:     ",0
S_DG4:  db "SD diag  CMD0 70 kHz:      ",0
S_DG5:  db "SD diag  CMD0 CS low init: ",0
S_SP2:  db "  ",0
S_TV1:  db "SD v1",0
S_TV2:  db "SD v2 (SDSC)",0
S_THC:  db "SDHC/SDXC",0
S_COM:  db ", ",0
S_MB:   db " MB",0
S_OCR:  db ", OCR ",0
S_EXF2: db "exFAT",0
S_F32N: db "FAT32 ",0
S_F16N: db "FAT12/16 ",0
S_EXFS: db "EXFAT   "
S_F32S: db "FAT32   "
S_F16S: db "FAT1"
S_LBA:  db ", volume at sector ",0
S_NOPT: db " (no partition table)",0
S_MBR:  db " (MBR)",0
S_GPT:  db " (GPT)",0
S_SPD:  db "  (",0
S_KBS:  db " KB/s)",0
S_SKIP: db "  --    skipped (no free sector before the partition)",0
S_WOK:  db "written, read back and restored",0
S_ERD:  db "read error",0
S_EWR:  db "write error",0
S_ECMP: db "data read back differs",0
S_EREST: db "COULD NOT RESTORE SECTOR 1",0
S_ESIG: db "no 55AAh boot signature",0
S_EPART: db "empty partition table",0
S_EFS:  db "no FAT12/16, FAT32 or exFAT file system",0
        end
