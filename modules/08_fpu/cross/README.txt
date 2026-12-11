cross/ - the same FPU binary on the R8032 and on the R8064

fputest.asm is assembled ONCE with the R8032 assembler (13_soc/msx/asm/asmref.py; R8032AS.COM gives the same bytes) and the
binary (fputest_mem.hex) runs unchanged on both cores in simulation (tb_run32.v: R8032 core + fpu_u32; tb_run64.v: R8064 core +
fpu_unit). Each result is stored at 9000h (8 bytes). Rebuild: see the commands at the end.

Result (R8032 REV6b + FPU, R8064 + new FPU programs), 17 results:
  identical: FSIN FCOS FTAN FEXP of 0.5, FLN 2, FSQRT 2, FPOW (-1.75)^3, 10/3, FREM, FSTM 2*pi (MSX), FLDM 1.5, FSTM of a tiny
             negative quotient (MSX), FIST pi*1e6, F after FSTSW
  1 ulp:     FATN 0.5, FPOW 2^0.5, exp(ln 10)   (the R8032 computes with 53 bits, the R8064 with 64 bits and rounds when storing)
  clocks:    R8032 16571, R8064 21384 (whole program, including the loads and stores)

Commands (from this folder, after the ROMs were generated in both trees):
  python3 ../../13_soc/msx/asm/asmref.py fputest.asm fputest.bin
  (fputest_mem.hex = fputest.bin padded to 64 KB, one byte per line; copy it and the ROM .mem files to r32/ and r64/)
  iverilog -g2012 -DR8032_FPU -o r32/r.vvp tb_run32.v <R8032 core files> ../rtl/fpu_u32.v ../rtl/fpu_d53.v <mul/div>;  cd r32; vvp -n r.vvp
  iverilog -g2012 -o r64/r.vvp tb_run64.v <R8064 core files> <R8064 08_fpu/rtl/fpu_unit.v fpu_seq.v> <mul/div>;  cd r64; vvp -n r.vvp
