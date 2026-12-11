# gen_block_diagram.py - draws (English, for the datasheet) docs/img/R8032_block_diagram.svg (detailed block diagram of the R8032 SoC, REV12t). Run: python3 gen_block_diagram.py
from xml.sax.saxutils import escape as esc
W, H = 1280, 1060
o = []
def t(x, y, s, size=12, bold=False, anchor='start', fill='#222'):
    o.append(f'<text x="{x}" y="{y}" font-size="{size}"{" font-weight=\"600\"" if bold else ""} text-anchor="{anchor}" fill="{fill}">{esc(s)}</text>')
def group(x, y, w, h, title, fill):
    o.append(f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="10" fill="{fill}" stroke="#8a8f98" stroke-width="1"/>')
    t(x + 14, y + 22, title, 14, True, fill='#1f2a44')
def box(x, y, w, h, name, lines, dashed=False, fill='#ffffff'):
    d = ' stroke-dasharray="5 4"' if dashed else ''
    o.append(f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="7" fill="{fill}" stroke="#5b6270" stroke-width="1.2"{d}/>')
    t(x + 12, y + 22, name, 13, True)
    for i, s in enumerate(lines): t(x + 12, y + 40 + 16 * i, s, 12, fill='#3c4350')
def arrow(d, both=False, color='#5b6270'):
    o.append(f'<path d="{d}" fill="none" stroke="{color}" stroke-width="1.4" marker-end="url(#a)"{" marker-start=\"url(#a)\"" if both else ""}/>')
# groups
group(10, 50, 300, 990, 'MSX interface (cartridge)', '#f3f6fb')
group(320, 50, 270, 580, 'r8032_msx_sys — MSX system', '#f6f3fb')
group(630, 50, 640, 582, 'r8032_core_min — 32-bit core (in-order pipeline)', '#eef7f1')
group(320, 645, 950, 395, 'r8032_memsys — memory subsystem (32-bit words)', '#fbf6ee')
# interface MSX
box(20, 80, 280, 72, 'MSX slot', ['A0–A15, D0–D7, /IORQ /RD /WR /SLTSL', '/RESET, /INT, /WAIT, /BUSDIR, 5 V'], dashed=True)
box(20, 162, 280, 52, 'SN74LVC8T245 ×3 + MOSFETs', ['5 V ↔ 3.3 V; direction set by the FPGA'])
box(20, 226, 280, 72, 'r8032_slot_if', ['ports 0Bh–0Dh (MSX protocol)', 'read data ~3 clocks after /RD'])
box(20, 310, 280, 72, 'r8032_slot_win (cart2 board)', ['window 8000h–BFFFh of the slot', 'read with no WAIT (~85 ns)'])
box(20, 690, 280, 88, 'r8032_xbuf — 16 KB buffer', ['4 lanes × 4 KB of BSRAM', 'boot image; MSX window', 'core: physical 800000h–FFFFFFh'])
# MSX system
box(330, 90, 250, 72, 'r8032_mode', ['3Dh = ID 32h; 3Eh = native mode', 'S1990 E4h/E5h: Z80 or R800'])
box(330, 226, 250, 72, 'r8032_fifo_if', ['MSX ↔ R8032 FIFOs', 'ports E8h–ECh; slot /INT'])
box(330, 310, 250, 72, 'timing_gov + mem_class', ['ROM 2048 × 32; CPT clocks/T-state', 'R800: CPT/2; VDP pause 98h–9Bh'])
box(330, 390, 250, 88, 'Clock (rPLL)', ['14.318 × 5/2 = 35.8 MHz (cartridge)', '27 × 4/3 = 36 MHz (self-test)', 'CPT = 10 clocks per T-state'])
box(330, 500, 250, 88, 'msx_mem', ['slot A8h; mapper FCh–FFh (4 MB)', 'MegaRAM 8Eh: 256 × 8 KB (2 MB)', 'translation copies for the fetch'])
# core
box(650, 100, 290, 88, 'Fetch', ['queue of 8 × 32 bits, 4 bytes per clock', '13-byte aligner, 2 ports', 'lengths predecoded in the queue'])
box(960, 100, 290, 88, 'Branch prediction', ['16-entry return stack + checkpoint', 'backward branches, LDIR repeat', 'soft skip of CALL cc / RET cc'])
box(650, 204, 290, 88, 'Stage A — decode', ['strips DD/FD/CB/ED/bank prefixes', 'main ROM 256; ED: ROM_A/ROM_B', '1st micro-op read at load (lookahead)'])
box(960, 204, 290, 88, 'Stage B — issue', ['1 micro-op per clock; indices from A', 'micro-op ROM 2048 × 107, 2 ports', 'interlocks: loads (3 ages), flags'])
box(650, 308, 290, 72, 'Register file', ['64 × 32 bits, 3 read + 1 write ports', 'bank prefixes select the bank'])
box(960, 308, 290, 72, 'Control and exceptions', ['CR00–CR30, 32-bit timer (CR08)', 'IRQ, exceptions 1–14, U/S modes'])
box(650, 396, 600, 72, 'X1 → X2 → X3 — execute', ['32-bit ALU in two 16-bit halves; bypass X2 → X1 and M → X1; C/H/N flags forwarded from X3', 'ALU + JR/JP cc fusion (branch resolved in M); partial writes merged in X3'])
box(650, 484, 190, 72, 'MUL / DIV', ['MUL 32×32→64, 4 DSPs', 'DIV 64/32, 1 bit/clock'])
box(855, 484, 190, 72, 'BCD mini-FPU', ['stack of 8 MSX doubles', '4-digit adder'])
box(1060, 484, 190, 72, 'M — LSU', ['32 bits, byte enables', 'word-crossing: 2 accesses'])
box(650, 572, 600, 52, 'W — write-back', ['register file and F'])
# memory
box(650, 690, 190, 72, 'MMU-I (Sv32)', ['2-entry TLB', 'ASID and global bit'])
box(855, 690, 190, 72, 'XB path', ['800000h–FFFFFFh →', 'buffer, uncached'])
box(1060, 690, 190, 72, 'MMU-D (Sv32)', ['2-entry TLB + walker', 'faults: causes 1–4'])
box(650, 780, 190, 72, 'I-cache 4 KB', ['256 lines × 16 B', '1 access per clock'])
box(1060, 780, 190, 88, 'D-cache 4 KB', ['write-through, 4-entry buffer', 'speculative read', 'hit in 1 clock'])
box(650, 884, 600, 52, 'mem_arb5 — 32-bit arbiter', ['priority: D-cache > MMU-D > I-cache > MMU-I > boot copier'])
box(650, 956, 290, 72, 'sdram_ctrl', ['line burst (1 READ per clock)', 'open page; refresh every 6.98 µs'])
box(960, 956, 290, 72, 'Embedded 64 Mbit SDRAM', ['32 bits; 8 MB addressed; CL 2', '4 banks × 2048 rows × 256'])
box(340, 884, 240, 72, 'r8032_boot', ['copies the buffer to SDRAM', 'address 0 before the core starts'])
# arrows
arrow('M160 152V162'); arrow('M160 214V226', True); arrow('M300 262H330', True)
arrow('M160 382V690', True); t(168, 540, 'window', 11.5, fill='#3c4350')
arrow('M580 126H630', True)
arrow('M460 588V645'); t(468, 625, 'page translation', 11.5, fill='#3c4350')
arrow('M940 144H960', True); arrow('M795 188V204'); arrow('M940 248H960')
arrow('M1000 292V300H795V308'); arrow('M795 380V396', True)
arrow('M745 468V484', True); arrow('M950 468V484', True); arrow('M1155 468V484', True)
arrow('M745 556V572'); arrow('M950 556V572'); arrow('M1155 556V572')
arrow('M650 170H615V726H650', True); t(610, 760, 'fetch', 11.5, anchor='end', fill='#3c4350')
arrow('M1250 520H1262V726H1250', True); arrow('M1060 726H1045', True)
arrow('M745 762V780', True); arrow('M1155 762V780', True)
arrow('M950 762V862H310V734H300', True)
arrow('M745 852V884', True); arrow('M1155 868V884', True)
arrow('M795 936V956', True); arrow('M940 992H960', True)
arrow('M160 778V920H340'); arrow('M580 910H650')
t(14, 30, 'R8032 — SoC block diagram (REV12t, Tang Nano 20K, 36 MHz)', 18, True, fill='#1f2a44')
t(336, 188, 'I/O, mode and governor ↔ core', 11.5, fill='#3c4350')
svg = (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {W} {H}" width="{W}" height="{H}" font-family="Helvetica, Arial, sans-serif">'
       '<defs><marker id="a" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" markerHeight="7" orient="auto-start-reverse"><path d="M0 0L10 5L0 10z" fill="#5b6270"/></marker></defs>'
       f'<rect width="{W}" height="{H}" fill="#ffffff"/>' + ''.join(o) + '</svg>')
open(__file__.replace('gen_block_diagram.py', 'R8032_block_diagram.svg'), 'w').write(svg)
