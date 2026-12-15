; bench32_2.asm - R8032 version of benchmark 2 (same work and RESULT as bench.asm BENCH=2). Assemble: python3 ../../msx/asm/asmref.py bench32_2.asm b.bin; pad to 1 KB -> b22.hex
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

        ldl hl,2000h            ; the Z80 benchmark image (same bytes as its CRC input), loaded there by the testbench
        ldl bc,1024
        ldl de,0FFFFh
        ldl iy,1021h
c_byte: ld a,(hl)
        xor d
        ld d,a
        ld a,8
c_bit:  shlw de
        jr nc,c_nx
        xorw de,iy
c_nx:   dec a
        jr nz,c_bit
        incl hl
        decw bc                 ; REV13: DJNZW removed -> DECW BC + JR NZ
        jr nz,c_byte
        ld (RESULT),de
        jp DONE
