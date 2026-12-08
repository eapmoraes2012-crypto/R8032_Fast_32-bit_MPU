#!/usr/bin/env python3
# route_r8032_pcb.py - routing helpers for the R8032 cartridge board (KiCad 7, pcbnew API).
#   python3 route_r8032_pcb.py dsn            -> r8032_cart/r8032_cart.dsn   (open it in Freerouting, save the .ses)
#   python3 route_r8032_pcb.py ses FILE.ses   -> tracks and vias from the session into r8032_cart.kicad_pcb, GND fill on both layers,
#                                                DRC report (r8032_cart/drc.rpt) and unrouted count
# The SES is read here (pcbnew.ImportSpecctraSES only works inside the editor).
import os, re, sys, pcbnew
HERE = os.path.dirname(os.path.abspath(__file__)); OUT = os.path.join(HERE, 'r8032_cart')
PCB = os.path.join(OUT, 'r8032_cart.kicad_pcb')
MM = pcbnew.FromMM
X0, Y0, W, H = 100.0, 60.0, 70.0, 64.0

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

def import_ses(board, fn):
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
                        tr.SetWidth(MM(wd)); tr.SetLayer(lay); tr.SetNet(ni); board.Add(tr); nt += 1
                elif w[0] == 'via':
                    m = re.search(r'(\d+):(\d+)_um', w[1]); d, dr = (int(m.group(1)) / 1000, int(m.group(2)) / 1000) if m else (0.6, 0.3)
                    v = pcbnew.PCB_VIA(board); v.SetPosition(pcbnew.VECTOR2I(MM(float(w[2]) * k), MM(-float(w[3]) * k)))
                    v.SetWidth(MM(d)); v.SetDrill(MM(dr)); v.SetLayerPair(pcbnew.F_Cu, pcbnew.B_Cu); v.SetNet(ni); board.Add(v); nv += 1
    return nt, nv

def gnd_fill(board):
    for z in list(board.Zones()):
        if not z.GetIsRuleArea(): board.Remove(z)
    g = board.FindNet('GND')
    for lay in (pcbnew.F_Cu, pcbnew.B_Cu):
        z = pcbnew.ZONE(board); z.SetLayer(lay); z.SetNet(g); z.SetLocalClearance(MM(0.3)); z.SetMinThickness(MM(0.25))
        z.SetPadConnection(pcbnew.ZONE_CONNECTION_THERMAL); z.SetThermalReliefGap(MM(0.3)); z.SetThermalReliefSpokeWidth(MM(0.5))
        ol = z.Outline(); ol.NewOutline()
        for x, y in ((0.5, 0.5), (W - 0.5, 0.5), (W - 0.5, H - 0.5), (0.5, H - 0.5)): ol.Append(MM(X0 + x), MM(Y0 + y))
        board.Add(z)
    pcbnew.ZONE_FILLER(board).Fill(board.Zones())

if __name__ == '__main__':
    b = pcbnew.LoadBoard(PCB)
    if sys.argv[1] == 'dsn':
        print(pcbnew.ExportSpecctraDSN(b, os.path.join(OUT, 'r8032_cart.dsn')))
    elif sys.argv[1] == 'ses':
        print('tracks %d vias %d' % import_ses(b, sys.argv[2]))
        gnd_fill(b); b.BuildConnectivity(); b.Save(PCB)
        b = pcbnew.LoadBoard(PCB)
        pcbnew.WriteDRCReport(b, os.path.join(OUT, 'drc.rpt'), pcbnew.EDA_UNITS_MILLIMETRES, True)
        print(open(os.path.join(OUT, 'drc.rpt')).read()[-1500:])
