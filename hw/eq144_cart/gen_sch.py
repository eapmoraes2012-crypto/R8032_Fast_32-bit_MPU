#!/usr/bin/env python3
"""Generate the KiCad 8 schematic of the R8032 MSX cartridge with GW2AR-LV18EQ144C8/I7.

Every pin is tied to its net by a local label at the pin end (no wires), so the netlist is exact by construction.
Outputs: r8032_eq144_cart.kicad_sch, r8032_eq144_cart.kicad_pro, netlist.csv.
"""
import json, uuid, os, collections

HERE = os.path.dirname(os.path.abspath(__file__))
G = 2.54
NS = uuid.UUID('6f1c2a52-8032-4e14-9a00-000000000000')
def U(*k): return str(uuid.uuid5(NS, '/'.join(map(str, k))))
ROOT = U('root')
PROJ = 'r8032_eq144_cart'

# ---------------------------------------------------------------- FPGA pin map
io = {int(k): v for k, v in json.load(open(os.path.join(HERE, 'eq144_io.json'))).items()}
fp_name = {}; fp_net = {}
for p, (name, fn) in io.items():
    fp_name[p] = name + ('/' + '/'.join(fn) if fn else '')
for p in (1, 36, 73, 108): fp_name[p] = 'VCC'; fp_net[p] = '+1V0'
for p, n in ((8, 'VCCPLLL0'), (81, 'VCCPLLR1'), (104, 'VCCPLLR0')): fp_name[p] = n; fp_net[p] = '+1V0_PLL'
for p in (5, 19, 31, 103): fp_name[p] = 'VCCX/VCCO2/6/7'; fp_net[p] = '+3V3'
for p, n in ((127, 'VCCO0'), (109, 'VCCO1'), (77, 'VCCO3'), (91, 'VCCO3'), (55, 'VCCO4'), (37, 'VCCO5')): fp_name[p] = n; fp_net[p] = '+3V3'
for p in (2, 17, 53, 74, 75, 89, 107): fp_name[p] = 'VSS'; fp_net[p] = 'GND'
fp_name[145] = 'EPAD/VSS'; fp_net[145] = 'GND'
fp_name[35] = 'IOL45B?(check UG115)'
sig = {13: 'TMS', 14: 'TCK', 16: 'TDI', 18: 'TDO', 20: 'RECONFIG_N', 21: 'DONE', 22: 'READY',
       93: 'F_CLK', 94: 'F_CS_N', 95: 'F_MOSI', 96: 'F_MISO', 144: 'MODE0', 142: 'MODE1', 143: 'MODE2',
       6: 'CLK14M', 11: 'CLK27', 124: 'LED0', 125: 'LED1', 126: 'LED2', 128: 'LED3',
       129: 'KEY1', 130: 'KEY2', 118: 'UART_TX', 119: 'UART_RX',
       # HDMI on the four upper right-side IOR pairs (A = P), top to bottom = connector left to right: D2, D1, D0, CLK.
       # They fan out to the right and up into the receptacle; DDC and HPD on the top row.
       106: 'TMDS_D2_P', 105: 'TMDS_D2_N', 102: 'TMDS_D1_P', 101: 'TMDS_D1_N', 100: 'TMDS_D0_P', 99: 'TMDS_D0_N', 98: 'TMDS_CLK_P', 97: 'TMDS_CLK_N',
       120: 'HDMI_SCL', 121: 'HDMI_SDA', 122: 'HDMI_HPD',
       # microSD (SPI or 4-bit) on the top-left IOT pins, in the order of its contacts; I2S DAC on the right side
       133: 'SD_DAT2', 134: 'SD_DAT3', 135: 'SD_CMD', 136: 'SD_CLK', 137: 'SD_DAT0', 138: 'SD_DAT1', 139: 'SD_CD',
       76: 'I2S_BCK', 78: 'I2S_LRCK', 79: 'I2S_DIN', 80: 'DAC_XSMT'}
# MSX bus pins in the physical order of the slot fingers (left to right seen from the front), so the buffers route straight:
# bank 6 (left side, toward the bottom corner): CLOCK, D7..D0; bank 5 (bottom row): A in finger order; bank 4: control in finger order
BANK6 = [(25, 'F_CLOCK'), (26, 'F_D7'), (27, 'F_D6'), (28, 'F_D5'), (29, 'F_D4'), (30, 'F_D3'), (32, 'F_D2'), (33, 'F_D1'), (34, 'F_D0'), (24, 'DATA_DIR')]
AORD = ['A5', 'A4', 'A3', 'A2', 'A1', 'A0', 'A14', 'A13', 'A12', 'A8', 'A7', 'A6', 'A11', 'A10', 'A9', 'A15']
BANK5 = list(zip((38, 39, 40, 41, 42, 43, 44, 45, 46, 47, 48, 49, 50, 51, 52, 54), ['F_' + x for x in AORD]))
CORD = ['F_RESET_N', 'F_WR_N', 'F_RD_N', 'F_IORQ_N', 'F_MREQ_N', 'F_M1_N', 'BUSDIR_G', 'WAIT_G', 'INT_G', 'F_RFSH_N', 'F_CS12_N', 'F_SLTSL_N', 'F_CS1_N', 'F_CS2_N']
BANK4 = list(zip(range(56, 70), CORD))
for p, n in BANK6 + BANK5 + BANK4: sig[p] = n
fp_net.update(sig)

