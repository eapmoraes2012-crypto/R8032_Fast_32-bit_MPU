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
python3 route_eq144_pcb.py dsn_keep && (Freerouting again, -mp 20 -oit 1) && python3 route_eq144_pcb.py ses r8032_eq144_cart.ses
python3 route_eq144_pcb.py join                          # one hand-placed via (+1V8_FT) the router left open
python3 route_eq144_pcb.py fill && python3 route_eq144_pcb.py drc
```
Each step runs in its own process (pcbnew 7 crashes when several run in one).

## Board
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

## To check before manufacturing
1. GW2AR-18 EQ144 (SDRAM version) pinout in Gowin UG115: grounds, pin 35, exposed pad size (footprint uses EP 5 x 5 mm with 0.2 mm thermal vias).
2. MODE[2:0] = 000 is MSPI boot (UG290). 3. FT2232HL and TLV62569DBV pinouts. 4. Edge connector side of pin 1 against a real cartridge.
5. 4-layer stack-up and via 0.25 mm drill with the board house.
