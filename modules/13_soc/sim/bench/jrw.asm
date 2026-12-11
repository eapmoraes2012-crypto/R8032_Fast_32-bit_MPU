; jrw.asm - backward JRW NZ loop in native mode (R8032 assembler: python3 ../../msx/asm/asmref.py jrw.asm jrw.bin; image b8.hex): RESULT = 0005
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
start:  ld b,5
        ld hl,0
lp:     inc hl
        dec b
        jrw nz,lp
        ld (RESULT),hl
        jp DONE
        ds 100h-($-0)
        end
