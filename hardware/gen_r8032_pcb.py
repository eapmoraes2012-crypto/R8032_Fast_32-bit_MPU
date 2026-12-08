#!/usr/bin/env python3
# gen_r8032_pcb.py - placement sketch of the R8032 cartridge board (KiCad 7, pcbnew API): board outline (standard MSX cartridge edge, 2 x 25
# fingers at 2.54 mm), the two project footprints (Tang Nano 20K soldered flat, MSX edge connector), every part placed and every pad on its net
# from the schematic netlist (r8032_cart.net), net classes (Power 0.6 mm) and a no-track area over the gold fingers. Route with route_r8032_pcb.py.
# Usage: python3 gen_r8032_cart.py && kicad-cli sch export netlist ... && python3 gen_r8032_pcb.py
import os, re, json, pcbnew
HERE = os.path.dirname(os.path.abspath(__file__)); OUT = os.path.join(HERE, 'r8032_cart'); PRETTY = os.path.join(OUT, 'R8032.pretty')
KFP = '/usr/share/kicad/footprints'
MM = pcbnew.FromMM
def V(x, y): return pcbnew.VECTOR2I(MM(x), MM(y))
os.makedirs(PRETTY, exist_ok=True)
X0, Y0 = 100.0, 60.0          # board origin on the page
W, H = 70.0, 64.0             # board size (mm); the fingers are the bottom 8 mm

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
    # pins 1, 3 ... 49 on the component side (F.Cu), 2, 4 ... 50 behind them (B.Cu); pin 1 on the left seen from the component side
    fp = pcbnew.FOOTPRINT(None); fp.SetFPID(pcbnew.LIB_ID('R8032', 'MSX_Cartridge_Edge_2x25_P2.54'))
    fp.SetReference('J**'); fp.SetValue('MSX_Cartridge_Edge'); fp.Reference().SetPos0(V(0, -5.5)); fp.Value().SetPos0(V(0, -7)); fp.Value().SetLayer(pcbnew.F_Fab)
    for k in range(25):
        x = -30.48 + 2.54 * k
        for n, lay in ((2 * k + 1, pcbnew.F_Cu), (2 * k + 2, pcbnew.B_Cu)):
            p = pcbnew.PAD(fp); p.SetNumber(str(n)); p.SetAttribute(pcbnew.PAD_ATTRIB_SMD); p.SetShape(pcbnew.PAD_SHAPE_RECT)
            p.SetSize(V(1.78, 6.4)); p.SetPos0(V(x, -0.3)); p.SetPosition(V(x, -0.3))   # 0.6 mm short of the edge (bevel, edge clearance)
            ls = pcbnew.LSET(); ls.AddLayer(lay); ls.AddLayer(pcbnew.F_Mask if lay == pcbnew.F_Cu else pcbnew.B_Mask); p.SetLayerSet(ls)
            fp.Add(p)
    text(fp, pcbnew.F_SilkS, '1', -30.48, -4.5, 1.0); text(fp, pcbnew.F_SilkS, '49', 30.48, -4.5, 1.0)
    line(fp, pcbnew.F_Fab, -32, 3.5, 32, 3.5)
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
PLACE = {
    'U1': (28.0, 13.0, 0),                                   # USB-C end flush with the left edge
    'X1': (63.0, 4.5, 0), 'R5': (63.0, 8.5, 0), 'C11': (67.5, 4.5, 90),
    'SW1': (63.5, 16.5, 0),
    'D2': (58.5, 24.5, 90), 'D3': (63.0, 24.5, 90), 'D4': (67.5, 24.5, 90),
    'R6': (58.5, 28.5, 90), 'R7': (63.0, 28.5, 90), 'R8': (67.5, 28.5, 90),
    'U2': (9.0, 38.0, 90), 'U3': (24.5, 38.0, 90), 'U4': (40.0, 38.0, 90), 'U5': (55.5, 38.0, 90),
    'C4': (6.0, 31.0, 0), 'C5': (12.0, 31.0, 0), 'C6': (21.5, 31.0, 0), 'C7': (27.5, 31.0, 0),
    'C8': (37.0, 31.0, 0), 'C9': (43.0, 31.0, 0), 'C10': (52.5, 31.0, 0), 'C12': (58.5, 31.0, 0),
    'Q1': (6.0, 48.5, 0), 'R1': (10.5, 48.5, 90), 'Q2': (15.0, 48.5, 0), 'R2': (19.5, 48.5, 90), 'Q3': (24.0, 48.5, 0), 'R3': (28.5, 48.5, 90),
    'R4': (66.5, 38.0, 90),
    'D1': (40.0, 48.5, 0), 'C1': (48.0, 48.5, 90), 'C2': (53.0, 48.5, 90), 'C3': (58.0, 48.5, 90),
    'J1': (35.0, 60.5, 0),
}
board = pcbnew.BOARD()
board.SetCopperLayerCount(2)
def edge(x1, y1, x2, y2):
    sh = pcbnew.PCB_SHAPE(board); sh.SetShape(pcbnew.SHAPE_T_SEGMENT); sh.SetLayer(pcbnew.Edge_Cuts)
    sh.SetStart(V(X0 + x1, Y0 + y1)); sh.SetEnd(V(X0 + x2, Y0 + y2)); sh.SetWidth(MM(0.1)); board.Add(sh)
