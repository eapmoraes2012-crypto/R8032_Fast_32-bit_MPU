#!/bin/bash
# programar.sh - loads an R8032 bitstream into the Tang Nano 20K with openFPGALoader.
# Usage: ./programar.sh <selftest|sdtest|cart> [flash]
#   without "flash": SRAM (temporary, lost at power-off; good for tests)   with "flash": the board's flash (stays after power-off)
# openFPGALoader: https://github.com/trabucayre/openFPGALoader (Linux: package openfpgaloader; Windows: MSYS2 or the release zip).
cd "$(dirname "$0")"
f="r8032_${1:-selftest}.fs"
[ -f "$f" ] || { echo "file not found: $f"; exit 1; }
if [ "$2" = "flash" ]; then openFPGALoader -b tangnano20k -f "$f"; else openFPGALoader -b tangnano20k "$f"; fi
