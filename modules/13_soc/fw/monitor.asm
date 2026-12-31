; monitor.asm - R8032 monitor (v1, Z80 code; 32-bit DMA words). Runs from SDRAM 0 (copied from the buffer at boot).
; Uses only instructions that the REV48 core already executes (no CB, HALT, RST, DAA, ADD HL,rr, PUSH/POP AF).
; MSX<->R8032 protocol: see the datasheet (format: OP, SEQ, parameters / response: OP|80, SEQ, ST, data).
; ST: 00 ok | 01 unknown OP | 02 invalid parameter | 03 misaligned / unsupported address | 04 DMA error | 05 unsupported EXEC mode
;     06 SD service not loaded (REV16)
; REV16: lines starting with ".r" are R8032 instructions assembled by asmref.py (R8032AS syntax; equ names of this file are substituted).
FDATA  equ 0E8h
FSTAT  equ 0E9h
FLENL  equ 0EAh
FLENH  equ 0EBh
FFLG   equ 0ECh
DSTAT  equ 0EEh
SCR_S  equ 2100h      ; 8 aligned bytes: physical source of the DMA (bytes 4..7 = 0)
SCR_D  equ 2108h      ; physical destination of the DMA
SCR_C  equ 2110h      ; DMA CTRL: [0..1] = 32-bit words, [3] = 80h (START), rest 0
V_ADDR equ 2120h      ; 4 bytes
V_REM  equ 2124h      ; 4 bytes
V_CRC  equ 2128h
V_N    equ 212Ah
V_OFF  equ 212Ch
V_W    equ 212Eh
V_SIZE equ 2130h
V_LEN  equ 2132h
V_TMP  equ 2134h
V_EXIT equ 2138h      ; 8 aligned bytes
V_DMA  equ 2140h      ; 1 = DMA present (detected at start), 0 = copies by the CPU (R8032_NO_DMA builds)
V_WIN  equ 2141h      ; REV12q: 1 = the board wires the MSX window (port EDh reads 57h); the CPU reaches the buffer at 800000h
MSGB   equ 2200h      ; received message (up to 2048 bytes)
STG    equ 3000h      ; DMA staging area (2 KB)
STACK  equ 2FF0h
TLO    equ 0800h      ; CRC table, low byte (256-aligned)
THI    equ 0900h      ; CRC table, high byte
; REV16: SD card service (FatFs in mapper segments F9h-FBh = physical 3E4000h-3EFFFFh, called at 4000h with pages 1-3 mapped to them)
SV_PB   equ 3800h     ; parameter block of the service (32 bytes)
SV_PATH equ 3820h     ; paths (992 bytes)
SV_DATA equ 3C00h     ; data (1024 bytes)
SV_STK  equ 2100h     ; stack of the native API (the service data is at 1000h-1C00h)
V_MAP   equ 2144h     ; A8h, FDh, FEh, FFh saved by svcall
V_CSP   equ 2148h     ; native API: SP of the caller (4)
V_IFF   equ 214Ch     ; native API: 1 = interrupts were enabled
V_RES   equ 214Dh     ; native API: result
V_PLEN  equ 214Eh     ; SD op: payload bytes

        org 0
        jp start
        org 0010h
        jp napi               ; REV16: native API of the SD service (HL = 32-bit address of a 32-byte block)
start:  ld sp,STACK
        ld a,04h
        call setmode          ; monitor in native mode (no Z80 timing governor)
        ld hl,SCR_S
        ld b,40h
        xor a
clr:    ld (hl),a
        inc hl
        djnz clr
        ld a,80h
        ld (SCR_C+3),a
        ld a,01h              ; DMA detection: the IE port (EFh) keeps bit 0 only when the DMA exists
        out (0EFh),a
        in a,(0EFh)
        and 01h
        ld (V_DMA),a
        xor a
        out (0EFh),a
        in a,(0EDh)           ; REV12q: window board?
        cp 57h
        ld a,0
        jr nz,nowin
        inc a