ch = 0.8   # 45-degree chamfer of the finger edge (bevel the fingers at the fab)
for a in ((0, 0, W, 0), (W, 0, W, H - ch), (W, H - ch, W - ch, H), (W - ch, H, ch, H), (ch, H, 0, H - ch), (0, H - ch, 0, 0)): edge(*a)

# no tracks, vias or copper fill over the gold fingers (pads 57-64 mm; tracks enter them only in the top 1 mm)
ka = pcbnew.ZONE(board); ka.SetIsRuleArea(True); ka.SetZoneName('fingers')
ka.SetDoNotAllowTracks(True); ka.SetDoNotAllowVias(True); ka.SetDoNotAllowCopperPour(True); ka.SetDoNotAllowPads(False); ka.SetDoNotAllowFootprints(False)
_ls = pcbnew.LSET(); _ls.AddLayer(pcbnew.F_Cu); _ls.AddLayer(pcbnew.B_Cu); ka.SetLayerSet(_ls)
_ol = ka.Outline(); _ol.NewOutline()
for _x, _y in ((-1, 58.0), (W + 1, 58.0), (W + 1, H + 1), (-1, H + 1)): _ol.Append(MM(X0 + _x), MM(Y0 + _y))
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
note('R8032 MSX cartridge  REV12q', 35, 27.0, 1.2)
note('MSX  PWR R8032', 63.0, 21.0, 0.8)
note('RESET', 63.5, 12.0, 0.8)
board.Save(os.path.join(OUT, 'r8032_cart.kicad_pcb'))
# ---------------------------------------------------------------- net classes (written to the project file after board.Save, which rewrites it)
PRO = os.path.join(OUT, 'r8032_cart.kicad_pro')
_pro = json.load(open(PRO)) if os.path.exists(PRO) else {"meta": {"filename": "r8032_cart.kicad_pro", "version": 1}, "schematic": {}, "board": {}}
_nc = dict(bus_width=12, clearance=0.2, diff_pair_gap=0.25, diff_pair_via_gap=0.25, diff_pair_width=0.2, line_style=0, microvia_diameter=0.3,
           microvia_drill=0.1, pcb_color="rgba(0, 0, 0, 0.000)", schematic_color="rgba(0, 0, 0, 0.000)", track_width=0.25, via_diameter=0.6,
           via_drill=0.3, wire_width=6)
_pro['net_settings'] = {"classes": [dict(_nc, name="Default"), dict(_nc, name="Power", track_width=0.6, via_diameter=0.8, via_drill=0.4)],
                        "meta": {"version": 3}, "net_colors": None, "netclass_assignments": None,
                        "netclass_patterns": [{"netclass": "Power", "pattern": p} for p in ("GND", "+5V", "+3V3", "VTANG5")]}
json.dump(_pro, open(PRO, 'w'), indent=2)

print('footprints:', len(comps), 'nets:', len(netinfo), 'missing:', missing)
