; bench.asm - Z80 benchmark programs for the R8032 core (native mode, MMU off, caches on).
        device NOSLOT64K
; Assemble: sjasmplus --raw=bN.bin -DBENCH=N bench.asm. The testbench counts the clocks from START to DONE and checks RESULT.
        org 0
        xor a
        out (0FCh),a
        inc a
        out (0FDh),a
        inc a
        out (0FEh),a
        inc a
        out (0FFh),a            ; mapper segments 0..3 = physical 0..FFFFh
        ld a,0FFh
        out (0A8h),a            ; all pages in slot 3 (mapper RAM)
        ld a,0A5h
        out (3Dh),a
        ld a,1
        out (3Eh),a             ; native mode
        ld sp,8000h
        jp start
        org 40h
DONE:   jr DONE
        org 50h
RESULT: dw 0
        org 80h
start:
    if BENCH == 1               ; sieve of Eratosthenes, 8190 flags, 1 pass: RESULT = 1899 primes
        ld hl,FLAGS
        ld de,FLAGS+1
        ld bc,8190
        ld (hl),1
        ldir
        ld ix,0                 ; count
        ld hl,0                 ; i
s_loop: ld de,FLAGS
        push hl
        add hl,de
        ld a,(hl)
        pop hl
        or a
        jr z,s_next
        push hl                 ; prime = i + i + 3
        add hl,hl
        ld de,3
        add hl,de
        ex de,hl                ; DE = prime
        pop hl
        push hl
        add hl,de               ; k = i + prime
s_kill: ld a,h
        cp 20h                  ; k < 8190 (k <= 1FFDh)
        jr nc,s_kend
        push hl
        ld bc,FLAGS
        add hl,bc
        ld (hl),0
        pop hl
        add hl,de
        jr s_kill
s_kend: pop hl
        inc ix
s_next: inc hl
        ld a,h
        cp 1Fh
        jr nz,s_loop
        ld a,l
        cp 0FEh
        jr nz,s_loop
        ld (RESULT),ix
        jp DONE
    endif
    if BENCH == 2               ; CRC-16 CCITT (bitwise) over 1024 bytes of the code: RESULT = CRC
        ld hl,0
        ld bc,1024
        ld de,0FFFFh
c_byte: ld a,(hl)
        xor d
        ld d,a
        push bc
        ld b,8
c_bit:  sla e
        rl d
        jr nc,c_nx
        ld a,d
        xor 10h
        ld d,a
        ld a,e
        xor 21h
        ld e,a
c_nx:   djnz c_bit
        pop bc
        inc hl
        dec bc
        ld a,b
        or c
        jr nz,c_byte
        ld (RESULT),de
        jp DONE
    endif
    if BENCH == 3               ; bubble sort of 64 bytes (descending -> ascending): RESULT = checksum of i*data[i]
        ld hl,DATA
        ld b,64
        ld a,64
b_ini:  ld (hl),a
        inc hl
        dec a
        djnz b_ini
        ld c,63
b_out:  ld hl,DATA
        ld b,c
b_in:   ld a,(hl)
        inc hl
        cp (hl)
        jr c,b_ok
        jr z,b_ok
        ld d,(hl)
        ld (hl),a
        dec hl
        ld (hl),d
        inc hl
b_ok:   djnz b_in
        dec c
        jr nz,b_out
        ld hl,0                 ; checksum = sum of data[i] * (i+1)
        ld ix,DATA
        ld b,64
        ld de,0
b_ck:   inc de
        ld a,(ix+0)
        push bc
        ld b,a
b_mul:  add hl,de
        djnz b_mul
        pop bc
        inc ix
        djnz b_ck
        ld (RESULT),hl
        jp DONE
    endif
    if BENCH == 4               ; recursive Fibonacci fib(16) = 987 (CALL/RET, PUSH/POP)
        ld hl,16
        call fib
        ld (RESULT),hl
        jp DONE
fib:    ld a,h                  ; HL = n -> HL = fib(n)
        or a
        jr nz,f_rec
        ld a,l
        cp 2
        ret c
f_rec:  dec hl
        push hl
        call fib
        ex (sp),hl              ; HL = n-1, (SP) = fib(n-1)
        dec hl
        call fib
        pop de
        add hl,de
        ret
    endif
    if BENCH == 5               ; memory copy: LDIR 4096 bytes + byte loop 2048 bytes + 16-bit sum: RESULT = sum
        ld hl,0
        ld de,DATA
        ld bc,4096
        ldir
        ld hl,DATA
        ld de,DATA+4096
        ld bc,2048
m_cp:   ld a,(hl)
        ld (de),a
        inc hl
        inc de
        dec bc
        ld a,b
        or c
        jr nz,m_cp
        ld hl,DATA+4096
        ld bc,2048
        ld de,0
m_sum:  ld a,(hl)
        add a,e
        ld e,a
        jr nc,m_n
        inc d
m_n:    inc hl
        dec bc
        ld a,b
        or c
        jr nz,m_sum
        ld (RESULT),de
        jp DONE
    endif
    if BENCH == 6               ; 16x16 shift-and-add multiply, 256 products: RESULT = low 16 bits of the sum
        ld ix,0
        ld bc,1234h
        ld iy,256
p_lp:   push bc
        ld de,0ABCh
        ld hl,0
        ld a,16
p_bit:  add hl,hl
        rl c
        rl b
        jr nc,p_n
        add hl,de
p_n:    dec a
        jr nz,p_bit
        ex de,hl
        add ix,de
        pop bc
        inc bc
        dec iy
        ld a,iyh
        or iyl
        jr nz,p_lp
        ld (RESULT),ix
        jp DONE
    endif
        org 1000h
FLAGS:
DATA:
        savebin "bench.bin",0,400h
