# R8032 cartridge board with GW2AR-LV18EQ144C8/I7 (KiCad 7+)

Same outline, finger tab and edge connector as the routed Tang board (`hardware/r8032_cart`), same scripted flow. The FPGA pin map
lives in `gen_sch.py`; the schematic, the board and the Gowin constraint file are all generated from it.

```
python3 gen_sch.py                                       # schematic (+ netlist.csv)
python3 gen_cst.py                                       # modules/13_soc/pnr/r8032_eq144_cart.cst
kicad-cli sch export netlist -o r8032_eq144_cart.net r8032_eq144_cart.kicad_sch
python3 gen_eq144_pcb.py                                 # board: outline, 4 layers, placement, net classes
python3 route_eq144_pcb.py planes                        # In1.Cu GND, In2.Cu +3V3 with a +1V0 island + corridor to the 1V0 buck
python3 route_eq144_pcb.py fanout                        # locked stub + via from every SMD pad on GND/+3V3/+1V0 to its plane
python3 route_eq144_pcb.py dsn_keep                      # r8032_eq144_cart.dsn (keeps the fanout)
xvfb-run -a java -jar freerouting-1.9.0.jar -de r8032_eq144_cart.dsn -do r8032_eq144_cart.ses -mp 80 -mt 1 -oit 1
python3 route_eq144_pcb.py ses r8032_eq144_cart.ses      # tracks and vias (locked fanout kept)
python3 route_eq144_pcb.py merge && python3 route_eq144_pcb.py fill && python3 route_eq144_pcb.py drc
python3 route_eq144_pcb.py autojoin                      # A* on F.Cu/B.Cu (+ vias) for what Freerouting leaves open (read from drc.rpt)
python3 route_eq144_pcb.py fill && python3 route_eq144_pcb.py drc        # AJ_GRID=0.05 AJ_MARGIN=8 for tight spots
```
TMDS clean-up: `sh tmdsfix.sh [NET...]` re-routes TMDS nets on F.Cu only, one at a time (`autojoin` with AJ_FONLY=1, AJ_NETS=...).
Other steps: `unroute NET...` drops the router's copper of some nets (locked fanout stays), `join` adds hand-listed tracks/vias.
```
```
Each step runs in its own process (pcbnew 7 crashes when several run in one).

## Board
- **Top edge (outside the slot):** microSD (Molex 104031, left), HDMI type A (Molex 208658, TMDS from the four upper right-side
  IOR pairs, fanned out to the right), 3.5 mm stereo jack with a PCM5102A I2S DAC (right). They only use pins: the R8032 bitstream
  leaves them idle; a bitstream such as the V9968 can drive them. No ESD array on TMDS (as on the Tang Nano 20K).
- **4 layers**, 1.6 mm: F.Cu signal / In1.Cu GND / In2.Cu +3V3 with a +1V0 island under the FPGA / B.Cu signal; GND poured on F.Cu and B.Cu.
- **Rules:** signals 0.2 mm, Power (GND, 3V3, 1V0, PLL, FT2232H supplies, VBUS) 0.3 mm, Supply (5 V side, buck SW) 0.6 mm; clearance 0.15 mm;
  vias 0.6/0.3 (router) and 0.5/0.25 (plane fanout); copper 0.5 mm from the edge; no tracks, vias or copper between the fingers, no vias in the tab.
- **Bus pins follow the finger order:** CLOCK and D7..D0 on bank 6 (left side, near the corner), A on bank 5, control on bank 4 (bottom row);
  each 74LVC245 sits right above its fingers (rotation 270, B side down, A8 at the left), so the bus routes nearly straight.
- **Placement:** USB-C on the left edge, FT2232H next to it, FPGA in the middle, flash to its right, buffers above the fingers, power
  (fuse, diodes, two TLV62569 bucks) at the lower left; FPGA and FT2232H decoupling on B.Cu (core/PLL caps under the chip on the 1V0 island,
  VCCO caps just outside the pad ring).
- **DRC:** 0 unconnected items, no copper errors. What remains are silkscreen/text-height warnings, thermal-spoke warnings on the fills and the
  library warning that appears outside the editor.
- The FPGA sits 2.5 mm lower than on rev A (y 24.5) to leave room above it; the strip above its top row and the TMDS fan area are kept
  free of passives by the placer.

## To check before manufacturing
1. GW2AR-18 EQ144 (SDRAM version) pinout in Gowin UG115: grounds, pin 35, exposed pad size (footprint uses EP 5 x 5 mm with 0.2 mm thermal vias).
2. MODE[2:0] = 000 is MSPI boot (UG290). 3. FT2232HL and TLV62569DBV pinouts. 4. Edge connector side of pin 1 against a real cartridge.
5. 4-layer stack-up and via 0.25 mm drill with the board house.
