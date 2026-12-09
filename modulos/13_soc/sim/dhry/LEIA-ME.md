# Dhrystone 2.1 no SoC R8032

Fontes: Dhrystone 2.1 (Reinhold Weicker), cópia de github.com/zhiyisun/dhrystone. Mudanças: definições K&R → ANSI (SDCC 4.2),
protótipos em `dhry.h`, `main` novo (sem relógio/printf: chama `mark_start` em 80h, roda `NRUNS` voltas, confere os resultados
e grava 600Dh em `_result`, 50h).

    python3 build.py              # n=200 r=50 z=10 voltas → dn.hex, dr.hex, dz.hex (código em 200h, dados em 8000h)
    python3 build.py n=500 z=5    # outras contagens
    cd .. && vvp -n tb_bench.vvp +hex=dhry/dn.hex +words=662 +exp=600d     # +trace mostra o PC a cada 50 mil clocks

Dhrystones/s = voltas × 36e6 / clocks; DMIPS = Dhrystones/s ÷ 1757. Resultados em `docs/R8032_Mudancas.md`
(nativo 6,42 DMIPS; R800 0,535; Z80 0,088).