nowin:  ld (V_WIN),a
.r      LDL HL,3E4009h
        xor a
        ld (hl),a             ; REV16: the SD service re-initializes its data (page 0 was reloaded) on its next call
.r      LDL HL,0
main:   in a,(FFLG)
        and 01h
        jr z,main
        in a,(FLENL)
        ld c,a
        in a,(FLENH)
        ld b,a
        cp 08h
        jr c,lenok
        ld bc,0800h           ; limits to 2048 bytes
lenok:  ld a,c
        ld (V_LEN),a
        ld a,b
        ld (V_LEN+1),a
        ld hl,MSGB
rd:     ld a,b
        or c
        jr z,rdone
        in a,(FDATA)
        ld (hl),a
        inc hl
        dec bc
        jr rd
rdone:  ld a,03h
        out (FFLG),a          ; clears START (busy stays 1)
        ld a,(V_LEN+1)
        or a
        jp nz,haveop
        ld a,(V_LEN)
        cp 02h
        jp c,err_par
haveop: ld a,(MSGB)
        or a
        jp z,op_ping
        cp 01h
        jp z,op_hello
        cp 02h
        jp z,op_ping          ; RESET: the state is fully recreated on every message
        cp 10h
        jp z,op_wput
        cp 11h
        jp z,op_wget
        cp 12h
        jp z,op_poke
        cp 13h
        jp z,op_peek
        cp 20h
        jp z,op_exec
        cp 21h
        jp z,err_al           ; STOP: no running program listening to messages (v1)
        cp 30h
        jp z,op_crc
        cp 40h
        jr c,unkop
        cp 52h
        jp c,op_sd            ; REV16: 40h..51h SD card functions
unkop:  ld a,01h
        jp reply_st
err_par: ld a,02h
        jp reply_st
err_al: ld a,03h
        jp reply_st
err_dma: ld a,04h
        jp reply_st
err_mod: ld a,05h
        jp reply_st
op_ping: xor a
reply_st: call rsph
        ld bc,3
fin:    call finr
        jp main
rsph:   ld c,a                ; A = ST: writes OP|80, SEQ, ST into the R8032->MSX FIFO
        ld a,(MSGB)
        or 80h
        out (FDATA),a
        ld a,(MSGB+1)
        out (FDATA),a
        ld a,c
        out (FDATA),a
        ret
finr:   ld a,c                ; BC = total size: LEN and DONE (returns the window to the MSX)
        out (FLENL),a
        ld a,b
        out (FLENH),a
        ld a,05h
        out (FFLG),a
        ret
; ---------------------------------------------------------------- HELLO
op_hello: xor a
        call rsph
        ld hl,hello_d
        ld b,10
hl1:    ld a,(hl)
        out (FDATA),a
        inc hl
        djnz hl1
        ld a,(V_DMA)          ; features: window with the DMA or (REV12q) with the window board
        ld c,a
        ld a,(V_WIN)
        or c
        ld a,07h
        jr nz,hl2
        ld a,06h
hl2:    ld c,a
        push bc
        call svchk            ; REV16: bit 3 = SD service loaded
        pop bc
        ld a,c
        jr nz,hl3
        or 08h
hl3:    out (FDATA),a
        ld bc,14
        jp fin
hello_d: db 'R8032'
        db 01h,00h,08h,00h,40h       ; version 1, max msg 2048, block 16384 (features byte sent by op_hello)
; ---------------------------------------------------------------- utilities
chka:   inc hl                ; HL -> 4 bytes of physical address; Z = valid (8 MB: byte3 = 0, bit 23 = 0)
        inc hl
        ld a,(hl)
        and 80h
        ret nz
        inc hl
        ld a,(hl)
        or a
        ret
ceil4:  ld de,0               ; HL = bytes -> HL = ceil(bytes / 4)  (32-bit DMA words)
c8l:    ld a,h
        or a
        jr nz,c8s
        ld a,l
        cp 04h
        jr c,c8e
c8s:    ld a,l
        sub 04h
        ld l,a
        ld a,h
        sbc a,0
        ld h,a
        inc de
        jr c8l
