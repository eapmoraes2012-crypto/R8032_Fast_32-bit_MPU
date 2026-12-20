#!/usr/bin/env python3
# gen_eq144_pcb.py - board of the R8032 MSX cartridge with GW2AR-LV18EQ144C8/I7 (KiCad 7 pcbnew API).
# Outline, finger tab and edge connector are the ones of the routed Tang board (hardware/gen_r8032_pcb.py, from MSX_Accelerator.kicad_pcb).
# 4 layers: F.Cu signal, In1.Cu GND plane, In2.Cu +3V3 plane with a +1V0 island under the FPGA, B.Cu signal.
# Big parts are placed by hand; every passive is placed by a greedy search next to the pins it serves (decoupling under the FPGA
# and the FT2232H on B.Cu). Route with route_eq144_pcb.py.
# Usage: python3 gen_sch.py && kicad-cli sch export netlist -o r8032_eq144_cart.net r8032_eq144_cart.kicad_sch && python3 gen_eq144_pcb.py
import os, re, json, math, pcbnew
HERE = os.path.dirname(os.path.abspath(__file__)); PRETTY = os.path.join(HERE, 'R8032.pretty'); KFP = '/usr/share/kicad/footprints'
NAME = 'r8032_eq144_cart'
MM = pcbnew.FromMM
def V(x, y): return pcbnew.VECTOR2I(MM(x), MM(y))
X0, Y0 = 100.0, 52.0
W, H, BODY = 100.0, 64.5, 54.0
OUTLINE = [(0, 0), (W, 0), (W, BODY), (86.0, BODY), (86.0, H), (20.8, H), (20.8, BODY), (8.0, BODY), (8.0, 40.0), (0, 40.0)]
JX, JY = 53.62, 59.0
FX, FY = 52.0, 24.5                     # FPGA centre (2.5 mm lower than rev A: room for the HDMI receptacle above it)

# ---------------------------------------------------------------- netlist
s = open(os.path.join(HERE, NAME + '.net')).read()
comps = {m.group(1): (m.group(2), m.group(3)) for m in re.finditer(r'\(comp \(ref "([^"]+)"\)\s*\(value "([^"]*)"\)\s*\(footprint "([^"]*)"\)', s)}
nets = {}
for part in re.split(r'\(net \(code "\d+"\) \(name "', s)[1:]:
    name = part[:part.index('"')].lstrip('/')
    for ref, pin in re.findall(r'\(ref "([^"]*)"\) \(pin "([^"]*)"', part):
        nets[(ref, pin)] = name

board = pcbnew.BOARD()
board.SetCopperLayerCount(4)
board.SetLayerName(pcbnew.In1_Cu, 'In1.Cu'); board.SetLayerName(pcbnew.In2_Cu, 'In2.Cu')
board.SetLayerType(pcbnew.In1_Cu, pcbnew.LT_POWER); board.SetLayerType(pcbnew.In2_Cu, pcbnew.LT_POWER)
ds = board.GetDesignSettings()
ds.m_CopperEdgeClearance = MM(0.5); ds.m_MinThroughDrill = MM(0.2); ds.m_HoleClearance = MM(0.15); ds.m_MinClearance = MM(0.15)
ds.m_TrackMinWidth = MM(0.15); ds.m_ViasMinSize = MM(0.45)

def edge(x1, y1, x2, y2):
    sh = pcbnew.PCB_SHAPE(board); sh.SetShape(pcbnew.SHAPE_T_SEGMENT); sh.SetLayer(pcbnew.Edge_Cuts)
    sh.SetStart(V(X0 + x1, Y0 + y1)); sh.SetEnd(V(X0 + x2, Y0 + y2)); sh.SetWidth(MM(0.1)); board.Add(sh)
for (a, b) in zip(OUTLINE, OUTLINE[1:] + OUTLINE[:1]): edge(*a, *b)

