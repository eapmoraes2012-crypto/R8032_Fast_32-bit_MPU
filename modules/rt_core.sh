#!/bin/bash
# rt_core.sh - Linux regression of the R8032: core (module 09), governor / MSX system (module 10), SoC (module 13). Needs iverilog/vvp and python3.
# Usage: bash rt_core.sh <out dir> [quick]   -> one .txt per test in <out dir> and a summary (summary.txt: RESULT/ERROR lines per test).
# "quick" skips the random Z80 test (z80t, 100 seeds), the random R8032 programs (sim_r32, 20 new seeds) and the long SoC tests.
M=$(cd "$(dirname "$0")" && pwd); O=$(mkdir -p "$1" && cd "$1" && pwd); Q=$2
C9=$M/09_core_min; R=$C9/rtl
CORE="$R/r8032_core_min.v $R/r8032_decode.v $R/r8032_decode_rom.v $R/regfile32.v $R/regmap_b.v $R/regmerge.v $R/alu_prep.v $R/alu_core_s.v $M/03_muldiv/rtl/mul_unit.v $M/03_muldiv/rtl/div_unit.v $M/08_fpu/bcd/rtl/fpu_bcd.v $M/08_fpu/bcd/rtl/fpu_bcd_compact.v"
MEMS="uop.mem mainctrl.mem rom_ed_a.mem rom_ed_b.mem amb_idx.mem ctrl.mem ctrl_b.mem"
run() { local n=$1; shift; ( "$@" ) > "$O/$n.txt" 2>&1; }
# ---- the ROM images live in 09_core_min/sim (generated there); every other folder gets a copy
for d in $C9/sim_z80 $C9/sim_r32 $C9/sim/z80t $M/10_mode_gov/sim $M/13_soc/sim $M/13_soc/pnr; do
  for f in $MEMS; do cp -f $C9/sim/$f $d/; done
