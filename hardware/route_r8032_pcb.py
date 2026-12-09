#!/usr/bin/env python3
# route_r8032_pcb.py - routing helpers for the R8032 cartridge board (KiCad 7, pcbnew API).
#   python3 route_r8032_pcb.py dsn            -> finger stubs, r8032_cart/r8032_cart.dsn   (open it in Freerouting, save the .ses)
#   python3 route_r8032_pcb.py ses FILE.ses   -> tracks and vias from the session into r8032_cart.kicad_pcb
#   python3 route_r8032_pcb.py dsn_keep       -> same, keeping the tracks already on the board
#   python3 route_r8032_pcb.py stitch         -> GND stitching vias in the free spots
#   python3 route_r8032_pcb.py prune          -> remove the stitching vias drc.rpt reports as dangling
#   python3 route_r8032_pcb.py fill           -> GND fill on both layers
#   python3 route_r8032_pcb.py drc            -> r8032_cart/drc.rpt
# The SES is read here (pcbnew.ImportSpecctraSES only works inside the editor).
import os, re, sys, pcbnew
HERE = os.path.dirname(os.path.abspath(__file__)); OUT = os.path.join(HERE, 'r8032_cart')
PCB = os.path.join(OUT, 'r8032_cart.kicad_pcb')
MM = pcbnew.FromMM
X0, Y0, W, H, BODY = 100.0, 52.0, 100.0, 64.5, 54.0      # same as gen_r8032_pcb.py
OUTLINE = [(0, 0), (W, 0), (W, BODY), (86.0, BODY), (86.0, H), (20.8, H), (20.8, BODY), (8.0, BODY), (8.0, 40.0), (0, 40.0)]

def tokens(s):
    for m in re.finditer(r'"[^"]*"|\(|\)|[^\s()]+', s):
        t = m.group(0); yield t[1:-1] if t.startswith('"') else t

def parse(s):
    st = [[]]
    for t in tokens(s):
        if t == '(': st.append([])
        elif t == ')': x = st.pop(); st[-1].append(x)
        else: st[-1].append(t)
    return st[0][0]

def find(node, key):
    if isinstance(node, list):
        if node and node[0] == key: yield node
        for c in node: yield from find(c, key)

def import_ses(board, fn, lock=False):
    ses = parse(open(fn).read())
    res = 1.0
    for r in find(ses, 'resolution'): res = {'um': 1000.0, 'mil': 1000.0 / 25.4, 'mm': 1.0, 'in': 1.0 / 25.4}[r[1]] * float(r[2]) / 1.0
    k = 1.0 / res                                     # file units -> mm
    for t in list(board.GetTracks()): board.Remove(t)
    nt = nv = 0
    for nw in find(ses, 'network_out'):
        for n in nw[1:]:
            if not (isinstance(n, list) and n[0] == 'net'): continue
            ni = board.FindNet(n[1])
            for w in n[2:]:
                if not isinstance(w, list): continue
                if w[0] == 'wire':
                    p = next(find(w, 'path'))
                    lay = board.GetLayerID(p[1]); wd = float(p[2]) * k
                    xy = [float(v) * k for v in p[3:]]
                    pts = [(xy[i], -xy[i + 1]) for i in range(0, len(xy), 2)]
                    for (x1, y1), (x2, y2) in zip(pts, pts[1:]):
                        tr = pcbnew.PCB_TRACK(board); tr.SetStart(pcbnew.VECTOR2I(MM(x1), MM(y1))); tr.SetEnd(pcbnew.VECTOR2I(MM(x2), MM(y2)))
                        tr.SetWidth(MM(wd)); tr.SetLayer(lay); tr.SetNet(ni); tr.SetLocked(lock); board.Add(tr); nt += 1
                elif w[0] == 'via':
                    m = re.search(r'(\d+):(\d+)_um', w[1]); d, dr = (int(m.group(1)) / 1000, int(m.group(2)) / 1000) if m else (0.6, 0.3)
                    v = pcbnew.PCB_VIA(board); v.SetPosition(pcbnew.VECTOR2I(MM(float(w[2]) * k), MM(-float(w[3]) * k)))
                    v.SetWidth(MM(d)); v.SetDrill(MM(dr)); v.SetLayerPair(pcbnew.F_Cu, pcbnew.B_Cu); v.SetNet(ni); v.SetLocked(lock); board.Add(v); nv += 1
    return nt, nv

def gnd_fill(board):
    old = [z for z in board.Zones() if not z.GetIsRuleArea()]
    if old:                                            # zones already there: refill only (removing zones crashes pcbnew 7 here)
        pcbnew.ZONE_FILLER(board).Fill(board.Zones()); return
    g = board.FindNet('GND')
    for lay in (pcbnew.F_Cu, pcbnew.B_Cu):
        z = pcbnew.ZONE(board); z.SetLayer(lay); z.SetNet(g); z.SetLocalClearance(MM(0.3)); z.SetMinThickness(MM(0.25))
        z.SetPadConnection(pcbnew.ZONE_CONNECTION_THERMAL); z.SetThermalReliefGap(MM(0.3)); z.SetThermalReliefSpokeWidth(MM(0.5))
        ol = z.Outline(); ol.NewOutline()
        for x, y in OUTLINE: ol.Append(MM(X0 + x), MM(Y0 + y))         # the fill keeps the board's edge clearance by itself
        board.Add(z)
    pcbnew.ZONE_FILLER(board).Fill(board.Zones())

