#!/usr/bin/env python3
# gen_r8032_cart.py - generates the KiCad 7 project of the R8032 cartridge board (Tang Nano 20K soldered on a standard MSX cartridge PCB):
# schematic (r8032_cart.kicad_sch, connections by net labels), the project symbol / footprint library (R8032.kicad_sym, R8032.pretty) and the
# netlist used by gen_r8032_pcb.py (placement sketch, unrouted). FPGA pins are read from modules/13_soc/pnr/tangnano20k_cart2.cst, so the
# board and the bitstream always agree. Usage: python3 gen_r8032_cart.py   (then gen_r8032_pcb.py)
import re, os, uuid, subprocess
HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, 'r8032_cart')
CST = os.path.join(HERE, '..', 'modules', '13_soc', 'pnr', 'tangnano20k_cart2.cst')
KSYM = '/usr/share/kicad/symbols'
PRJ = 'r8032_cart'
os.makedirs(OUT, exist_ok=True)
U = lambda: str(uuid.uuid4())
ROOT = U()

# ---------------------------------------------------------------- Tang Nano 20K header (Sipeed 3921 v1.3; pad order as nosuz DIP-40_TangNano20K)
TANG = ['73', '74', '75', '85', '77', '15', '16', '27', '28', '25', '26', '29', '30', '31', '17', '20', '19', '18', '3V3', 'GND',
        '52', '53', '71', '72', '3V3', 'GND', '79', '86', '49', '55', '48', '51', '54', '56', '41', '42', '80', '76', 'GND', '5V']

# ---------------------------------------------------------------- FPGA pins of the cartridge-board top (from the .cst)
loc = dict(re.findall(r'IO_LOC\s+"([^"]+)"\s+(\d+);', open(CST).read()))
def fpin(sig): return loc[sig]
FSIG = {}   # FPGA pin number -> net
FSIG[fpin('clk14m')] = 'CLK14M'
FSIG[fpin('slot_reset_n')] = 'F_RST_N'
for s, n in (('slot_iorq_n', 'F_IORQ_N'), ('slot_rd_n', 'F_RD_N'), ('slot_wr_n', 'F_WR_N'), ('slot_sltsl_n', 'F_SLTSL_N'),
             ('slot_data_dir', 'F_DIR'), ('slot_wait', 'F_WAIT'), ('slot_intr', 'F_INT'), ('led_act', 'F_LED')):
    FSIG[fpin(s)] = n
for k in range(8):
    FSIG[fpin('slot_a[%d]' % k)] = 'FA%d' % k
    FSIG[fpin('slot_ah[%d]' % k)] = 'FA%d' % (k + 8)
    FSIG[fpin('slot_d[%d]' % k)] = 'FD%d' % k
assert len(FSIG) == 34, len(FSIG)
assert set(FSIG) <= set(TANG), set(FSIG) - set(TANG)

# ---------------------------------------------------------------- MSX cartridge slot (50 pins)
MSX = {1: '/CS1', 2: '/CS2', 3: '/CS12', 4: '/SLTSL', 5: 'RSV', 6: '/RFSH', 7: '/WAIT', 8: '/INT', 9: '/M1', 10: '/BUSDIR', 11: '/IORQ',
       12: '/MREQ', 13: '/WR', 14: '/RD', 15: '/RESET', 16: 'RSV', 17: 'A9', 18: 'A15', 19: 'A11', 20: 'A10', 21: 'A7', 22: 'A6', 23: 'A12',
       24: 'A8', 25: 'A14', 26: 'A13', 27: 'A1', 28: 'A0', 29: 'A3', 30: 'A2', 31: 'A5', 32: 'A4', 33: 'D1', 34: 'D0', 35: 'D3', 36: 'D2',
       37: 'D5', 38: 'D4', 39: 'D7', 40: 'D6', 41: 'GND', 42: 'CLOCK', 43: 'GND', 44: 'SW1', 45: '+5V', 46: 'SW2', 47: '+5V', 48: '+12V',
       49: 'SOUNDIN', 50: '-12V'}
