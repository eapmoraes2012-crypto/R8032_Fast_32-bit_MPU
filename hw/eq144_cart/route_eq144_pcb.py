#!/usr/bin/env python3
# route_eq144_pcb.py - routing helpers for the GW2AR-LV18EQ144 cartridge board (KiCad 7, pcbnew API); same steps as hardware/route_eq144_pcb.py
# plus 'planes' (In1.Cu GND, In2.Cu +3V3 with a +1V0 island under the FPGA), run before 'dsn' so Freerouting connects the supplies to the planes.
#   python3 route_eq144_pcb.py dsn            -> finger stubs, r8032_eq144_cart.dsn   (open it in Freerouting, save the .ses)
#   python3 route_eq144_pcb.py ses FILE.ses   -> tracks and vias from the session into r8032_eq144_cart.kicad_pcb
#   python3 route_eq144_pcb.py dsn_keep       -> same, keeping the tracks already on the board
#   python3 route_eq144_pcb.py stitch         -> GND stitching vias in the free spots
#   python3 route_eq144_pcb.py prune          -> remove the stitching vias drc.rpt reports as dangling
#   python3 route_eq144_pcb.py fill           -> GND fill on both layers
#   python3 route_eq144_pcb.py drc            -> drc.rpt
# The SES is read here (pcbnew.ImportSpecctraSES only works inside the editor).
import os, re, sys, math, pcbnew
def zones(bd): return [bd.GetArea(i) for i in range(bd.GetAreaCount())]
HERE = os.path.dirname(os.path.abspath(__file__)); OUT = HERE
PCB = os.path.join(OUT, 'r8032_eq144_cart.kicad_pcb')
MM = pcbnew.FromMM
X0, Y0, W, H, BODY = 100.0, 52.0, 100.0, 64.5, 54.0      # same as gen_eq144_pcb.py
ISLAND = [(42.5, 14.9), (61.5, 14.9), (61.5, 17.6), (60.2, 17.6), (60.2, 19.9), (61.5, 19.9), (61.5, 34.1), (42.5, 34.1), (42.5, 36.0), (24.5, 36.0), (24.5, 32.5), (42.5, 32.5)]   # +1V0 on In2.Cu (FPGA at y 24.5); notch: VCCX pin 103 vias inward on +3V3
def in_poly(x, y, poly, m=0.0):
    ins = False
    for (xa, ya), (xb, yb) in zip(poly, poly[1:] + poly[:1]):
        if (ya > y) != (yb > y) and x < xa + (y - ya) * (xb - xa) / (yb - ya): ins = not ins
    if not ins: return m < 0 and min(seg_d(x, y, a, b_) for a, b_ in zip(poly, poly[1:] + poly[:1])) < -m
    return min(seg_d(x, y, a, b_) for a, b_ in zip(poly, poly[1:] + poly[:1])) > m if m > 0 else True
