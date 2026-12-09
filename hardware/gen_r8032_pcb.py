#!/usr/bin/env python3
# gen_r8032_pcb.py - R8032 cartridge board (KiCad 7, pcbnew API): board outline (standard MSX cartridge edge, 2 x 25
# fingers at 2.54 mm), the two project footprints (Tang Nano 20K soldered flat, MSX edge connector), every part placed and every pad on its net
# from the schematic netlist (r8032_cart.net), net classes (Power 0.6 mm) and a no-track area over the gold fingers. Route with route_r8032_pcb.py.
# Usage: python3 gen_r8032_cart.py && kicad-cli sch export netlist ... && python3 gen_r8032_pcb.py
import os, re, json, pcbnew
HERE = os.path.dirname(os.path.abspath(__file__)); OUT = os.path.join(HERE, 'r8032_cart'); PRETTY = os.path.join(OUT, 'R8032.pretty')
KFP = '/usr/share/kicad/footprints'
MM = pcbnew.FromMM
def V(x, y): return pcbnew.VECTOR2I(MM(x), MM(y))
os.makedirs(PRETTY, exist_ok=True)
X0, Y0 = 100.0, 52.0          # board origin on the page (same as MSX_Accelerator.kicad_pcb)
W, H = 100.0, 64.5            # board: 100 mm body, 54 mm tall, finger tab below it to 64.5 mm (the cartridge case limit is 65 mm)
BODY = 54.0                   # bottom of the body = top of the fingers
# outline of the cartridge board (from MSX_Accelerator.kicad_pcb): notch at the lower left, finger tab 20.8 .. 86 mm
OUTLINE = [(0, 0), (W, 0), (W, BODY), (86.0, BODY), (86.0, H), (20.8, H), (20.8, BODY), (8.0, BODY), (8.0, 40.0), (0, 40.0)]
JX, JY = 53.62, 59.0          # centre of the finger row (pin 1 at JX + 30.48, pin 49 at JX - 30.48)

# ---------------------------------------------------------------- project footprints
def text(fp, layer, s, x, y, size=1.0):
    t = pcbnew.FP_TEXT(fp); t.SetText(s); t.SetLayer(layer); t.SetPos0(V(x, y)); t.SetPosition(V(x, y)); t.SetTextSize(V(size, size)); fp.Add(t)
def line(fp, layer, x1, y1, x2, y2, w=0.12):
    s = pcbnew.FP_SHAPE(fp); s.SetShape(pcbnew.SHAPE_T_SEGMENT); s.SetLayer(layer); s.SetStart0(V(x1, y1)); s.SetEnd0(V(x2, y2)); s.SetStart(V(x1, y1)); s.SetEnd(V(x2, y2)); s.SetWidth(MM(w)); fp.Add(s)
def rect(fp, layer, x1, y1, x2, y2, w=0.12):
    for a in ((x1, y1, x2, y1), (x2, y1, x2, y2), (x2, y2, x1, y2), (x1, y2, x1, y1)): line(fp, layer, *a, w)

def make_tang():
    fp = pcbnew.FOOTPRINT(None); fp.SetFPID(pcbnew.LIB_ID('R8032', 'TangNano20K_Soldered'))
    fp.SetReference('U**'); fp.SetValue('Tang_Nano_20K')
    fp.Reference().SetPos0(V(0, -12.5)); fp.Value().SetPos0(V(0, 0)); fp.Value().SetLayer(pcbnew.F_Fab)
    for n in range(1, 41):
        p = pcbnew.PAD(fp); p.SetNumber(str(n)); p.SetAttribute(pcbnew.PAD_ATTRIB_PTH)
        p.SetShape(pcbnew.PAD_SHAPE_RECT if n == 1 else pcbnew.PAD_SHAPE_OVAL); p.SetSize(V(1.6, 2.0)); p.SetDrillSize(V(1.0, 1.0))
        p.SetLayerSet(pcbnew.PAD.PTHMask())
        x, y = (-24.13 + 2.54 * (n - 1), 10.16) if n <= 20 else (24.13 - 2.54 * (n - 21), -10.16)
        p.SetPos0(V(x, y)); p.SetPosition(V(x, y)); fp.Add(p)
    rect(fp, pcbnew.F_Fab, -27.5, -11.5, 27.5, 11.5); rect(fp, pcbnew.F_SilkS, -27.6, -11.6, 27.6, 11.6)
    rect(fp, pcbnew.F_CrtYd, -27.75, -11.75, 27.75, 11.75, 0.05)
    rect(fp, pcbnew.F_SilkS, -28.6, -4.5, -25.6, 4.5)          # USB-C end (pins 1 and 40)
    text(fp, pcbnew.F_SilkS, 'USB-C', -22.5, 0, 1.2)
    text(fp, pcbnew.F_Fab, 'Tang Nano 20K (soldered flat)', 0, 4, 1.0)
    return fp

