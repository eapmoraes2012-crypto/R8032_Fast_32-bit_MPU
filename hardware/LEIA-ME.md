# Placa de cartucho do R8032 (KiCad 7)

Gerada por script a partir do arquivo de pinos do FPGA (`modulos/13_soc/pnr/tangnano20k_cart2.cst`), para que placa e bitstream sempre concordem:

```
python3 gen_r8032_cart.py                                   # esquemático + biblioteca R8032 (símbolo da Tang)
cd r8032_cart && kicad-cli sch export netlist -o r8032_cart.net r8032_cart.kicad_sch && cd ..
python3 gen_r8032_pcb.py                                    # placa: contorno, footprints posicionados, redes (sem trilhas)
```

Arquivos em `r8032_cart/`: `r8032_cart.kicad_pro/.kicad_sch/.kicad_pcb`, biblioteca `R8032.kicad_sym` e `R8032.pretty`
(Tang Nano 20K soldada direto; conector de borda MSX 2 × 25), `r8032_cart_sch.pdf`, `r8032_cart_pcb_esboco.png`, `r8032_cart_bom.csv`.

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

## A conferir antes de fabricar
1. **Pinagem do slot MSX** (pinos ímpares no lado dos componentes, pino 1 à esquerda vista desse lado) contra um cartucho real.
2. **Largura e espessura:** placa de 70 × 64 mm, dedos de 6,4 mm terminando 0,6 mm antes da borda inferior (chanfro e folga de borda); espessura 1,6 mm e dedos com ENIG/ouro.
   Conferir com a caixa de cartucho escolhida (altura da Tang + pinos).
3. **Ponta da USB-C da Tang** (assumida no lado dos pinos 1 e 40) e o recorte na caixa.
4. **Roteamento:** a placa ainda não tem trilhas. Já estão prontos:
   - classes de rede: Power (GND, +5V, +3V3, VTANG5) com 0,6 mm e vias 0,8/0,4; demais sinais 0,25 mm, folga 0,2 mm;
   - área proibida para trilhas, vias e cobre sobre os dedos (só a ponta de cima de cada dedo recebe trilha);
   - `r8032_cart/r8032_cart.dsn` para o Freerouting;
   - `python3 route_r8032_pcb.py ses ARQUIVO.ses` traz trilhas e vias da sessão, preenche GND nas duas camadas e gera `r8032_cart/drc.rpt`.
   No KiCad, o caminho equivalente é Arquivo > Exportar > Specctra DSN, rotear no Freerouting e Arquivo > Importar > Specctra Session.
