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
FMASK   equ VARS+14                     ; T_FNEW: classes that failed
TTAB    equ VARS+64                     ; 32-bit clocks of every test (index = test number)
TNAT    equ TTAB+5*4                    ; native sieve (test 5)
TZ80    equ TTAB+13*4                   ; Z80-mode sieve (test 13; REV12n: after the FPU test)
TR800   equ TTAB+14*4                   ; R800-mode sieve (test 14)
SDERR   equ VARS+28                     ; 32-bit SDRAM error count
VEC     equ VARS+32                     ; routine of the current test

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
MAIN1:  ld ix,TESTS
MLOOP:  ld a,(ix+0)
        or (ix+1)
        jr z,MDONE
        push ix                         ; (RUNT ends in CLR32, which clears IX)
        call RUNT
        pop ix
        ld de,6
        add ix,de
        jr MLOOP
MDONE:  ld hl,S_RAT1                    ; speed of the native mode against the Z80 and R800 modes (same sieve)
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
        call PUTS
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
        call PUTS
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
        dw N_FNEW, T_FNEW, 0000h        ; fpsd branch: last, so TZ80 / TR800 keep their indexes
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
        jr TOK

; SDRAM: 32-bit words from 100000h to 800000h (7 MB; 64 KB in simulation), pattern address XOR 5A3C96E1h; HL = 0 if no error, else FFFFh
T_SDR:  ldl de,800000h
        in a,(UST)
        bit 7,a
        jr z,SDR1
        ldl de,110000h
SDR1:   ldl ix,5A3C96E1h
        ldl hl,100000h
SDRW:   ldl bc,hl
        xorl bc,ix
        ldl (hl),bc
        incl hl
        incl hl
        incl hl
        incl hl
        cmpl hl,de
        jrw nz,SDRW
        ldl iy,0
        ldl hl,100000h
SDRR:   ldl bc,(hl)
        ldl ax,hl
        xorl ax,ix
        cmpl bc,ax
        jrw z,SDRO
        incl iy
SDRO:   incl hl
        incl hl
        incl hl
        incl hl
        cmpl hl,de
        jrw nz,SDRR
        ldl (SDERR),iy
        ldl bc,0
        cmpl iy,bc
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
; fpsd branch: FADDK / FSUBK / FPSDL / FPSDV against bcd_model.py (FNEW.INC). HL = classes that failed: bit 0 FADDK, 1 FSUBK, 2 FPSDL, 3 FPSDV
T_FNEW: xor a
        ld (FMASK),a
        ld ix,FCASES
FNL:    ld a,(ix+0)
        cp 0FFh
        jr z,FNE
        finit
        push ix
        pop hl
        ld de,3
        add hl,de
        fldm (hl)                       ; X
        ld de,8
        add hl,de
        fldm (hl)                       ; Y X
        ld a,(ix+0)                     ; stub address
        add a,a
        ld e,a
        ld d,0
        ld hl,FSTUB
        add hl,de
        ld e,(hl)
        inc hl
        ld d,(hl)
        ld a,(ix+2)                     ; A = k
        call JPDE
        ld (FRES+16),a                  ; A after the instruction
        ld hl,FRES
        fstm (hl)                       ; ST0
        fld st1
        ld hl,FRES+8
        fstm (hl)                       ; ST1
        push ix
        pop hl
        ld de,19
        add hl,de                       ; expected
        ld de,FRES
        ld b,17
FNC:    ld a,(de)
        cp (hl)
        jr nz,FNX
        inc hl
        inc de
        djnz FNC
        jr FNN
FNX:    ld a,(FMASK)
        or (ix+1)
        ld (FMASK),a
FNN:    ld de,36
        add ix,de
        jr FNL
FNE:    finit
        ld a,(FMASK)
        ld l,a
        ld h,0
        ret
JPDE:   push de
        ret
FSTUB:  dw FS0, FS1, FS2, FS3, FS4, FS5, FS6, FS7
FS0:    faddk st0,st0
        ret
FS1:    faddk st0,st1
        ret
FS2:    fsubk st0,st0
        ret
FS3:    fsubk st0,st1
        ret
FS4:    fpsdl st0,st0
        ret
FS5:    fpsdl st0,st1
        ret
FS6:    fpsdv st0,st0
        ret
FS7:    fpsdv st0,st1
        ret
FRES:   ds 17
FCASES:
        include "FNEW.INC"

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

; ---- strings
S_BAN:  db 13,10,"R8032 self-test (R8032-REV12) - Tang Nano 20K, ",0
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
N_FNEW: db "FADDK/FSUBK/FPSD x34",0
        end