def msxnet(n):
    s = MSX[n]
    if s in ('GND', '+5V'): return s
    if re.match(r'^[AD]\d+$', s): return 'M' + s
    if s in ('/WAIT', '/INT', '/BUSDIR', '/IORQ', '/WR', '/RD', '/RESET', '/SLTSL'): return 'M_' + s[1:] + '_N'
    if s in ('SW1', 'SW2'): return 'SW_DET'   # insertion detect: 44 and 46 shorted on the cartridge (44 is the shorter finger)
    return None   # not used: no-connect

# ---------------------------------------------------------------- library symbols
def blk(text, name):
    i = text.index('(symbol "%s"' % name); d = 0
    for j in range(i, len(text)):
        if text[j] == '(': d += 1
        elif text[j] == ')':
            d -= 1
            if d == 0: return text[i:j + 1]
LIBS = {}
def libsym(lib, name):
    key = lib + ':' + name
    if key not in LIBS:
        b = blk(open(os.path.join(KSYM, lib + '.kicad_sym')).read(), name)
        LIBS[key] = b.replace('(symbol "%s"' % name, '(symbol "%s"' % key, 1)
    return key

def pin_list(symtext):
    return [(m.group(6), m.group(5), float(m.group(2)), float(m.group(3)), int(m.group(4)), m.group(1))
            for m in re.finditer(r'\(pin (\w+) \w+ \(at ([-\d.]+) ([-\d.]+) (\d+)\) \(length [\d.]+\)\s*(?:hide)?\s*\(name "([^"]*)".*?\(number "([^"]*)"', symtext, re.S)]

# custom Tang Nano 20K symbol (KiCad 7 format)
def tang_symbol():
    L = ['(symbol "R8032:Tang_Nano_20K" (pin_names (offset 1.016)) (in_bom yes) (on_board yes)',
         '  (property "Reference" "U" (at 0 29.21 0) (effects (font (size 1.27 1.27))))',
         '  (property "Value" "Tang_Nano_20K" (at 0 -29.21 0) (effects (font (size 1.27 1.27))))',
         '  (property "Footprint" "R8032:TangNano20K_Soldered" (at 0 0 0) (effects (font (size 1.27 1.27)) hide))',
         '  (property "Datasheet" "https://wiki.sipeed.com/hardware/en/tang/tang-nano-20k/nano-20k.html" (at 0 0 0) (effects (font (size 1.27 1.27)) hide))',
         '  (property "ki_description" "Sipeed Tang Nano 20K (GW2AR-18), 2 x 20 pins at 20.32 mm, FPGA pin numbers as names" (at 0 0 0) (effects (font (size 1.27 1.27)) hide))',
         '  (symbol "Tang_Nano_20K_0_1" (rectangle (start -12.7 26.67) (end 12.7 -26.67) (stroke (width 0.254) (type default)) (fill (type background))))',
         '  (symbol "Tang_Nano_20K_1_1"']
    for k, nm in enumerate(TANG):
        n = k + 1
        if n <= 20: x, y, a = -17.78, 24.13 - 2.54 * k, 0
        else: x, y, a = 17.78, -24.13 + 2.54 * (n - 21), 180
        t = 'power_out' if nm == '3V3' else 'power_in' if nm in ('GND', '5V') else 'bidirectional'
        L.append('    (pin %s line (at %g %g %d) (length 5.08) (name "%s" (effects (font (size 1.27 1.27)))) (number "%d" (effects (font (size 1.27 1.27)))))'
                 % (t, x, y, a, nm if nm in ('3V3', 'GND', '5V') else 'IO' + nm, n))
    L.append('  )')
    L.append(')')
    return '\n'.join(L)
LIBS['R8032:Tang_Nano_20K'] = tang_symbol()
open(os.path.join(OUT, 'R8032.kicad_sym'), 'w').write('(kicad_symbol_lib (version 20220914) (generator r8032_gen)\n'
    + LIBS['R8032:Tang_Nano_20K'].replace('(symbol "R8032:Tang_Nano_20K"', '(symbol "Tang_Nano_20K"', 1) + '\n)\n')

