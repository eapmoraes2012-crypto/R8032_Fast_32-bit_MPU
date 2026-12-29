; bench32_7.asm - REV13 instruction test on the full SoC (not a benchmark): three-operand ALU, MULL, (IX+rr), (IY+rr),
; (PC+dd), LEAL and the 8-bit (xy+rr) / (PC+dd) forms; RESULT = checksum (see the expected value in tb_bench usage: +b=27 +exp=...).
; Assemble: python3 ../../msx/asm/asmref.py bench32_7.asm b.bin; pad to 1 KB -> b27.hex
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
start:  leal ix,(pc+tab-($+5))  ; IX = tab (PC-relative address)
        ldl bc,0                ; offset i*4
        ldl hl,0                ; sum
        ldl de,0                ; xor
        ldl iy,1                ; product (low 32 bits)
loop:   ldl ax,(ix+bc)          ; AX = tab[i]
        addl hl,hl,ax
        xorl de,de,ax
        mull iy,iy,ax
        ldl ax,4
        addl bc,bc,ax
        ldl ax,64
        cmpl bc,ax
        jr nz,loop
        subl ax,hl,de           ; AX = sum - xor
        andl bc,ax,iy
        orl bc,bc,de
        adcl hl,bc,iy
        subcl de,hl,ax          ; (REV14: was SBCW, removed; DE is overwritten below)
        ldl (pc+tmp-($+5)),bc   ; PC-relative store, then read back through (IY+rr)
        leal iy,(pc+tmp-($+5))
        ldl de,2
        ld a,(iy+de)            ; byte 2 of tmp
        ld h,a                  ; high byte of HL
        ldl ax,1
        ld (iy+ax),l            ; byte 1 of tmp := L
        ldl de,(iy+ax)          ; DE = tmp bytes 1..4
        ld b,(pc+tab-($+5))     ; first byte of tab into B
        addw hl,hl,de
        addw hl,hl,bc
        ld (pc+byt-($+5)),h
        ld a,(pc+byt-($+5))
        ld l,a
        ldw (pc+RESULT-($+5)),hl
        jp DONE
tab:    dd 12345679h, 9ABCDEF1h, 0FEDCBA99h, 87654321h, 13579BDFh, 2468ACE1h, 0F0F0F0F3h, 0F0F0F0Fh
        dd 33333335h, 55555557h, 77777779h, 11111113h, 0DEADBEEFh, 0CAFEBABBh, 01234567h, 89ABCDEFh
tmp:    dd 0, 0
byt:    db 0
