#!/bin/sh
# Full board flow: place, planes, plane fanout, Freerouting, import, autojoin, fill, DRC. Usage: sh run_flow.sh [freerouting.jar]
set -e
JAR=${1:-/home/claude/tools/freerouting-1.9.0.jar}
python3 gen_eq144_pcb.py
for st in planes fanout dsn_keep; do python3 route_eq144_pcb.py $st; done
rm -f r8032_eq144_cart.ses
xvfb-run -a java -jar "$JAR" -de r8032_eq144_cart.dsn -do r8032_eq144_cart.ses -mp 40 -mt 1 -oit 1 > freerouting.log 2>&1
for st in "ses r8032_eq144_cart.ses" merge fill drc; do python3 route_eq144_pcb.py $st; done
AJ_GRID=0.05 AJ_MARGIN=8 python3 route_eq144_pcb.py autojoin
for st in fill drc; do python3 route_eq144_pcb.py $st; done
python3 route_eq144_pcb.py tidy                         # router leftovers flagged by the DRC
python3 route_eq144_pcb.py join                         # board-specific hand fixes (see JOINS / DROP_VIAS)
for st in fill drc; do python3 route_eq144_pcb.py $st; done
