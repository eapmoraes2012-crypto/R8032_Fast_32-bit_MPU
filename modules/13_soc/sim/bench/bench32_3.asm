; bench32_3.asm - R8032 version of benchmark 3 (same work and RESULT as bench.asm BENCH=3). Assemble: python3 ../../msx/asm/asmref.py bench32_3.asm b.bin; pad to 1 KB -> b23.hex
        org 0
        xor a
        out (0FCh),a
        inc a
        out (0FDh),a
        inc a
        out (0FEh),a
        inc a
        out (0FFh),a
        ld a,0FFh
        out (0A8h),a
        ld a,0A5h
        out (3Dh),a
        ld a,1
        out (3Eh),a
        ld sp,8000h
        jp start
        org 40h
DONE:   jr DONE
        org 50h
RESULT: dw 0
        org 80h
start:

        ld hl,1000h
        ld b,64
        ld a,64
b_ini:  ld (hl),a
        inc hl
        dec a
        djnz b_ini
        ld c,63
b_out:  ld hl,1000h
        ld b,c
b_in:   ld a,(hl)
        inc hl
        cp (hl)
        jr c,b_ok
        jr z,b_ok
        ld d,(hl)
        ld (hl),a
        dec hl
        ld (hl),d
        inc hl
b_ok:   djnz b_in
        dec c
        jr nz,b_out
        ldl ix,1000h            ; checksum = sum of data[i] * (i+1), hardware multiply
        ld b,64
        ld e,0
        ldl r1,0
b_ck:   inc e
        ld a,(ix+0)
        mltub e                 ; HL = A * E
        addw r1,hl
        inc ix
        djnz b_ck
        ldw hl,r1
        ld (RESULT),hl
        jp DONE
