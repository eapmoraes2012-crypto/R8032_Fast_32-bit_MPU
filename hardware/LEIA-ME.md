# Placa de cartucho do R8032 (KiCad 7)

Gerada por script a partir do arquivo de pinos do FPGA (`modulos/13_soc/pnr/tangnano20k_cart2.cst`), para que placa e bitstream sempre concordem:

```
python3 gen_r8032_cart.py                                   # esquemático + biblioteca R8032 (símbolo da Tang)
cd r8032_cart && kicad-cli sch export netlist -o r8032_cart.net r8032_cart.kicad_sch && cd ..
python3 gen_r8032_pcb.py                                    # placa: contorno, footprints posicionados, redes, regras
python3 route_r8032_pcb.py dsn                              # r8032_cart.dsn para o Freerouting
xvfb-run -a java -jar freerouting-1.9.0.jar -de r8032_cart/r8032_cart.dsn -do r8032_cart/r8032_cart.ses -mp 100 -mt 1 -oit 1
python3 route_r8032_pcb.py ses r8032_cart/r8032_cart.ses   # trilhas e vias da sessão
python3 route_r8032_pcb.py fill                             # GND nas duas camadas
python3 route_r8032_pcb.py stitch && python3 route_r8032_pcb.py fill   # vias de GND unindo as duas camadas, novo preenchimento
python3 route_r8032_pcb.py drc                              # r8032_cart/drc.rpt
python3 route_r8032_pcb.py prune && python3 route_r8032_pcb.py fill && python3 route_r8032_pcb.py drc   # tira vias de costura soltas
```
Cada passo roda num processo próprio: o pcbnew 7 às vezes cai quando várias operações rodam no mesmo processo.

Arquivos em `r8032_cart/`: `r8032_cart.kicad_pro/.kicad_sch/.kicad_pcb`, biblioteca `R8032.kicad_sym` e `R8032.pretty`
(Tang Nano 20K soldada direto; conector de borda MSX 2 × 25), `r8032_cart_sch.pdf`, `r8032_cart_pcb_esboco.png`, `r8032_cart_pcb_roteada.png` (frente e verso), `r8032_cart_gerber.zip`
(Gerbers e furação), `r8032_cart_bom.csv`.

## Circuito
- **U1** Tang Nano 20K, soldada deitada, USB-C (ponta dos pinos 1/40) na borda esquerda: gravação e serial pela USB.
- **U2–U5** SN74LVC8T245: lado B = MSX (5 V), lado A = FPGA (3,3 V). U2 A0–A7, U3 A8–A15, U5 /RESET /IORQ /RD /WR /SLTSL
  (DIR = 0, só entrada); U4 D0–D7 com DIR = F_DIR (1 = o cartucho dirige o barramento). /OE de todos no terra.
- **Q1–Q3** 2N7002 em dreno aberto: /WAIT, /INT, /BUSDIR (gate 1 = linha baixa). Pull-down de 4,7k nos gates; o de Q3 também segura
  DIR = 0 enquanto o FPGA configura (o .cst da placa usa PULL_MODE=DOWN nesses pinos).
- **X1** oscilador de 14,31818 MHz (3,3 V) → 33 Ω → pino 80 (entrada de clock do PLL).
- **SW1** reset só do R8032: puxa o pino 86 depois de um resistor de 1k que vem do conversor (o MSX não é resetado).
- **LEDs:** D2 alimentação, D3 acesso do MSX ao slot (/SLTSL), D4 atividade do R8032 (pino 79).
- **Alimentação:** +5 V do slot → Schottky SS14 → pino 5V da Tang (a USB ligada não devolve 5 V para o MSX); 3V3 da Tang alimenta o
  lado A dos conversores, o oscilador e os LEDs.

## Placa
- **Contorno** igual ao de `MSX_Accelerator.kicad_pcb`: corpo de 100 × 54 mm com recorte de 8 × 14 mm no canto inferior esquerdo,
  aba dos dedos de 65,2 mm (x 20,8–86) até 64,5 mm de altura total (limite da caixa: 65 mm).
- **Conector de borda** com a geometria do CN1 do mesmo arquivo: dedos de 1,78 × 10 mm a 2,54 mm, terminando 0,5 mm antes da borda;
  pinos ímpares no verso (B.Cu), pares na frente (F.Cu); vista pela frente, o pino 1/2 fica à direita e o 49/50 à esquerda.
- **Detecção de encaixe:** pinos 44 (SW1) e 46 (SW2) ligados entre si (rede SW_DET, trilha logo acima dos dedos); o dedo 44 é 1,5 mm
  mais curto do lado da borda (8,5 mm), então encosta por último ao inserir e solta primeiro ao remover
  (`r8032_cart_pinos44_46.png`).
- **2 camadas**, 1,6 mm. Classes: Power (GND, +5V, +3V3, VTANG5) 0,5 mm com vias 0,8/0,4; sinais 0,25 mm; folga 0,2 mm; cobre a
  0,5 mm da borda. GND preenchido nas duas faces, unido por vias de costura (grade de 4 mm onde há espaço).
- **Entre os dedos** não passa trilha, via nem cobre: cada dedo recebe trilha só por cima.
- **Posição:** Tang no alto à esquerda (USB-C na borda esquerda); oscilador logo abaixo da ponta do pino 37 (clock); SW1 e LEDs à
  direita da Tang; conversores em linha acima dos dedos, na ordem dos sinais do slot (dados, A0–A7, A8–A15, controle); MOSFETs à
  direita, junto dos pinos /WAIT, /INT e /BUSDIR; alimentação à esquerda, junto dos pinos de +5 V e GND.
- **Verificação de regras (DRC):** 0 ligações faltando e nenhum erro de cobre; restam avisos da serigrafia (a marca da USB-C passa da
  borda de propósito) e o aviso de biblioteca sem nome que aparece fora do editor.

## A conferir antes de fabricar
1. **Pinagem do slot MSX** (nomes dos sinais por número de pino) contra um cartucho real ou a documentação do slot.
2. **Caixa:** altura da Tang soldada + pinos, e o recorte da USB-C na lateral esquerda.
3. **Ponta da USB-C da Tang** (assumida no lado dos pinos 1 e 40).
4. **Fabricação:** dedos com ouro (ENIG ou ouro duro) e chanfro na borda dos dedos.