# ---------------------------------------------------------------- parts
parts = []   # dict(ref, value, fp, lib, pins=[(num, name, net, side)], at)
def part(ref, value, fp, lib, pins, dnp=False):
    parts.append(dict(ref=ref, value=value, fp=fp, lib=lib, pins=pins, dnp=dnp))

def two(ref, value, fp, kind, a, b, dnp=False):
    part(ref, value, fp, kind, [('1', '~', a, 'L'), ('2', '~', b, 'R')], dnp)
def R(ref, v, a, b, fp='Resistor_SMD:R_0402_1005Metric', dnp=False): two(ref, v, fp, 'R', a, b, dnp)
def C(ref, v, a, b='GND'):
    fp = 'Capacitor_SMD:C_0402_1005Metric' if v in ('100n', '18p') else 'Capacitor_SMD:C_0805_2012Metric'
    two(ref, v, fp, 'C', a, b)

# U1 FPGA: left = power/config/clock/misc, right = MSX bus side
left, right = [], []
for p in range(1, 146):
    net = fp_net.get(p)
    entry = (str(p), fp_name[p], net)
    (right if net and net.startswith('F_') or net in ('DATA_DIR', 'WAIT_G', 'INT_G', 'BUSDIR_G') else left).append(entry)
order = lambda e: (0 if e[2] in ('+1V0', '+1V0_PLL', '+3V3', 'GND') else 1 if e[2] else 2, e[2] or '', int(e[0]))
left.sort(key=order)
import re
nat = lambda t: [int(x) if x.isdigit() else x for x in re.split(r'(\d+)', t)]
right.sort(key=lambda e: (nat(e[2] or 'zz'), int(e[0])))
# move unused I/O to the right column to balance the two sides
while len(left) > len(right) + 1 and left[-1][2] is None: right.append(left.pop())
part('U1', 'GW2AR-LV18EQ144C8/I7', 'Package_QFP:EQFP-144-1EP_20x20mm_P0.5mm_EP5x5mm_ThermalVias', 'GW2AR18_EQ144',
     [(n, nm, net, 'L') for n, nm, net in left] + [(n, nm, net, 'R') for n, nm, net in right])

# Power
part('U2', 'TLV62569DBV 3V3', 'Package_TO_SOT_SMD:SOT-23-5', 'TLV62569',
     [('4', 'VIN', '+5V_IN', 'L'), ('1', 'EN', '+5V_IN', 'L'), ('2', 'GND', 'GND', 'L'), ('3', 'SW', 'SW_3V3', 'R'), ('5', 'FB', 'FB_3V3', 'R')])
part('U3', 'TLV62569DBV 1V0', 'Package_TO_SOT_SMD:SOT-23-5', 'TLV62569',
     [('4', 'VIN', '+5V_IN', 'L'), ('1', 'EN', '+5V_IN', 'L'), ('2', 'GND', 'GND', 'L'), ('3', 'SW', 'SW_1V0', 'R'), ('5', 'FB', 'FB_1V0', 'R')])
two('L1', '2.2u', 'Inductor_SMD:L_Taiyo-Yuden_NR-40xx', 'L', 'SW_3V3', '+3V3')
two('L2', '2.2u', 'Inductor_SMD:L_Taiyo-Yuden_NR-40xx', 'L', 'SW_1V0', '+1V0')
R('R1', '100k', '+3V3', 'FB_3V3'); R('R2', '22k', 'FB_3V3', 'GND')
R('R3', '100k', '+1V0', 'FB_1V0'); R('R4', '150k', 'FB_1V0', 'GND')
two('F1', '750mA', 'Fuse:Fuse_1206_3216Metric', 'F', '+5V_MSX', '+5V_MSXF')
two('D1', 'SS34', 'Diode_SMD:D_SMA', 'D', '+5V_IN', '+5V_MSXF')   # pin1 = K, pin2 = A
two('D2', 'SS34', 'Diode_SMD:D_SMA', 'D', '+5V_IN', 'VBUS')
two('FB1', '600R@100MHz', 'Inductor_SMD:L_0603_1608Metric', 'FB', '+1V0', '+1V0_PLL')
two('FB2', '600R@100MHz', 'Inductor_SMD:L_0603_1608Metric', 'FB', '+3V3', '+3V3_FT')
cn = [0]
def cap(v, net):
    cn[0] += 1; C(f'C{cn[0]}', v, net)
for v in ('10u', '10u', '100n'): cap(v, '+5V_IN')
for v in ('22u', '22u'): cap(v, '+3V3')
for v in ('22u', '22u'): cap(v, '+1V0')
for _ in range(4): cap('100n', '+1V0')            # FPGA VCC pins 1 36 73 108
cap('10u', '+1V0')
for _ in range(3): cap('100n', '+1V0_PLL')        # pins 8 81 104
cap('10u', '+1V0_PLL')
for _ in range(10): cap('100n', '+3V3')           # FPGA VCCX/VCCO pins
cap('10u', '+3V3')
for _ in range(4): cap('100n', '+3V3')            # FT2232H VCCIO
cap('4.7u', '+3V3_FT'); cap('100n', '+3V3_FT')
cap('4.7u', '+1V8_FT'); cap('100n', '+1V8_FT')
for _ in range(6): cap('100n', '+3V3')            # 74LVC245 x5, flash
two('LED5', 'PWR green', 'LED_SMD:LED_0603_1608Metric', 'LED', 'GND', 'LED_PWR_A')   # 1 = K, 2 = A
R('R5', '2.2k', '+3V3', 'LED_PWR_A')

