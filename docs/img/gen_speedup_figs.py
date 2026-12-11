# gen_speedup_figs.py - figures of docs/R8032_Speedup_Techniques.md: speedup_pipeline.svg and speedup_sieve_by_rev.svg
from xml.sax.saxutils import escape as esc
INK, QUIET, EDGE, ACC, MUTED = '#1f2430', '#5d6472', '#8a909c', '#2f6fd6', '#c3c4b8'
def svg(w, h, body): return (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {w} {h}" width="{w}" height="{h}" font-family="Helvetica, Arial, sans-serif">'
    '<defs><marker id="g" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="6" markerHeight="6" orient="auto-start-reverse"><path d="M0 0L10 5L0 10z" fill="#8a909c"/></marker>'
    '<marker id="b" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="6" markerHeight="6" orient="auto-start-reverse"><path d="M0 0L10 5L0 10z" fill="#2f6fd6"/></marker></defs>'
    f'<rect width="{w}" height="{h}" fill="#ffffff"/>' + body + '</svg>')
def t(x, y, s, size=13, bold=False, anchor='start', fill=INK):
    return f'<text x="{x}" y="{y}" font-size="{size}"{" font-weight=\"600\"" if bold else ""} text-anchor="{anchor}" fill="{fill}">{esc(s)}</text>'
def rect(x, y, w, h): return f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="8" fill="none" stroke="{EDGE}" stroke-width="1.25"/>'
def path(d, m='g', c=EDGE, both=False, sw=1.25): return f'<path d="{d}" fill="none" stroke="{c}" stroke-width="{sw}" marker-end="url(#{m})"{f" marker-start=\"url(#{m})\"" if both else ""}/>'
# pipeline
b = [t(24, 28, 'R8032 pipeline: one micro-operation per clock with bypass', 15, True)]
b += [rect(200, 52, 360, 48), t(212, 72, 'Fetch', bold=True), t(212, 90, '4 bytes per clock, queue of 8 words, 2 ports', 11.5, fill=QUIET)]
st = [('A', 'reads the control ROMs and 1st micro-op at load'), ('B', 'issues 1 micro-op per clock; indices from A'), ('X1', 'reads operands; gets bypass from X2 and M'),
      ('X2', 'ALU, first half; resolves branches'), ('X3', 'full ALU and flags; merges partial writes'), ('M', 'data cache; resolves the fused branch'), ('W', 'writes the register file and F')]
for i, (n, d) in enumerate(st):
    y = 124 + 56 * i
    b += [rect(200, y, 360, 40), t(212, y + 25, n, bold=True), t(256, y + 24, d, 11.5)]
b += [path('M380 100V124'), path('M592 76H560'), path('M664 236V100'), path('M664 292V396'), path('M560 424H592', both=True)]
b += [path('M200 300H176V264H200', 'b', ACC, sw=1.5), path('M200 368H120V320H200', 'b', ACC, sw=1.5), path('M200 424H60V252H200', 'b', ACC, sw=1.5)]
b += [t(170, 286, 'result', 11.5, anchor='end'), t(114, 348, 'flags', 11.5, anchor='end'), t(66, 400, 'load value', 11.5)]
b += [rect(592, 52, 144, 48), t(664, 72, 'I-cache 4 KB', bold=True, anchor='middle'), t(664, 90, '1 access per clock', 11.5, anchor='middle', fill=QUIET)]
b += [rect(592, 236, 144, 56), t(664, 260, 'SDRAM + arbiter', bold=True, anchor='middle'), t(664, 278, 'miss ≈ 12 clocks', 11.5, anchor='middle', fill=QUIET)]
b += [t(672, 172, 'burst', 11.5, fill=QUIET)]
b += [rect(592, 396, 144, 56), t(664, 420, 'D-cache 4 KB', bold=True, anchor='middle'), t(664, 438, 'hit in 1 clock', 11.5, anchor='middle', fill=QUIET)]
open('speedup_pipeline.svg', 'w').write(svg(760, 524, ''.join(b)))
# sieve by revision
rows = [('REV1', 2305802), ('REV2', 1093770), ('REV3', 973562), ('REV4', 771682), ('REV6', 636617), ('REV10', 614721), ('REV12g', 580818)]
base = rows[0][1]; band = 680 / len(rows); bw = band * 0.56; y0, h = 96, 220
c = [t(40, 30, 'Sieve: almost 4× fewer clocks than in REV1', 15, True),
     t(40, 52, 'Same Z80 code, native mode, full SoC in simulation; clocks per run and gain over REV1', 11.5, fill=QUIET),
     f'<line x1="40" x2="720" y1="{y0 + h}" y2="{y0 + h}" stroke="{EDGE}"/>']
for i, (r, v) in enumerate(rows):
    x = 40 + i * band + (band - bw) / 2; y = y0 + h - v / base * h; hot = i == len(rows) - 1
    c += [f'<rect x="{x:.1f}" y="{y:.1f}" width="{bw:.1f}" height="{y0 + h - y:.1f}" rx="2" fill="{ACC if hot else MUTED}"/>',
          t(x + bw / 2, y - 8, f'{v:,}', 11.5, anchor='middle'), t(x + bw / 2, y0 + h + 20, r, 12, hot, 'middle'),
          t(x + bw / 2, y0 + h + 38, f'{base / v:.2f}×', 11.5, anchor='middle', fill=QUIET)]
open('speedup_sieve_by_rev.svg', 'w').write(svg(760, 380, ''.join(c)))
