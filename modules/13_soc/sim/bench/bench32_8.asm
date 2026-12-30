; bench32_8.asm - REV14 instruction test on the full SoC (not a benchmark) (REV14b: the bit-unit checks were removed with the unit):
; ALU immediates, CLDL, MLTL immediate, MLTACL, PUSHM/POPM, word-mode LDIR, LDIRL, FILLL, EXADDL, DJNZL, CALLR, LDSB/LDZW, scaled index,
; LDAL forms, ICINV (self-modifying code in native mode), DCINV, LDCYC; REV14f (SP+dd), (SP+rr), (PC+rr). Each check that passes adds 1: RESULT = 20 (0014h) when all pass (REV15: + EXX with the direct names).
; Assemble: python3 ../../msx/asm/asmref.py bench32_8.asm b.bin; -> b28.hex (32-bit words)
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
cnt:    db 0
        org 80h
pass:   push af
        ld a,(cnt)
        inc a
        ld (cnt),a
        pop af
        ret
start:
        ldl hl,1000h            ; 9 ADDL / ANDL immediate, CPL immediate
        addl de,hl,-1
        andl de,de,0F0h
        cpl de,0F0h
        call z,pass
        ldl hl,5                ; 10 CLDL
        ldl de,7
        ldl bc,9
        cpl hl,5
        cldl z,hl,de
        cldl nz,hl,bc
        cpl hl,7
        call z,pass
        ldl hl,1000             ; 11 MLTL immediate (signed immediate)
        mltl de,hl,-3
        ldl bc,-3000
        cmpl de,bc
        call z,pass
        ldl hl,10               ; 12 MLTACL
        ldl de,20
        ldl bc,3
        mltacl hl,de,bc
        cpl hl,70
        call z,pass
        ldl bc,1                ; 13 PUSHM / POPM
        ldl de,2
        ldl hl,3
        pushm bc,hl
        ldl bc,0
        ldl de,0
        ldl hl,0
        popm bc,hl
        cpl bc,1
        jr nz,c13
        cpl hl,3
        call z,pass
c13:    ldl ax,0A5A5A5A5h       ; 14 FILLL 16 words at 2000h, word-mode LDIR 64 bytes to 2100h, sum of the copy
        ldl de,2000h
        ldl bc,16
        filll
        ldl hl,2000h
        ldl de,2100h
        ldl bc,64
        ldir
        ldl ix,2100h
        ldl bc,0
        ldl hl,0
c14:    ldl ax,(ix+bc*4)
        addl hl,hl,ax
        addl bc,bc,1
        cpl bc,16
        jr nz,c14
        ldl de,5A5A5A50h        ; 16 * A5A5A5A5h (low 32 bits)
        cmpl hl,de
        call z,pass
        ldl hl,2100h            ; 15 LDIRL 4 words to 2203h (unaligned) and read back
        ldl de,2203h
        ldl bc,4
        ldirl
        ldl hl,2207h
        ldl hl,(hl)
        ldl de,0A5A5A5A5h
        cmpl hl,de
        call z,pass
        ldl hl,tmp              ; 16 EXADDL
        ldl de,5
        exaddl de,(hl)
        cpl de,10
        jr nz,c16
        ldl de,(hl)
        cpl de,15
        call z,pass
c16:    ldl r0,10               ; 17 DJNZL
        ldl hl,0
c17:    addl hl,hl,2
        djnzl r0,c17
        cpl hl,20
        call z,pass
        ldl ax,0                ; 18 CALLR
        callr sub18
        cpl ax,99
        call z,pass
        ldl hl,tmp+4            ; 19 LDZW
        ldzw de,(hl)
        ldl bc,0FF80h           ; (CPL with an immediate sign-extends it: 0FF80h would be -128)
        cmpl de,bc
        call z,pass
c19:    ldal r0,(pc+tab-($+6))  ; 20 LDL (IX+rr*4), LDAL (IX+rr*4)
        ldl ix,r0
        ldl bc,2
        ldl de,(ix+bc*4)
        cpl de,333h
        jr nz,c20
        ldal hl,(ix+bc*4)
        ldal de,r0,8
        cmpl hl,de
        call z,pass
c20:    call patch              ; 21 ICINV: patch "LD A,1" into "LD A,2" (native mode: no automatic self-modifying-code check)
        cp 1
        jr nz,c21
        ld a,2
        ld (patch+1),a
        ldl hl,patch
        icinv (hl)
        call patch
        cp 2
        call z,pass
c21:    ldl hl,tmp              ; 22 DCINV (write-through cache: the data stays)
        ldl de,77h
        ldl (hl),de
        dcinv (hl)
        ldl de,(hl)
        cpl de,77h
        call z,pass
        ldcyc hl                ; 23 LDCYC: a few clocks pass
        nop
        nop
        ldcyc de
        subl de,de,hl
        cpl de,1
        jr c,c23
        cpl de,200
        call c,pass
c23:    ldl hl,12345678h        ; 24 REV14f (SP+dd)
        pushl hl
        ldl de,(sp+0)
        ld a,(sp+1)
        popl bc
        cmpl de,bc
        jr nz,c24
        cp 56h
        call z,pass
c24:    ldl hl,0ABCD1234h       ; 25 (SP+rr), LDAL (SP+rr*4)
        pushl hl
        ldl bc,2
        ldw de,(sp+bc)
        ldal r0,(sp+bc*4)
        ldal r1,(sp+8)
        popl hl
        cpw de,0ABCDh
        jr nz,c25
        cmpl r0,r1
        call z,pass
c25:    ldl bc,tab+8-nx1        ; 26 (PC+rr): table lookup relative to the next instruction
        ldl de,(pc+bc)
nx1:    cpl de,333h
        call z,pass
        ldl bc,tab+4-nx2        ; 27 LD r,(PC+rr) and LDAL rr,(PC+rr)
        ld a,(pc+bc)
nx2:    ldal hl,(pc+bc)
nx3:    ldl de,tab+4-nx2+nx3
        cmpl hl,de
        jr nz,c27
        cp 22h
        call z,pass
c27:    ldl bc,11h              ; 28 REV15: AX'..HL' named directly follow EXX
        ldl bc',22h
        exx
        ldl de,22h
        cmpl bc,de
        jr nz,c28x
        ldl de,11h
        cmpl bc',de
c28x:   exx
        call z,pass
        ld a,(cnt)
        ld l,a
        ld h,0
        ld (RESULT),hl
        jp DONE
sub18:  ldl ax,99
        retl
patch:  ld a,1
        ret
tab:    dd 111h, 222h, 333h, 444h
tmp:    dd 10
        dd 0FF80h
