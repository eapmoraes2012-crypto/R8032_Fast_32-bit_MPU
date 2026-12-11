# Dhrystone 2.1 on the R8032 SoC

Sources: Dhrystone 2.1 (Reinhold Weicker), copy from github.com/zhiyisun/dhrystone. Changes: K&R definitions → ANSI (SDCC 4.2),
prototypes in `dhry.h`, a new `main` (no clock or printf: it calls `mark_start` at 80h, runs `NRUNS` loops, checks the results
and writes 600Dh to `_result`, 50h).

    python3 build.py              # n=200 r=50 z=10 loops → dn.hex, dr.hex, dz.hex (code at 200h, data at 8000h)
    python3 build.py n=500 z=5    # other counts
    cd .. && vvp -n tb_bench.vvp +hex=dhry/dn.hex +words=662 +exp=600d     # +trace prints the PC every 50,000 clocks

Dhrystones/s = loops × 36e6 / clocks; DMIPS = Dhrystones/s ÷ 1757. Results in `docs/R8032_Changes.md`
(native 6.42 DMIPS; R800 0.535; Z80 0.088).
