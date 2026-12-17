08_fpu/bcd - R8032 mini-FPU (REV12h): MSX BCD doubles, the four operations

What it is
  ST0-ST7 stack of MSX doubles (the MSX-BASIC math-pack format): byte 0 = sign << 7 | exponent (excess 64, 0 = zero), bytes 1-7 = 14 BCD
  digits, high nibble first; value = 0.d1..d14 x 10^(E-64). Same commands as the R8064 FPU unit, so the core microcode and the instruction
  encodings are the R8064's: a program that uses only these instructions runs unchanged on the R8064 (there in binary IEEE: results may differ
  in the last digit).
  Instructions: FADD/FSUB/FMUL/FDIV ST0,STn; FCOM STn; FCOPP; FLD STn; FXCH STn; FSTP STn; FCHS; FABS; FLD1; FLDZ; FINIT; FLDM/FSTM/FSPM (HL);
  FSTSW; FSAVE/FRSTR (uu). REV12u (R8032 only): FADDK / FSUBK ST0,STn (ED BC 28+n / 30+n): ST0 := ST0 +- STn x 10^-k, k = register A (signed, -128..127, REV12v)
  (commands 14 / 15 of kind 0; the exponent of STn is lowered by k before the alignment). The other FPU opcodes of the R8064 are undefined ED opcodes in the R8032 (2-byte NOP, cause 7 with CR14.TE = 1).

Arithmetic
  Correctly rounded to 14 digits, round half to even. One zero. Overflow: OE + PE, +-0.99999999999999E+63; underflow: UE + PE, 0; x/0: ZE, +-max;
  0/0: IE, INDEF = FFFFFFFFFFFFFFFF (any register with a digit above 9 is indefinite); an indefinite operand gives INDEF (FCOM: unordered + IE).
  FLDM normalizes; an invalid digit gives INDEF + IE. Stack faults as on the x87 (IE + SF). C1 = rounded up.

Hardware (rtl/fpu_bcd.v, REV12i compact)
  Three 16-digit shift registers A, B, C (+ quotient Q) and a 4-digit BCD adder (binary carry chain with +6 bias: y + 6 per digit for an
  addend, ~y for a subtrahend). A pass adds or subtracts two registers 4 digits per clock (4 clocks), the registers rotating by 16 bits;
  digit shifts / rotations 1 or 4 digits per clock. FADD: swap (|A| >= |B|), align B (sticky), pass, carry / normalization (rotation by the
  leading-zero count), rounding pass. FMUL: C += B (B right-aligned) once per unit of each multiplier digit, C shifts one digit out per
  multiplier digit (2 guard digits + sticky). FDIV: restoring, the remainder alternates between A and C (no copy), x10 by rotation.
  Two guard digits + sticky (a subtraction with sticky subtracts one unit more: the exact value is then the result plus a positive amount
  below the last digit). Stack in LUT RAM with an indefinite tag per register. r0 is combinational (valid in the done clock).
  Latency (clocks, random operands): FADD/FSUB avg ~25 / max 60, FMUL avg ~250 / max 670 (REV12w, decimal Booth recoding: ~100 / 294), FDIV (REV12x, trials 5B / 2B / 2B / B with quick reject) ~220 / 442 on the same vectors, FDIV avg ~500 / max 1,040, FCOM 3-11.
  Yosys (synth_gowin, unit alone): about 2,180 LUT, 390 ALU, 32 RAM16SDP4 (the REV12h parallel version: 2,950 LUT, 580 ALU, and the board
  build missed 43.2 MHz: Fmax 36.3 MHz, logic 91 %).

Files
  ref/bcd_model.py      model, command by command (exact rational arithmetic, then rounding)
  ref/gen_bvec.py       random command sequences;  ref/gen_bvec_ops.py: arithmetic stress (ties, cancellation, carries, range limits)
  sim/tb_bcd.v          unit against the model
  The core (09_core_min/rtl/r8032_core_min.v, u[106]) instantiates it unless R8032_NO_FPU is defined.

Checks
  python3 ref/gen_bvec.py 2 20000 > v.txt; python3 ref/gen_bvec_ops.py 1 30000 > o.txt
  iverilog -g2012 -o t.vvp sim/tb_bcd.v rtl/fpu_bcd.v; vvp -n t.vvp +vec=v.txt; vvp -n t.vvp +vec=o.txt
  core level: 09_core_min/sim_r32/gen_vectors.sh (random programs with FPU instructions; FPU_PESO=80 for FPU-heavy programs)

fpsd branch: FPSDL / FPSDV ST0,STn (ED BC 38+n / 58+n; kind 0 commands 6 / 7) in both units (compact and fast): pseudo-division
steps repeated inside the unit, r0 = number of steps (<= 255). Vectors: ref/gen_bvec_fpsd.py.