# ---------------------------------------------------------------- schematic items
items = []; npwr = [0]; NETS = {}   # NETS: (ref, pin) -> net (for checking)
def label(net, x, y, a):
    just = {0: 'left', 180: 'right', 90: 'left', 270: 'right'}[a]
    items.append('(label "%s" (at %.2f %.2f %d) (fields_autoplaced) (effects (font (size 1.27 1.27)) (justify %s bottom)) (uuid %s))' % (net, x, y, a, just, U()))
def noconn(x, y): items.append('(no_connect (at %.2f %.2f) (uuid %s))' % (x, y, U()))
def prop(name, val, x, y, hide=False):
    return '(property "%s" "%s" (at %.2f %.2f 0) (effects (font (size 1.27 1.27))%s))' % (name, val, x, y, ' hide' if hide else '')
def inst(lib_id, ref, val, fp, x, y, pins, extra=''):
    items.append('(symbol (lib_id "%s") (at %.2f %.2f 0) (unit 1) (in_bom yes) (on_board yes) (dnp no) (uuid %s)\n  %s\n  %s\n  %s\n  %s\n%s  %s\n  (instances (project "%s" (path "/%s" (reference "%s") (unit 1)))))'
                 % (lib_id, x, y, U(), prop('Reference', ref, x, y - 3.81 if not ref.startswith('#') else y + 5, ref.startswith('#')),
                    prop('Value', val, x, y + 3.81), prop('Footprint', fp, x, y, True), prop('Datasheet', '~', x, y, True), extra,
                    ' '.join('(pin "%s" (uuid %s))' % (p, U()) for p in pins), PRJ, ROOT, ref))
POWER = {'GND': 'power:GND', '+5V': 'power:+5V', '+3V3': 'power:+3V3'}
def pwr(net, x, y):
    npwr[0] += 1
    inst(libsym('power', net if net != 'GND' else 'GND'), '#PWR%03d' % npwr[0], net, '', x, y, ['1'])
def part(lib, name, ref, val, fp, x, y, nets):
    key = lib + ':' + name if lib == 'R8032' else libsym(lib, name)
    pl = pin_list(LIBS[key])
    inst(key, ref, val, fp, x, y, sorted({p[0] for p in pl}, key=lambda s: (len(s), s)))
    done = set()
    for num, nm, px, py, a, typ in pl:
        X, Y = x + px, y - py
        if (X, Y) in done: continue
        net = nets.get(num, nets.get(nm))
        NETS[(ref, num)] = net
        if net is None: noconn(X, Y)
        elif net in POWER:
            if a in (0, 180):                       # horizontal pin: a 5.08 mm stub, then the power symbol
                X2 = X - 5.08 if a == 0 else X + 5.08
                items.append('(wire (pts (xy %.2f %.2f) (xy %.2f %.2f)) (stroke (width 0) (type default)) (uuid %s))' % (X, Y, X2, Y, U()))
                pwr(net, X2, Y)
            else: pwr(net, X, Y)
        else: label(net, X, Y, {0: 180, 180: 0, 270: 90, 90: 270}[a])
        done.add((X, Y))
    return pl

def text(t, x, y, size=1.8):
    items.append('(text "%s" (at %.2f %.2f 0) (effects (font (size %g %g)) (justify left bottom)) (uuid %s))' % (t, x, y, size, size, U()))

# ---------------------------------------------------------------- the circuit
FP_TSSOP = 'Package_SO:TSSOP-24_4.4x7.8mm_P0.65mm'; FP_R = 'Resistor_SMD:R_0603_1608Metric'; FP_C = 'Capacitor_SMD:C_0603_1608Metric'
FP_C10 = 'Capacitor_SMD:C_0805_2012Metric'; FP_LED = 'LED_SMD:LED_0805_2012Metric'
# J1: MSX slot edge
part('Connector_Generic', 'Conn_02x25_Odd_Even', 'J1', 'MSX_Cartridge_Edge', 'R8032:MSX_Cartridge_Edge_2x25_P2.54', 40, 110,
     {str(n): msxnet(n) for n in MSX})