# Configuration
R('R6', '10k', '+3V3', 'RECONFIG_N'); R('R7', '10k', '+3V3', 'READY'); R('R8', '10k', '+3V3', 'DONE')
for i, m in enumerate(('MODE0', 'MODE1', 'MODE2')):
    R(f'R{9 + i}', '10k', m, 'GND')
    two(f'JP{1 + i}', 'SolderJumper', 'Jumper:SolderJumper-2_P1.3mm_Open_RoundedPad1.0x1.5mm', 'JP', m, '+3V3')
part('Q4', '2N7002', 'Package_TO_SOT_SMD:SOT-23', 'NMOS', [('1', 'G', 'DONE', 'L'), ('2', 'S', 'GND', 'L'), ('3', 'D', 'LED_DONE_K', 'R')])
two('LED6', 'DONE green', 'LED_SMD:LED_0603_1608Metric', 'LED', 'LED_DONE_K', 'LED_DONE_A')
R('R12', '1k', '+3V3', 'LED_DONE_A')
part('U6', 'W25Q64JVSSIQ', 'Package_SO:SOIC-8_5.23x5.23mm_P1.27mm', 'W25Q',
     [('1', '/CS', 'F_CS_N', 'L'), ('6', 'CLK', 'F_CLK', 'L'), ('5', 'DI', 'F_MOSI', 'L'), ('2', 'DO', 'F_MISO', 'L'),
      ('3', '/WP', 'F_WP_N', 'R'), ('7', '/HOLD', 'F_HOLD_N', 'R'), ('8', 'VCC', '+3V3', 'R'), ('4', 'GND', 'GND', 'R')])
R('R13', '10k', '+3V3', 'F_CS_N'); R('R14', '10k', '+3V3', 'F_WP_N'); R('R15', '10k', '+3V3', 'F_HOLD_N')

# Clocks
part('Y1', '14.31818MHz', 'Oscillator:Oscillator_SMD_Abracon_ASE-4Pin_3.2x2.5mm', 'OSC',
     [('1', 'EN', '+3V3', 'L'), ('2', 'GND', 'GND', 'L'), ('3', 'OUT', 'Y1_OUT', 'R'), ('4', 'VDD', '+3V3', 'R')])
R('R16', '33', 'Y1_OUT', 'CLK14M')
part('Y2', '27MHz DNP', 'Oscillator:Oscillator_SMD_Abracon_ASE-4Pin_3.2x2.5mm', 'OSC',
     [('1', 'EN', '+3V3', 'L'), ('2', 'GND', 'GND', 'L'), ('3', 'OUT', 'Y2_OUT', 'R'), ('4', 'VDD', '+3V3', 'R')], dnp=True)
R('R17', '33', 'Y2_OUT', 'CLK27', dnp=True)
cap('100n', '+3V3'); cap('100n', '+3V3')

# LEDs and keys
for i in range(4):
    R(f'R{18 + i}', '1k', f'LED{i}', f'LED{i}_A')
    two(f'LED{1 + i}', 'LED', 'LED_SMD:LED_0603_1608Metric', 'LED', 'GND', f'LED{i}_A')
for i in (1, 2):
    two(f'SW{i}', f'KEY{i}', 'Button_Switch_SMD:SW_SPST_TL3342', 'SW', '+3V3', f'KEY{i}')
    R(f'R{21 + i}', '10k', f'KEY{i}', 'GND')
    cap('100n', f'KEY{i}')

# USB / FT2232H
part('J2', 'USB-C 2.0', 'Connector_USB:USB_C_Receptacle_GCT_USB4105-xx-A_16P_TopMnt_Horizontal', 'USBC',
     [('A4', 'VBUS', 'VBUS', 'L'), ('B4', 'VBUS', 'VBUS', 'L'), ('A9', 'VBUS', 'VBUS', 'L'), ('B9', 'VBUS', 'VBUS', 'L'),
      ('A1', 'GND', 'GND', 'L'), ('B1', 'GND', 'GND', 'L'), ('A12', 'GND', 'GND', 'L'), ('B12', 'GND', 'GND', 'L'), ('S1', 'SHIELD', 'GND', 'L'),
      ('A6', 'D+', 'USB_DP', 'R'), ('B6', 'D+', 'USB_DP', 'R'), ('A7', 'D-', 'USB_DM', 'R'), ('B7', 'D-', 'USB_DM', 'R'),
      ('A5', 'CC1', 'CC1', 'R'), ('B5', 'CC2', 'CC2', 'R'), ('A8', 'SBU1', None, 'R'), ('B8', 'SBU2', None, 'R')])
R('R41', '5.1k', 'CC1', 'GND'); R('R42', '5.1k', 'CC2', 'GND')
part('U7', 'USBLC6-2SC6', 'Package_TO_SOT_SMD:SOT-23-6', 'USBLC6',
     [('1', 'IO1', 'USB_DP', 'L'), ('6', 'IO1', 'USB_DP', 'R'), ('3', 'IO2', 'USB_DM', 'L'), ('4', 'IO2', 'USB_DM', 'R'),
      ('5', 'VBUS', 'VBUS', 'R'), ('2', 'GND', 'GND', 'L')])