c8e:    ld a,l
        or a
        jr z,c8f
        inc de
c8f:    ex de,hl
        ret
dmarun: ld a,(V_DMA)          ; HL = words; SCR_S/SCR_D already filled. NZ on return = error
        or a
        jr nz,dmahw
        ld a,(SCR_S+2)        ; no DMA: copy by the CPU (native mode, MMU off: 32-bit physical addresses)
        ld c,a
        ld a,(SCR_D+2)
        or c
        and 80h               ; the window buffer (bit 23): REV12q, reachable by the CPU when the board has the window
        jr z,dmacpu
        ld a,(V_WIN)
        xor 01h               ; NZ (error) without the window
        ret nz
dmacpu:
        ld b,h
        ld c,l
        ld a,b
        or c
        ret z
        ld hl,SCR_D
        db 0EDh,22h,01h,23h   ; LDL DE,(HL)   (REV15: ED 22 op d|a)
        ld hl,SCR_S
        db 0EDh,22h,01h,33h   ; LDL HL,(HL)
        db 0EDh,22h,07h,80h,04h,00h,00h,00h   ; LDL R0,4
cpl:    db 0EDh,22h,01h,03h   ; LDL AX,(HL)
        db 0EDh,22h,03h,20h   ; LDL (DE),AX
        db 0EDh,20h,18h,33h   ; ADDL HL,HL,R0 (3-operand form)
        db 0EDh,20h,18h,22h   ; ADDL DE,DE,R0
        dec bc
        ld a,b
        or c
        jr nz,cpl
        db 0EDh,22h,07h,30h,00h,00h,00h,00h   ; LDL HL,0 (the Z80 code of the monitor uses HL and DE as 16-bit
        db 0EDh,22h,07h,20h,00h,00h,00h,00h   ; LDL DE,0  addresses: in native mode their high bits must be 0)
        db 0EDh,22h,07h,00h,04h,00h,00h,00h   ; LDL AX,4
        db 0EDh,25h,71h       ; MTCR 17: invalidates the I and D caches (as the DMA does at the end of a transfer)
        xor a
        ret
dmahw:  ld a,l
        ld (SCR_C),a
        ld a,h
        ld (SCR_C+1),a
        nop
        nop
        nop
        nop
        nop
        nop
        nop
        nop
        nop
        nop
        nop
        nop
        ld hl,SCR_S
        db 0EDh,22h,01h,03h   ; LDL AX,(HL)
        db 0EDh,25h,73h       ; MTCR 19 (SRC0)
        ld hl,SCR_D
        db 0EDh,22h,01h,03h
        db 0EDh,25h,74h       ; MTCR 20 (DST0)
        ld hl,SCR_C
        db 0EDh,22h,01h,03h
        db 0EDh,25h,75h       ; MTCR 21 (CTRL0: START)
dwait:  in a,(DSTAT)
        and 06h
        jr z,dwait
        ld c,a
        ld a,01h
        out (DSTAT),a
        ld a,c
        and 04h
        ret
crcrng: ld hl,0FFFFh          ; CRC-16 CCITT-FALSE of V_REM bytes starting at the physical address V_ADDR (aligned to 4). Result in V_CRC; NZ = error
        ld (V_CRC),hl
cr_l:   ld hl,V_REM
        ld a,(hl)
        inc hl
        or (hl)
        inc hl
        or (hl)
        inc hl
        or (hl)
        jp z,cr_end
        ld a,(V_REM+2)
        ld hl,V_REM+3
        or (hl)
        jp nz,cr_full
        ld a,(V_REM+1)
        cp 08h
        jp nc,cr_full
        ld a,(V_REM)
        ld l,a
        ld a,(V_REM+1)
        ld h,a
        jr cr_n