# no track, via or pour between the gold fingers (as on the Tang board)
ALLCU = pcbnew.LSET(); [ALLCU.AddLayer(l) for l in (pcbnew.F_Cu, pcbnew.In1_Cu, pcbnew.In2_Cu, pcbnew.B_Cu)]
for k in range(26):
    xl = -30.48 - 2.54 + 0.89 + 2.54 * k; xr = -30.48 - 0.89 + 2.54 * k
    if k == 0: xl, xr = -30.48 - 0.89 - 3.0, -30.48 - 0.89
    if k == 25: xr = 30.48 + 0.89 + 3.0
    ka = pcbnew.ZONE(board); ka.SetIsRuleArea(True); ka.SetZoneName('finger_gap_%d' % k)
    ka.SetDoNotAllowTracks(True); ka.SetDoNotAllowVias(True); ka.SetDoNotAllowCopperPour(True); ka.SetDoNotAllowPads(False); ka.SetDoNotAllowFootprints(False)
    ka.SetLayerSet(ALLCU)
    ol = ka.Outline(); ol.NewOutline()
    for x, y in ((xl, BODY - 0.4), (xr, BODY - 0.4), (xr, H + 1), (xl, H + 1)): ol.Append(MM(X0 + JX + x), MM(Y0 + y))
    board.Add(ka)
# inner planes stop above the finger tab (no copper inside the tab on the planes)
tab = pcbnew.ZONE(board); tab.SetIsRuleArea(True); tab.SetZoneName('tab_inner')
tab.SetDoNotAllowTracks(False); tab.SetDoNotAllowVias(True); tab.SetDoNotAllowCopperPour(False); tab.SetDoNotAllowPads(False); tab.SetDoNotAllowFootprints(False)
tab.SetLayerSet(ALLCU)   # no vias in the finger tab (tracks on the outer layers reach the fingers from above)
ol = tab.Outline(); ol.NewOutline()
for x, y in ((20.0, BODY - 0.4), (87.0, BODY - 0.4), (87.0, H + 1), (20.0, H + 1)): ol.Append(MM(X0 + x), MM(Y0 + y))
board.Add(tab)

netinfo = {}
def net(name):
    if name not in netinfo:
        ni = pcbnew.NETINFO_ITEM(board, name); board.Add(ni); netinfo[name] = ni
    return netinfo[name]

fps = {}
for ref, (val, fpid) in sorted(comps.items()):
    lib, name = fpid.split(':')
    fp = pcbnew.FootprintLoad(PRETTY if lib == 'R8032' else os.path.join(KFP, lib + '.pretty'), name)
    assert fp is not None, fpid
    fp.SetReference(ref); fp.SetValue(val)
    for p in fp.Pads():
        n = nets.get((ref, p.GetNumber()))
        if n and not n.startswith('unconnected'): p.SetNet(net(n))
    fp.Reference().SetTextSize(V(0.6, 0.6)); fp.Reference().SetTextThickness(MM(0.1))
    fps[ref] = fp

# ---------------------------------------------------------------- hand placement (board mm, y down)
def put(ref, x, y, rot=0, bottom=False):
    fp = fps[ref]; board.Add(fp)
    fp.SetPosition(V(X0 + x, Y0 + y)); fp.SetOrientationDegrees(rot)
    if bottom: fp.Flip(fp.GetPosition(), False)
    placed.append(ref)
