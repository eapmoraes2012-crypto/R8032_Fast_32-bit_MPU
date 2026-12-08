# R8032-REV6 — arquivos para teste na Tang Nano 20K

> **Clock padrão de volta a 43 MHz** (cartucho 42,95 MHz, autoteste 43,2 MHz, CPT 12): o autoteste a 57,375 MHz falhou na placa (seção 7). A opção de 57 MHz continua (`R8032_CLK57` / `R8032_ST57`, pacotes Gowin com `--clk57`) enquanto os caminhos lentos são encurtados.

| Arquivo | O que é | Precisa de |
| --- | --- | --- |
| `r8032_selftest.fs` | **Autoteste do R8032** na placa sozinha. Imprime os resultados pela USB serial. | Só a Tang Nano 20K e o cabo USB |
| `r8032_sdtest.fs` | **Teste de fase da SDRAM** (sem CPU): varre as 16 fases do clock da SDRAM e mostra os erros de cada uma. | Só a Tang Nano 20K |
| `r8032_cart.fs` | **Cartucho MSX** (`r8032_cart_top`, **42,95 MHz** a partir do oscilador de 14,31818 MHz) | Placa V9968_Cartridge + MSX + `R8032.COM` |
| `programar.sh`, `programar.bat` | Gravação com o openFPGALoader | openFPGALoader |

Os `.fs` foram gerados com o fluxo aberto (Yosys 0.71 + nextpnr-himbaechel + apycula 0.36), pelo script `../pnr/gerar_bitstreams.sh`:

| Arquivo | Clock de uso | Fmax (nextpnr) | Violações de hold |
| --- | --- | --- | --- |
| `r8032_selftest.fs` | 43,2 MHz | 64,5 MHz (REV5b: o roteamento da REV6 no nextpnr não convergiu; use o pacote `selftest6` do Gowin) | 0 |
| `r8032_sdtest.fs` | 57,375 MHz | 172,7 MHz | 0 |
| `r8032_cart.fs` | 42,95 MHz | 47,6 MHz (REV6) | 0 |

> **Importante:** o Gowin Programmer recusa os `.fs` do apycula ("different ID-code"). Com o Gowin Programmer use os builds do Gowin EDA (seção 6); estes `.fs` são para o openFPGALoader.

Os pacotes para o Gowin EDA (mesmo RTL, mas com o sintetizador e o roteador da Gowin) estão em `R8032_gowin_pacotes.zip`, que acompanha estes arquivos; veja a seção 6.

> **Atenção:** `r8032_selftest.fs` e `r8032_sdtest.fs` usam os pinos 15–20 para os LEDs da própria Tang Nano. Na placa do cartucho esses pinos são sinais do slot. Use esses dois **só com a Tang Nano fora da placa do cartucho**.

## 1. Gravar

- **openFPGALoader (Linux, Windows, macOS):**
  - SRAM (temporário, some ao desligar): `openFPGALoader -b tangnano20k r8032_selftest.fs`, ou `./programar.sh selftest` / `programar selftest`.
  - Flash (permanente): `openFPGALoader -b tangnano20k -f r8032_cart.fs`, ou `./programar.sh cart flash`.
- **Gowin Programmer:**
  - SRAM: *SRAM Program* e escolha o `.fs`.
  - Flash: *exFlash Erase, Program*.

## 2. Terminal serial

A Tang Nano 20K aparece com duas interfaces USB: JTAG e serial. Abra a **serial** em **115200 8N1**, sem controle de fluxo:
- **Windows:** "USB Serial Device (COMx)".
- **Linux:** normalmente `/dev/ttyUSB1`. Por exemplo `picocom -b 115200 /dev/ttyUSB1` ou `screen /dev/ttyUSB1 115200`.

Abra o terminal **antes** de gravar, ou aperte KEY1 depois, para ver a saída desde o começo.

## 3. Ordem sugerida

1. **`r8032_sdtest.fs`.** Confirma que a SDRAM embutida funciona e mostra a janela de fases boas. Ele imprime uma linha por fase, sem parar:
   ```
   P=0 ERR=.... BAD=...... GOT=........ EXP=........
   ...
   P=C ERR=0000 ...
   ```
   - Esse teste roda a 57,375 MHz.
   - A 57 MHz o autoteste e o cartucho usam a **fase 5**, que deve aparecer com `ERR=0000` (a 43 MHz, a fase 12, C). Medido na placa em 28/11/2026 (build do Gowin): fases boas 2–7 e A–D, ruins 8–9 e E–1; a fase 5 é o centro da janela mais larga. Ele importa para a opção de 57 MHz; a 43 MHz a fase 12 já foi confirmada pelo autoteste.
   - LEDs: 0 = PLL travado, 1 = pisca, 2–5 = fase atual.
2. **`r8032_selftest.fs`.** O teste principal do R8032, a 43,2 MHz (seção 4).
3. **`r8032_cart.fs`** (42,95 MHz) no MSX, com a Tang Nano na placa V9968_Cartridge. No MSX-DOS, `R8032 I` deve responder `R8032 found`. Veja `docs/R8032_MSX_Software.md`.

## 4. Autoteste: saída esperada