cr_full: ld hl,0800h
cr_n:   ld (V_N),hl
        call ceil4
        push hl
        ld hl,V_ADDR
        ld de,SCR_S
        ldi
        ldi
        ldi
        ldi
        xor a
        ld (SCR_D),a
        ld (SCR_D+2),a
        ld (SCR_D+3),a
        ld a,30h
        ld (SCR_D+1),a
        pop hl
        call dmarun
        jp nz,cr_err
        ld hl,(V_CRC)
        push hl
        exx
        pop bc                ; BC' = crc
        exx
        ld de,STG
        ld hl,(V_N)
        ld b,h
        ld c,l
cr_b:   ld a,(de)
        inc de
        exx
        xor b
        ld l,a
        ld h,08h
        ld e,(hl)             ; E' = TLO[idx]
        inc h
        ld a,(hl)             ; THI[idx]
        xor c
        ld b,a
        ld c,e
        exx
        dec bc
        ld a,b
        or c
        jr nz,cr_b
        exx
        push bc
        exx
        pop hl
        ld (V_CRC),hl
        ld hl,(V_N)
        ld a,(V_ADDR)
        add a,l
        ld (V_ADDR),a
        ld a,(V_ADDR+1)
        adc a,h
        ld (V_ADDR+1),a
        ld a,(V_ADDR+2)
        adc a,0
        ld (V_ADDR+2),a
        ld a,(V_ADDR+3)
        adc a,0
        ld (V_ADDR+3),a
        ld a,(V_REM)
        sub l
        ld (V_REM),a
        ld a,(V_REM+1)
        sbc a,h
        ld (V_REM+1),a
        ld a,(V_REM+2)
        sbc a,0
        ld (V_REM+2),a
        ld a,(V_REM+3)
        sbc a,0
        ld (V_REM+3),a
        jp cr_l
cr_end: xor a
        ret
cr_err: ld a,01h
        or a
        ret
sendcrc: xor a                ; reply with ST=0 + CRC (V_CRC)
        call rsph
        ld a,(V_CRC)
        out (FDATA),a
        ld a,(V_CRC+1)
        out (FDATA),a
        ld bc,5
        jp fin
; ---------------------------------------------------------------- WIN_PUT / WIN_GET (10h / 11h): physical address (4), size (2; 0 = 16384)
op_wput: ld hl,MSGB+2
        ld de,SCR_D
        ld a,80h
        ld (SCR_S+2),a
        xor a
        ld (SCR_S),a
        ld (SCR_S+1),a
        ld (SCR_S+3),a
        jr wcommon
op_wget: ld hl,MSGB+2
        ld de,SCR_S
        ld a,80h
        ld (SCR_D+2),a
        xor a
        ld (SCR_D),a
        ld (SCR_D+1),a
        ld (SCR_D+3),a
wcommon: ld a,(V_LEN+1)
        or a
        jp nz,err_par
        ld a,(V_LEN)
        cp 08h
        jp nz,err_par
        push hl
        push de
        call chka
        pop de
        pop hl
        jp nz,err_par
        ld a,(MSGB+2)
        and 03h
        jp nz,err_al
        ldi
        ldi
        ldi
        ldi
        ld hl,(MSGB+6)
        ld a,h
        or l
        jr nz,wp1
        ld hl,4000h
wp1:    ld a,h
        cp 40h
        jr c,wp2
        jp nz,err_par
        ld a,l
        or a
        jp nz,err_par
wp2:    ld (V_SIZE),hl
        call ceil4
        call dmarun
        jp nz,err_dma
        ld hl,MSGB+2
        ld de,V_ADDR
        ldi
        ldi
        ldi
        ldi
        ld hl,(V_SIZE)
        ld (V_REM),hl
        xor a
        ld (V_REM+2),a
        ld (V_REM+3),a
        call crcrng
        jp nz,err_dma
        jp sendcrc
; ---------------------------------------------------------------- CRC (30h): address (4, 4-aligned), size (4)
op_crc: ld a,(V_LEN+1)
        or a
        jp nz,err_par
        ld a,(V_LEN)
        cp 0Ah
        jp nz,err_par
        ld hl,MSGB+2
        call chka
        jp nz,err_par
        ld a,(MSGB+2)
        and 03h
        jp nz,err_al
        ld hl,MSGB+2
        ld de,V_ADDR
        ldi
        ldi
        ldi
        ldi
        ld hl,MSGB+6
        ld de,V_REM
        ldi
        ldi
        ldi
        ldi
        call crcrng
        jp nz,err_dma
        jp sendcrc