ft = [('16', 'ADBUS0/TCK', 'FT_TCK'), ('17', 'ADBUS1/TDI', 'FT_TDI'), ('18', 'ADBUS2/TDO', 'TDO'), ('19', 'ADBUS3/TMS', 'FT_TMS'),
      ('38', 'BDBUS0/TXD', 'UART_RX'), ('39', 'BDBUS1/RXD', 'UART_TX'),
      ('7', 'DM', 'USB_DM'), ('8', 'DP', 'USB_DP'), ('14', 'RESET#', 'FT_RST_N'), ('6', 'REF', 'FT_REF'),
      ('2', 'OSCI', 'XTAL_I'), ('3', 'OSCO', 'XTAL_O'), ('63', 'EECS', 'EE_CS'), ('62', 'EECLK', 'EE_CLK'), ('61', 'EEDATA', 'EE_DATA'),
      ('13', 'TEST', 'GND'), ('36', 'SUSPEND#', None), ('60', 'PWREN#', None)]
for n in (20, 31, 42, 56): ft.append((str(n), 'VCCIO', '+3V3'))
ft += [('50', 'VREGIN', '+3V3'), ('49', 'VREGOUT', '+1V8_FT'), ('4', 'VPHY', '+3V3_FT'), ('9', 'VPLL', '+3V3_FT')]
for n in (12, 37, 64): ft.append((str(n), 'VCORE', '+1V8_FT'))
for n in (1, 5, 11, 15, 25, 35, 47, 51): ft.append((str(n), 'GND', 'GND'))
ft.append(('10', 'AGND', 'GND'))
for n, nm in ((21, 'ADBUS4'), (22, 'ADBUS5'), (23, 'ADBUS6'), (24, 'ADBUS7'), (26, 'ACBUS0'), (27, 'ACBUS1'), (28, 'ACBUS2'), (29, 'ACBUS3'),
              (30, 'ACBUS4'), (32, 'ACBUS5'), (33, 'ACBUS6'), (34, 'ACBUS7'), (40, 'BDBUS2'), (41, 'BDBUS3'), (43, 'BDBUS4'), (44, 'BDBUS5'),
              (45, 'BDBUS6'), (46, 'BDBUS7'), (48, 'BCBUS0'), (52, 'BCBUS1'), (53, 'BCBUS2'), (54, 'BCBUS3'), (55, 'BCBUS4'), (57, 'BCBUS5'),
              (58, 'BCBUS6'), (59, 'BCBUS7')):
    ft.append((str(n), nm, None))
assert sorted(int(n) for n, _, _ in ft) == list(range(1, 65)), 'FT2232H pins'
ftl = [e for e in ft if e[2] in ('+3V3', '+1V8_FT', '+3V3_FT', 'GND') or e[2] in ('FT_RST_N', 'FT_REF', 'XTAL_I', 'XTAL_O', 'USB_DM', 'USB_DP')]
ftr = [e for e in ft if e not in ftl]
part('U4', 'FT2232HL', 'Package_QFP:LQFP-64_10x10mm_P0.5mm', 'FT2232HL',
     [(n, nm, net, 'L') for n, nm, net in sorted(ftl, key=lambda e: (e[2], int(e[0])))] +
     [(n, nm, net, 'R') for n, nm, net in sorted(ftr, key=lambda e: (e[2] is None, int(e[0])))])
R('R25', '4.7k', 'VBUS', 'FT_RST_N'); R('R26', '10k', 'FT_RST_N', 'GND'); R('R27', '12k 1%', 'FT_REF', 'GND')
part('Y3', '12MHz', 'Crystal:Crystal_SMD_3225-4Pin_3.2x2.5mm', 'XTAL4',
     [('1', 'X1', 'XTAL_I', 'L'), ('2', 'GND', 'GND', 'L'), ('3', 'X2', 'XTAL_O', 'R'), ('4', 'GND', 'GND', 'R')])
C('C90', '18p', 'XTAL_I'); C('C91', '18p', 'XTAL_O')
part('U5', '93LC56B', 'Package_SO:SOIC-8_3.9x4.9mm_P1.27mm', 'EE93',
     [('1', 'CS', 'EE_CS', 'L'), ('2', 'CLK', 'EE_CLK', 'L'), ('3', 'DI', 'EE_DATA', 'L'), ('4', 'DO', 'EE_DO', 'L'),
      ('8', 'VCC', '+3V3', 'R'), ('5', 'VSS', 'GND', 'R'), ('6', 'NC', None, 'R'), ('7', 'NC', None, 'R')])