Clock de 57,375 MHz (27 MHz × 17/8; Z80 = 3,586 MHz, CPT 16). Saída obtida na simulação do SoC completo com o modelo da SDRAM (`../sim/tb_selftest.v`). A simulação testa só 64 KB de SDRAM; na placa são 7 MB, então essa linha terá um número de clocks bem maior (cerca de 160 milhões, uns 3 s).

```

R8032 self-test (R8032-REV5) - Tang Nano 20K, 57.4 MHz
(simulation: short SDRAM test)
ID port 3DH (32H)     OK    result=0032  clocks=243
ALU 32-bit            OK    result=0001  clocks=498
MLTUL 32x32->64       OK    result=0001  clocks=246
DIVUL 64/32           OK    result=0001  clocks=294
SDRAM 7 MB            OK    result=0000  clocks=1457011
sieve (native)        OK    result=076B  clocks=788597
CRC-16 1 KB           OK    result=EA10  clocks=181494
bubble sort 64        OK    result=5D60  clocks=72318
fib(16) recursive     OK    result=03DB  clocks=118415
memory copy 6 KB      OK    result=FC00  clocks=198055
multiply 16x16 x256   OK    result=D200  clocks=75311
MegaRAM code fetch    OK    result=0B5A  clocks=1102
sieve (Z80 mode)      OK    result=076B  clocks=45566195
sieve (R800 mode)     OK    result=076B  clocks=7333588
native sieve speed: 57.78x Z80 mode, 9.29x R800 mode
RESULT: ALL OK (14 tests)
Press KEY2 to run again, KEY1 to restart.
```

**Como ler a saída:**
- `result=` é conferido contra o valor esperado. Qualquer `FAIL` é problema.
- **Clocks iguais aos da simulação:** os números de `clocks=` devem ficar iguais ou muito próximos, salvo a linha da SDRAM. A lógica é síncrona e o controlador de SDRAM é o mesmo do modelo; diferenças pequenas podem vir da fase do refresh.
- **Linha "native sieve speed":** compara o crivo em modo nativo com o mesmo código em modo Z80 e em modo R800. Esses dois modos rodam com a temporização original do MSX.
- **KEY2:** roda os testes de novo.
- **KEY1:** reinicia tudo (inicialização da SDRAM e cópia do firmware).

**LEDs** (acesos = 0):

| LED | Significado |
| --- | --- |
| 0 | PLL travado |
| 1 | SDRAM inicializada e firmware copiado |
| 2 | testes rodando |
| 3 | **todos OK** |
| 4 | **alguma falha** |
| 5 | pisca: clock de 43,2 MHz presente |

**Se algo não funcionar:**

| Sintoma | Provável causa |
| --- | --- |
| Nada na serial e LED 0 apagado | O PLL não travou. Confira se o `.fs` foi gravado. |
| LED 0 aceso e LED 1 apagado | A SDRAM não inicializou. Rode o `r8032_sdtest.fs`. |
| LEDs 0 e 1 acesos, nada na serial | Porta serial errada (use a segunda), ou velocidade diferente de 115200. |
| Falha só na linha da SDRAM, ou resultados errados nos testes seguintes | Fase da SDRAM. Escolha uma fase boa no sdtest e gere o autoteste com ela: `-DR8032_ST_PSDA=<n>` na linha `read_verilog` de `../pnr/ys_selftest.ys`, depois `bash ../pnr/gerar_bitstreams.sh selftest`. |
| Falha em um teste de instrução (ALU, MLTUL, DIVUL, crivo...) | Defeito do núcleo no FPGA real. Anote a linha e o valor de `result`. |

## 5. Mapa de E/S do autoteste (`r8032_st_io`)

| Porta | Função |
| --- | --- |
| 20h (escrita) | UART TX, com fila de 16 bytes |
| 21h (leitura) | b0 = fila de TX cheia, b1 = TX ociosa, b2 = nível do KEY2, b7 = simulação |
| 22h (escrita) | LEDs do firmware: b0 rodando, b1 OK, b2 falha |
| 24h (leitura) | Contador de clocks de 32 bits: `INL rr,(C)` com C = 24h lê os 4 bytes; um `OUT (24h)` antes reinicia a sequência |

O firmware está em `../fw/selftest.asm` e é montado com o assembler R8032 por `python3 ../fw/build_selftest.py`.

## 6. Gowin EDA (opcional)

1. Descompacte `R8032_gowin_pacotes.zip` em `C:\R8032_gowin`. Os caminhos das ROMs dentro do Verilog são `C:/R8032_gowin/<topo>/src/`.
2. Em cada pasta (`selftest`, `cart`, `sdtest`), rode `rodar_gowin.bat`. Ou crie o projeto na interface:
   - Dispositivo GW2AR-LV18QN88C8/I7, versão C.
   - Arquivos de `src/`.
   - Topo `r8032_<topo>_top`, SystemVerilog 2017.
   - Pinos MSPI, SSPI, READY, DONE e RECONFIG_N como I/O comum.
3. O bitstream fica em `proj/impl/pnr/r8032_<topo>.fs`.