; ---------------------------------------------------------------- POKE (12h) / PEEK (13h)
stage:  ld a,(MSGB+2)         ; reads into STG the aligned region that covers [address, address + V_SIZE). Z = ok
        and 03h
        ld (V_OFF),a
        ld c,a
        ld hl,(V_SIZE)
        ld a,l
        add a,c
        ld l,a
        ld a,h
        adc a,0
        ld h,a
        call ceil4
        ld (V_W),hl
        ld hl,MSGB+2
        ld de,V_ADDR
        ldi
        ldi
        ldi
        ldi
        ld a,(V_ADDR)
        and 0FCh
        ld (V_ADDR),a
        ld hl,V_ADDR
        ld de,SCR_S
        ldi
        ldi
        ldi
        ldi
        xor a
        ld (SCR_D),a
        ld (SCR_D+2),a
        ld (SCR_D+3),a
        ld a,30h
        ld (SCR_D+1),a
        ld hl,(V_W)
        call dmarun
        ret
op_poke: ld a,(V_LEN)
        sub 06h
        ld l,a
        ld a,(V_LEN+1)
        sbc a,0
        ld h,a
        jp c,err_par
        or l
        jp z,err_par
        ld a,h
        cp 08h
        jp nc,err_par
        ld (V_SIZE),hl
        ld hl,MSGB+2
        call chka
        jp nz,err_par
        call stage
        jp nz,err_dma
        ld a,(V_OFF)
        ld e,a
        ld d,30h
        ld hl,(V_SIZE)
        ld b,h
        ld c,l
        ld hl,MSGB+6
        ldir
        ld hl,V_ADDR
        ld de,SCR_D
        ldi
        ldi
        ldi
        ldi
        xor a
        ld (SCR_S),a
        ld (SCR_S+2),a
        ld (SCR_S+3),a
        ld a,30h
        ld (SCR_S+1),a
        ld hl,(V_W)
        call dmarun
        jp nz,err_dma
        xor a
        jp reply_st
op_peek: ld a,(V_LEN+1)
        or a
        jp nz,err_par
        ld a,(V_LEN)
        cp 08h
        jp nz,err_par
        ld hl,(MSGB+6)
        ld a,h
        or l
        jp z,err_par
        ld a,h
        cp 08h
        jp nc,err_par
        ld (V_SIZE),hl
        ld hl,MSGB+2
        call chka
        jp nz,err_par
        call stage
        jp nz,err_dma
        xor a
        call rsph
        ld hl,(V_SIZE)
        ld b,h
        ld c,l
        ld a,(V_OFF)
        ld l,a
        ld h,30h
pe_l:   ld a,(hl)
        out (FDATA),a
        inc hl
        dec bc
        ld a,b
        or c
        jr nz,pe_l
        ld hl,(V_SIZE)
        inc hl
        inc hl
        inc hl
        ld b,h
        ld c,l
        jp fin
; ---------------------------------------------------------------- EXEC (20h): entry (8), mode (1), argument (8; the R8032 uses the low 4 bytes)
op_exec: ld a,(V_LEN+1)
        or a
        jp nz,err_par
        ld a,(V_LEN)
        cp 13h
        jp nz,err_par
        ld a,(MSGB+10)
        cp 05h
        jp nc,err_par         ; modes 00h..04h
        ld hl,MSGB+4
        ld b,6
        xor a
ex1:    or (hl)
        inc hl
        djnz ex1
        jp nz,err_par         ; v1: entry < 10000h
        ld hl,(MSGB+2)
        ld (V_TMP),hl
        xor a
        call rsph
        ld bc,3
        call finr
        ld a,(MSGB+10)
        call setmode
        ld hl,ret_a
        push hl
        ld hl,(V_TMP)
        push hl
        ld a,(MSGB+10)
        cp 04h
        jr z,ex64
        ld hl,(MSGB+11)       ; argument (16 bits)
        ret                   ; "calls" the entry; the program returns at ret_a
