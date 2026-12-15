; bench32_1.asm - R8032 version of benchmark 1 (same work and RESULT as bench.asm BENCH=1). Assemble: python3 ../../msx/asm/asmref.py bench32_1.asm b.bin; pad to 1 KB -> b21.hex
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

        ldl hl,1000h            ; FLAGS: 2048 x 32-bit stores of 01010101h
        ldl bc,2048
        ldl de,4
        ldl ax,01010101h
i_lp:   ldl (hl),ax
        addl hl,de
        decw bc                 ; REV13: DJNZW removed -> DECW BC + JR NZ
        jr nz,i_lp
        ldl ix,1000h            ; p = FLAGS + i
        ldl de,3                ; prime = 2i + 3
        ldl hl,1000h+8190       ; end of the flags (AX shares its low byte with A)
        ld iy,0                 ; count
s_loop: ld a,(ix+0)
        or a
        jr z,s_next
        ldl bc,ix
        addl bc,de              ; k = p + prime
        xor a
s_kill: cpl bc,hl
        jr nc,s_kend
        ld (bc),a
        addl bc,de
        jr s_kill
s_kend: inc iy
s_next: incl ix
        incl de
        incl de
        cpl ix,hl
        jr c,s_loop
        ld (RESULT),iy
        jp DONE
