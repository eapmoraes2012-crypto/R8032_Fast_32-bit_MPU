; mega.asm - code fetched from a MegaRAM bank (slot 2, page 1, bank register 6000h): RESULT = 0B5Ah if the fetch uses the bank written
        device NOSLOT64K
        org 0
        xor a
        out (0FCh),a
        inc a
        out (0FDh),a
        inc a
        out (0FEh),a
        inc a
        out (0FFh),a
        ld a,0FBh               ; page 0, 2, 3: slot 3 (mapper); page 1 (4000-7FFF): slot 2 (MegaRAM)
        out (0A8h),a
        ld a,0A5h
        out (3Dh),a
        ld a,1
        out (3Eh),a             ; native mode
        ld sp,0F000h
        jp start
        org 40h
DONE:   jr DONE
        org 50h
RESULT: dw 0
        org 80h
start:  ld a,5
        ld (6000h),a            ; MegaRAM bank of 4000-5FFF = 5
        jp 4000h
        savebin "mega0.bin",0,100h
; --- code at 4000h of bank 5 (physical 400000h + 5 * 2000h = 40A000h)
        org 4000h
        ld hl,0B5Ah
        ld (RESULT),hl
        jp DONE
        savebin "mega5.bin",4000h,100h