ex64:   ld de,MSGB+11
        db 0EDh,22h,01h,32h   ; LDL HL,(DE): 32-bit argument (low half of the 8-byte field)
        ret
ret_a:                        ; REV16: DE loaded with 32 bits (the program may leave its high half set)
.r      LDL DE,V_EXIT
        db 0EDh,22h,03h,23h   ; LDL (DE),HL: exit code (HL, 32 bits)
        call zup              ; REV16: a native program may leave the high halves of the registers set; the monitor's Z80 code needs them 0
        ld a,04h
        call setmode
ew:     in a,(FFLG)
        and 04h
        jr nz,ew              ; waits for the MSX to read the previous response (DONE = 0)
        ld a,0F0h
        out (FDATA),a
        xor a
        out (FDATA),a
        ld a,01h
        out (FDATA),a         ; EVT 01: program finished
        ld a,(V_EXIT)
        out (FDATA),a
        ld a,(V_EXIT+1)
        out (FDATA),a
        ld a,(V_EXIT+2)
        out (FDATA),a
        ld a,(V_EXIT+3)
        out (FDATA),a
        ld bc,7
        jp fin
setmode: cp 04h               ; A = mode (00h Z80 ROM, 01h Z80 DRAM, 02h R800 ROM, 03h R800 DRAM, 04h native) -> S1990 reg 6 and NATIVE
        jr z,sm_n
        or a
        ld c,60h
        jr z,sm_w
        cp 01h
        ld c,20h
        jr z,sm_w
        cp 02h
        ld c,40h
        jr z,sm_w
        ld c,00h
sm_w:   ld a,06h
        out (0E4h),a
        ld a,c
        out (0E5h),a
        ld a,0A5h
        out (3Dh),a
        xor a
        out (3Eh),a
        ret
sm_n:   ld a,0A5h
        out (3Dh),a
        ld a,01h
        out (3Eh),a
        ret
codeend:
        org TLO
;@CRCTAB@

; ---------------------------------------------------------------- REV16: SD card service
        org 0A00h
svchk:                        ; Z = service present ('SDFS' at physical 3E4003h)
.r      LDL HL,3E4003h
        ld a,(hl)
        cp 53h
        jr nz,sk_e
        inc hl
        ld a,(hl)
        cp 44h
        jr nz,sk_e
        inc hl
        ld a,(hl)
        cp 46h
        jr nz,sk_e
        inc hl
        ld a,(hl)
        cp 53h
sk_e:
.r      LDL HL,0
        ret
svcall: in a,(0A8h)           ; maps the service at pages 1-3 (slot 3, segments F9h-FBh), calls 4000h, restores the mapping
        ld (V_MAP),a
        in a,(0FDh)
        ld (V_MAP+1),a
        in a,(0FEh)
        ld (V_MAP+2),a
        in a,(0FFh)
        ld (V_MAP+3),a
        ld a,0F9h
        out (0FDh),a
        inc a
        out (0FEh),a
        inc a
        out (0FFh),a
        ld a,(V_MAP)
        or 0FCh
        out (0A8h),a
        call zup              ; the service is Z80 code: the high halves of the address registers must be 0
        call 4000h
        ld a,(V_MAP+1)
        out (0FDh),a
        ld a,(V_MAP+2)
        out (0FEh),a
        ld a,(V_MAP+3)
        out (0FFh),a
        ld a,(V_MAP)
        out (0A8h),a
zup:
.r      LDL BC,0
.r      LDL DE,0
.r      LDL HL,0
.r      LDL IX,0
.r      LDL IY,0
.r      LDL BC',0
.r      LDL DE',0
.r      LDL HL',0
        ret
