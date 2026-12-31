; crt0.s - entry of the R8032 SD service (REV16): code linked at 4000h (mapper segments F9h-FBh), data in page 0 at 1000h-1FFFh (monitor RAM),
; stack below 2100h (set by the monitor).
        .module crt0
        .globl  _svc
        .globl  s__INITIALIZER, s__INITIALIZED, l__INITIALIZER, s__DATA, l__DATA
        .area   _HEADER (ABS)
        .org    0x4000
        jp      entry           ; 4000h: service call (parameter block at 3800h)
        .ascii  "SDFS"          ; 4003h: signature
        .db     1, 0            ; 4007h: version 1.0
inited: .db     0               ; 4009h: 0 after loading (and cleared by the monitor at reset): the data area (page 0) is initialized on the first call
entry:  ld      a,(inited)
        or      a
        jr      nz,go
        ld      hl,#s__DATA      ; zero the data area (1000h..)
        ld      bc,#l__DATA
        ld      a,b
        or      c
        jr      z,nozero
        ld      (hl),#0
        dec     bc
        ld      a,b
        or      c
        jr      z,nozero
        ld      d,h
        ld      e,l
        inc     de
        ldir
nozero: ld      hl,#s__INITIALIZER
        ld      de,#s__INITIALIZED
        ld      bc,#l__INITIALIZER
        ld      a,b
        or      c
        jr      z,noinit
        ldir
noinit: ld      a,#1
        ld      (inited),a
go:     jp      _svc
        .area   _HOME
        .area   _CODE
        .area   _INITIALIZER
        .area   _GSINIT
        .area   _GSFINAL
        .area   _DATA
        .area   _INITIALIZED
        .area   _BSEG
        .area   _BSS
        .area   _HEAP
