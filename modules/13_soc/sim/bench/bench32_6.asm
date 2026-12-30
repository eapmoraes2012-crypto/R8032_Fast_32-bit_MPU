; bench32_6.asm - R8032 version of benchmark 6 (same work and RESULT as bench.asm BENCH=6). Assemble: python3 ../../msx/asm/asmref.py bench32_6.asm b.bin; pad to 1 KB -> b26.hex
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

        ldl r0,0
        ldl bc,1234h
        ldl r1,0ABCh
        xor a                   ; 256 products
p_lp:   ld h,b
        ld l,c
        mltuw hl,r1             ; DE:HL = HL * R1 (low 16 bits in HL)
        addw r0,hl
        inc bc
        dec a
        jr nz,p_lp
        ldw hl,r0
        ld (RESULT),hl
        jp DONE