Para outra pasta, gere o pacote de novo:
```
python3 modulos/13_soc/gowin/make_gowin_pkg.py --top=selftest <pasta> <caminho absoluto de pasta/src/>
```

O pacote do cartucho no Gowin usa o `tangnano20k_cart.cst` original, com `LVTTL33`. O fluxo aberto usa `tangnano20k_cart_oss.cst`, com `LVCMOS33`, porque o apycula não tem `LVTTL33`.

## 7. Estado

**REV6 (29/11/2026, ainda não gravada na placa):** fusão ALU + JR/JP cc e cadeias de micro-operações a 1 clock. Autoteste simulado a 43,2 MHz: 14/14 OK, com o banner `R8032-REV6`. Clocks esperados nas linhas nativas: crivo 638.939, CRC-16 169.213, bubble sort 68.080, fib(16) 94.450, cópia 181.771, multiplicação 71.111. Os modos Z80 e R800 não mudam (crivo 34.174.716 e 5.514.940). Crivo nativo 53,48× o modo Z80 e 8,63× o modo R800 (REV5 na placa: 43,31× e 6,98×). Pacotes do Gowin: `gowin\selftest6` e `gowin\cart6`.

**Teste em hardware da REV5 (28/11/2026), builds do Gowin EDA:**

- **SDRAM a 57,375 MHz (`sdtest`):** fases boas 2–7 e A–D; ruins 8–9 e E–1. A REV5 usa a fase 5 a 57 MHz.
- **Autoteste a 57,375 MHz:** **falha.** Reinicia sozinho durante o primeiro teste. O relatório do Gowin dá Fmax de 32,9 MHz no pior caso; os caminhos lentos são a busca (endereço → acerto na cache) e o decodificador ED → endereço da ROM de micro-operações. A estimativa do nextpnr (66 MHz) se mostrou otimista.
- **Autoteste a 43,2 MHz (`selftest43`, `R8032_ST43`):** **ALL OK (14 tests).** A lógica da REV4/REV5 funciona na placa. Crivo nativo: 789.010 clocks, contra 973.876 da REV3 (1,23× mais rápido por clock). Modo Z80: 34.174.735 clocks, igual à REV3. Crivo nativo 43,31× mais rápido que no modo Z80 e 6,98× mais rápido que no modo R800.
- **Conclusão:** o padrão voltou a 43 MHz. A REV5b encurta os dois piores caminhos do Gowin sem mudar nenhum clock (comprimento ED registrado `edl_q`; `fa + 4` registrado); o pacote `gowin/selftest57b` serve para medir o novo Fmax no Gowin e testar 57 MHz na placa.


**REV5 (bitstreams atuais):** sem DMA e com clock de 57 MHz, com os mesmos clocks por instrução. A saída esperada acima é a da simulação da REV5. Os clocks das linhas nativas ficam iguais aos da REV4, a menos de ~2% de diferença na interação com o refresh da SDRAM. O crivo nos modos Z80 e R800 leva 4/3 dos clocks, porque cada T-state agora tem 16 clocks; assim esses modos continuam com o tempo original do Z80 e do R800. Ainda não foi gravada na placa.

**REV4:** piso de 1 clock por instrução simples. A saída esperada acima é a da simulação da REV4; o crivo nativo cai de 973 mil para 772 mil clocks (44,25× o modo Z80 e 7,14× o modo R800). Os modos Z80 e R800 não mudam. A REV4 ainda não foi gravada na placa; o resultado abaixo é o da REV3.

**Primeiro teste em hardware, REV3 (28/11/2026): RESULT: ALL OK (14 tests).** Tang Nano 20K, bitstream do autoteste, 43,2 MHz.

| Teste | Simulação | Placa | Diferença |
| --- | --- | --- | --- |
| ID port 3DH | 268 | 277 | +9 |
| ALU 32-bit | 478 | 482 | +4 |
| MLTUL | 269 | 257 | −12 |
| DIVUL | 344 | 338 | −6 |
| SDRAM (64 KB sim / 7 MB placa) | 1.446.484 | 161.954.176 | 112× para 112× os dados (3,75 s) |
| sieve (nativo) | 973.882 | 973.662 | −0,02% |
| CRC-16 | 236.594 | 236.576 | −18 |
| bubble sort | 91.223 | 91.226 | +3 |
| fib(16) | 134.383 | 134.383 | 0 |
| memory copy | 266.090 | 266.071 | −19 |
| multiply | 88.839 | 88.812 | −27 |
| MegaRAM fetch | 1.142 | 1.100 | −42 |
| sieve (modo Z80) | 34.174.761 | 34.174.761 | 0 (temporização exata) |
| sieve (modo R800) | 5.515.732 | 5.515.623 | −0,002% |

Todos os `result=` iguais aos esperados. As diferenças de poucas dezenas de clocks vêm da fase do refresh da SDRAM em relação às faltas de cache; o modo Z80 deu exatamente o mesmo número da simulação. Velocidade do crivo nativo confirmada no hardware: 35,09× o modo Z80 e 5,66× o modo R800.

Próximo passo: `r8032_sdtest.fs` (janela de fases) e `r8032_cart.fs` no MSX.