R('R28', '2.2k', 'EE_DO', 'EE_DATA'); R('R29', '10k', '+3V3', 'EE_CS'); R('R30', '10k', '+3V3', 'EE_CLK'); R('R31', '10k', '+3V3', 'EE_DATA')
cap('100n', '+3V3')
# JTAG series / bias resistors (Gowin: TCK pull-down)
R('R32', '33', 'FT_TCK', 'TCK'); R('R33', '33', 'FT_TDI', 'TDI'); R('R34', '33', 'FT_TMS', 'TMS')
R('R35', '4.7k', 'TCK', 'GND'); R('R36', '4.7k', '+3V3', 'TMS')
# MSX slot
slot = {1: '/CS1', 2: '/CS2', 3: '/CS12', 4: '/SLTSL', 5: 'RSV', 6: '/RFSH', 7: '/WAIT', 8: '/INT', 9: '/M1', 10: '/BUSDIR',
        11: '/IORQ', 12: '/MERQ', 13: '/WR', 14: '/RD', 15: '/RESET', 16: 'RSV', 17: 'A9', 18: 'A15', 19: 'A11', 20: 'A10',
        21: 'A7', 22: 'A6', 23: 'A12', 24: 'A8', 25: 'A14', 26: 'A13', 27: 'A1', 28: 'A0', 29: 'A3', 30: 'A2', 31: 'A5', 32: 'A4',
        33: 'D1', 34: 'D0', 35: 'D3', 36: 'D2', 37: 'D5', 38: 'D4', 39: 'D7', 40: 'D6', 41: 'GND', 42: 'CLOCK', 43: 'GND',
        44: 'SW1', 45: '+5V', 46: 'SW2', 47: '+5V', 48: '+12V', 49: 'SOUNDIN', 50: '-12V'}
def msxnet(nm):
    if nm in ('GND',): return 'GND'
    if nm == '+5V': return '+5V_MSX'
    if nm in ('SW1', 'SW2'): return 'SW_DET'   # pins 44/46 tied: insertion detect, as on the Tang board
    if nm in ('RSV', '+12V', '-12V', 'SOUNDIN'): return None
    return 'MSX_' + nm.replace('/', '').replace('MERQ', 'MREQ') + ('_N' if nm.startswith('/') else '')
part('J1', 'MSX slot edge 50', 'R8032:MSX_Cartridge_Edge_2x25_P2.54', 'MSXEDGE',
     [(str(p), nm, msxnet(nm), 'L' if p % 2 else 'R') for p, nm in slot.items()])

def lvc245(ref, pairs, dirnet, oenet='GND'):
    """pairs: 8 tuples (fpga_net_on_A, slot_net_on_B) left to right on the board; A side = FPGA, B side = slot."""
    pins = [('1', 'DIR', dirnet, 'L'), ('19', '/OE', oenet, 'L'), ('20', 'VCC', '+3V3', 'L'), ('10', 'GND', 'GND', 'L')]
    for i, (a, b) in enumerate(pairs):
        # pairs come in finger order, left to right; on the board (rotation 270, B side down) A8 is the leftmost pin
        pins.append((str(9 - i), f'A{8 - i}', a, 'L'))
        pins.append((str(11 + i), f'B{8 - i}', b, 'R'))
    part(ref, '74LVC245APW', 'Package_SO:TSSOP-20_4.4x6.5mm_P0.65mm', 'LVC245', pins)
def ab(names): return [('F_' + n.replace('/', '') , 'MSX_' + n.replace('/', '')) for n in names]
lvc245('U14', [(f'F_D{i}', f'MSX_D{i}') for i in range(7, -1, -1)], 'DATA_DIR')
lvc245('U10', [(f'F_{a}', f'MSX_{a}') for a in AORD[:8]], 'GND')
lvc245('U11', [(f'F_{a}', f'MSX_{a}') for a in AORD[8:]], 'GND')
lvc245('U12', [('F_RESET_N', 'MSX_RESET_N'), ('F_WR_N', 'MSX_WR_N'), ('F_RD_N', 'MSX_RD_N'), ('F_IORQ_N', 'MSX_IORQ_N'),
               ('F_MREQ_N', 'MSX_MREQ_N'), ('F_M1_N', 'MSX_M1_N'), ('F_RFSH_N', 'MSX_RFSH_N'), (None, 'GND')], 'GND')
lvc245('U13', [('F_CS12_N', 'MSX_CS12_N'), ('F_SLTSL_N', 'MSX_SLTSL_N'), ('F_CS1_N', 'MSX_CS1_N'), ('F_CS2_N', 'MSX_CS2_N'),
               (None, 'GND'), (None, 'GND'), (None, 'GND'), (None, 'GND')], 'GND')
part('U16', '74LVC1G34DBV', 'Package_TO_SOT_SMD:SOT-23-5', 'LVC1G34',
     [('2', 'A', 'MSX_CLOCK', 'L'), ('3', 'GND', 'GND', 'L'), ('1', 'NC', None, 'L'), ('4', 'Y', 'F_CLOCK', 'R'), ('5', 'VCC', '+3V3', 'R')])
cap('100n', '+3V3')
R('R37', '4.7k', 'DATA_DIR', 'GND')
for i, (g, d) in enumerate((('WAIT_G', 'MSX_WAIT_N'), ('INT_G', 'MSX_INT_N'), ('BUSDIR_G', 'MSX_BUSDIR_N'))):
    part(f'Q{1 + i}', '2N7002', 'Package_TO_SOT_SMD:SOT-23', 'NMOS', [('1', 'G', g, 'L'), ('2', 'S', 'GND', 'L'), ('3', 'D', d, 'R')])
    R(f'R{38 + i}', '10k', g, 'GND')


