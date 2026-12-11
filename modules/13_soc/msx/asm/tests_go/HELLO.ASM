; HELLO.ASM - small R8032 program (Z80 mode): adds 1..N, keeps the sum, also uses a
; 32-bit R8032 load. Its exit code (HL = 5050 = 13BAh) is returned to the MSX.
;   R8032AS HELLO /L /G      assembles, sends to the R8032 and runs it
        org 4000h
N       equ 100
start:  ld hl,0
        ld b,N
loop:   ld e,b
        ld d,0
        add hl,de               ; HL = 1 + 2 + ... + N
        djnz loop
        ld (result),hl
        ldl bc,(result_q)       ; 32-bit load (R8032 extension)
        ret                     ; exit code in HL
result:   dw 0
result_q: dd 11223344h
        end start