placed = []
put('J1', JX, JY)
put('U1', FX, FY)
put('U4', 19.6, 13.0)
put('J2', 3.1, 12.0, 270)                  # USB-C mouth on the left edge (footprint "PCB Edge" line at local y 3.1)
# bus buffers above the fingers, B side (slot) down: rotation chosen so A1..A8 run left to right like the fingers they serve
def finger_x(pin): return JX + 30.48 - 2.54 * ((pin - 1) // 2)
BUFY = 46.0
for ref, x in (('U14', 39.65), ('U10', 49.8), ('U11', 59.97), ('U12', 71.0), ('U13', 82.4)):
    for rot in (90, 270):
        put(ref, x, BUFY, rot); fp = fps[ref]
        pa = {p.GetNumber(): p.GetPosition() for p in fp.Pads()}
        if pa['18'].y > pa['2'].y and pa['9'].x < pa['2'].x: break      # B side down, A8 at the left
        board.Remove(fp); placed.pop()
    else: raise SystemExit('buffer rotation ' + ref)
put('U16', 32.4, BUFY + 1.0, 0)
put('U6', 70.0, 26.0, 90)                  # flash next to MCLK/MCS_N/MO/MI (pins 93-96, right side), below the TMDS fan
put('Y1', 35.0, 16.5); put('Y2', 35.0, 22.0)
put('Y3', 11.0, 3.2); put('U5', 28.0, 22.5, 0)
put('U2', 13.0, 31.0); put('L1', 13.0, 36.5)       # 3V3 buck
put('U3', 27.0, 33.5); put('L2', 33.0, 34.0)       # 1V0 buck, close to the FPGA
put('D1', 17.0, 50.5); put('F1', 24.5, 50.5, 0); put('D2', 8.0, 22.5, 90)
# top edge, left to right: microSD above the FT2232H/FPGA corner, HDMI right of the FPGA (mouth on the edge: footprint 'PCB Edge' at local x 7.025), microSD (card enters from local +y),
# 3.5 mm stereo jack (plug enters from local -y); PCM5102A DAC below the jack
put('J6', 33.5, 6.84, 180)
put('J5', 72.0, 7.025, 90)
put('J7', 88.5, 9.0, 0)
put('U17', 89.0, 25.0, 0)
put('SW1', 79.0, 30.5); put('SW2', 79.0, 37.0)
# LED row on the top edge between the microSD and the HDMI (seen from outside the slot): PWR, DONE, then the user LEDs,
# LED1 (led_act) rightmost so the order follows FPGA pins 128..124; series resistors right below, DONE MOSFET underneath
for led, res, x in (('LED5', 'R5', 43.5), ('LED6', 'R12', 46.5), ('LED4', 'R21', 49.5), ('LED3', 'R20', 52.5), ('LED2', 'R19', 55.5), ('LED1', 'R18', 58.5)):
    put(led, x, 1.5, 0); put(res, x, 3.6, 0)
    fps[led].Reference().SetVisible(False); fps[res].Reference().SetVisible(False)   # labels PWR/DONE/L4..L1 printed below instead
put('Q4', 46.5, 2.5, 0, bottom=True)

# ---------------------------------------------------------------- greedy placement of the small parts
POWER = {'GND', '+3V3', '+1V0', '+1V0_PLL', '+1V8_FT', '+3V3_FT', '+5V_IN', 'VBUS', '+5V_MSX', '+5V_MSXF'}
def bbox(fp, margin=0.25):
    cy = fp.GetCourtyard(pcbnew.B_CrtYd if fp.IsFlipped() else pcbnew.F_CrtYd)
    b = cy.BBox() if cy.OutlineCount() else fp.GetBoundingBox(False, False)
    return (pcbnew.ToMM(b.GetLeft()) - X0 - margin, pcbnew.ToMM(b.GetTop()) - Y0 - margin, pcbnew.ToMM(b.GetRight()) - X0 + margin, pcbnew.ToMM(b.GetBottom()) - Y0 + margin)
def tht(fp): return any(p.GetAttribute() == pcbnew.PAD_ATTRIB_PTH for p in fp.Pads())
occ = {False: [], True: []}
def occupy(ref):
    fp = fps[ref]; b = bbox(fp)
    if tht(fp) and ref != 'U1': occ[False].append(b); occ[True].append(b)
    else: occ[fp.IsFlipped()].append(b)
for r in placed: occupy(r)
occ[True].append((FX - 3.0, FY - 3.0, FX + 3.0, FY + 3.0))     # thermal vias of the exposed pad
occ[False].append((36.5, 4.5, 61.5, FY - 11.6))   # escape room above the FPGA top row (microSD, DDC, LEDs): no passives here
occ[False].append((FX + 11.5, 11.8, 80.5, FY - 3.0))  # TMDS fan between the FPGA's right side and the HDMI receptacle
occ[True].append((FX + 11.5, 11.8, 80.5, FY - 3.0))
def inside(b):
    x1, y1, x2, y2 = b
    if x1 < 0.6 or y1 < 0.6 or x2 > W - 0.6 or y2 > BODY - 1.0: return False
    if x1 < 8.6 and y2 > 39.4: return False
    return True
def free(b, bottom):
    return inside(b) and not any(b[0] < o[2] and b[2] > o[0] and b[1] < o[3] and b[3] > o[1] for o in occ[bottom])
def pad_xy(ref, num):
    p = [q for q in fps[ref].Pads() if q.GetNumber() == num][0].GetPosition()
    return pcbnew.ToMM(p.x) - X0, pcbnew.ToMM(p.y) - Y0
def place_near(ref, tx, ty, bottom=False, rots=(0, 90)):
    fp = fps[ref]; board.Add(fp)
    if bottom: fp.Flip(fp.GetPosition(), False)
    for r in range(0, 120):
        rad = r * 0.25
        n = max(1, int(2 * math.pi * rad / 0.5))
        for i in range(n):
            a = 2 * math.pi * i / n
            x, y = tx + rad * math.cos(a), ty + rad * math.sin(a)
            for rot in rots:
                fp.SetOrientationDegrees(rot + (0 if not bottom else 0)); fp.SetPosition(V(X0 + x, Y0 + y))
                b = bbox(fp)
                if free(b, bottom):
                    placed.append(ref); occupy(ref); return
    raise SystemExit('no room for ' + ref)

# decoupling: every 100n cap on a supply goes to one supply pin (FPGA and FT2232H caps underneath, on B.Cu)
supply_pins = []      # (net, ref, pin)
for ref in ('U1', 'U4', 'U14', 'U10', 'U11', 'U12', 'U13', 'U16', 'U6', 'U5', 'Y1', 'Y2', 'J6', 'U17'):
    for p in fps[ref].Pads():
        n = p.GetNetname()
        if n in ('+3V3', '+1V0', '+1V0_PLL', '+3V3_FT', '+1V8_FT') and (ref, p.GetNumber()) not in [(r, q) for _, r, q in supply_pins]:
            if ref == 'U4' and p.GetNumber() not in ('20', '31', '42', '56', '4', '49', '12'): continue
            supply_pins.append((n, ref, p.GetNumber()))
def inward(ref, num, d):
    x, y = pad_xy(ref, num); fp = fps[ref]; c = fp.GetPosition(); cx, cy = pcbnew.ToMM(c.x) - X0, pcbnew.ToMM(c.y) - Y0
    dx, dy = x - cx, y - cy
    if abs(dx) > abs(dy): return x - d * math.copysign(1, dx), y
    return x, y - d * math.copysign(1, dy)
caps = sorted([r for r in fps if r.startswith('C') and r not in placed], key=lambda r: int(r[1:]))
used = set()
for r in caps:
    val = fps[r].GetValue(); pn = {p.GetNumber(): p.GetNetname() for p in fps[r].Pads()}
    sn = pn['1'] if pn['1'] != 'GND' else pn['2']
    if val == '100n' and sn in ('+3V3', '+1V0', '+1V0_PLL', '+3V3_FT', '+1V8_FT'):
        cand = [sp for sp in supply_pins if sp[0] == sn and sp not in used]
        if cand:
            sp = cand[0]; used.add(sp)
            if sp[1] in ('U1', 'U4'):
                d = (3.2 if sn != '+3V3' else -2.4) if sp[1] == 'U1' else 2.6      # FPGA: core/PLL caps inside the ring (on the +1V0 island), VCCO caps just outside it
                tx, ty = inward(sp[1], sp[2], d); place_near(r, tx, ty, bottom=True)
            else:
                tx, ty = pad_xy(sp[1], sp[2]); place_near(r, tx, ty)
            continue
    # other caps: next to the parts of the same non-ground net
    ax = [pad_xy(o, p.GetNumber()) for o in placed for p in fps[o].Pads() if p.GetNetname() == sn and o[0] in 'UYLFDJQ']
    if sn in ('+1V0',): place_near(r, FX + 5.5, FY - 5.5, bottom=True); continue
    if sn == '+3V3' and val == '10u':
        bulk3 = bulk3 + 1 if 'bulk3' in globals() else 0
        if bulk3 == 0: place_near(r, FX - 13.5, FY + 13.0, bottom=True); continue
        tx, ty = pad_xy(*(('J6', '4') if bulk3 == 1 else ('U17', '8'))); place_near(r, tx, ty); continue
    if sn in ('+3V3_FT', '+1V8_FT'): place_near(r, 20.0, 13.0, bottom=True); continue
    tx, ty = (sum(a[0] for a in ax) / len(ax), sum(a[1] for a in ax) / len(ax)) if ax else (20, 30)
    if sn in ('+5V_IN',): tx, ty = 20.0, 33.0
    if sn == '+3V3' and val == '22u': tx, ty = pad_xy('L1', '2')
    if sn == '+1V0' and val == '22u': tx, ty = pad_xy('L2', '2')
    place_near(r, tx, ty)

place_near('FB1', FX + 5.0, FY - 5.5, bottom=True)
for i, sw in ((22, 'SW1'), (23, 'SW2')):              # key pull-downs and their caps next to the keys
    x_, y_ = pad_xy(sw, '1'); place_near(f'R{i}', x_ - 3.0, y_)     # PLL ferrite under the FPGA, on the +1V0 island (its +1V0 pad vias straight down)
# the rest: next to the mean of the placed pads they share a signal net with
rest = sorted([r for r in fps if r not in placed], key=lambda r: (r[0], int(re.sub(r'\D', '', r) or 0)))
for r in rest:
    ax = []
    for p in fps[r].Pads():
        n = p.GetNetname()
        if not n or n in POWER: continue
        ax += [pad_xy(o, q.GetNumber()) for o in placed for q in fps[o].Pads() if q.GetNetname() == n]
    if not ax:
        ax = [pad_xy(o, q.GetNumber()) for p in fps[r].Pads() for o in placed for q in fps[o].Pads() if q.GetNetname() == p.GetNetname() and p.GetNetname() not in ('GND', '+3V3')]
    tx, ty = (sum(a[0] for a in ax) / len(ax), sum(a[1] for a in ax) / len(ax)) if ax else (90, 30)
    place_near(r, tx, ty)
    rest_done = True

# courtyard check of everything (hand placement included)
bad = []
for i, a in enumerate(placed):
    for b_ in placed[i + 1:]:
        A, B = fps[a], fps[b_]
        if A.IsFlipped() != B.IsFlipped() and not (tht(A) or tht(B)): continue
        p_, q_ = bbox(A, 0), bbox(B, 0)
        if p_[0] < q_[2] and p_[2] > q_[0] and p_[1] < q_[3] and p_[3] > q_[1]: bad.append((a, b_))
print('courtyard overlaps:', [x for x in bad if 'U1' not in x or not any(fps[y].IsFlipped() for y in x)])
# ---------------------------------------------------------------- silkscreen
def note(t, x, y, size=1.0, layer=pcbnew.F_SilkS):
    o = pcbnew.PCB_TEXT(board); o.SetText(t); o.SetLayer(layer); o.SetPosition(V(X0 + x, Y0 + y)); o.SetTextSize(V(size, size)); o.SetTextThickness(MM(size * 0.15)); o.SetMirrored(layer == pcbnew.B_SilkS); board.Add(o)
note('R8032 MSX cartridge  GW2AR-18 EQ144  rev A', 52.0, 41.0, 1.0, pcbnew.B_SilkS)
note('USB', 6.5, 18.0, 0.8); [note(t, x, 5.0, 0.6) for t, x in (('PWR', 43.5), ('DONE', 46.5), ('L4', 49.5), ('L3', 52.5), ('L2', 55.5), ('L1', 58.5))]; note('HDMI', 72.0, 13.0, 0.8); note('microSD', 33.4, 14.5, 0.8); note('AUDIO', 88.5, 19.5, 0.8)
board.Save(os.path.join(HERE, NAME + '.kicad_pcb'))

# ---------------------------------------------------------------- net classes (project file, after board.Save rewrites it)
PRO = os.path.join(HERE, NAME + '.kicad_pro')
pro = json.load(open(PRO))
nc = dict(bus_width=12, clearance=0.15, diff_pair_gap=0.2, diff_pair_via_gap=0.25, diff_pair_width=0.2, line_style=0, microvia_diameter=0.3,
          microvia_drill=0.1, pcb_color="rgba(0, 0, 0, 0.000)", schematic_color="rgba(0, 0, 0, 0.000)", track_width=0.2, via_diameter=0.6,
          via_drill=0.3, wire_width=6)
pro['net_settings'] = {"classes": [dict(nc, name="Default"),
                                   dict(nc, name="Power", track_width=0.3),
                                   dict(nc, name="Supply", track_width=0.6, clearance=0.2, via_diameter=0.8, via_drill=0.4)],
                       "meta": {"version": 3}, "net_colors": None, "netclass_assignments": None,
                       "netclass_patterns": [{"netclass": "Power", "pattern": p} for p in ("GND", "+3V3", "+1V0", "+1V0_PLL", "+1V8_FT", "+3V3_FT", "VBUS")] +
                                            [{"netclass": "Supply", "pattern": p} for p in ("+5V_MSX", "+5V_MSXF", "+5V_IN", "SW_3V3", "SW_1V0")]}
json.dump(pro, open(PRO, 'w'), indent=2)
print('footprints', len(fps), 'placed', len(placed), 'nets', len(netinfo))