text('J1: MSX cartridge edge (50 pins, odd = component side)', 20, 70)
# level converters: B = MSX (5 V), A = FPGA (3.3 V); DIR = 0: B -> A
def conv(ref, x, y, a_nets, b_nets, dirnet):
    n = {'1': '+3V3', '23': '+5V', '24': '+5V', '11': 'GND', '12': 'GND', '13': 'GND', '2': dirnet, '22': 'GND'}
    for k in range(8):
        n[str(3 + k)] = a_nets[k]; n[str(21 - k)] = b_nets[k]
    part('Logic_LevelTranslator', 'SN74LVC8T245', ref, 'SN74LVC8T245PW', FP_TSSOP, x, y, n)
conv('U2', 120, 80, ['FA%d' % k for k in range(8)], ['MA%d' % k for k in range(8)], 'GND')
conv('U3', 120, 170, ['FA%d' % k for k in range(8, 16)], ['MA%d' % k for k in range(8, 16)], 'GND')
conv('U4', 200, 80, ['FD%d' % k for k in range(8)], ['MD%d' % k for k in range(8)], 'F_DIR')
conv('U5', 200, 170, ['F_RESET_N', 'F_IORQ_N', 'F_RD_N', 'F_WR_N', 'F_SLTSL_N', None, None, None],
     ['M_RESET_N', 'M_IORQ_N', 'M_RD_N', 'M_WR_N', 'M_SLTSL_N', 'GND', 'GND', 'GND'], 'GND')
text('Level converters: B = MSX side (5 V), A = FPGA side (3.3 V). DIR = 0: MSX -> FPGA; U4 DIR = F_DIR (1 = the cartridge drives D0-D7). /OE tied to GND.', 95, 40)
# FPGA module
part('R8032', 'Tang_Nano_20K', 'U1', 'Tang_Nano_20K', 'R8032:TangNano20K_Soldered', 330, 110,
     {str(k + 1): (FSIG.get(nm) if nm not in ('3V3', 'GND', '5V') else {'3V3': '+3V3', 'GND': 'GND', '5V': 'VTANG5'}[nm]) for k, nm in enumerate(TANG)})
text('U1: Tang Nano 20K soldered flat; USB-C (pins 1/40 end)', 290, 70)
text('at the board edge. 3V3 = output of the module.', 290, 74)
# open-drain outputs to the slot (1 = line active)
for k, (q, g, d, rg) in enumerate((('Q1', 'F_WAIT', 'M_WAIT_N', 'R1'), ('Q2', 'F_INT', 'M_INT_N', 'R2'), ('Q3', 'F_DIR', 'M_BUSDIR_N', 'R3'))):
    x = 120 + 40 * k
    part('Transistor_FET', 'BSS138', q, '2N7002', 'Package_TO_SOT_SMD:SOT-23', x, 240, {'1': g, '2': 'GND', '3': d})
    part('Device', 'R', rg, '4.7k', FP_R, x - 12.7, 240, {'1': g, '2': 'GND'})
