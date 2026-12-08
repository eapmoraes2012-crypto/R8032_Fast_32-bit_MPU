; fputest.asm - the same binary runs on the R8032 (53-bit FPU) and on the R8064 (64-bit FPU): results at 9000h (8 bytes each)
        ORG 0
        LD SP,0F000h
        FINIT
        LDL HL,X05
        FLD64 (HL)
        FSIN
        LDL HL,9000h+0
        FSP64 (HL)
        LDL HL,X05
        FLD64 (HL)
        FCOS
        LDL HL,9000h+8
        FSP64 (HL)
        LDL HL,X05
        FLD64 (HL)
        FTAN
        LDL HL,9000h+16
        FSP64 (HL)
        LDL HL,X05
        FLD64 (HL)
        FATN
        LDL HL,9000h+24
        FSP64 (HL)
        LDL HL,X05
        FLD64 (HL)
        FEXP
        LDL HL,9000h+32
        FSP64 (HL)
        LDL HL,X2
        FLD64 (HL)
        FLN
        LDL HL,9000h+40
        FSP64 (HL)
        LDL HL,X2
        FLD64 (HL)
        FSQRT
        LDL HL,9000h+48
        FSP64 (HL)
        LDL HL,X05
        FLD64 (HL)
        LDL HL,X2
        FLD64 (HL)
        FPOW
        LDL HL,9000h+56
        FSP64 (HL)
        FSTP ST0
        LDL HL,X3
        FLD64 (HL)
        LDL HL,XM
        FLD64 (HL)
        FPOW
        LDL HL,9000h+64
        FSP64 (HL)
        FSTP ST0
        LDL HL,X3
        FLD64 (HL)
        LDL HL,X10
        FLD64 (HL)
        FDIV ST0,ST1
        LDL HL,9000h+72
        FSP64 (HL)
        FSTP ST0
        LDL HL,X3
        FLD64 (HL)
        LDL HL,X7
        FLD64 (HL)
        FREM
        LDL HL,9000h+80
        FSP64 (HL)
        FSTP ST0
        LDL HL,MPI
        FLDM (HL)
        LDL HL,X2
        FLD64 (HL)
        FMUL ST0,ST1
        LDL HL,9000h+88
        FSPM (HL)
        FSTP ST0
        LDL HL,M15
        FLDM (HL)
        LDL HL,9000h+96
        FSP64 (HL)
        LDL HL,MBIG
        FLDM (HL)
        LDL HL,X3
        FLD64 (HL)
        FDIV ST0,ST1
        LDL HL,9000h+104
        FSPM (HL)
        FSTP ST0
        FLDPI
        LDL HL,X1E6
        FLD64 (HL)
        FMUL ST0,ST1
        LDL HL,9000h+112
        FISTP
        FSTP ST0
        LDL HL,X10
        FLD64 (HL)
        FLN
        FEXP
        LDL HL,9000h+120
        FSP64 (HL)
        FSTSW
        PUSH AF
        POP BC
        LD A,C
        LD (9000h+128),A
FIM:    JR FIM
        ORG 8000h
X05:    DQ 03FE0000000000000h
X2:     DQ 04000000000000000h
X3:     DQ 04008000000000000h
X10:    DQ 04024000000000000h
XM:     DQ 0BFFC000000000000h
X1E6:   DQ 0412E848000000000h
X7:     DQ 0401D000000000000h
MPI:    DQ 09858532659413141h
M15:    DQ 01541h
MBIG:   DQ 034129078563412D0h
