08_fpu - R8032 FPU (REV7): IEEE doubles, 53-bit precision, compatible with the R8064 FPU

What it is
  The same FPU instruction set as the R8064 (same opcodes, same unit commands, same programs), so an R8032 binary that uses the FPU runs
  unchanged on the R8064 (there with 64-bit precision: results equal or 1 ulp apart; see cross/). Registers ST0-ST7 hold IEEE doubles.
  New instructions on BOTH CPUs: FATN (ED BC 44), FEXP (ED BC 45), FPOW ST0,ST1 (ED BC 46: ST0 := ST0 ^ ST1), FLDM (HL) (ED BC 50: pushes
  the MSX double at (HL)), FSTM (HL) / FSPM (HL) (ED BC 51 / 52: stores ST0 as an MSX double, FSPM also pops).
  MSX double (math-pack format) in memory: byte 0 = sign << 7 | exponent (excess 64; 0 = zero), bytes 1-7 = 14 BCD digits, high first;
  value = 0.d1..d14 x 10^(E - 64).

Build option
  The unit is included only with R8032_FPU defined (read_verilog -DR8032_FPU / iverilog -DR8032_FPU). It does NOT fit the Tang Nano 20K
  (GW2AR-18) with the rest of the SoC: the cart needs 22,958 LUT4 of 20,736 with it (16,806 without). Without R8032_FPU (default, all board
  builds) the FPU opcodes are undefined ED opcodes of their real length: cause-7 exception (aux 0, EPC = the instruction) with CR14.TE = 1,
  so software can emulate them; otherwise skipped.

Precision and special cases (R8032)
  round to nearest; 53-bit results (IEEE double). Denormal operands are read as zero with DE; results below 2^-1022 become zero with UE + PE.
  NaN operand -> INDEFINITE (FFF8000000000000), IE only for a signaling NaN. Infinities as on the x87. FLD64 / FST64 are copies;
  FLD80 / FRSTR round the 80-bit value to a double; FST80 / FSAVE write the exact 80-bit form (FSAVE / FRSTR layout = the R8064's).

Area (Yosys 0.71, synth_gowin -nowidelut, unit alone)
  fpu_d53 (arithmetic core): 2,141 LUT, 464 ALU, 341 FF, 4 MULT18X18
  fpu_u32 (whole unit):      4,847 LUT, 994 ALU, 855 FF, 5 MULT18X18, 32 RAM16SDP4, 2 BSRAM (program ROM)
  (R8064 fpu_unit before this change, for comparison: 4,088 LUT, 622 ALU, 765 FF, 4 MULT18X18)

Latency (clocks of the unit, average): FADD 20, FMUL 14, FDIV 97, FSQRT 148; FSIN/FCOS/FTAN about 800-900, FLN 510, FATN 760,
  FEXP 240, FPOW 310, FLDM 49, FSTM 40 (tb_u32 random sequences).

Files
  rtl/fpu_d53.v      arithmetic core (68-bit datapath, one adder, 64x16 DSP multiply per step, bit-serial divide / square root)
  rtl/fpu_u32.v      the unit: stack in LUT RAM, status word, program executor (ROM generated between the GENERATED marks)
  ref/fpref53.py     exact model of the core;  ref/fpref.py: the R8064 80-bit model
  ref/gen_fpu_prog2.py  programs and constants for BOTH CPUs (target 'r8032' / 'r8064'); write_rtl() fills the ROM of the unit
  ref/fpu_model.py   model of the unit, command by command (Unit('r8032') / Unit('r8064'))
  ref/gen_vec53.py + sim/tb_d53.v   core against fpref53 (120,000 vectors)
  ref/gen_uvec.py + sim/tb_u32.v    unit against fpu_model (random command sequences; registers, r0/r1, status word, empties)
  cross/             the same binary on both CPUs

Checks
  python3 ref/gen_uvec.py r8032 <seed> 4000 > uv.txt;  iverilog -g2012 -o u.vvp sim/tb_u32.v rtl/fpu_u32.v rtl/fpu_d53.v;  vvp -n u.vvp +vec=uv.txt
  core level: 09_core_min/sim_r32/gen_vectors.sh (random programs with FPU, -DR8032_FPU) and NOFPU=1 (board build: FPU opcodes undefined)