# HDMI (video only when another bitstream, e.g. the V9968, drives it: no logic used by the R8032 build)
part('J5', 'HDMI A', 'Connector_HDMI:HDMI_A_Molex_208658-1001_Horizontal', 'HDMI',
     [('1', 'D2+', 'TMDS_D2_P', 'L'), ('2', 'D2S', 'GND', 'L'), ('3', 'D2-', 'TMDS_D2_N', 'L'), ('4', 'D1+', 'TMDS_D1_P', 'L'), ('5', 'D1S', 'GND', 'L'),
      ('6', 'D1-', 'TMDS_D1_N', 'L'), ('7', 'D0+', 'TMDS_D0_P', 'L'), ('8', 'D0S', 'GND', 'L'), ('9', 'D0-', 'TMDS_D0_N', 'L'), ('10', 'CK+', 'TMDS_CLK_P', 'L'),
      ('11', 'CKS', 'GND', 'R'), ('12', 'CK-', 'TMDS_CLK_N', 'R'), ('13', 'CEC', None, 'R'), ('14', 'UTIL', None, 'R'), ('15', 'SCL', 'HDMI_SCL5', 'R'),
      ('16', 'SDA', 'HDMI_SDA5', 'R'), ('17', 'GND', 'GND', 'R'), ('18', '+5V', 'HDMI_5V', 'R'), ('19', 'HPD', 'HDMI_HPD5', 'R'), ('SH', 'SHIELD', 'GND', 'R')])
# no ESD array on the TMDS lines (as on the Tang Nano 20K): it doubled the routing in the tightest spot of the board
two('F2', '200mA', 'Fuse:Fuse_0805_2012Metric', 'F', '+5V_IN', 'HDMI_5V')
cap('100n', 'HDMI_5V')
for q, lo, hi in (('Q5', 'HDMI_SCL', 'HDMI_SCL5'), ('Q6', 'HDMI_SDA', 'HDMI_SDA5')):     # DDC 3.3 V <-> 5 V (BSS138-style)
    part(q, '2N7002', 'Package_TO_SOT_SMD:SOT-23', 'NMOS', [('1', 'G', '+3V3', 'L'), ('2', 'S', lo, 'L'), ('3', 'D', hi, 'R')])
R('R43', '1.8k', 'HDMI_SCL5', 'HDMI_5V'); R('R44', '1.8k', 'HDMI_SDA5', 'HDMI_5V')
R('R45', '4.7k', '+3V3', 'HDMI_SCL'); R('R46', '4.7k', '+3V3', 'HDMI_SDA')
R('R47', '10k', 'HDMI_HPD5', 'HDMI_HPD'); R('R48', '20k', 'HDMI_HPD', 'GND')

# microSD
part('J6', 'microSD', 'Connector_Card:microSD_HC_Molex_104031-0811', 'MICROSD',
     [('1', 'DAT2', 'SD_DAT2', 'L'), ('2', 'DAT3/CS', 'SD_DAT3', 'L'), ('3', 'CMD/DI', 'SD_CMD', 'L'), ('4', 'VDD', '+3V3', 'L'), ('5', 'CLK', 'SD_CLK', 'L'),
      ('6', 'VSS', 'GND', 'R'), ('7', 'DAT0/DO', 'SD_DAT0', 'R'), ('8', 'DAT1', 'SD_DAT1', 'R'), ('9', 'CD', 'SD_CD', 'R'), ('10', 'CD_COM', 'GND', 'R'),
      ('11', 'SHIELD', 'GND', 'R')])
for i, n in enumerate(('SD_DAT0', 'SD_DAT1', 'SD_DAT2', 'SD_DAT3', 'SD_CMD', 'SD_CD')): R(f'R{49 + i}', '10k', '+3V3', n)
cap('10u', '+3V3'); cap('100n', '+3V3')

# stereo line out: PCM5102A (I2S, internal PLL: SCK = GND) and a 3.5 mm TRS jack
part('U17', 'PCM5102APW', 'Package_SO:TSSOP-20_4.4x6.5mm_P0.65mm', 'PCM5102',
     [('1', 'CPVDD', '+3V3', 'L'), ('2', 'CAPP', 'DAC_CAPP', 'L'), ('3', 'CPGND', 'GND', 'L'), ('4', 'CAPM', 'DAC_CAPM', 'L'), ('5', 'VNEG', 'DAC_VNEG', 'L'),
      ('6', 'OUTL', 'DAC_L', 'L'), ('7', 'OUTR', 'DAC_R', 'L'), ('8', 'AVDD', '+3V3', 'L'), ('9', 'AGND', 'GND', 'L'), ('10', 'DEMP', 'GND', 'L'),
      ('11', 'FLT', 'GND', 'R'), ('12', 'SCK', 'GND', 'R'), ('13', 'BCK', 'I2S_BCK', 'R'), ('14', 'DIN', 'I2S_DIN', 'R'), ('15', 'LRCK', 'I2S_LRCK', 'R'),
      ('16', 'FMT', 'GND', 'R'), ('17', 'XSMT', 'DAC_XSMT', 'R'), ('18', 'LDOO', 'DAC_LDOO', 'R'), ('19', 'DGND', 'GND', 'R'), ('20', 'DVDD', '+3V3', 'R')])
