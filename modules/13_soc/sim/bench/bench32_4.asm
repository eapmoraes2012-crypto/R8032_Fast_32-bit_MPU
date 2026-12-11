; bench32_4.asm - R8032 version of benchmark 4 (same work and RESULT as bench.asm BENCH=4). Assemble: python3 ../../msx/asm/asmref.py bench32_4.asm b.bin; pad to 1 KB -> b24.hex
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

        ld hl,16
        call fib
        ld (RESULT),hl
        jp DONE
fib:    ld a,h
        or a
        jr nz,f_rec
        ld a,l
        cp 2
        ret c
f_rec:  dec hl
        push hl
        call fib
        ex (sp),hl
        dec hl
        call fib
        pop de
        add hl,de
        ret