done
cp -f $C9/sim/*.mem $C9/sim/*.vh $M/10_mode_gov/sim/ 2>/dev/null; cp -f $C9/sim/*.mem $M/13_soc/sim/
cp -f $M/13_soc/fw/monitor_l?.hex $M/13_soc/pnr/
# ---- module 09: unit programs
cd $C9/sim
for t in core bank seq blk io irq irq3 ldai xing exini cplneg; do iverilog -g2012 -o $O/m09_$t.vvp tb_$t.v $CORE && run m09_$t vvp -n $O/m09_$t.vvp; done
iverilog -g2012 -o $O/m09_irq2.vvp tb_irq2.v $CORE && run m09_irq2 sh -c "vvp -n $O/m09_irq2.vvp; vvp -n $O/m09_irq2.vvp +im2"
# ---- module 09: Z80 against the reference model (step by step: 2 random programs with all pages + 20,000 ZEXDOC instructions) (-DR8032_NO_WLDIR: the trace has one line per LDIR iteration, so the native word mode is off here)
cd $C9/sim_z80
iverilog -g2012 -DR8032_NO_WLDIR -o $O/z80core.vvp tb_z80core.v $CORE && run m09_z80core sh -c "for v in r53 r56 zex; do echo --- \$v; vvp -n $O/z80core.vvp +hex=vec/\${v}_mem.hex +trace=vec/\${v}_trace.txt +fim=vec/\${v}_fim.hex; done"
# ---- module 09: R8032 16/32-bit instructions + system against the Python model (step by step and free-running); REV8: no FPU (FPU opcodes undefined)
cd $C9/sim_r32
iverilog -g2012 -o $O/r32c.vvp tb_r32core.v $CORE && run m09_r32 sh -c "for v in p1 p2; do vvp -n $O/r32c.vvp +hex=vec/\${v}_mem.hex +trace=vec/\${v}_trace.txt +fim=vec/\${v}_fim.hex +fpu=vec/\${v}_fpu.hex; vvp -n $O/r32c.vvp +hex=vec/\${v}_mem.hex +trace=vec/\${v}_trace.txt +fim=vec/\${v}_fim.hex +fpu=vec/\${v}_fpu.hex +livre; done"
[ "$Q" = quick ] || run m09_r32rand ./gen_vectors.sh 3000 $(seq 101 120)
# ---- module 09: random Z80 programs, free-running, against the Python model
[ "$Q" = quick ] || (cd $C9/sim/z80t && run m09_z80rand python3 z80rand.py 1 100)
# ---- module 10: governor, system, timing
cd $M/10_mode_gov/sim; R10=../rtl
CG="$R10/r8032_cpu_gov.v $R10/r8032_mode.v $R10/timing_gov.v $R10/mem_class.v $CORE"
SYS="$R10/r8032_msx_sys.v $R10/r8032_fifo_if.v $M/10_msx_mem/rtl/msx_mem.v $CG"
iverilog -g2012 -o $O/m10_mode.vvp tb_mode.v $R10/r8032_mode.v && run m10_mode vvp -n $O/m10_mode.vvp
iverilog -g2012 -o $O/m10_mem.vvp tb_mem.v $R10/mem_class.v && run m10_mem vvp -n $O/m10_mem.vvp
iverilog -g2012 -o $O/m10_gov.vvp tb_gov.v $R10/timing_gov.v && run m10_gov vvp -n $O/m10_gov.vvp
iverilog -g2012 -o $O/m10_cg.vvp tb_cpu_gov.v $CG && run m10_cpu_gov sh -c "vvp -n $O/m10_cg.vvp +native; vvp -n $O/m10_cg.vvp; vvp -n $O/m10_cg.vvp +r800; vvp -n $O/m10_cg.vvp +r800 +ext"
for t in sys sys_seq sys_ldir sys_irq; do iverilog -g2012 -o $O/m10_$t.vvp tb_$t.v $SYS && run m10_$t sh -c "vvp -n $O/m10_$t.vvp; vvp -n $O/m10_$t.vvp +r800"; done
iverilog -g2012 -o $O/m10_fifo.vvp tb_fifo.v $R10/r8032_fifo_if.v && run m10_fifo vvp -n $O/m10_fifo.vvp
iverilog -g2012 -o $O/m10_sfifo.vvp tb_sys_fifo.v $SYS && run m10_sys_fifo vvp -n $O/m10_sfifo.vvp
# ---- module 13: SoC
cd $M/13_soc/sim; S=../rtl; R10=../../10_mode_gov/rtl
SOC="$S/r8032_soc.v $S/r8032_memsys.v $S/mem_arb5.v $S/r8032_boot.v $S/r8032_xbuf.v $S/r8032_sdspi.v $S/cache_dm.v $S/mmu.v $S/sdram_ctrl.v sdram_model.v $R10/r8032_cpu_gov.v $R10/r8032_msx_sys.v $R10/r8032_fifo_if.v $R10/r8032_mode.v $R10/timing_gov.v $R10/mem_class.v ../../10_msx_mem/rtl/msx_mem.v $CORE"
for t in soc soc_nat soc_hi soc_boot; do iverilog -g2012 -o $O/s_$t.vvp tb_$t.v $SOC && run s_$t vvp -n $O/s_$t.vvp; done
iverilog -g2012 -o $O/s_exc.vvp tb_soc_exc.v $SOC && run s_exc sh -c "for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14; do vvp -n $O/s_exc.vvp +sc=\$i; done"
iverilog -g2012 -o $O/s_slot.vvp tb_slot_if.v $S/r8032_slot_if.v $S/r8032_slot_dec.v $R10/r8032_fifo_if.v && run s_slot_if vvp -n $O/s_slot.vvp
iverilog -g2012 -DSIM -o $O/s_clk.vvp tb_clkgen.v $S/r8032_clkgen.v && run s_clkgen vvp -n $O/s_clk.vvp
iverilog -g2012 -o $O/s_wait.vvp tb_wait.v $SOC && run s_wait_cpi sh -c "for k in 0 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25 26 27 28 29; do vvp -n $O/s_wait.vvp +k=\$k | grep kind=; done"
# OPT (REV2): Z80 benchmark programs in native mode (bench/bench.asm: sieve, CRC-16, bubble sort, Fibonacci, memory copy, multiply): clocks + RESULT check
[ "$Q" = quick ] || { iverilog -g2012 -o $O/s_bench.vvp tb_bench.v $SOC && run s_bench sh -c "for e in 1:076b 2:f99a 3:5d60 4:03db 5:1e14 6:d200; do vvp -n $O/s_bench.vvp +b=\${e%%:*} +exp=\${e##*:} | grep -A1 '^bench'; done"; }
# REV3: code fetched from a MegaRAM bank (the fetch-side mapper copies get the bank-register writes)
iverilog -g2012 -o $O/s_mega.vvp tb_bench.v $SOC && run s_mega_fetch sh -c "vvp -n $O/s_mega.vvp +b=9 +exp=0b5a +hex2=bench/mega5.hex +at2=102800 | grep '^bench'"
# backward JRW (the random native test only branches forward)
run s_jrw_back sh -c "vvp -n $O/s_mega.vvp +b=8 +exp=0005 | grep '^bench'"
# REV13: three-operand ALU, MULL, (IX+rr) / (IY+rr), (PC+dd), LEAL on the full SoC (bench/bench32_7.asm, result checked against a Python model)
run s_rev13 sh -c "vvp -n $O/s_mega.vvp +b=27 +exp=5858 | grep '^bench'"
# REV14: immediates, CMOVL, MACL, PUSHM/POPM, word LDIR, LDIRL/FILLL, XADDL, DJNZL, CALLR, scaled index, ICINV/DCINV, RDCYC (bench/bench32_8.asm: 15 self-checks)
run s_rev14 sh -c "vvp -n $O/s_mega.vvp +b=28 +words=512 +exp=0014 | grep '^bench'"
# the Tang Nano self-test (fw/selftest.asm) on the SoC with the SDRAM model: about 50 minutes, only with SELFTEST=1
if [ "$SELFTEST" = 1 ]; then { iverilog -g2012 -s tb_selftest -o $O/s_selftest.vvp tb_selftest.v sd_model.v ../rtl/r8032_selftest_top.v $SOC && run s_selftest vvp -n $O/s_selftest.vvp; }; fi
if [ "$Q" != quick ]; then
  iverilog -g2012 -DR8032_NO_DMA -o $O/s_mon.vvp tb_soc_mon.v $SOC && run s_soc_mon vvp -n $O/s_mon.vvp
  iverilog -g2012 -DSIM -DR8032_NO_DMA -o $O/s_cart.vvp tb_cart_mon.v $S/r8032_cart_top.v $S/r8032_clkgen.v $S/r8032_slot_if.v $S/r8032_slot_dec.v $SOC && run s_cart_mon sh -c "vvp -n $O/s_cart.vvp; vvp -n $O/s_cart.vvp +p2"
  # REV16: SD card service on the full SoC (monitor + SDFS.BIN + SPI + card model on a FAT32 image; +exFAT with SDSIM=1): about 25 min each
  (cd sdt && ./mk_sdt.sh) && cp sdt/fat32.img $O/sd_f32.img && cp sdt/exfat.img $O/sd_ex.img && \
  iverilog -g2012 -DR8032_NO_DMA -o $O/s_sd.vvp tb_soc_sd.v sd_model.v $SOC && run s_soc_sd_fat32 vvp -n $O/s_sd.vvp +sdimg=$O/sd_f32.img +hello
  [ "$SDSIM" = 1 ] && run s_soc_sd_exfat vvp -n $O/s_sd.vvp +sdimg=$O/sd_ex.img
  # REV16: SD card tests of the Tang Nano self-test (firmware selftest_sd: only the SD tests) on an MBR + FAT32 image: about 20 min
  cp sdt/mbr_fat32.img $O/st_mbr_fat32.img && iverilog -g2012 -DSDONLY -s tb_selftest -o $O/s_selftest_sd.vvp tb_selftest.v sd_model.v ../rtl/r8032_selftest_top.v $SOC && \
  run s_selftest_sd vvp -n $O/s_selftest_sd.vvp +sdimg=$O/st_mbr_fat32.img
  iverilog -g2012 -DSIM -DR8032_NO_DMA -o $O/s_cart2.vvp tb_cart2_win.v $S/r8032_cart2_top.v $S/r8032_slot_win.v $S/r8032_clkgen.v $S/r8032_slot_if.v $S/r8032_slot_dec.v $SOC && run s_cart2_win vvp -n $O/s_cart2.vvp   # REV12q: R8032 cartridge board, MSX window
fi
# ---- summary
cd $O; for f in *.txt; do [ "$f" = summary.txt ] && continue; echo "== $f"; grep -aiE "RESULT|ERROR|FAIL|mismatch|diverg|CPI=" "$f" | grep -v "^WARNING" | sort | uniq -c | head -12; done > summary.txt
echo done