two('C92', '2.2u', 'Capacitor_SMD:C_0603_1608Metric', 'C', 'DAC_CAPP', 'DAC_CAPM')
two('C93', '2.2u', 'Capacitor_SMD:C_0603_1608Metric', 'C', 'DAC_VNEG', 'GND')
two('C94', '2.2u', 'Capacitor_SMD:C_0603_1608Metric', 'C', 'DAC_LDOO', 'GND')
for _ in range(3): cap('100n', '+3V3')
cap('10u', '+3V3')
R('R55', '10k', 'DAC_XSMT', 'GND')                   # muted until a bitstream drives XSMT high
R('R56', '470', 'DAC_L', 'AUD_L'); R('R57', '470', 'DAC_R', 'AUD_R')
two('C95', '2.2n', 'Capacitor_SMD:C_0402_1005Metric', 'C', 'AUD_L', 'GND'); two('C96', '2.2n', 'Capacitor_SMD:C_0402_1005Metric', 'C', 'AUD_R', 'GND')
part('J7', 'Audio 3.5mm', 'Connector_Audio:Jack_3.5mm_CUI_SJ-3523-SMT_Horizontal', 'JACK',
     [('T', 'T', 'AUD_L', 'L'), ('R', 'R', 'AUD_R', 'L'), ('S', 'S', 'GND', 'R')])

# ---------------------------------------------------------------- symbols
def q(s): return '"' + s.replace('\\', '\\\\').replace('"', '\\"') + '"'
FONT = '(effects (font (size 1.27 1.27)))'
HIDE = '(effects (font (size 1.27 1.27)) hide)'

def geom(p):
    """Return lib symbol geometry: width, pin positions {num_index: (x, y, angle)} in lib coords (y up)."""
    kind = p['lib']
    if kind in ('R', 'C', 'L', 'FB', 'F', 'D', 'LED', 'JP', 'SW'):
        return dict(two=True, w=5.08, h=2.54, pins=[(-5.08, 0, 0), (5.08, 0, 180)])
    L = [x for x in p['pins'] if x[3] == 'L']; Rr = [x for x in p['pins'] if x[3] == 'R']
    n = max(len(L), len(Rr))
    longest = max([len(x[1]) for x in p['pins']] + [4])
    w = max(15.24, round((longest * 2 * 1.27 * 0.75 + 6) / G) * G)
    h = (n + 1) * G
    pos = []
    li = ri = 0
    for x in p['pins']:
        if x[3] == 'L':
            pos.append((-w / 2 - G * 2, h / 2 - G * (li + 1), 0)); li += 1
        else:
            pos.append((w / 2 + G * 2, h / 2 - G * (ri + 1), 180)); ri += 1
    return dict(two=False, w=w, h=h, pins=pos)

libs = {}
def libsym(p):
    g = geom(p)
    key = p['lib'] + ('' if g['two'] else '_' + p['ref'])   # ICs: one lib symbol per part (pin lists differ)
    name = 'R8032:' + key
    if key in libs: return name, g
    s = [f'(symbol {q(name)} (pin_names (offset 1.016){" hide" if g["two"] else ""}) (in_bom yes) (on_board yes)']
    pref = {'R': 'R', 'C': 'C', 'L': 'L', 'FB': 'FB', 'F': 'F', 'D': 'D', 'LED': 'LED', 'JP': 'JP', 'SW': 'SW'}.get(p['lib'], 'U')
    s.append(f'(property "Reference" {q(pref)} (at 0 {g["h"] / 2 + 1.27:.2f} 0) {FONT})')
    s.append(f'(property "Value" {q(p["lib"])} (at 0 {-g["h"] / 2 - 1.27:.2f} 0) {FONT})')
    s.append(f'(property "Footprint" "" (at 0 0 0) {HIDE})')
    s.append(f'(property "Datasheet" "" (at 0 0 0) {HIDE})')
    s.append(f'(symbol {q(key + "_0_1")}')
    if g['two']:
        if p['lib'] in ('D', 'LED'):   # triangle pointing to pin 1 (cathode)
            s.append('(polyline (pts (xy 1.27 1.27) (xy 1.27 -1.27) (xy -1.27 0) (xy 1.27 1.27)) (stroke (width 0.254) (type default)) (fill (type none)))')
            s.append('(polyline (pts (xy -1.27 1.27) (xy -1.27 -1.27)) (stroke (width 0.254) (type default)) (fill (type none)))')
        else:
            s.append('(rectangle (start -2.54 1.016) (end 2.54 -1.016) (stroke (width 0.254) (type default)) (fill (type none)))')
    else:
        s.append(f'(rectangle (start {-g["w"] / 2:.2f} {g["h"] / 2:.2f}) (end {g["w"] / 2:.2f} {-g["h"] / 2:.2f}) (stroke (width 0.254) (type default)) (fill (type background)))')
    s.append(')')
    s.append(f'(symbol {q(key + "_1_1")}')
    for (num, nm, net, side), (x, y, a) in zip(p['pins'], g['pins']):
        ln = 2.54 if g['two'] else 5.08
        if g['two']: x = -5.08 if a == 0 else 5.08
        s.append(f'(pin passive line (at {x:.2f} {y:.2f} {a}) (length {ln}) (name {q(nm)} {FONT}) (number {q(num)} {FONT}))')
    s.append(')')
    s.append('(embedded_fonts no))' if False else ')')
    libs[key] = '\n'.join(s)
    return name, g