def make_edge():
    # as in MSX_Accelerator.kicad_pcb (CN1): pins 1, 3 ... 49 on B.Cu, 2, 4 ... 50 on F.Cu; seen from the front (F.Cu) pin 1 is on the right;
    # fingers 1.78 x 10 mm, ending 0.5 mm before the edge
    fp = pcbnew.FOOTPRINT(None); fp.SetFPID(pcbnew.LIB_ID('R8032', 'MSX_Cartridge_Edge_2x25_P2.54'))
    fp.SetReference('J**'); fp.SetValue('MSX_Cartridge_Edge'); fp.Reference().SetPos0(V(0, -5.5)); fp.Value().SetPos0(V(0, -7)); fp.Value().SetLayer(pcbnew.F_Fab)
    for k in range(25):
        x = 30.48 - 2.54 * k
        for n, lay in ((2 * k + 1, pcbnew.B_Cu), (2 * k + 2, pcbnew.F_Cu)):
            p = pcbnew.PAD(fp); p.SetNumber(str(n)); p.SetAttribute(pcbnew.PAD_ATTRIB_SMD); p.SetShape(pcbnew.PAD_SHAPE_RECT)
            if n == 44:   # insertion detect: 44 is 1.5 mm shorter at the edge end, so it touches last on insertion and opens first on removal
                p.SetSize(V(1.78, 8.5)); p.SetPos0(V(x, -0.75)); p.SetPosition(V(x, -0.75))
            else:
                p.SetSize(V(1.78, 10.0)); p.SetPos0(V(x, 0)); p.SetPosition(V(x, 0))
            ls = pcbnew.LSET(); ls.AddLayer(lay); ls.AddLayer(pcbnew.F_Mask if lay == pcbnew.F_Cu else pcbnew.B_Mask); p.SetLayerSet(ls)
            fp.Add(p)
    text(fp, pcbnew.F_SilkS, '2', 30.48, -6.2, 1.0); text(fp, pcbnew.F_SilkS, '50', -30.48, -6.2, 1.0)
    return fp

pcbnew.FootprintSave(PRETTY, make_tang())
pcbnew.FootprintSave(PRETTY, make_edge())

# ---------------------------------------------------------------- netlist
s = open(os.path.join(OUT, 'r8032_cart.net')).read()
comps = {m.group(1): (m.group(2), m.group(3)) for m in re.finditer(r'\(comp \(ref "([^"]+)"\)\s*\(value "([^"]*)"\)\s*\(footprint "([^"]*)"\)', s)}
nets = {}
for part in re.split(r'\(net \(code "\d+"\) \(name "', s)[1:]:
    name = part[:part.index('"')].lstrip('/')
    for ref, pin in re.findall(r'\(ref "([^"]*)"\) \(pin "([^"]*)"', part):
        nets[(ref, pin)] = name

# ---------------------------------------------------------------- placement (board coordinates, mm; y down, fingers at the bottom)
PLACE = {   # rotation 270 on the level shifters: MSX side (B, pins 13-24) toward the fingers, FPGA side (A) toward the Tang
    'U1': (28.0, 13.0, 0),                                   # USB-C end flush with the left edge
    'X1': (6.0, 29.0, 0), 'R5': (10.5, 29.0, 0), 'C11': (6.0, 32.5, 0),        # clock near Tang pin 37 (left end)
    'SW1': (65.0, 9.0, 0),
    'D2': (80.0, 5.5, 90), 'D3': (85.0, 5.5, 90), 'D4': (90.0, 5.5, 90),
    'R6': (80.0, 10.5, 90), 'R7': (85.0, 10.5, 90), 'R8': (90.0, 10.5, 90),
    'U4': (37.0, 40.0, 270), 'U2': (49.0, 40.0, 270), 'U3': (61.0, 40.0, 270), 'U5': (75.0, 40.0, 270),   # data, A0-7, A8-15, control
    'C8': (34.0, 31.5, 0), 'C9': (40.0, 31.5, 0), 'C4': (46.0, 31.5, 0), 'C5': (52.0, 31.5, 0),
    'C6': (58.0, 31.5, 0), 'C7': (64.0, 31.5, 0), 'C10': (72.0, 31.5, 0), 'C12': (78.0, 31.5, 0),
    'Q1': (85.0, 49.0, 0), 'R1': (89.0, 49.0, 90), 'Q2': (92.5, 49.0, 0), 'R2': (96.5, 49.0, 90), 'Q3': (85.0, 43.0, 0), 'R3': (89.0, 43.0, 90),
    'R4': (70.0, 20.0, 90),
    'D1': (25.0, 49.0, 0), 'C1': (13.0, 49.0, 90), 'C2': (17.0, 49.0, 90), 'C3': (31.0, 49.0, 90),
    'J1': (JX, JY, 0),
}
board = pcbnew.BOARD()
board.SetCopperLayerCount(2)
def edge(x1, y1, x2, y2):
    sh = pcbnew.PCB_SHAPE(board); sh.SetShape(pcbnew.SHAPE_T_SEGMENT); sh.SetLayer(pcbnew.Edge_Cuts)
    sh.SetStart(V(X0 + x1, Y0 + y1)); sh.SetEnd(V(X0 + x2, Y0 + y2)); sh.SetWidth(MM(0.1)); board.Add(sh)