def seg_d(x, y, a, b_):
    (xa, ya), (xb, yb) = a, b_; dx, dy = xb - xa, yb - ya
    t = max(0, min(1, ((x - xa) * dx + (y - ya) * dy) / (dx * dx + dy * dy)))
    return math.hypot(x - xa - t * dx, y - ya - t * dy)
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
    for t in list(board.GetTracks()):
        if not t.IsLocked(): board.Remove(t)          # the locked plane fanout is not in the session file: keep it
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
    old = [z for z in zones(board) if not z.GetIsRuleArea() and z.GetLayer() in (pcbnew.F_Cu, pcbnew.B_Cu)]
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
        for z in zones(b):
            if not z.GetIsRuleArea() and z.GetLayer() in (pcbnew.F_Cu, pcbnew.B_Cu): b.Remove(z)
        b.Save(PCB)
        dsn = os.path.join(OUT, 'r8032_eq144_cart.dsn')
        print(pcbnew.ExportSpecctraDSN(b, dsn))
        # Freerouting keeps only the signal clearance (0.2 mm) to the outline; a keepout band 0.35 mm each side of every edge (plus that
        # 0.2 mm) gives it the board's 0.5 mm copper-to-edge clearance; the fingers end 0.5 mm before the edge, outside the band
        e = 0.35; band = []
        for (xa, ya), (xb, yb) in zip(OUTLINE, OUTLINE[1:] + OUTLINE[:1]):
            x1, x2, y1, y2 = min(xa, xb) - e, max(xa, xb) + e, min(ya, yb) - e, max(ya, yb) + e
            p = [(X0 + x1, Y0 + y1), (X0 + x2, Y0 + y1), (X0 + x2, Y0 + y2), (X0 + x1, Y0 + y2), (X0 + x1, Y0 + y1)]
            for lay in ('F.Cu', 'B.Cu', 'In1.Cu', 'In2.Cu'):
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
        rules = [z for z in zones(b) if z.GetIsRuleArea()]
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
    elif sys.argv[1] == 'fanout':   # every SMD pad on a plane net gets a short locked stub + via to its plane (Freerouting does not)
        VD, VDR, SW, CL = MM(0.5), MM(0.25), MM(0.25), MM(0.16)
        planes = {'GND', '+3V3', '+1V0'}
        def in_island(x, y, m): return in_poly(x, y, ISLAND, m)
        pol = pcbnew.SHAPE_LINE_CHAIN()
        for x, y in OUTLINE: pol.Append(MM(X0 + x), MM(Y0 + y))
        pol.SetClosed(True)
        rules = [z for z in zones(b) if z.GetIsRuleArea() and z.GetDoNotAllowVias()]
        obst = {pcbnew.F_Cu: [], pcbnew.B_Cu: []}     # (netcode, shape, owner)
        pads = [p for f in b.GetFootprints() for p in f.Pads()]
        for p in pads:
            for lay in obst:
                if p.IsOnLayer(lay): obst[lay].append((p.GetNetCode(), p.GetEffectiveShape(lay), p))
            if p.GetDrillSizeX() > 0:      # holes block both layers (hole clearance)
                for lay in obst: obst[lay].append((-1 if p.GetAttribute() == pcbnew.PAD_ATTRIB_NPTH else p.GetNetCode(), p.GetEffectiveShape(lay), p))
        for t in b.GetTracks():
            for lay in obst:
                if t.IsOnLayer(lay): obst[lay].append((t.GetNetCode(), t.GetEffectiveShape(lay), t))
        def ok(shape, lay, netcode, me, cl=CL):
            for nc, sh, own in obst[lay]:
                if own is me: continue
                if nc == netcode and nc > 0: continue
                if sh.Collide(shape, cl): return False
            return True
        # re-run safe: drop locked fanout vias too close to the edge (and their stubs); pads that keep a stub are skipped
        for v in [t for t in b.GetTracks() if t.GetClass() == 'PCB_VIA' and t.IsLocked()]:
            vx_, vy_ = pcbnew.ToMM(v.GetPosition().x) - X0, pcbnew.ToMM(v.GetPosition().y) - Y0
            if not in_poly(vx_, vy_, OUTLINE, 0.9):
                for t in [t for t in b.GetTracks() if t.GetClass() == 'PCB_TRACK' and t.IsLocked() and (t.GetEnd() == v.GetPosition() or t.GetStart() == v.GetPosition())]:
                    b.Remove(t)
                b.Remove(v)
        stubbed = set((t.GetStart().x, t.GetStart().y) for t in b.GetTracks() if t.GetClass() == 'PCB_TRACK' and t.IsLocked())
        nadd = 0; fail = []; seen = set()
        vpos = [t.GetPosition() for t in b.GetTracks() if t.GetClass() == 'PCB_VIA']
        for f in b.GetFootprints():
            for p in f.Pads():
                if p.GetDrillSizeX() > 0: vpos.append(p.GetPosition())
        for p in pads:
            n = p.GetNetname()
            if n not in planes or p.GetAttribute() != pcbnew.PAD_ATTRIB_SMD: continue
            key = (p.GetParent().GetReference(), p.GetPosition().x, p.GetPosition().y)
            if key in seen or (p.GetPosition().x, p.GetPosition().y) in stubbed: continue          # stacked pads (USB-C A1/B12, A4/B9 ...) share one via
            seen.add(key)
            if p.GetParent().GetReference() == 'U1' and p.GetNumber() == '145': continue    # exposed pad: its own thermal vias
            lay = pcbnew.B_Cu if p.IsOnLayer(pcbnew.B_Cu) and not p.IsOnLayer(pcbnew.F_Cu) else pcbnew.F_Cu
            c = p.GetPosition(); fpc = p.GetParent().GetPosition()
            sz = p.GetBoundingBox(); hw = max(sz.GetWidth(), sz.GetHeight()) / 2
            ox, oy = c.x - fpc.x, c.y - fpc.y
            L = math.hypot(ox, oy) or 1.0
            dirs = []
            ref = p.GetParent().GetReference()
            if ref == 'U1' and (n in ('+1V0', 'GND') or p.GetNumber() == '103'):   # core and ground pins (and VCCX 103, through the island notch): inward, under the chip
                dirs = [(-ox / L, -oy / L)]
                ax = (-1 if abs(ox) > abs(oy) else 0, -1 if abs(oy) >= abs(ox) else 0)
                dirs = [(-math.copysign(1, ox), 0) if abs(ox) > abs(oy) else (0, -math.copysign(1, oy))]
            elif ref == 'U1' and p.GetNumber() in ('109', '127'):    # VCCO pins next to the TMDS pins: via to the side, out of the pairs' way
                dirs = [(1, 0)] if p.GetNumber() == '109' else [(-1, 0)]
            elif ref == 'J5':                                         # HDMI ground pins: via under the receptacle, away from the TMDS fan
                dirs = [(0, -1)]
            else:
                dirs = [(ox / L, oy / L)]
            if ref in ('J5',): dirs_only = True
            else: dirs_only = False
            for a in ([] if dirs_only else range(0, 360, 45)):
                dirs.append((math.cos(math.radians(a)), math.sin(math.radians(a))))
            done = False
            for d in [k * 0.1 for k in range(2, 40)]:
                for dx, dy in dirs:
                    vx, vy = c.x + dx * (hw + MM(d)), c.y + dy * (hw + MM(d))
                    bx, by = pcbnew.ToMM(vx) - X0, pcbnew.ToMM(vy) - Y0
                    if n == '+1V0' and not in_island(bx, by, 0.6): continue
                    if n == '+3V3' and in_island(bx, by, -0.6): continue
                    vp = pcbnew.VECTOR2I(int(vx), int(vy))
                    if not in_poly(bx, by, OUTLINE, 0.9): continue          # via edge 0.65 mm from the board edge
                    if any((q - vp).EuclideanNorm() < MM(0.8) for q in vpos): continue     # hole to hole, any net
                    if any(z.Outline().Collide(vp, MM(0.45)) for z in rules): continue
                    v = pcbnew.PCB_VIA(b); v.SetPosition(vp); v.SetWidth(VD); v.SetDrill(VDR); v.SetLayerPair(pcbnew.F_Cu, pcbnew.B_Cu)
                    v.SetNet(p.GetNet())
                    t = pcbnew.PCB_TRACK(b); t.SetStart(c); t.SetEnd(vp); t.SetWidth(SW); t.SetLayer(lay); t.SetNet(p.GetNet())
                    nc = p.GetNetCode()
                    if not (ok(v.GetEffectiveShape(pcbnew.F_Cu), pcbnew.F_Cu, nc, p) and ok(v.GetEffectiveShape(pcbnew.B_Cu), pcbnew.B_Cu, nc, p)
                            and ok(t.GetEffectiveShape(lay), lay, nc, p)):
                        continue
                    v.SetLocked(True); t.SetLocked(True); b.Add(v); b.Add(t)
                    for l2 in obst: obst[l2].append((nc, v.GetEffectiveShape(l2), v))
                    obst[lay].append((nc, t.GetEffectiveShape(lay), t))
                    vpos.append(vp); nadd += 1; done = True; break
                if done: break
            if not done: fail.append('%s.%s:%s' % (ref, p.GetNumber(), n))
        print('fanout vias', nadd, 'failed', fail); b.Save(PCB)
    elif sys.argv[1] == 'unroute':  # unroute NET [NET...]: drop the copper of these nets (on GND/+3V3/+1V0 the locked fanout stays)
        names = set(sys.argv[2:]); n = 0
        for t in list(b.GetTracks()):
            if t.GetNetname() in names and (not t.IsLocked() or t.GetNetname() not in ('GND', '+3V3', '+1V0')): b.Remove(t); n += 1   # signal nets: all copper; plane nets: keep the locked fanout
        print('removed', n); b.Save(PCB)
    elif sys.argv[1] == 'autojoin':  # route what is still open (from drc.rpt) with a small A* on F.Cu/B.Cu; the result is locked
        import heapq
        rpt = open(os.path.join(OUT, 'drc.rpt')).read()
        jobs = re.findall(r'\[unconnected_items\][^\n]*\n[^\n]*\n\s*@\(([\d.]+) mm, ([\d.]+) mm\): (\w+)[^\[]*\[([^\]]+)\][^\n]*\n\s*@\(([\d.]+) mm, ([\d.]+) mm\)', rpt)
        LAYS = (pcbnew.F_Cu, pcbnew.B_Cu); CLR = 0.152; GRID = float(os.environ.get('AJ_GRID', '0.1')); HW = 1.6
        pol = OUTLINE
        keep = [z for z in zones(b) if z.GetIsRuleArea() and z.GetDoNotAllowTracks()]
        keepv = [z for z in zones(b) if z.GetIsRuleArea() and z.GetDoNotAllowVias()]
        def V2(x, y): return pcbnew.VECTOR2I(MM(X0 + x), MM(Y0 + y))
        def items_of(nc):
            its = []
            for f in b.GetFootprints():
                for p in f.Pads():
                    if p.GetNetCode() == nc: its.append(p)
            its += [t for t in b.GetTracks() if t.GetNetCode() == nc]
            return its
        def touches(a, bb):
            for lay in LAYS:
                if a.IsOnLayer(lay) and bb.IsOnLayer(lay) and a.GetEffectiveShape(lay).Collide(bb.GetEffectiveShape(lay), 0): return True
            return False
        made = 0
        only = set(filter(None, os.environ.get('AJ_NETS', '').split()))   # optional: just these nets
        for x1, y1, kind, netname, x2, y2 in jobs:
            if only and netname not in only: continue
            ni = b.FindNet(netname); nc = ni.GetNetCode()
            its = items_of(nc)
            par = list(range(len(its)))
            def fnd(i):
                while par[i] != i: par[i] = par[par[i]]; i = par[i]
                return i
            for i in range(len(its)):
                for j in range(i + 1, len(its)):
                    if fnd(i) != fnd(j) and touches(its[i], its[j]): par[fnd(i)] = fnd(j)
            def cluster_at(x, y):
                pt = pcbnew.VECTOR2I(MM(float(x)), MM(float(y)))
                best = min(range(len(its)), key=lambda i: (its[i].GetPosition() - pt).EuclideanNorm() if its[i].GetClass() != 'PCB_TRACK' else
                           min((its[i].GetStart() - pt).EuclideanNorm(), (its[i].GetEnd() - pt).EuclideanNorm()))
                return fnd(best)
            ca, cb = cluster_at(x1, y1), cluster_at(x2, y2)
            if ca == cb: continue
            def anchors(c):
                out = []
                for i, it in enumerate(its):
                    if fnd(i) != c: continue
                    pts = [it.GetStart(), it.GetEnd()] if it.GetClass() == 'PCB_TRACK' else [it.GetPosition()]
                    for p in pts:
                        for li, lay in enumerate(LAYS):
                            if it.IsOnLayer(lay): out.append((pcbnew.ToMM(p.x) - X0, pcbnew.ToMM(p.y) - Y0, li))
                return out
            A, B = anchors(ca), anchors(cb)
            FONLY = os.environ.get('AJ_FONLY') == '1'            # TMDS clean-up: F.Cu only, no vias
            if FONLY: A, B = [q for q in A if q[2] == 0], [q for q in B if q[2] == 0]
            if not A or not B: print('autojoin: no F.Cu anchor for', netname); continue
            W = 0.3 if netname in ('+3V3_FT', '+1V8_FT', '+1V0_PLL', 'VBUS', '+3V3', '+1V0', 'GND') else 0.2
            xs = [a[0] for a in A + B]; ys = [a[1] for a in A + B]
            M_ = float(os.environ.get('AJ_MARGIN', '6')); bx1, by1, bx2, by2 = min(xs) - M_, min(ys) - M_, max(xs) + M_, max(ys) + M_
            obst = {0: [], 1: []}; holes = []
            box = pcbnew.BOX2I(V2(bx1 - 1, by1 - 1), pcbnew.VECTOR2I(MM(bx2 - bx1 + 2), MM(by2 - by1 + 2)))
            for f in b.GetFootprints():
                for p in f.Pads():
                    if not p.GetBoundingBox().Intersects(box): continue
                    if p.GetDrillSizeX() > 0: holes.append(p.GetPosition())
                    if p.GetNetCode() == nc and p.GetNetCode() > 0: continue
                    for li, lay in enumerate(LAYS):
                        if p.IsOnLayer(lay) or p.GetDrillSizeX() > 0: obst[li].append(p.GetEffectiveShape(lay))
            for t in b.GetTracks():
                if not t.GetBoundingBox().Intersects(box): continue
                if t.GetClass() == 'PCB_VIA': holes.append(t.GetPosition())
                if t.GetNetCode() == nc: continue
                for li, lay in enumerate(LAYS):
                    if t.IsOnLayer(lay): obst[li].append(t.GetEffectiveShape(lay))
            def seg_ok(xa, ya, xb, yb, li):
                if not (in_poly(xa, ya, pol, 0.5 + W / 2) and in_poly(xb, yb, pol, 0.5 + W / 2)): return False
                pa, pb = V2(xa, ya), V2(xb, yb)
                if any(z.Outline().Contains(q) or z.Outline().Collide(q, MM(W / 2 + 0.05)) for z in keep for q in (pa, pb)): return False
                sh = pcbnew.SHAPE_SEGMENT(pa, pb, MM(W))
                return not any(o.Collide(sh, MM(CLR)) for o in obst[li])
            def via_ok(x, y):
                if not in_poly(x, y, pol, 0.9): return False
                p = V2(x, y)
                if any(z.Outline().Contains(p) or z.Outline().Collide(p, MM(0.45)) for z in keepv): return False
                if any((h - p).EuclideanNorm() < MM(0.62) for h in holes): return False     # hole to hole >= 0.3 mm edge to edge
                sh = pcbnew.SHAPE_SEGMENT(p, p, MM(0.5))
                return not any(o.Collide(sh, MM(CLR)) for li in (0, 1) for o in obst[li])
            def snap(v): return round(round(v / GRID) * GRID, 3)
            goal = {(snap(x), snap(y), li): (x, y) for x, y, li in B}
            start = {(snap(x), snap(y), li): (x, y) for x, y, li in A}
            gx, gy = sum(x for x, _, _ in B) / len(B), sum(y for _, y, _ in B) / len(B)
            h = lambda x, y: math.hypot(x - gx, y - gy)
            openq = []; came = {}; cost = {}
            for (sx, sy, li), (ox, oy) in start.items():
                if seg_ok(ox, oy, sx, sy, li) or (abs(ox - sx) < 1e-6 and abs(oy - sy) < 1e-6):
                    cost[(sx, sy, li)] = 0; came[(sx, sy, li)] = ('S', ox, oy); heapq.heappush(openq, (HW * h(sx, sy), sx, sy, li))
            found = None; n_exp = 0
            D = [(1, 0), (-1, 0), (0, 1), (0, -1), (1, 1), (1, -1), (-1, 1), (-1, -1)]
            while openq and n_exp < 250000:
                f_, x, y, li = heapq.heappop(openq); n_exp += 1
                node = (round(x, 3), round(y, 3), li)
                for (gx_, gy_, gl), (ox, oy) in goal.items():
                    if gl == li and math.hypot(gx_ - x, gy_ - y) < 0.35 and seg_ok(x, y, ox, oy, li): found = (node, (ox, oy)); break
                if found: break
                c0 = cost[node]
                nbrs = [(round(x + dx * GRID, 3), round(y + dy * GRID, 3), li, GRID * math.hypot(dx, dy)) for dx, dy in D]
                if not FONLY: nbrs.append((x, y, 1 - li, 3.0))
                for nx, ny, nl, step in nbrs:
                    if not (bx1 < nx < bx2 and by1 < ny < by2): continue
                    nn = (round(nx, 3), round(ny, 3), nl)
                    nc_ = c0 + step
                    if nc_ >= cost.get(nn, 1e9): continue
                    if nl != li:
                        if not via_ok(x, y): continue
                    elif not seg_ok(x, y, nx, ny, li): continue
                    cost[nn] = nc_; came[nn] = node; heapq.heappush(openq, (nc_ + HW * h(nx, ny), nx, ny, nl))
            if not found:
                print('autojoin: no path for', netname, 'expanded', n_exp); continue
            node, (ox, oy) = found
            path = [(ox, oy, node[2])]
            while True:
                path.append(node)
                prev = came[node]
                if prev[0] == 'S': path.append((prev[1], prev[2], node[2])); break
                node = prev
            path.reverse()
            simp = [path[0]]                                   # drop points on straight runs (one segment per direction change)
            for k in range(1, len(path) - 1):
                (xa, ya, la), (xb, yb, lb), (xc, yc, lc) = simp[-1], path[k], path[k + 1]
                if la == lb == lc and abs((xb - xa) * (yc - yb) - (yb - ya) * (xc - xb)) < 1e-9 and (xb - xa) * (xc - xb) + (yb - ya) * (yc - yb) > 0: continue
                simp.append(path[k])
            simp.append(path[-1]); path = simp
            for (xa, ya, la), (xb, yb, lb) in zip(path, path[1:]):
                if la != lb:
                    v = pcbnew.PCB_VIA(b); v.SetPosition(V2(xa, ya)); v.SetWidth(MM(0.5)); v.SetDrill(MM(0.25))
                    v.SetLayerPair(pcbnew.F_Cu, pcbnew.B_Cu); v.SetNet(ni); v.SetLocked(True); b.Add(v); continue
                if abs(xa - xb) < 1e-6 and abs(ya - yb) < 1e-6: continue
                t = pcbnew.PCB_TRACK(b); t.SetStart(V2(xa, ya)); t.SetEnd(V2(xb, yb)); t.SetWidth(MM(W)); t.SetLayer(LAYS[la]); t.SetNet(ni)
                t.SetLocked(True); b.Add(t)
            made += 1; print('autojoin:', netname, len(path), 'points, expanded', n_exp)
        print('autojoin routed', made); b.Save(PCB)
    elif sys.argv[1] == 'tidy':     # remove zero-length leftovers (< 0.01 mm) the importers leave behind
        n = 0
        for t in list(b.GetTracks()):
            if t.GetClass() == 'PCB_TRACK' and (t.GetEnd() - t.GetStart()).EuclideanNorm() < MM(0.01): b.Remove(t); n += 1
        rpt = open(os.path.join(OUT, 'drc.rpt')).read()      # unlocked tracks the last DRC found dangling (router leftovers)
        for x, y in re.findall(r'\[track_dangling\][^\n]*\n[^@]*@\(([\d.]+) mm, ([\d.]+) mm\)', rpt):
            pt = pcbnew.VECTOR2I(MM(float(x)), MM(float(y)))
            for t in list(b.GetTracks()):
                if t.GetClass() == 'PCB_TRACK' and not t.IsLocked() and min((t.GetStart() - pt).EuclideanNorm(), (t.GetEnd() - pt).EuclideanNorm()) < MM(0.01):
                    b.Remove(t); n += 1; break
        print('tidy removed', n); b.Save(PCB)
    elif sys.argv[1] == 'join':     # hand fixes for the few connections Freerouting leaves open (board mm; checked by 'drc')
        JOINS = [   # (net, layer or 'via', width, points): filled in after a routing run if Freerouting leaves something open
            ('+3V3', 'B.Cu', 0.25, [(62.677, 19.478), (61.725, 19.478), (61.725, 18.25)]),   # C24 (VCCX decap) to pin 103's inner via, around C24's GND pad
        ]
        DROP_VIAS = [('+3V3', 63.787, 19.478)]                                  # ... and that via (with its stub) goes away
        for name, x, y in DROP_VIAS:
            vp = pcbnew.VECTOR2I(MM(X0 + x), MM(Y0 + y))
            for t in list(b.GetTracks()):
                if t.GetNetname() != name: continue
                if (t.GetClass() == 'PCB_VIA' and (t.GetPosition() - vp).EuclideanNorm() < MM(0.01)) or \
                   (t.GetClass() == 'PCB_TRACK' and ((t.GetEnd() - vp).EuclideanNorm() < MM(0.01) or (t.GetStart() - vp).EuclideanNorm() < MM(0.01))):
                    b.Remove(t)
        for name, lay, w, pts in JOINS:
            ni = b.FindNet(name)
            if lay == 'via':
                v = pcbnew.PCB_VIA(b); v.SetPosition(pcbnew.VECTOR2I(MM(X0 + pts[0][0]), MM(Y0 + pts[0][1]))); v.SetWidth(MM(w)); v.SetDrill(MM(w / 2))
                v.SetLayerPair(pcbnew.F_Cu, pcbnew.B_Cu); v.SetNet(ni); v.SetLocked(True); b.Add(v); continue
            for (x1, y1), (x2, y2) in zip(pts, pts[1:]):
                t = pcbnew.PCB_TRACK(b); t.SetStart(pcbnew.VECTOR2I(MM(X0 + x1), MM(Y0 + y1))); t.SetEnd(pcbnew.VECTOR2I(MM(X0 + x2), MM(Y0 + y2)))
                t.SetWidth(MM(w)); t.SetLayer(b.GetLayerID(lay)); t.SetNet(ni); t.SetLocked(True); b.Add(t)
        print('join items', len(JOINS)); b.Save(PCB)
    elif sys.argv[1] == 'merge':    # a router via next to a locked fanout via of the same net: its tracks move to the fanout via, it goes away
        locked = [t for t in b.GetTracks() if t.GetClass() == 'PCB_VIA' and t.IsLocked()]
        n = 0
        for u in [t for t in b.GetTracks() if t.GetClass() == 'PCB_VIA' and not t.IsLocked()]:
            up = u.GetPosition()
            near = [l for l in locked if l.GetNetCode() == u.GetNetCode() and (l.GetPosition() - up).EuclideanNorm() < MM(0.9)]
            if not near: continue
            lp = min(near, key=lambda l: (l.GetPosition() - up).EuclideanNorm()).GetPosition()
            for t in b.GetTracks():
                if t.GetClass() != 'PCB_TRACK' or t.GetNetCode() != u.GetNetCode(): continue
                if t.GetStart() == up: t.SetStart(lp)
                if t.GetEnd() == up: t.SetEnd(lp)
            b.Remove(u); n += 1
        print('merged vias', n); b.Save(PCB)
    elif sys.argv[1] == 'planes':   # inner planes; the outline polygon keeps the 0.5 mm edge clearance by itself
        for z in zones(b):
            if not z.GetIsRuleArea() and z.GetLayer() in (pcbnew.In1_Cu, pcbnew.In2_Cu): b.Remove(z)
        def plane(lay, netname, pts, prio):
            z = pcbnew.ZONE(b); z.SetLayer(lay); z.SetNet(b.FindNet(netname)); z.SetLocalClearance(MM(0.25)); z.SetMinThickness(MM(0.25))
            z.SetPadConnection(pcbnew.ZONE_CONNECTION_THERMAL); z.SetThermalReliefGap(MM(0.25)); z.SetThermalReliefSpokeWidth(MM(0.4))
            z.SetAssignedPriority(prio)
            ol = z.Outline(); ol.NewOutline()
            for x, y in pts: ol.Append(MM(X0 + x), MM(Y0 + y))
            b.Add(z)
        plane(pcbnew.In1_Cu, 'GND', OUTLINE, 0)
        plane(pcbnew.In2_Cu, '+3V3', OUTLINE, 0)
        plane(pcbnew.In2_Cu, '+1V0', ISLAND, 1)
        pcbnew.ZONE_FILLER(b).Fill(b.Zones()); b.Save(PCB)
    elif sys.argv[1] == 'fill':     # separate run (filling right after the import sometimes crashes pcbnew 7)
        gnd_fill(b); b.Save(PCB)
    elif sys.argv[1] == 'drc':      # separate run: DRC on a freshly loaded board
        pcbnew.WriteDRCReport(b, os.path.join(OUT, 'drc.rpt'), pcbnew.EDA_UNITS_MILLIMETRES, True)