if __name__ == '__main__':
    b = pcbnew.LoadBoard(PCB)
    if sys.argv[1] in ('dsn', 'dsn_keep'):     # dsn_keep: keep the current routing (a second Freerouting pass finishes what is left)
        if sys.argv[1] == 'dsn':
            for t in list(b.GetTracks()): b.Remove(t)
        for z in list(b.Zones()):
            if not z.GetIsRuleArea(): b.Remove(z)
        b.Save(PCB)
        dsn = os.path.join(OUT, 'r8032_cart.dsn')
        print(pcbnew.ExportSpecctraDSN(b, dsn))
        # Freerouting keeps only the signal clearance (0.2 mm) to the outline; a keepout band 0.35 mm each side of every edge (plus that
        # 0.2 mm) gives it the board's 0.5 mm copper-to-edge clearance; the fingers end 0.5 mm before the edge, outside the band
        e = 0.35; band = []
        for (xa, ya), (xb, yb) in zip(OUTLINE, OUTLINE[1:] + OUTLINE[:1]):
            x1, x2, y1, y2 = min(xa, xb) - e, max(xa, xb) + e, min(ya, yb) - e, max(ya, yb) + e
            p = [(X0 + x1, Y0 + y1), (X0 + x2, Y0 + y1), (X0 + x2, Y0 + y2), (X0 + x1, Y0 + y2), (X0 + x1, Y0 + y1)]
            for lay in ('F.Cu', 'B.Cu'):
                band.append('    (keepout "" (polygon %s 0 %s))\n' % (lay, ' '.join('%d %d' % (x * 1000, -y * 1000) for x, y in p)))
        s = open(dsn).read(); i = s.index('    (via "Via'); open(dsn, 'w').write(s[:i] + ''.join(band) + s[i:])
    elif sys.argv[1] in ('ses', 'ses_lock'):     # ses_lock: the imported routing is locked (a pre-routed net kept by the next pass)
        print('tracks %d vias %d' % import_ses(b, sys.argv[2], sys.argv[1] == 'ses_lock'))
        b.Save(PCB)
    elif sys.argv[1] == 'stitch':   # GND vias on a 4 mm grid wherever they clear every other copper item by 0.3 mm (joins the two GND fills)
        g = b.FindNet('GND'); cl = MM(0.3); items = []
        for t in b.GetTracks():
            if t.GetNetname() != 'GND': items.append(t.GetEffectiveShape(t.GetLayer() if t.GetClass() != 'PCB_VIA' else pcbnew.F_Cu))
        for f in b.GetFootprints():
            for p in f.Pads(): items.append(p.GetEffectiveShape(pcbnew.F_Cu)); items.append(p.GetEffectiveShape(pcbnew.B_Cu))
        rules = [z for z in b.Zones() if z.GetIsRuleArea()]
        pol = pcbnew.SHAPE_LINE_CHAIN()
        for x, y in OUTLINE: pol.Append(MM(X0 + x), MM(Y0 + y))
        pol.SetClosed(True)
        n = 0; placed = []
        for gx in range(2, int(W), 4):
            for gy in range(2, int(BODY), 4):
                c = pcbnew.VECTOR2I(MM(X0 + gx), MM(Y0 + gy))
                if not pol.PointInside(c, MM(1.2)) or pol.PointOnEdge(c): continue
                if any(z.Outline().Contains(c) for z in rules): continue
                v = pcbnew.PCB_VIA(b); v.SetPosition(c); v.SetWidth(MM(0.6)); v.SetDrill(MM(0.3)); v.SetLayerPair(pcbnew.F_Cu, pcbnew.B_Cu)
                sh = v.GetEffectiveShape(pcbnew.F_Cu)
                if any(sh.Collide(s, cl) for s in items) or any(sh.Collide(s, MM(0.4)) for s in placed): continue
                v.SetNet(g); b.Add(v); placed.append(sh); n += 1
        print('stitching vias', n); b.Save(PCB)
    elif sys.argv[1] == 'prune':    # remove the GND vias that drc.rpt reports as dangling (stitching vias on an isolated island); then fill + drc
        rpt = open(os.path.join(OUT, 'drc.rpt')).read()
        pos = set(re.findall(r'\[via_dangling\][^\n]*\n[^@]*@\(([\d.]+) mm, ([\d.]+) mm\): Via \[GND\]', rpt))
        for t in list(b.GetTracks()):
            if t.GetClass() == 'PCB_VIA' and t.GetNetname() == 'GND':
                p = t.GetPosition()
                if ('%.4f' % pcbnew.ToMM(p.x), '%.4f' % pcbnew.ToMM(p.y)) in pos: b.Remove(t)
        print('pruned', len(pos)); b.Save(PCB)
    elif sys.argv[1] == 'fill':     # separate run (filling right after the import sometimes crashes pcbnew 7)
        gnd_fill(b); b.Save(PCB)
    elif sys.argv[1] == 'drc':      # separate run: DRC on a freshly loaded board
        pcbnew.WriteDRCReport(b, os.path.join(OUT, 'drc.rpt'), pcbnew.EDA_UNITS_MILLIMETRES, True)