# ---------------------------------------------------------------- placement
# columns of ICs, then a grid of passives
order_ic = ['J1', 'U10', 'U11', 'U12', 'U13', 'U14', 'Q1', 'Q2', 'Q3', 'U1', 'U6', 'Y1', 'Y2', 'Q4', 'U4', 'U5', 'Y3', 'J2', 'U7', 'J3', 'J4', 'U2', 'U3']
byref = {p['ref']: p for p in parts}
placed = {}
cols = [['J1'], ['U10', 'U11', 'U12', 'U13', 'U14', 'U16'], ['Q1', 'Q2', 'Q3', 'Q4', 'Y1', 'Y2', 'Y3', 'U2', 'U3', 'U7'], ['U1'], ['U6', 'U5', 'J2', 'J6', 'J7'], ['U4', 'J5', 'U17']]
x = 40.64
for col in cols:
    y = 30.48; wmax = 0
    for r in col:
        p = byref[r]; g = geom(p)
        y0 = y + g['h'] / 2 + 5.08
        placed[r] = (x + g['w'] / 2 + 30.48, round(y0 / G) * G)
        y = y0 + g['h'] / 2 + 7.62
        wmax = max(wmax, g['w'])
    x += wmax + 2 * 30.48 + 10.16
    x = round(x / G) * G
ic_right = x
small = [p for p in parts if p['ref'] not in placed]
small.sort(key=lambda p: (p['lib'], int(''.join(c for c in p['ref'] if c.isdigit()) or 0)))
per_col = 40
for i, p in enumerate(small):
    cx = ic_right + 30.48 + (i // per_col) * 71.12
    cy = 30.48 + (i % per_col) * 10.16
    placed[p['ref']] = (round(cx / G) * G, round(cy / G) * G)
W = max(v[0] for v in placed.values()) + 60
H = max(placed[r][1] + geom(byref[r])['h'] / 2 for r in placed) + 30
paper = 'A0' if W > 841 or H > 594 else 'A1'

# ---------------------------------------------------------------- write
out = ['(kicad_sch (version 20230121) (generator eeschema)',
       f'(uuid {q(ROOT)})', f'(paper {q(paper)})',
       '(title_block (title "R8032 MSX cartridge - GW2AR-LV18EQ144C8/I7") (date "2026-12-18") (rev "A") (company "R8032")'
       ' (comment 1 "Nets by local labels at pin ends; pinout from GW2A-18 eLQFP144 data, check against Gowin UG115 before fab")'
       ' (comment 2 "FT2232H ch A = JTAG, ch B = UART; all FPGA banks at 3.3 V"))']
syms = []; labels = []; ncs = []
netmap = collections.defaultdict(list)
for p in parts:
    name, g = libsym(p)
    X, Y = placed[p['ref']]
    su = U('sym', p['ref'])
    t = [f'(symbol (lib_id {q(name)}) (at {X:.2f} {Y:.2f} 0) (unit 1) (in_bom yes) (on_board yes) (dnp {"yes" if p["dnp"] else "no"})',
         f'(uuid {q(su)})',
         f'(property "Reference" {q(p["ref"])} (at {X:.2f} {Y - g["h"] / 2 - 2.54:.2f} 0) {FONT})',
         f'(property "Value" {q(p["value"])} (at {X:.2f} {Y + g["h"] / 2 + 2.54:.2f} 0) {FONT})',
         f'(property "Footprint" {q(p["fp"])} (at {X:.2f} {Y:.2f} 0) {HIDE})',
         f'(property "Datasheet" "" (at {X:.2f} {Y:.2f} 0) {HIDE})']
    for (num, nm, net, side), (px, py, a) in zip(p['pins'], g['pins']):
        if g['two']: px = -5.08 if a == 0 else 5.08
        t.append(f'(pin {q(num)} (uuid {q(U("pin", p["ref"], num))}))')
        ex, ey = X + px, Y - py
        if net:
            ang = 180 if a == 0 else 0
            just = 'right' if ang == 180 else 'left'
            labels.append(f'(label {q(net)} (at {ex:.2f} {ey:.2f} {ang}) (fields_autoplaced) (effects (font (size 1.27 1.27)) (justify {just} bottom)) (uuid {q(U("lbl", p["ref"], num))}))')
            netmap[net].append(f'{p["ref"]}.{num}')
        else:
            ncs.append(f'(no_connect (at {ex:.2f} {ey:.2f}) (uuid {q(U("nc", p["ref"], num))}))')
    t.append(f'(instances (project {q(PROJ)} (path {q("/" + ROOT)} (reference {q(p["ref"])}) (unit 1))))')
    t.append(')')
    syms.append('\n'.join(t))
out.append('(lib_symbols\n' + '\n'.join(libs.values()) + '\n)')
out += labels + ncs + syms
out.append(f'(sheet_instances (path "/" (page "1")))')
out.append(')')
open(os.path.join(HERE, PROJ + '.kicad_sch'), 'w').write('\n'.join(out) + '\n')

pro = {"meta": {"filename": PROJ + ".kicad_pro", "version": 1}, "sheets": [[ROOT, "Root"]], "schematic": {"legacy_lib_dir": "", "legacy_lib_list": []},
       "boards": [], "libraries": {"pinned_footprint_libs": [], "pinned_symbol_libs": []}, "text_variables": {}}
json.dump(pro, open(os.path.join(HERE, PROJ + '.kicad_pro'), 'w'), indent=2)

with open(os.path.join(HERE, 'netlist.csv'), 'w') as f:
    f.write('net,pins\n')
    for n in sorted(netmap): f.write(f'{n},{" ".join(netmap[n])}\n')
single = [n for n, v in netmap.items() if len(v) < 2]
print('parts', len(parts), 'nets', len(netmap), 'labels', len(labels), 'nc', len(ncs), 'paper', paper, f'{W:.0f}x{H:.0f}')
print('single-pin nets:', single)
