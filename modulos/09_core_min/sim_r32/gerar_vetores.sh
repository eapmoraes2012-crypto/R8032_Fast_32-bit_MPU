#!/bin/bash
# Generates random programs of the R8032 16/32-bit instructions and compares the core with the model (Linux/WSL: python3, iverilog).
# usage: ./gerar_vetores.sh <N> <seed> [seed...]     (each program is checked step by step AND free-running)
#        XDEF=-DR8032_NO_FPU ./gerar_vetores.sh ... : core without the mini-FPU unit (REV12h: the unit is included by default)
set -e
cd "$(dirname "$0")"; S=../sim; R=../rtl; W=${TMPDIR:-/tmp}/r32core; mkdir -p $W; N=$1; shift
cp $S/uop.mem $S/mainctrl.mem $S/rom_ed_a.mem $S/rom_ed_b.mem $S/amb_idx.mem $S/ctrl.mem $S/ctrl_b.mem $W
D="-DR8032_FPU_TRANS $XDEF"   # REV12s: the random programs use FLN / FATN, so the unit with them (the default unit gives INDEF)
iverilog -g2012 $D -o $W/r.vvp tb_r32core.v $R/r8032_core_min.v $R/r8032_decode.v $R/r8032_decode_rom.v $R/regfile32.v $R/regmap_b.v $R/regmerge.v $R/alu_prep.v $R/alu_core_s.v ../../03_muldiv/rtl/mul_unit.v ../../03_muldiv/rtl/div_unit.v ../../08_fpu/bcd/rtl/fpu_bcd.v ../../08_fpu/bcd/rtl/fpu_bcd_compact.v ../../08_fpu/bcd/rtl/fpu_bcd_trans.v
for s in "$@"; do
  python3 gen_r32_prog.py $s $W/p$s $N 2>/dev/null
  (cd $W && vvp -n r.vvp +hex=p${s}_mem.hex +trace=p${s}_trace.txt +fim=p${s}_fim.hex +fpu=p${s}_fpu.hex | grep -E "DIVERG|core:|model:|MEMORY|instructions|RESULT"
            vvp -n r.vvp +hex=p${s}_mem.hex +trace=p${s}_trace.txt +fim=p${s}_fim.hex +fpu=p${s}_fpu.hex +livre | grep -E "DIVERG|MEMORY|RESULT")
done