; ---- MSX ops 40h..51h: OP, SEQ, handle, mode, len (2), pos (4), payload (paths NUL-separated, or the data of WRITE)
;      reply: OP|80h, SEQ, ST, FRESULT, handle, out (4), out2 (4), data (READ: the bytes read; READDIR/STAT: the entry)
op_sd:  call svchk
        ld a,06h
        jp nz,reply_st
        ld hl,(V_LEN)
        ld de,000Ah
        or a
        sbc hl,de
        jp c,err_par
        ld (V_PLEN),hl
        ld a,(MSGB)
        sub 40h
        ld (SV_PB),a
        ld hl,MSGB+2
        ld de,SV_PB+1
        ldi
        ldi
        ld de,SV_PB+4
        ldi
        ldi
        ld de,SV_PB+8
        ldi
        ldi
        ldi
        ldi
        ld de,SV_PATH
        ld bc,03DEh
        ld a,(SV_PB)
        cp 04h
        jr nz,sd_1
        ld de,SV_DATA
        ld bc,0401h
sd_1:   ld hl,(V_PLEN)
        or a
        sbc hl,bc
        jp nc,err_par
        ld hl,(V_PLEN)
        ld b,h
        ld c,l
        ld a,b
        or c
        jr z,sd_2
        ld hl,MSGB+10
        ldir
sd_2:   ld a,(SV_PB)
        cp 04h
        jr z,sd_3
        xor a
        ld (de),a             ; paths: two NULs at the end
        inc de
        ld (de),a
sd_3:   call svcall
        xor a
        call rsph
        ld a,(SV_PB+3)
        out (FDATA),a
        ld a,(SV_PB+1)
        out (FDATA),a
        ld hl,SV_PB+12
        ld b,8
sd_4:   ld a,(hl)
        out (FDATA),a
        inc hl
        djnz sd_4
        ld hl,(SV_PB+6)
        ld b,h
        ld c,l
        ld hl,SV_DATA
sd_5:   ld a,b
        or c
        jr z,sd_6
        ld a,(hl)
        out (FDATA),a
        inc hl
        dec bc
        jr sd_5
sd_6:   ld hl,(SV_PB+6)
        ld de,000Dh
        or a
        adc hl,de
        ld b,h
        ld c,l
        jp fin
; ---- native API (0010h): HL = 32-bit address of the block
;      +0 func  +1 handle (in/out)  +2 mode  +3 FRESULT (out)  +4 len (32)  +8 pos (32)  +12 buffer (32)  +16 path1 (32)  +20 path2 (32)
;      +24 out (32)  +28 out2 (32). Returns A = FRESULT (Z = ok); the other registers are preserved. READ / WRITE move any length
;      (1 KB per call of the service); READDIR / STAT copy the entry to the buffer and return its size in out (0 = end of the directory).
napi:
.r      ld a,i
        di
        ld a,0
        jp po,na_i
        inc a
na_i:   ld (V_IFF),a
.r      PUSHL R0
.r      PUSHL R1
.r      PUSHL R2
.r      PUSHL R3
.r      PUSHL R4
.r      PUSHL R5
.r      PUSHL R6
.r      PUSHL BC
.r      PUSHL DE
.r      PUSHL HL
.r      PUSHL BC'
.r      PUSHL DE'
.r      PUSHL HL'
.r      LDL R5,IX
.r      LDL R6,IY
.r      LDL R0,HL
.r      LDL HL,SP
.r      LDL (V_CSP),HL
.r      LDL SP,SV_STK
        call zup
.r      LDL IX,R0
.r      ld a,(ix+0)
        cp 12h
        jp nc,na_bad
        ld (SV_PB),a
.r      ld a,(ix+1)
        ld (SV_PB+1),a
.r      ld a,(ix+2)
        ld (SV_PB+2),a
.r      LDL HL,(IX+8)
.r      LDL (SV_PB+8),HL
        xor a
        ld (SV_PATH),a
        ld de,SV_PATH
.r      LDL HL,(IX+16)
.r      ORL HL,HL
        jr z,na_p
        call cpstr
        ld a,(SV_PB)
        cp 0Bh
        jr nz,na_p
