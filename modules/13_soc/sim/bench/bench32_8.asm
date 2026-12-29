; bench32_8.asm - REV14 instruction test on the full SoC (not a benchmark): bit unit (shifts / rotates by n, CLZL, POPCL, BSWAP, bit fields),
; ALU immediates, CMOVL, MULL immediate, MACL, PUSHM/POPM, word-mode LDIR, LDIRL, FILLL, XADDL, DJNZL, CALLR, LDSB/LDZW, scaled index,
; LEAL forms, ICINV (self-modifying code in native mode), DCINV, RDCYC. Each check that passes adds 1: RESULT = 24 (0018h) when all pass.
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
start:  ldl hl,00010000h        ; 1 CLZL
        clzl de,hl
        cpl de,15
        call z,pass
        ldl hl,0F0F0F0Fh        ; 2 POPCL
        popcl de,hl
        cpl de,16
        call z,pass
        ldl hl,12345678h        ; 3 BSWAP
        bswap de,hl
        ldl bc,78563412h
        cmpl de,bc
        call z,pass
        ldl hl,80000001h        ; 4 SARL by 4
        sarl de,hl,4
        ldl bc,0F8000000h
        cmpl de,bc
        call z,pass
        rorl de,hl,4            ; 5 RORL by 4
        ldl bc,18000000h
        cmpl de,bc
        call z,pass
        ldl hl,1                ; 6 SHLL by a register
        ldl bc,31
        shll hl,bc
        ldl bc,80000000h
        cmpl hl,bc
        call z,pass
        ldl hl,12345678h        ; 7 BFEXT
        bfext de,hl,8,12
        cpl de,456h
        call z,pass
        bfins hl,de,24,4        ; 8 BFINS: bits 27..24 := 6
        ldl bc,16345678h
        cmpl hl,bc
        call z,pass
        ldl hl,1000h            ; 9 ADDL / ANDL immediate, CPL immediate
        addl de,hl,-1
        andl de,de,0F0h
        cpl de,0F0h
        call z,pass
        ldl hl,5                ; 10 CMOVL
        ldl de,7
        ldl bc,9
        cpl hl,5
        cmovl z,hl,de
        cmovl nz,hl,bc
        cpl hl,7
        call z,pass
        ldl hl,1000             ; 11 MULL immediate (signed immediate)
        mull de,hl,-3
        ldl bc,-3000
        cmpl de,bc
        call z,pass
        ldl hl,10               ; 12 MACL
        ldl de,20
        ldl bc,3
        macl hl,de,bc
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
        ldl hl,tmp              ; 16 XADDL
        ldl de,5
        xaddl de,(hl)
        cpl de,10
        jr nz,c16
        ldl de,(hl)
        cpl de,15
        call z,pass
c16:    ldl ix,10               ; 17 DJNZL
        ldl hl,0
c17:    addl hl,hl,2
        djnzl ix,c17
        cpl hl,20
        call z,pass
        ldl ax,0                ; 18 CALLR
        callr sub18
        cpl ax,99
        call z,pass
        ldl hl,tmp+4            ; 19 LDSB / LDZW
        ldsb de,(hl)
        ldl bc,0FFFFFF80h
        cmpl de,bc
        jr nz,c19
        ldzw de,(hl)
        ldl bc,0FF80h           ; (CPL with an immediate sign-extends it: 0FF80h would be -128)
        cmpl de,bc
        call z,pass
c19:    leal ix,(pc+tab-($+5))  ; 20 LDL (IX+rr*4), LEAL (IX+rr*4)
        ldl bc,2
        ldl de,(ix+bc*4)
        cpl de,333h
        jr nz,c20
        leal hl,(ix+bc*4)
        leal de,ix,8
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
        rdcyc hl                ; 23 RDCYC: a few clocks pass
        nop
        nop
        rdcyc de
        subl de,de,hl
        cpl de,1
        jr c,c23
        cpl de,200
        call c,pass
c23:    ldl hl,1234h            ; 24 ROLW / SHRW by n, SEXW
        rolw hl,hl,4            ; 2341h
        shrw hl,hl,1            ; 11A0h
        sexw de,hl
        cpl de,11A0h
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
