; bench32_5.asm - R8032 version of benchmark 5 (same work and RESULT as bench.asm BENCH=5). Assemble: python3 ../../msx/asm/asmref.py bench32_5.asm b.bin; pad to 1 KB -> b25.hex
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

        ldl hl,2000h            ; 4096 bytes (the Z80 benchmark image + zeros) as 1024 x 32 bits
        ldl de,1000h
        ldl bc,1024
        ldl iy,4
m1:     ldl ax,(hl)
        ldl (de),ax
        addl hl,iy
        addl de,iy
        decw bc                 ; REV13: DJNZW removed -> DECW BC + JR NZ
        jr nz,m1
        ldl hl,1000h            ; 2048 bytes as 512 x 32 bits
        ldl de,1000h+4096
        ldl bc,512
m2:     ldl ax,(hl)
        ldl (de),ax
        addl hl,iy
        addl de,iy
        decw bc                 ; REV13: DJNZW removed -> DECW BC + JR NZ
        jr nz,m2
        ldl hl,1000h+4096       ; 16-bit sum of the 2048 bytes
        ldl bc,2048
        ldl de,0
        ldl iy,0
m_sum:  ld e,(hl)
        addw iy,de
        incl hl
        decw bc                 ; REV13: DJNZW removed -> DECW BC + JR NZ
        jr nz,m_sum
        ld (RESULT),iy
        jp DONE