for (_x1, _y1), (_x2, _y2) in zip(OUTLINE, OUTLINE[1:] + OUTLINE[:1]): edge(_x1, _y1, _x2, _y2)

# no tracks, vias or copper fill in the gaps between the gold fingers (a track reaches a finger only from above)
for _k in range(26):
    _xl = -30.48 - 2.54 + 0.89 + 2.54 * _k if _k else -30.48 - 0.89 - 3.0
    _xr = -30.48 - 0.89 + 2.54 * _k if _k < 25 else 30.48 + 0.89 + 3.0
    if _k == 0: _xl, _xr = -30.48 - 0.89 - 3.0, -30.48 - 0.89
    ka = pcbnew.ZONE(board); ka.SetIsRuleArea(True); ka.SetZoneName('finger_gap_%d' % _k)
    ka.SetDoNotAllowTracks(True); ka.SetDoNotAllowVias(True); ka.SetDoNotAllowCopperPour(True); ka.SetDoNotAllowPads(False); ka.SetDoNotAllowFootprints(False)
    _ls = pcbnew.LSET(); _ls.AddLayer(pcbnew.F_Cu); _ls.AddLayer(pcbnew.B_Cu); ka.SetLayerSet(_ls)
    _ol = ka.Outline(); _ol.NewOutline()
    for _x, _y in ((_xl, BODY - 0.4), (_xr, BODY - 0.4), (_xr, H + 1), (_xl, H + 1)): _ol.Append(MM(X0 + JX + _x), MM(Y0 + _y))
    board.Add(ka)

netinfo = {}
def net(name):
    if name not in netinfo:
        ni = pcbnew.NETINFO_ITEM(board, name); board.Add(ni); netinfo[name] = ni
    return netinfo[name]

missing = []
for ref, (val, fpid) in sorted(comps.items()):
    lib, name = fpid.split(':')
    path = PRETTY if lib == 'R8032' else os.path.join(KFP, lib + '.pretty')
    fp = pcbnew.FootprintLoad(path, name)
    if fp is None: missing.append(fpid); continue
    fp.SetReference(ref); fp.SetValue(val)
    x, y, rot = PLACE.get(ref, (W + 10, 10, 0))
    if ref not in PLACE: missing.append(ref)
    board.Add(fp)
    fp.SetPosition(V(X0 + x, Y0 + y)); fp.SetOrientationDegrees(rot)
    for p in fp.Pads():
        n = nets.get((ref, p.GetNumber()))
        if n and not n.startswith('unconnected'): p.SetNet(net(n))

# silkscreen notes
def note(s, x, y, size=1.0, layer=pcbnew.F_SilkS):
    t = pcbnew.PCB_TEXT(board); t.SetText(s); t.SetLayer(layer); t.SetPosition(V(X0 + x, Y0 + y)); t.SetTextSize(V(size, size)); board.Add(t)
note('R8032 MSX cartridge  REV12q', 80.0, 26.0, 1.2)
note('PWR  MSX  R8032', 85.0, 14.5, 0.8)
note('RESET', 65.0, 14.5, 0.8)
board.Save(os.path.join(OUT, 'r8032_cart.kicad_pcb'))
# ---------------------------------------------------------------- net classes (written to the project file after board.Save, which rewrites it)
PRO = os.path.join(OUT, 'r8032_cart.kicad_pro')
_pro = json.load(open(PRO)) if os.path.exists(PRO) else {"meta": {"filename": "r8032_cart.kicad_pro", "version": 1}, "schematic": {}, "board": {}}
_nc = dict(bus_width=12, clearance=0.2, diff_pair_gap=0.25, diff_pair_via_gap=0.25, diff_pair_width=0.2, line_style=0, microvia_diameter=0.3,
           microvia_drill=0.1, pcb_color="rgba(0, 0, 0, 0.000)", schematic_color="rgba(0, 0, 0, 0.000)", track_width=0.25, via_diameter=0.6,
           via_drill=0.3, wire_width=6)
_pro['net_settings'] = {"classes": [dict(_nc, name="Default"), dict(_nc, name="Power", track_width=0.5, via_diameter=0.8, via_drill=0.4)],
                        "meta": {"version": 3}, "net_colors": None, "netclass_assignments": None,
                        "netclass_patterns": [{"netclass": "Power", "pattern": p} for p in ("GND", "+5V", "+3V3", "VTANG5")]}
json.dump(_pro, open(PRO, 'w'), indent=2)

print('footprints:', len(comps), 'nets:', len(netinfo), 'missing:', missing)