.r      LDL HL,(IX+20)
.r      ORL HL,HL
        jr z,na_p
        call cpstr
na_p:   ld a,(SV_PB)
        cp 03h
        jp z,na_rw
        cp 04h
        jp z,na_rw
.r      LDL HL,(IX+4)
        ld (SV_PB+4),hl
        call svcall
.r      LDL IX,R0
        ld hl,(SV_PB+6)
        ld a,h
        or l
        jr z,na_o
        ld b,h
        ld c,l
.r      LDL DE,(IX+12)
.r      ORL DE,DE
        jr z,na_o1
        ld hl,SV_DATA
        call cpmem
na_o1:  ld hl,(SV_PB+6)
        ld (SV_PB+12),hl      ; READDIR / STAT: out = size of the entry
na_o:
.r      LDL HL,(SV_PB+12)
.r      LDL (IX+24),HL
.r      LDL HL,(SV_PB+16)
.r      LDL (IX+28),HL
        ld a,(SV_PB+1)
.r      ld (ix+1),a
        ld a,(SV_PB+3)
na_r:
.r      ld (ix+3),a
        ld (V_RES),a
.r      LDL HL,(V_CSP)
.r      LDL SP,HL
.r      LDL IX,R5
.r      LDL IY,R6
.r      POPL HL'
.r      POPL DE'
.r      POPL BC'
.r      POPL HL
.r      POPL DE
.r      POPL BC
.r      POPL R6
.r      POPL R5
.r      POPL R4
.r      POPL R3
.r      POPL R2
.r      POPL R1
.r      POPL R0
        ld a,(V_IFF)
        or a
        jr z,na_r2
        ei
na_r2:  ld a,(V_RES)
        or a
        ret
na_bad: ld a,13h              ; FR_INVALID_PARAMETER
        jr na_r
na_rw:                        ; READ / WRITE: R1 = bytes left, R2 = buffer, R3 = total, R4 = bytes of this call
.r      LDL R1,(IX+4)
.r      LDL R2,(IX+12)
.r      LDL R3,0
rw_l:
.r      LDL HL,R1
.r      ORL HL,HL
        jr z,rw_e
.r      CPL HL,1024
        jr c,rw_n
.r      LDL HL,1024
rw_n:
.r      LDL R4,HL
        ld (SV_PB+4),hl
        ld a,(SV_PB)
        cp 04h
        jr nz,rw_c
        ld b,h
        ld c,l
.r      LDL HL,R2
        ld de,SV_DATA
        call cpmem
rw_c:   call svcall
.r      LDL IX,R0
        ld a,(SV_PB+3)
        or a
        jr nz,rw_e
.r      LDL HL,(SV_PB+12)
        ld a,(SV_PB)
        cp 03h
        jr nz,rw_a
        ld a,h
        or l
        jr z,rw_a
        ld b,h
        ld c,l
.r      LDL DE,R2
        ld hl,SV_DATA
        call cpmem
.r      LDL HL,(SV_PB+12)
rw_a:
.r      ADDL R2,R2,HL
.r      ADDL R3,R3,HL
.r      SUBL R1,R1,HL
.r      CPL HL,R4
        jr nc,rw_l            ; a full call: continue
rw_e:
.r      LDL HL,R3
.r      LDL (SV_PB+12),HL
        jp na_o
cpstr:  ld bc,01EFh           ; HL (32 bits) -> DE: string with its NUL, at most 495 characters
cs_l:   ld a,(hl)
        ld (de),a
        inc de
        or a
        ret z
.r      INCL HL
        dec bc
        ld a,b
        or c
        jr nz,cs_l
        xor a
        ld (de),a
        inc de
        ret
cpmem:  ld a,(hl)             ; HL -> DE (32-bit addresses), BC bytes (> 0)
        ld (de),a
.r      INCL HL
.r      INCL DE
        dec bc
        ld a,b
        or c
        jr nz,cpmem
        ret
sdend:
