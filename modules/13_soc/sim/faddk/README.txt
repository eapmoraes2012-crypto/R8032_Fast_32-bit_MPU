faddk/ - REV12u: FADDK / FSUBK ST0,STn (ST0 := ST0 +- STn x 10^-k, k = register A) on the full SoC

  tb_dump.v   tb_bench.v plus a dump of +nd=<n> words from B000h at the end
  socfk.py    random FADDK / FSUBK cases against 08_fpu/bcd/ref/bcd_model.py (result of each case stored with FSTM)
  socpsd.py   (fpsd branch) random FPSDL / FPSDV cases against the model (A = q, ST0, ST1)
  hdr.asm     program header of socfk.py / socpsd.py
  lnatan.py   ln and atan two ways each (pseudo-division with FADDK / FSUBK or FPSD, and table + short polynomial), sin / cos / tan (table + short series), clocks and error

Build (from this folder):
  iverilog -g2012 -o dump.vvp tb_dump.v ../sdram_model.v \
    ../../../03_muldiv/rtl/div_unit.v ../../../03_muldiv/rtl/mul_unit.v ../../../08_fpu/bcd/rtl/fpu_bcd.v ../../../08_fpu/bcd/rtl/fpu_bcd_compact.v ../../../09_core_min/rtl/alu_core_s.v ../../../09_core_min/rtl/alu_prep.v ../../../09_core_min/rtl/r8032_core_min.v ../../../09_core_min/rtl/r8032_decode.v ../../../09_core_min/rtl/r8032_decode_rom.v ../../../09_core_min/rtl/regfile32.v ../../../09_core_min/rtl/regmap_b.v ../../../09_core_min/rtl/regmerge.v ../../../10_mode_gov/rtl/mem_class.v ../../../10_mode_gov/rtl/r8032_cpu_gov.v ../../../10_mode_gov/rtl/r8032_fifo_if.v ../../../10_mode_gov/rtl/r8032_mode.v ../../../10_mode_gov/rtl/r8032_msx_sys.v ../../../10_mode_gov/rtl/timing_gov.v ../../../10_msx_mem/rtl/msx_mem.v ../../rtl/cache_dm.v ../../rtl/mem_arb5.v ../../rtl/mmu.v ../../rtl/r8032_boot.v ../../rtl/r8032_memsys.v ../../rtl/r8032_soc.v ../../rtl/r8032_xbuf.v ../../rtl/sdram_ctrl.v
  python3 socfk.py 1 150      -> cases 150 mismatches 0
  python3 lnatan.py lnk atk lnp atp

Results (REV12u, compact unit, warm caches, clocks per call without the harness; 24 inputs):
  lnk (FADDK pseudo-division, k = 0..7 + w - w^2/2)            2,967 clocks   abs. error <= 3.4e-13
  lnp (90-entry table + atanh series, 5 terms)                 2,744 clocks   abs. error <= 8.3e-14
  atk (FSUBK / FADDK pseudo-division, k = 0..7 + y / x)        4,283 clocks   rel. error <= 11.7 units of the 14th digit
  atp (100-entry table + 3-term series)                        2,056 clocks   rel. error <= 4.7 units of the 14th digit
  lnd (fpsd branch: FPSDL, k = 0..7, table of q x ln(1+10^-k))  1,469 clocks   abs. error <= 2.2e-13
  atd (fpsd branch: FPSDV, k = 0..7, table of q x atan(10^-k)) 2,500 clocks   rel. error <= 10.7 units of the 14th digit
  Each pseudo-division trial costs 60-120 clocks in software (FLD, FADDK / FSUBK, FCOM, FSTSW, branch; a success also
  updates the accumulator), about 30 trials per call: FADDK alone does not beat a table-driven polynomial.

REV12w (FMUL with decimal Booth recoding), same programs: sin 1,791 (before 3,019), cos 1,797 (3,025), tan 2,806 (4,200), atp 1,712 (2,056),
lnp 2,222 (2,744), lnk 2,902 (2,967) clocks per call. VVP=<other dump.vvp> selects another build of the testbench.
REV12x (FDIV with fewer trials): tan 2,545, atp 1,482, lnp 1,996, sin 1,791, cos 1,797 clocks per call.
