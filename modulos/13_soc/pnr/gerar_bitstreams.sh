#!/bin/bash
# gerar_bitstreams.sh - open-source flow for the Tang Nano 20K (GW2AR-LV18QN88C8/I7): Yosys -> nextpnr-himbaechel -> gowin_pack (apycula).
# Writes in this folder (bitstreams in ../tangnano/):
#   r8032_selftest.fs  self-test of the bare board (UART 115200 on the USB port, LEDs, KEY1/KEY2)          [ys_selftest.ys, tangnano20k_selftest.cst]
#   r8032_sdtest.fs    SDRAM clock-phase sweep (UART), no CPU                                               [ys_sdtest.ys,   tangnano20k_sdtest.cst]
#   r8032_cart.fs      MSX cartridge (V9968_Cartridge board), 42.95 MHz from clk14m                          [ys_cart.ys,     tangnano20k_cart_oss.cst]
# Usage: bash gerar_bitstreams.sh [selftest] [sdtest] [cart]      (default: all three)
# Seeds: the place and route is repeated with the seeds in SEEDS (default "2 3 1 4 5 6") until one has no hold violation (the decoder ROM
# address inputs can show -0.12 ns depending on the placement); if none is clean, the last one is packed and a warning is printed.
# Tools: pip install yowasp-yosys yowasp-nextpnr-himbaechel-gowin apycula   (or native yosys >= 0.40, nextpnr-himbaechel, gowin_pack).
set -e
cd "$(dirname "$0")"
YOSYS=${YOSYS:-$(command -v yosys >/dev/null && yosys -V | grep -q "0\.[4-9][0-9]" && echo yosys || echo yowasp-yosys)}
NEXTPNR=${NEXTPNR:-$(command -v nextpnr-himbaechel >/dev/null && echo nextpnr-himbaechel || echo yowasp-nextpnr-himbaechel-gowin)}
SEEDS=${SEEDS:-2 3 1 4 5 6}
mkdir -p ../tangnano
# ROM images next to the .ys files (the master copies are in 09_core_min/sim and fw/)
cp -f ../../09_core_min/sim/{uop,mainctrl,rom_ed_a,rom_ed_b,amb_idx,ctrl_b}.mem . 2>/dev/null || true
cp -f ../../10_mode_gov/sim/gov_rom.mem . 2>/dev/null || true
cp -f ../fw/selftest_l?.hex ../fw/monitor_l?.hex .
build() {   # build <name> <cst> <freq>
    local n=$1 cst=$2 f=$3
    echo "=== $n: synthesis ($YOSYS)"
    $YOSYS -q -l ys_$n.log ys_$n.ys
    local hv=1
    for sd in $SEEDS; do
        echo "=== $n: place and route ($NEXTPNR, seed $sd, $f MHz)"
        rm -f pnr_$n.json
        $NEXTPNR --json g$n.json --write pnr_$n.json --device GW2AR-LV18QN88C8/I7 --vopt family=GW2A-18C --vopt cst=$cst \
                 --freq $f --router router2 --seed $sd --log pnr_$n.log > /dev/null || true
        grep "Max frequency" pnr_$n.log | tail -1
        hv=$(grep -c "Hold/min time violation for" pnr_$n.log || true)
        ok=$(grep "Max frequency" pnr_$n.log | tail -1 | grep -c "PASS" || true)
        echo "hold violations: $hv, setup: $([ "$ok" = "1" ] && echo PASS || echo FAIL)"
        [ -f pnr_$n.json ] || ok=0   # an interrupted or failed route writes no result
        [ "$hv" = "0" ] && [ "$ok" = "1" ] && break
    done
    [ "$hv" = "0" ] && [ "$ok" = "1" ] || echo "WARNING: $n packed with $hv hold violations or a setup failure (see pnr_$n.log)"
    echo "=== $n: bitstream (gowin_pack)"
    gowin_pack -d GW2A-18C -o ../tangnano/r8032_${n}_rev10.fs pnr_$n.json
    ls -la ../tangnano/r8032_${n}_rev10.fs
}
for t in ${@:-selftest sdtest cart}; do
    case $t in
        selftest) build selftest tangnano20k_selftest.cst 27 ;;
        sdtest)   build sdtest   tangnano20k_sdtest.cst   57.375 ;;
        cart)     build cart     tangnano20k_cart_oss.cst 42.95 ;;
        *) echo "unknown: $t"; exit 1 ;;
    esac
done
