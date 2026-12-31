; natsd.asm - REV16 test of the native API of the SD service (monitor 0010h), run by tb_soc_sd.v with EXEC mode 04 at 8000h.
; Writes 3000 bytes from 120000h to /NATIVE.BIN (3 calls of the service), reads them back to 130000h (READ of 4000: 3000 bytes),
; compares, checks SIZE and STAT. Exit code HL: 600Dh = ok, else the number of the failed step.
BLK     equ 9000h
        org 8000h
        LDL HL,120000h          ; pattern i*7+3
        LDL BC,3000
        ld e,3
fill:   ld (hl),e
        ld a,e
        add a,7
        ld e,a
        INCL HL
        dec bc
        ld a,b
        or c
        jr nz,fill
        LDL IX,BLK
        ld (ix+0),0             ; step 1: MOUNT
        call api
        ld hl,1
        jp nz,fail
                                ; step 2: OPEN write, create always
        ld (ix+0),1
        ld (ix+2),0Ah
        LDL HL,name
        LDL (IX+16),HL
        call api
        ld hl,2
        jp nz,fail
                                ; step 3: WRITE 3000 bytes
        ld (ix+0),4
        LDL HL,3000
        LDL (IX+4),HL
        LDL HL,120000h
        LDL (IX+12),HL
        call api
        ld hl,3
        jp nz,fail
        LDL HL,(IX+24)
        CPL HL,3000
        ld hl,4
        jp nz,fail
        ld (ix+0),2             ; step 5: CLOSE
        call api
        ld hl,5
        jp nz,fail
        ld (ix+0),1             ; step 6: OPEN read
        ld (ix+2),1
        call api
        ld hl,6
        jp nz,fail
        ld (ix+0),3             ; step 7: READ 4000 -> 3000
        LDL HL,4000
        LDL (IX+4),HL
        LDL HL,130000h
        LDL (IX+12),HL
        call api
        ld hl,7
        jp nz,fail
        LDL HL,(IX+24)
        CPL HL,3000
        ld hl,8
        jp nz,fail
        ld (ix+0),14            ; step 9: SIZE
        call api
        ld hl,9
        jp nz,fail
        LDL HL,(IX+24)
        CPL HL,3000
        ld hl,10
        jp nz,fail
        ld (ix+0),2
        call api
        LDL HL,120000h          ; step 11: compare
        LDL DE,130000h
        LDL BC,3000
cmp:    ld a,(de)
        cp (hl)
        jr nz,cmpf
        INCL HL
        INCL DE
        dec bc
        ld a,b
        or c
        jr nz,cmp
        ld (ix+0),12            ; step 12: STAT -> entry at 9100h, out = 14 + 10
        LDL HL,9100h
        LDL (IX+12),HL
        call api
        ld hl,12
        jp nz,fail
        LDL HL,(IX+24)
        CPL HL,24
        ld hl,13
        jp nz,fail
        ld a,(9100h)            ; size low = 3000 = 0BB8h
        cp 0B8h
        ld hl,14
        jp nz,fail
        ld hl,600Dh
        ret
cmpf:   ld hl,11
fail:   ret
api:    LDL HL,BLK              ; HL = 32-bit address of the block (flags and A come back from the API)
        call 0010h
        ret
name:   db "/NATIVE.BIN",0