text('Q1-Q3: /WAIT, /INT, /BUSDIR open drain (gate 1 = line low). 4.7k gate pull-downs keep them off (and U4 DIR = MSX -> FPGA) while the FPGA configures.', 95, 220)
# reset: converter output -> 1k -> FPGA pin; the button pulls the FPGA pin only (resets the R8032, not the MSX)
part('Device', 'R', 'R4', '1k', FP_R, 280, 170, {'1': 'F_RESET_N', '2': 'F_RST_N'})
part('Switch', 'SW_Push', 'SW1', 'RESET R8032', 'Button_Switch_SMD:SW_SPST_PTS645', 300, 185, {'1': 'F_RST_N', '2': 'GND'})
# oscillator 14.31818 MHz -> 33R -> FPGA pin 80
part('Oscillator', 'ASE-xxxMHz', 'X1', '14.31818MHz', 'Oscillator:Oscillator_SMD_Abracon_ASE-4Pin_3.2x2.5mm', 300, 230, {'1': '+3V3', '2': 'GND', '3': 'CLK_OSC', '4': '+3V3'})
part('Device', 'R', 'R5', '33', FP_R, 320, 230, {'1': 'CLK_OSC', '2': 'CLK14M'})
part('Device', 'C', 'C11', '100n', FP_C, 285, 230, {'1': '+3V3', '2': 'GND'})
# LEDs
part('Device', 'R', 'R6', '1k', FP_R, 340, 200, {'1': '+3V3', '2': 'LED_PWR'})
part('Device', 'LED', 'D2', 'PWR green', FP_LED, 340, 218, {'2': 'LED_PWR', '1': 'GND'})
part('Device', 'R', 'R7', '1k', FP_R, 362, 200, {'1': '+3V3', '2': 'LED_SL'})
part('Device', 'LED', 'D3', 'MSX yellow', FP_LED, 362, 218, {'2': 'LED_SL', '1': 'F_SLTSL_N'})
part('Device', 'R', 'R8', '330', FP_R, 384, 200, {'1': 'F_LED', '2': 'LED_ACT'})
part('Device', 'LED', 'D4', 'R8032 red', FP_LED, 384, 218, {'2': 'LED_ACT', '1': 'GND'})
text('LEDs: D2 power, D3 MSX access (/SLTSL),', 330, 186)
text('D4 R8032 activity (FPGA pin 79).', 330, 190)
# power: MSX +5V -> Schottky -> Tang 5V pin (no back-feed into the MSX when the USB-C is plugged)
part('Diode', 'SB120', 'D1', 'SS14', 'Diode_SMD:D_SMA', 60, 230, {'2': '+5V', '1': 'VTANG5'})
part('Device', 'C', 'C1', '10u', FP_C10, 40, 240, {'1': '+5V', '2': 'GND'})
part('Device', 'C', 'C2', '10u', FP_C10, 80, 240, {'1': 'VTANG5', '2': 'GND'})
part('Device', 'C', 'C3', '10u', FP_C10, 90, 255, {'1': '+3V3', '2': 'GND'})
for k, (r, n) in enumerate([('C4', '+3V3'), ('C5', '+5V'), ('C6', '+3V3'), ('C7', '+5V'), ('C8', '+3V3'), ('C9', '+5V'), ('C10', '+3V3'), ('C12', '+5V')]):
    part('Device', 'C', r, '100n', FP_C, 25 + 15 * k, 278, {'1': n, '2': 'GND'})
text('Decoupling: 100n at VCCA and VCCB of each converter (C4-C10, C12), 10u bulk. D1: the MSX +5V feeds the module through a Schottky.', 20, 265)
for k, n in enumerate(['+5V', 'GND', 'VTANG5']):
    x, y = 30 + 20 * k, 205
    key = libsym('power', 'PWR_FLAG'); npwr[0] += 1
    inst(key, '#FLG%02d' % k, 'PWR_FLAG', '', x, y, ['1'])
    if n in POWER: pwr(n, x, y)
    else: label(n, x, y, 0)
text('R8032 cartridge board - REV12q (FPGA pins from tangnano20k_cart2.cst)', 20, 20, 3)

sch = ['(kicad_sch (version 20230121) (generator eeschema)', '(uuid %s)' % ROOT, '(paper "A3")',
       '(title_block (title "R8032 MSX cartridge board") (date "2026-12-08") (rev "1") (company "R8032 Fast 32-bit MPU"))',
       '(lib_symbols', *LIBS.values(), ')', *items,
       '(sheet_instances (path "/" (page "1")))', ')']
open(os.path.join(OUT, PRJ + '.kicad_sch'), 'w').write('\n'.join(sch) + '\n')
open(os.path.join(OUT, PRJ + '.kicad_pro'), 'w').write('{"meta": {"filename": "%s.kicad_pro", "version": 1}, "schematic": {}, "board": {}}\n' % PRJ)
open(os.path.join(OUT, 'sym-lib-table'), 'w').write('(sym_lib_table\n  (lib (name "R8032")(type "KiCad")(uri "${KIPRJMOD}/R8032.kicad_sym")(options "")(descr "R8032 board"))\n)\n')
open(os.path.join(OUT, 'fp-lib-table'), 'w').write('(fp_lib_table\n  (lib (name "R8032")(type "KiCad")(uri "${KIPRJMOD}/R8032.pretty")(options "")(descr "R8032 board"))\n)\n')
print('schematic: %d library symbols, %d items' % (len(LIBS), len(items)))
