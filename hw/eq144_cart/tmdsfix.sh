#!/bin/sh
# Re-route TMDS nets on F.Cu only (no vias), one at a time in the given order, then refill and check.
# Usage: sh tmdsfix.sh [NET ...]   (default: TMDS_D0_P TMDS_D1_N; order matters: the first takes the straightest path).
# Used on rev B: D0_P re-routed on F.Cu only; the D1 pair cannot be fully on F.Cu (a decap GND via sits at pin 102),
# so D1_N was re-routed afterwards with AJ_NETS=TMDS_D1_N autojoin (vias allowed).
set -e
NETS=${*:-"TMDS_D0_P TMDS_D1_N"}
python3 route_eq144_pcb.py unroute $NETS
for n in $NETS; do
    python3 route_eq144_pcb.py drc
    AJ_NETS=$n AJ_FONLY=1 AJ_GRID=0.05 AJ_MARGIN=6 python3 route_eq144_pcb.py autojoin
done
for st in fill drc; do python3 route_eq144_pcb.py $st; done
