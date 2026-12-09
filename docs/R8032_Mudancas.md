# R8032 — resumo das revisões

## REV1 (27/11/2026): CPU de 32 bits

### Sem FPU e sem 64 bits
- **Sem FPU.**
- **Sem instruções de 64 bits** (tamanho Q). Os 92 ids reservados são **opcodes ED indefinidos** (NOP de 2 bytes com TE = 0; causa 7 com TE = 1).
- Endereços absolutos de 4 bytes (`LDW/LDL (nnnn)`, instruções de 7 bytes); timer de 32 bits; bloco de contexto de 64 bytes.

### Barramento interno de 32 bits
- Banco de registradores 64 × 32, ALU 32 bits (2 × 16 em X2/X3), MUL 32×32→64, DIV 64/32.
- Fetch de 4 bytes, fila de 8 palavras de 32 bits; LSU em palavras de 4 bytes com 4 byte-enables.
- Caches 4 KB com linhas de 16 bytes (4 × 32 bits); árbitro `mem_arb5` de 32 bits; SDRAM BL = 1.
- MMU **Sv32** (2 níveis, PTE 32 bits, megapáginas de 4 MB).
- DMA, buffer de troca (4 lanes × 4 KB) e boot (4.096 palavras) em 32 bits.
- MLTxL/DIVxL em DE:AX; SVCTX/LDCTX de 64 bytes; ID da porta 3DH = **32H**; assinatura HELLO "R8032".

### Resultados
| Item | R8032-REV1 |
| --- | --- |
| LUT (Yosys 0.71) | 9.167 |
| Flip-flops | 5.817 |
| BSRAM | 39 / 46 |
| nextpnr, ocupação | 60 % LUT4, 46 % DFF |
| Fmax nextpnr (setup) | 103,6 MHz |
| Clock padrão do cartucho | 42,95 MHz (opção 57,27 MHz) |

Regressão completa em simulação (`modulos/rt_core.sh`): **todos os testes OK** — Z80 vs. modelo de referência (36.000 instruções, ZEXDOC),
100 programas Z80 aleatórios, programas nativos 16/32 bits aleatórios vs. modelo Python (passo a passo e livre), temporização Z80/R800 do
governador, SoC com SDRAM, exceções 1–14 em Sv32, DMA, janela, boot, monitor real, topo do cartucho, R8032.COM e R8032AS.

### Pendências
Testar no MSX (o autoteste já passou na Tang Nano 20K); rodar benchmarks de placa; revisar as premissas das extensões antes de congelar a ISA.

## REV2 (27/11/2026): otimização de ciclos

Instruções em modo nativo executam em cerca de metade dos clocks (benchmarks 1,92× mais rápidos; NOP 4,12 → 2,18; PUSH+POP 13,2 → 4,5;
CALL+RET 15,2 → 6,9). Custo: 11.958 LUTs (73 % das LUT4), Fmax 51,2 MHz no nextpnr (passa em 42,95 MHz). ISA e temporização Z80/R800 inalteradas.
Detalhes em R8032_Otimizacoes.md.

## REV3 (28/11/2026): busca de instruções mais rápida

- **Busca encadeada:** com a MMU desligada, uma palavra de 4 bytes por clock (antes uma a cada 2).
- **Retomada após desvio:** o alvo é pedido de imediato, e a palavra em trânsito do caminho antigo é descartada.
- **Estágio A:** carregado direto do dado que chega da cache.
- **Ganho:** os benchmarks ficaram 1,17× mais rápidos que a REV2 e 2,24× mais rápidos que a REV1.
- **Custo:** 12.269 LUTs, 75% das LUT4, Fmax de 61,7–67,0 MHz no nextpnr.
- **Defeito herdado corrigido:** código buscado de um banco da MegaRAM usava sempre o banco 0.

Detalhes em R8032_Otimizacoes.md.

## REV4 (28/11/2026): piso de 1 clock

- **Instruções simples** (página principal, uma micro-operação) agora saem uma por clock em modo nativo, dependam da anterior ou não.
- **Como:**
  - O estágio A lê a ROM de controle e a primeira micro-operação no clock em que a janela é carregada (leitura antecipada).
  - O estágio B recebe os índices de registradores já calculados por A e emite no primeiro clock.
  - Um bypass em X1 entrega a uma instrução dependente o valor que a anterior acabou de calcular em X2.
- **Ganho:** benchmarks 1,22× mais rápidos que a REV3 e 2,74× que a REV1. Laços de NOP, LD A,B e ADD HL,BC dependentes: 1,18 clock por instrução (antes 2,12). Por clock, o R8032 fica cerca de 1,19× mais rápido que o R800 no crivo (antes 0,94×).
- **Custo:** 12.924 LUTs (+655), 79% das LUT4, Fmax de 55,4 MHz no nextpnr (passa nos 42,95 MHz).
- **Continuam a 2 clocks ou mais:** micro-operações de uma cadeia, instruções ED (3 clocks), uso de load (4 clocks).

Detalhes em R8032_Otimizacoes.md.

## REV5 (28/11/2026): sem DMA e 57,27 MHz

- **DMA eliminada:** fica só o copiador de boot; CR19–CR30 livres; menos 833 LUTs.
- **Clock do cartucho:** de 42,95 para **57,27 MHz** (CPT 16), com os mesmos clocks por instrução. O código nativo fica 1,33× mais rápido em tempo; os modos Z80 e R800 continuam com o tempo original.
- **Temporização:** o estágio A foi reorganizado sem mudar nenhum clock (consultas em paralelo e cálculo direto dos bytes disponíveis). Fmax de 62,0 MHz no nextpnr, com folga de 8%.
- **Autoteste:** a 57,375 MHz. O cartucho de 42,95 MHz fica disponível como reserva (`r8032_cart_43mhz.fs`).

## Arquivos para teste na Tang Nano 20K (28/11/2026)

Tudo fica em `modulos/13_soc/tangnano/`; o guia passo a passo é o `LEIA-ME.md` dessa pasta.

**Bitstreams prontos**, gerados com o fluxo aberto e sem violações de hold:

| Arquivo | Conteúdo | Fmax (nextpnr) |
| --- | --- | --- |
| `r8032_selftest.fs` | Autoteste na placa sozinha | 80 MHz |
| `r8032_sdtest.fs` | Teste de fase da SDRAM | 173 MHz |
| `r8032_cart.fs` | Cartucho MSX | 67 MHz |

**Novos arquivos:**
- **Topo de autoteste** `r8032_selftest_top`: UART pela USB, LEDs, KEY1/KEY2 e contador de clocks.
- **Firmware** `fw/selftest.asm`: 14 testes, entre eles SDRAM de 7 MB, os benchmarks e o crivo em modo Z80 e em modo R800. Foi simulado no SoC completo, com 14/14 OK.
- **Script** `pnr/gerar_bitstreams.sh`: fluxo aberto completo, Yosys → nextpnr → gowin_pack.
- **Empacotador do Gowin EDA**: agora gera pacotes para os três topos (`--top=`).

**Testes novos na regressão:**
- `s_jrw_back`: `JRW` para trás, direção que os testes aleatórios não cobriam.
- `s_selftest`: o autoteste completo, opcional, ativado com `SELFTEST=1`.

## REV5b (28/11/2026): clock padrão de volta a 43 MHz

- **Placa:** o autoteste a 57,375 MHz falha (reinicia no primeiro teste); a 43,2 MHz passa com 14/14 OK. O relatório do Gowin dá 32,9 MHz no pior caso; o nextpnr (62–66 MHz) era otimista.
- **Padrão:** cartucho 42,95 MHz e autoteste 43,2 MHz (CPT 12). A opção de 57 MHz fica com `R8032_CLK57` / `R8032_ST57` e `make_gowin_pkg.py --clk57`; somem `R8032_CLK43` e `R8032_ST43`.
- **Temporização, sem mudar nenhum clock:** o comprimento das instruções ED chega ao estágio A de um registrador (`edl_q`, cópia em LUT do campo de comprimento da ROM de controle); o próximo endereço de busca `fa + 4` fica num registrador (`fa4`). A regressão rápida dá resultados idênticos aos da REV5, clock a clock.

## REV6 (29/11/2026): fusão ALU + desvio e cadeias a 1 clock

- **Fusão:** uma instrução simples seguida de JR cc / JP cc sai como uma micro-operação só; o desvio é resolvido em M com o F registrado.
- **Cadeias a 1 clock:** segunda porta na ROM de micro-operações; PUSH, POP, CALL, RET, LDIR etc. emitem uma micro-operação por clock.
- **Front end:** a janela vinda do registrador de captura também tem leitura antecipada das ROMs.
- **Ganho:** benchmarks 1,13× sobre a REV4/REV5 (3,09× sobre a REV1); crivo 1,44× o R800 por clock.
- **Custo:** cerca de +250 LUTs, +350 flip-flops, 40 BSRAM (39 antes).

## REV6b (29/11/2026): temporização sem mudar clocks

- Caminhos críticos do estágio A encurtados por especulação (base da janela, carga e controle calculados para os candidatos e escolhidos depois),
  sinal de "cabe na fila" registrado, PC seguinte da fusão atrasado um clock; o `^dbg_pc` dos topos saiu.
- **Nenhuma contagem de clocks muda** (benchmarks e z80rand idênticos à REV6). Trabalho interrompido a pedido antes da comparação roteada.

## REV7 (29/11/2026): FPU de 64 bits compatível com a do R8064

- **FPU opcional** (`modulos/08_fpu/`, macro `R8032_FPU`): pilha ST0–ST7 de doubles IEEE (53 bits), as mesmas instruções, codificações,
  palavra de estado, formatos de memória e bloco FSAVE/FRSTR da FPU do R8064, e os mesmos programas internos (`gen_fpu_prog2.py`).
  **Um binário do R8032 que usa a FPU roda sem modificação no R8064** (no R8064 com 64 bits: resultados iguais ou a 1 ulp; `08_fpu/cross/`).
- **Instruções novas nos dois CPUs:** FATN (ED BC 44), FEXP (ED BC 45), FPOW ST0,ST1 (ED BC 46: ST0 := ST0 ^ ST1),
  FLDM (HL) (ED BC 50: carrega um double do MSX), FSTM / FSPM (HL) (ED BC 51 / 52: grava ST0 como double do MSX).
  Cobrem o math-pack do MSX: DECADD/DECSUB/DECMUL/DECDIV, DBLEXP, SIN, COS, TAN, ATN, LOG, SQR, EXP.
- **Área:** a unidade sozinha tem 4.847 LUTs, 994 ALUs, 855 FF, 5 MULT18X18, 2 BSRAM. **Não cabe na Tang Nano 20K** junto com o SoC
  (o cartucho iria a 22.958 LUT4 de 20.736). Por isso **o build da placa não inclui a FPU**: os opcodes da FPU decodificam como opcodes ED
  indefinidos do tamanho real — causa 7 com CR14.TE = 1 (para emulação por software), senão são pulados. Build da placa: 16.806 LUT4 (81 %).
- **Montadores:** R8032AS / asmref aceitam todas as instruções da FPU; R8064AS também ganhou as seis novas.
- **R8064:** `fpu_unit.v` com ROM de 1.024 palavras, os novos tipos de passo e os novos comandos; ids 296–301 na decodificação; testes
  de unidade e de núcleo (programas aleatórios com FPU) passando.
- **Verificação:** núcleo aritmético contra modelo exato (120.000 vetores); unidade contra o modelo de comandos (mais de 55.000 comandos no R8032,
  mais de 36.000 no R8064); programas aleatórios no núcleo com FPU e sem FPU; regressão completa (`rt_core.sh`) OK.

## REV7b (29/11/2026): sem multiprocessamento

- **WAKE (ED 23) removida:** o R8032 tem um núcleo só, e a WAKE era um NOP reservado para uma versão multicore. Agora ED 23 é um opcode ED
  indefinido (NOP de 2 bytes com TE = 0; causa 7 com TE = 1), como os ids Q; 49 ids reservados.
- **Datasheet:** o capítulo 16 (multiprocessamento) saiu.
- **Ficam:** FENCE e ISYNC (NOPs, compatibilidade com o R8064), CASL e XCHGL (atômicas, usadas na multitarefa), STDBY.
- Montador R8032AS sem a WAKE; testes do montador, ROM e regressão completa refeitos.

## Multiplicação e divisão de 32 bits (03/12/2026)

- **Sintaxe:** `MLTSL/MLTUL LAX,rr` → DE:AX ← AX × rr (produto de 64 bits); `DIVSL/DIVUL DE:AX,rr` → AX ← DE:AX / rr, DE ← resto.
  O operando implícito continua opcional (`MLTUL BC`, `DIVUL BC`). DIVSL/DIVUL e MLTSL/MLTUL também aceitam a grafia explícita
  `LDE:LAX,rr` (só nas formas L; `DIVUW LDE:LAX,rr` dá erro). Exemplos e self-test escritos como `DIVUL LDE:LAX,LBC` (mesmo binário). No R8032 só muda a forma escrita: mesma codificação, mesmo hardware
  (o binário do self-test sai idêntico).
- **R8064:** as mesmas quatro instruções passaram a usar DE:AX como no R8032 (antes o resultado ia todo para QA: produto de 64 bits em QA;
  divisão de QA com {resto, quociente} em QA). As escritas de 32 bits preservam os 32 bits altos de AX e DE, como toda escrita L no R8064.
- Montadores R8032AS e R8064AS atualizados (R8064AS aceita `DE:AX` como sinônimo de `DX:AX`); testes dos montadores, programas aleatórios
  do R8064 (10 sementes) e regressão do núcleo R8064 OK.
- **Apêndice C** sem as instruções da FPU: ficam só na seção 5.2 do datasheet (e na tabela de opcodes 5.1). O apêndice lista 140 formas.

## REV8 (03/12/2026): volta ao núcleo da REV5b

- **Na placa, o núcleo REV6/REV6b não funcionou.** O self-test da REV7 travava antes do cabeçalho (builds do Gowin) ou dava ALU FAIL
  (fluxo aberto). Diagnóstico com o mesmo SoC e as mesmas ROMs: com o núcleo REV5b, 14/14 OK; com o núcleo REV6, trava sem saída.
  Variantes REV6: sem a leitura antecipada da janela de captura, imprime só os caracteres das posições pares (uma instrução executada
  duas vezes); com cadeias a 2 clocks, trava; sem a fusão, não chegou a ser testada. Causa não encontrada.
- **REV8 = núcleo da REV5b, sem FPU:** a primeira REV8 (núcleo REV5b + ligações da FPU) deu lixo na serial; por isso a FPU saiu de vez do
  R8032. O núcleo é exatamente o da REV5b (o do diag A, 14/14 na placa). Os 44 ids da FPU viram ids reservados (opcodes ED indefinidos:
  NOP de 2 bytes com TE = 0, causa 7 com TE = 1), como os ids Q e a WAKE: 93 ids reservados. O R8032AS não aceita mais as instruções
  da FPU; o datasheet perde a seção da FPU (5.2 diz só que não há FPU). A WAKE continua removida e as mudanças do montador de hoje ficam.
  Os ganhos da REV6 (1,13× nos benchmarks) saem; tempos = REV4/REV5. O R8064 mantém a sua FPU, com as seis instruções novas.
- O núcleo REV6/6b/7b fica guardado como backup. Regressão rápida completa e programas aleatórios (com e sem FPU) OK.
- **Placa (04/12/2026):** a REV8b passa o self-test **14/14 a 27 MHz** (`r8032_selftest_rev8b_27mhz.fs`, CPT 8; o sieve em modo Z80 leva
  22.783.285 clocks = 2/3 da contagem a CPT 12, tempo Z80 exato). O bitstream de 43,2 MHz da mesma REV8b dá lixo na serial, e o diag A
  (mesmo núcleo, outra compilação) passa a 43,2 MHz: a lógica está certa e a falha é de **tempo** (caminhos no limite a 43 MHz; o nextpnr
  é otimista, o Gowin já dava −7,65 ns de folga para a REV5b). Gravação: usar `openFPGALoader --freq 1M` (a 6 MHz a USB falhava).
- **Clock padrão da REV8 (04/12/2026): 28,64 MHz no cartucho** (14,318 MHz × 2, CPT 8, múltiplo exato de 3,58 MHz) e **27 MHz no self-test**
  (28,64 MHz não sai do cristal de 27 MHz: PFD < 3 MHz; o self-test a 27 MHz passou 14/14 na placa). 42,95 / 43,2 MHz ficam como opção
  (`R8032_CLK43` / `R8032_ST43`; `make_gowin_pkg.py --clk43`). Modo Z80 com tempo exato; no modo R800, a CPT 8 um ciclo R800 = 4 clocks,
  o piso do núcleo nos modos governados: o sieve R800 ficou cerca de 7 % mais lento que um R800 real (983 mil ciclos contra 919 mil).
  O self-test identifica o clock (porta 21h bit 5) e imprime "27 MHz"; cabeçalho "R8032-REV8".
- **Placa (04/12/2026, 15:54): REV8 com o padrão novo (`r8032_selftest_rev8_27mhz.fs`, 27 MHz, CPT 8): 14/14 OK.** Sieve nativo 789.499 clocks,
  28,85× o modo Z80 e 4,98× o modo R800. A REV8 é a nova base estável.

## REV9 (04/12/2026): núcleo REV6 com a ISA e o clock da REV8

- **Diag B (núcleo REV6) a 27 MHz: 14/14 OK na placa.** A REV6 estava logicamente correta; as falhas eram de tempo a 43 MHz.
  Sieve nativo 639.649 clocks contra 789.499 da REV8 (1,23×); fib(16) 1,25×; CRC-16 e cópia de memória 1,09×.
- **REV9 = núcleo da REV6** (fusão ALU + desvio, cadeias a 1 clock, leitura antecipada da janela de captura) **+ ISA da REV8** (sem FPU,
  sem WAKE) **+ clock da REV8** (28,64 MHz no cartucho, 27 MHz no self-test, CPT 8). Programas aleatórios (5 sementes) e regressão
  rápida completa OK; tempos de `tb_wait` iguais aos da REV6 (PUSH+POP 2,49, CALL+RET 4,25 clocks). A REV8 fica como backup.
- Bitstreams: `r8032_selftest_rev9_27mhz.fs` e `r8032_cart_rev9_28mhz.fs`, sem violações de hold.
- **Placa (04/12/2026, 17:15): REV9 self-test a 27 MHz: 14/14 OK.** Sieve nativo 640.013 clocks (35,59× o modo Z80, 6,14× o modo R800). A REV9 é a nova base estável.

## REV10 (04/12/2026): mais instruções por clock (REV9 + três melhorias)

- **Página ED decodificada antecipadamente** (`R8032_NO_EDLA` desliga): o decodificador ED lê os bytes da janela no clock em que ela entra
  no estágio A; a instrução ED vai para B em 2 clocks em vez de 3. ADDL / LDL HL,(DE): 3,06 → 2,12 clocks; LDL imm32: 3,22 → 2,44.
- **Flags adiantadas** (`R8032_NO_FFWD`): ADC/SBC, RL/RR e DAA logo depois de uma instrução que muda flags recebem as flags novas de X3
  (sem esperar F): 1 clock em vez de 2. Os desvios condicionais continuam lendo F.
- **Load-use em 3 clocks** (`R8032_NO_LDF`): bypass de M para X1 (zm_*): a instrução que usa o valor de um load / IN / leitura de MUL-DIV
  sai 3 clocks depois dele (antes 4).
- Benchmarks (simulação, clocks): sieve 614.721, CRC-16 145.362, bubble 61.929, fib(16) 89.621, cópia 129.403, multiplicação 62.551:
  1,08× sobre a REV9 e 1,21× sobre a REV8 (média geométrica). CALL+RET 4,00 clocks, CALLL+RETL 4,17.
- Verificação: regressão rápida completa, 30 programas aleatórios nativos, 200 programas Z80 aleatórios: tudo OK.
- **Placa (04/12/2026, 22:41): self-test REV10 a 27 MHz: 14/14 OK.** Sobre a REV9 na placa: sieve 640.013 → 623.562 (1,03×), CRC-16 1,07×,
  bubble 1,10×, fib 1,05×, cópia 1,04×, multiplicação 1,14×, teste de SDRAM de 7 MB (código LDL) 167,4 M → 131,8 M clocks (1,27×).
  Sieve nativo 36,53× o modo Z80 e 6,30× o modo R800. A REV10 é a nova base estável.

## REV11 (05/12/2026): 35,8 MHz (CPT 10)

- **Clock padrão:** cartucho **35,7955 MHz** = 14,31818 × 5/2 = 3,579545 × 10 (SRC 7, exato); self-test **36 MHz** = 27 × 4/3 = 3,6 × 10
  (SRC 6). Opções: `R8032_CLK28` / `R8032_ST27` (CPT 8), `R8032_CLK43` / `R8032_ST43` (CPT 12), `R8032_CLK57` / `R8032_ST57` (CPT 16).
  `make_gowin_pkg.py --clk28 / --clk43 / --clk57`. Fase da SDRAM 13 a CPT 10. Porta 21h bit 4 = 36 MHz; cabeçalho "R8032-REV11".
- **Cortes de tempo (sem mudar a arquitetura):** (1) o campo de tamanho da ROM de controle (`len1`, laço do estágio A) virou lógica gerada
  (`r8032_clen_lut` em `r8032_decode_rom.v`; o Gowin o punha numa BSRAM, 2,3 ns de clock-to-out); (2) cópia privada de `flush_q` para o pedido
  de busca (`flush_qf`); (3) o bypass de M para X1 (REV10) não alimenta mais os somadores de endereço / destino (`opa_ea`): operando A usado
  como endereço ou destino de desvio volta a esperar 4 clocks depois de um load.
- **Gowin EDA:** Fmax 34,96 MHz (REV10) → **36,003 MHz** (REV11), sem caminhos negativos a 36 MHz. Clocks: só fib(16) +3,5 % (92.812).
- **Placa (05/12/2026): self-test a 36 MHz (bitstream do Gowin): 14/14 OK.** Sieve nativo 608.915 clocks = 16,9 ms (REV10 a 27 MHz:
  23,1 ms; REV5b a 43,2 MHz: 18,3 ms); 46,77× o modo Z80 e 7,74× o modo R800. Sieve Z80 28.478.966 clocks = 10/12 da contagem a CPT 12
  (tempo Z80 exato). Pacote do cartucho a 35,8 MHz para o Gowin: `gowin/rev11_cart36` (no PC).

## REV12 (06/12/2026): 43,2 MHz com os clocks da REV10/11

- **Decodificador ED** lê sempre a janela candidata (escolhida por registradores, com as mesmas regras da carga); a decisão tardia de carga
  só marca `edp`. Resultados do decodificador da instrução de A guardados (idh, illh, edl_q, bkh, lenh). Prefixos (banco + DD/FD) somados
  uma vez na carga (`pfxa`). Mesmas contagens de clocks.
- **Gowin a 43,2 MHz: 37,17 MHz** (REV11: 36,00). Restam três famílias de caminhos a −3,6…−3,8 ns: (1) endereço de busca → tradução do
  mapeador MSX → comparação com a palavra em trânsito (`i_match`) → `got` → cargas do estágio A / endereço da cache de instruções; (2) flags
  adiantadas: soma alta de X3 → carry de X2 → soma de X2 → bypass X1 → somador de destino; (3) laço tamanho → próxima posição → alinhador →
  decisão de carga → ROMs (o laço do estágio A).
- **(2) já corrigido em seguida:** só C, H e N são adiantados, e só de escritores de 8/16 bits; C vem da metade baixa registrada (`cf_nb`),
  sem passar pela soma alta. Escritores de 32 bits voltam a esperar 2 clocks. Testes aleatórios OK; Gowin ainda não rodado.
- **Família (1) corrigida** (`VMATCH`): a memória compara a palavra em trânsito com o pedido pelo endereço NÃO traduzido do núcleo (`ipv`
  guardado junto com `ipa`); `ipv_ok` é zerado a cada possível mudança da tradução (`i_vchg`: qualquer escrita de I/O, escrita de banco da
  MegaRAM, troca de modo nativo ou da MMU), e então a palavra é pedida de novo. Mesmas contagens de clocks.
- **Família (3), primeira etapa — pré-decodificação de tamanho:** cada byte da fila recebe, quando a palavra chega, o tamanho de uma
  instrução da página principal / CB / DD-FD que comece nele (`plf`: 2 bytes bastam; o último byte da palavra é completado quando chega a
  seguinte). O estágio A lê o tamanho num registrador indexado por `apos` (o início do laço deixa de ser mainc_q + prefixos); páginas ED
  continuam pelo decodificador. Verificação em simulação: o tamanho pré-decodificado é comparado com o decodificado a cada instrução;
  regressão rápida, 50 programas Z80 aleatórios e benchmarks: idênticos, mesmas contagens. Pacote do Gowin: `gowin/rev12c_st43`.
- **REV12e — tamanho e próxima posição em registradores:** o tamanho pré-decodificado da instrução de A (`alen_q`) e a posição da seguinte
  (`nq` = posição + tamanho) são carregados junto com A: o tamanho é consultado em paralelo nas posições candidatas (todas vindas de
  registradores: `cpos`, `alo`, `nq`; o dado da busca é pré-decodificado direto) e escolhido no fim. O laço do estágio A começa num
  flip-flop, sem o mux de 32 entradas nem o somador. Depois de uma instrução ED, o tamanho é consultado em as = 0. Gowin: **41,06 MHz**
  (TNS −1060 → −68,7; 757 → 133 caminhos).
- **REV12f — últimos três caminhos:** (1) ED: `apf` = posição + prefixos registrado; a próxima posição de uma instrução ED é `apf + edl_q`
  (uma soma só, sem o mux de `clen_rawa`); (2) as flags adiantadas de X3 não esperam mais o teste de desvio errado em M (`br_fm`; nesse caso
  as instruções mais novas são descartadas de qualquer jeito); (3) o endereço da cache de instruções não espera a comparação de invalidação
  de código automodificável nem o `ready` da cache (se bloqueiam o pedido, a cache não o aceita). Verificação: 4 sementes R8032, 6 Z80
  aleatórias, regressão rápida completa, benchmarks e CPI idênticos (mais um teste de simulação: a posição nova é comparada com
  posição + tamanho a cada instrução).
- **Gowin REV12f: 43,202 MHz a 43,2 MHz, sem violações de setup nem de hold** (folga do pior caminho 0,001 ns: tamanho ED → ROM de
  micro-operações / janela). Lógica 72 %, BSRAM 46/46.
- **Placa (06/12/2026, 15:47): self-test REV12f a 43,2 MHz (`gowin/rev12f_st43/impl/impl/pnr/impl.fs`): 14/14 OK.** Sieve nativo
  608.979 clocks = **14,1 ms** (REV11 a 36 MHz: 16,9 ms; 1,20×); CRC-16 166.165, bubble 61.952, fib(16) 92.871, cópia 174.733,
  multiplicação 65.129 clocks. Sieve Z80 34.174.700 clocks = 0,791 s (o mesmo tempo da REV11: tempo Z80 exato); sieve nativo
  **56,11× o modo Z80 e 9,05× o modo R800**. A REV12f é a nova base estável.

## REV12g (06/12/2026): sistema de memória e folga no estágio A

- **Preenchimento de linha em rajada:** a cache pede as 4 palavras da linha num pedido só; a SDRAM recebe um READ por clock (mesma linha
  aberta). Uma falha de cache caiu de ~28 para ~12 clocks.
- **Leitura especulativa da cache de dados:** o load em X3 oferece o endereço da sua palavra (traduzido por uma cópia do mapeador); num clock em
  que a porta de leitura da cache está livre, a palavra e a tag são lidas. No primeiro clock do load em M, um acerto é respondido na hora (sem o
  clock de espera). Só em modo nativo, MMU desligada, sem cruzar palavra; cancelada se houver escrita de mapeador / modo no mesmo clock.
- **Estágio A:** a próxima posição de uma instrução ED também é um registrador (somada no clock em que a ROM do decodificador sai).
- **Clock padrão:** cartucho 42,95 MHz e self-test 43,2 MHz (CPT 12); 35,8 / 36 MHz ficam em `--clk36` (`R8032_CLK36` / `R8032_ST36`).
- Simulação: sieve 614.721 → 580.818 (−5,5 %), bubble −7 %, fib −5,3 %, cópia −12,4 %, CRC −1,4 %; programas aleatórios com e sem a
  especulação dão o mesmo estado final. Gowin: **43,47 MHz** (folga +0,141 ns), lógica 75 %.
- **Placa (06/12/2026, 19:07): 14/14 a 43,2 MHz.** Sieve nativo 574.249 clocks = 13,3 ms (REV12f: 608.979); **59,51× o modo Z80 e 9,57× o
  modo R800**; cópia de memória −9 %, bubble −7 %, fib −5 %.

## REV12h–REV12k (06–07/12/2026): mini-FPU BCD

- **Unidade nova** `modulos/08_fpu/bcd/rtl/fpu_bcd.v`: pilha ST0–ST7 de doubles do MSX (BCD, 14 dígitos), as quatro operações com
  arredondamento correto ao 14º dígito (metade para o par), FCOM/FCOPP, FLD/FXCH/FSTP STn, FCHS, FABS, FLD1, FLDZ, FINIT, FLDM/FSTM/FSPM (HL),
  FSTSW, FSAVE/FRSTR. **Mesmos opcodes e comandos da FPU do R8064**: o programa roda igual no R8064 (lá em binário, podendo diferir no último dígito).
- As outras instruções de FPU do R8064 (raiz, FRINT, transcendentais, constantes além de 0 e 1, cargas/gravações binárias e inteiras) são opcodes
  ED indefinidos no R8032: NOP de 2 bytes, ou causa 7 com CR14.TE = 1 (emulação por software). 76 ids reservados.
- Especiais: um zero só; overflow → OE + PE e ±0,99999999999999E+63; underflow → UE + PE e 0; x/0 → ZE e ±máximo; 0/0 → IE e o indefinido
  FFFFFFFFFFFFFFFF.
- Hardware: um somador BCD de 16 dígitos (cadeia de carry binária com +6), controle dígito a dígito; FADD 4–25 clocks, FMUL média 23 / máx. 146,
  FDIV média 21 / máx. 157. Yosys: ~2.950 LUT + 580 ALU.
- Verificação: unidade contra o modelo (`bcd_model.py`, aritmética racional exata) em ~300 mil comandos (inclui empates, cancelamento, limites);
  núcleo com programas aleatórios com FPU (`FPU_PESO=80`), regressão rápida completa, montador R8032AS (forms da FPU de volta, todos os testes OK).
- Self-test: 15º teste, soma harmônica 1/1 + … + 1/200 em BCD (H(200) = 5,8780309481215).
- **Correção (achada pela simulação do self-test):** os comandos da FPU eram disparados em X1, inclusive no caminho especulativo depois de um
  desvio ainda não resolvido (o FLD1 do topo do laço rodava uma vez a mais depois do DJNZ). Como a FPU tem estado, agora os uops da FPU só agem
  quando ENTRAM em M (em ordem; um desvio resolvido em M mata X3, uma exceção em M mata a instrução); os operandos (A e n) vão junto pelo
  pipeline (fa_x2/x3, fn_x2/x3) e a FPU tem latches de resultado próprios (fpd, fp_q0, fp_q1), separados de MUL/DIV. Self-test simulado:
  FPU OK, 28.881 clocks.
- **Gowin com a FPU (REV12i, unidade paralela):** cabe (lógica 91 %), mas Fmax **36,3 MHz** a 43,2 MHz (congestionamento: os caminhos do
  núcleo ficaram mais longos; e um caminho da FPU, arredondamento → wd). **REV12j:** versão compacta de 4 dígitos por clock
  (`fpu_bcd_compact.v`: 3 registradores de deslocamento de 16 dígitos, somador BCD de 4 dígitos; FMUL ~250 e FDIV ~500 clocks em média; Yosys
  2.180 LUT + 390 ALU): lógica 86 %, Fmax **39,9 MHz** — ainda não fecha 43,2. Self-test simulado com ela: FPU OK, 133.175 clocks.
- **REV12k (escolha: a opção mais rápida na prática):** FPU paralela (rápida) e clock padrão de volta a **35,8 MHz (cartucho) / 36 MHz
  (self-test)**, CPT 10. 43 MHz: `--clk43` (`R8032_CLK43` / `R8032_ST43`) com `--nofpu` (`R8032_NO_FPU`) = REV12g. Pacotes do Gowin:
  `gowin/rev12k_st36` e `gowin/rev12k_cart36`.

## REV12l–REV12o (07/12/2026): tentativa de 43 MHz com FPU e fechamento em 28,64 MHz

- **REV12l (FPU compacta a 43,2 MHz, opções do Gowin):** padrão 39,88 MHz; Place Option 1: 40,38 MHz (−1,6 ns no pior caminho);
  Place 2 + Route 1: 30,85 MHz (congestionado, 26 min de roteamento). As opções do Gowin não fecham 43,2 MHz.
- **REV12m (temporização, mesmas contagens de clocks):** (1) a memória compara a palavra em trânsito com os dois candidatos do endereço de
  busca (`fa` e o destino do flush, `i_vx`) e escolhe depois, em vez de comparar o endereço já multiplexado por `flush_qf` (`VMATCH = 2`); o
  `flush_qf` saiu dos piores caminhos; (2) o seletor do adiantamento de flags de X3 (`fw_x3`) e a fonte do carry (`ck_x3`) são decodificados
  quando o uop entra em X3. Regressão completa OK, benchmarks idênticos à REV12g. Gowin (FPU compacta, 43,2 MHz): **38,64 MHz** — o
  caminho restante é X3 → carry de X2 → ALU de X2 → bypass para o somador de endereço/destino em X1 → `tgt_x2` (três somadores no mesmo
  clock), com o FPGA a 91 % dos CLS.
- **Decisão: clock seguro de 28,64 MHz** (cartucho, CPT 8, 14,31818 × 2) e 27 MHz no self-test (`--clk28`).
- **Placa (07/12/2026, 19:32): REV12n (FPU rápida + REV12m) a 27 MHz: 15/15 OK.** Gowin: Fmax 33,61 MHz (folga de 24 % a 27 MHz e de 17 %
  a 28,64 MHz), lógica 91 %. Sieve nativo 583.710 clocks = 21,6 ms; FPU (soma harmônica) 28.879 clocks; sieve Z80 22.783.165 clocks (8/12 da
  contagem a CPT 12: tempo Z80 exato); sieve nativo **39,03× o modo Z80 e 6,70× o modo R800**. O sieve no modo R800 (3.913.543 clocks) fica
  ~6,7 % acima do tempo de um R800 real a CPT 8 (piso de 4 clocks por ciclo R800), como na REV8.
- **Self-test:** a linha "native sieve speed" lia as posições antigas da tabela depois da entrada do teste da FPU (imprimia 0,04× / 39,03×);
  corrigido (`TZ80` = teste 13, `TR800` = teste 14).
- **Auditoria do cartucho:** nenhum bloco grande sem uso (núcleo ~9 mil LUT, FPU rápida ~3 mil, caches ~1,3 mil, MMU ~670, SDRAM + árbitro
  ~800, divisor ~560, mapper + MegaRAM ~440, governador ~310, FIFO ~200). Sem uso no cartucho, mas pequenos: pausa do VDP no modo R800
  (~25 LUT); a janela do slot e a `irq` externa já são eliminadas pela síntese.
- **REV12o: FPU compacta é o padrão** (`R8032_FPU_FAST` / `make_gowin_pkg.py --fpuf` escolhe a rápida). Latências medidas (12 mil comandos,
  0 erros): compacta FADD/FSUB 28, FMUL 264 (máx. 669), FDIV 552 (máx. 982) clocks; rápida 18 / 67 / 79. Mesmo a compacta fica ~10× mais
  rápida que o math-pack em software rodando no próprio R8032. Pacotes do Gowin: `gowin/rev12o_st27` e `gowin/rev12o_cart28` (28,64 MHz).
- **Placa (07/12/2026, 20:24): REV12o (FPU compacta) a 27 MHz: 15/15 OK.** Gowin: Fmax 32,79 MHz (lógica 88 %, CLS 92 %). FPU (soma harmônica)
  133.175 clocks = 4,9 ms (igual à simulação; FPU rápida: 28.879); os outros testes com os mesmos clocks da REV12n; linha de velocidade
  corrigida: **39,03× o modo Z80 e 6,70× o modo R800**.

## REV12p (07/12/2026): 35,8 / 36 MHz com a FPU compacta

- Mesmo RTL da REV12o (FPU compacta, correções da REV12m, declaração de `ic_mbst`/`dc_mbst` antes das caches), clock de volta a CPT 10:
  cartucho **35,7955 MHz**, self-test **36 MHz** (o padrão do RTL; pacotes `gowin/rev12p_cart36` e `gowin/rev12p_st36`).
- **Gowin (self-test a 36 MHz): Fmax 37,95 MHz**, pior caminho +1,43 ns, lógica 87 %, CLS 92 % (com a meta de 27 MHz a mesma lógica dava 32,8 MHz:
  o Gowin só se esforça até a meta).
- **Placa (07/12/2026, 21:10): 15/15 a 36 MHz.** Sieve nativo 582.591 clocks = **16,2 ms** (REV12o a 27 MHz: 21,6 ms; 1,33×); FPU 133.185 clocks
  = 3,7 ms; sieve Z80 28.478.895 clocks (10/12 da contagem a CPT 12: tempo Z80 exato); sieve R800 4.704.656 clocks; sieve nativo
  **48,88× o modo Z80 e 8,07× o modo R800**. A REV12p é a nova base estável.

## REV12q (08/12/2026): janela de 16 KB do MSX na placa própria do R8032

- **Topo novo `r8032_cart2_top`** (placa de cartucho do R8032): os sinais da V9968 nos mesmos pinos, mais A8–A15 (pinos 51–56, 25, 26), /SLTSL
  (pino 20) e o LED de atividade (pino 79; aceso ~60 ms a cada acesso do MSX às portas ou à janela). O OE dos conversores vai ao terra na placa;
  sem pinos de observação. Arquivo de pinos `tangnano20k_cart2.cst`; pacote `make_gowin_pkg.py --top=cart2` (`gowin/rev12q_cart2_36`).
  Não é compatível pino a pino com a V9968 (lá o pino 20 é o OE): um bitstream por placa; o da V9968 funciona na placa nova, sem a janela.
- **Janela do MSX** (`r8032_slot_win`): 8000h–BFFFh do slot do cartucho = o buffer de troca de 16 KB, sem WAIT (leitura ~3 clocks depois de
  /RD sincronizado, ~85 ns a 35,8 MHz). Vale só enquanto o MSX é dono da janela (WINDOW = 1); com o R8032 dono, leitura dá FFh e escrita é
  ignorada. Fora da página 2 ou sem /SLTSL o cartucho não dirige o barramento. A linha de direção (e /BUSDIR) acompanha as leituras da janela.
- **O núcleo enxerga o buffer** em 800000h–FFFFFFh físico (espelhado a cada 16 KB; `r8032_memsys` XB = 1): acesso de dados de 32 bits com
  byte-enables, fora da cache, 1 clock de acesso + ack (MMU desligada ou endereço traduzido). Busca de instruções lá não é suportada.
- **Porta EDh** lê 57h ('W') na placa nova (0 nas outras). O monitor detecta e responde HELLO com features 07h (b0 janela); WPUT/WGET
  copiam entre a janela e a SDRAM pela CPU (LDL de 32 bits), com CRC.
- **Simulação:** `tb_cart2_win` (MSX com ciclos de memória Z80 na janela + portas): HELLO 07h, MSX enche a janela, WPUT 256 bytes → SDRAM com
  CRC certo, WGET SDRAM → janela lida pelo MSX, leitura com o R8032 dono, barramento solto fora da janela: OK. Regressão rápida e
  `tb_cart_mon` (V9968, as duas partes) OK. O caminho com a MMU ligada (endereço traduzido para 800000h) ainda não tem teste próprio.

## REV12r (09/12/2026): FLN e FATN na mini-FPU

- **Instruções:** FLN (ST0 := ln ST0, ED 93, id 52) e FATN (ST0 := atan ST0, radianos, ED BC 44, id 296), as codificações do R8064. Só na
  unidade compacta (padrão); a rápida (`R8032_FPU_FAST`) responde com o valor indefinido e IE. Montador R8032AS: `FLN`, `FLN ST0`, `FATN`,
  `FATN ST0`; Apêndice C regenerado (FLN saiu da lista de ids reservados).
- **Algoritmo** (`08_fpu/bcd/ref/bcd_trans.py`, modelo passo a passo do hardware): ln por pseudodivisão decimal (v × (1 ± 10^-k), v em [0,2; 2),
  resíduo escalado por 10^j para manter a precisão perto de x = 1) + e'·ln 10 por tabela e o FADD da unidade; atan por vetorização ((X, Y)
  girado por atan 10^-k; |x| ≥ 1: π/2 − atan(1/|x|), com Y = 1,0 representado como registrador 0 + marca quando 1 ≤ |x| < 5). Soma das
  constantes por Horner (dígito de vai-um guardado). ROM de 56 constantes de 16 dígitos (`gen_trans_rom.py`).
- **Precisão:** até 0,7 ulp, cerca de 98 % corretamente arredondados (referência de 60 dígitos, valores aleatórios e de borda).
- **Latência (clocks, unidade):** FLN média ~680 (máx. ~1.560), FATN ~930 (máx. ~3.400).
- **Hardware:** operando X = Q e destino Q no passo do somador, constante "1 no dígito p" (generaliza o arredondamento), cópias para B, deslocamento
  com zeros e dígito de arredondamento, registrador D (16 dígitos de contagem). Yosys (unidade sozinha): ~3.740 LUT + 615 ALU (antes ~2.170 +
  388).
- **Verificação:** unidade contra o modelo bit a bit (~92 mil comandos FLN/FATN + sequências mistas + vetores antigos: 0 erros); núcleo com
  programas aleatórios com FLN/FATN (`FPU_PESO=80`, 10 sementes, passo a passo e livre: OK); vetores `sim_r32/vec` regerados (ED 93 deixou de
  ser opcode indefinido); regressão rápida OK; montador (`run_tests.sh`) OK.
- **Autoteste:** 16º teste "BCD FPU FLN/FATN x16" (8 FLN + 8 FATN; HL = XOR das palavras dos resultados, esperado 2F39h). Simulado no SoC
  completo: OK, 18.635 clocks para as 16 operações (com as cargas e gravações).
- **Gowin:** pacotes `gowin/rev12r_st36` e `gowin/rev12r_cart2_36` (ocupação e Fmax ainda não medidos).

## Medida (09/12/2026): código escrito para o R8032 × o mesmo algoritmo em código Z80

Os seis benchmarks de `13_soc/sim/bench/bench.asm` reescritos com instruções do R8032 (`bench/bench32_1..6.asm` → `b21..b26.hex`: operações de
16/32 bits em qualquer par, LDL de 32 bits, DJNZW, MLTUB/MLTUW), mesmo trabalho e mesmo RESULT; SoC completo, modo nativo, clocks (`tb_bench`):

| Benchmark | Código Z80 | Código R8032 | Ganho |
| --- | --- | --- | --- |
| Crivo (8.190) | 580.818 | 412.545 | 1,41× |
| CRC-16 bit a bit (1 KB) | 143.356 | 126.728 | 1,13× |
| Bubble sort 64 + soma ponderada | 57.628 | 45.142 | 1,28× |
| fib(16) recursivo | 87.900 | 87.900 | 1,00× |
| Cópia 6 KB + soma | 113.361 | 68.653 | 1,65× |
| 256 multiplicações 16×16 | 62.216 | 5.673 | 10,97× |

Média geométrica 1,83× (1,28× sem a multiplicação). As instruções ED custam 2 clocks ou mais, então trocar várias instruções Z80 de 1 clock
por uma ED rende pouco; o ganho grande vem do que o Z80 não tem (multiplicação, divisão, FPU) e de mover 32 bits por vez.

## Medida (09/12/2026): Dhrystone 2.1

Dhrystone 2.1 original (`13_soc/sim/dhry/`: `dhry_1.c`/`dhry_2.c`/`dhry.h`; só as definições K&R viraram ANSI, que o SDCC 4.2 exige,
e o `main` foi trocado por um que marca o início em 80h, roda N voltas e confere os valores finais → RESULT=600Dh). Compilado com
`sdcc -mz80 --opt-code-speed` — **código Z80 puro** (não existe compilador C com as extensões do R8032). O mesmo binário roda nos três
modos do SoC (`build.py` só muda o cabeçalho de troca de modo); clocks de 36 MHz medidos no `tb_bench` entre o início e o fim:

| Modo | Voltas | Clocks | Clocks/volta | Dhrystones/s | DMIPS (÷1757) | Relativo ao Z80 |
| --- | --- | --- | --- | --- | --- | --- |
| Z80 (equivale a um Z80 de 3,58 MHz) | 10 | 2.327.949 | 232.795 | 155 | 0,088 | 1× |
| R800 (equivale ao R800 do turbo R) | 50 | 1.914.719 | 38.294 | 940 | 0,535 | 6,1× |
| Nativo, 36 MHz | 200 | 638.235 | 3.191 | 11.281 | **6,42** | **72,9×** |

No modo nativo: 250.860 instruções Z80, CPI 2,54 (12,0× o modo R800). Com código escrito para o R8032 os benchmarks acima ganharam 1,28×
(média sem a multiplicação); um compilador que usasse ponteiros e aritmética de 32 bits poderia levar o Dhrystone a algo como 8 DMIPS,
mas isso é estimativa, não medida. Reproduzir: `cd 13_soc/sim/dhry && python3 build.py` e
`vvp … tb_bench +hex=dhry/dn.hex +words=662 +exp=600d` (idem `dr`, `dz`).

## REV12s (09/12/2026): FLN / FATN viram opção de build

- **Gowin REV12r (self-test 36 MHz): não coube** — lógica 20.511/20.736 (99 %), CLS 100 %, erro PR0003 (99 LUTs sem lugar). A unidade com
  FLN/FATN tem ~1.600 LUT a mais que a compacta da REV12p.
- **Padrão volta à FPU compacta da REV12p** (`fpu_bcd_compact.v`, a que passou 15/15 na placa); FLN e FATN nela dão ST0 := indefinido, IE
  (+ SF com a pilha vazia), como na unidade rápida. A unidade com FLN/FATN virou `fpu_bcd_trans.v` (módulo `fpu_bcd_t`), escolhida com
  `R8032_FPU_TRANS` (`make_gowin_pkg.py --trans`); só cabe tirando outra coisa do SoC.
- **Self-test:** o teste 16 testa ln 2 primeiro; sem FLN/FATN no build imprime "(not in this build)" e conta como OK. Simulado (só o teste 16)
  nos dois builds: OK.
- Regressão rápida (`rt_core.sh`, vetores do núcleo com `R8032_FPU_TRANS`) OK; unidade padrão: 140 mil comandos sem erro; unidade com
  FLN/FATN: vetores mistos sem erro. Pacotes do Gowin: `gowin/rev12s_st36` e `gowin/rev12s_cart2_36` (caminhos com "/", corrigido).
- **Gowin `rev12s_st36` (com o caminho XB no self-test):** lógica 97 %, CLS 98 %, Fmax 36,02 MHz (folga +0,016 ns). Causa: o buffer de troca
  virou RAM (8 BSRAM em vez de 2) e empurrou o banco de registradores e uma via de cada cache para SSRAM. **`rev12s_st36b` (XB = 0 no
  self-test, parâmetro novo `XB` do `r8032_soc`): lógica 87 %, CLS 91 %, BSRAM 46/46, Fmax 36,52 MHz**, sem caminhos negativos.
- **Placa (09/12/2026, 19:37): `rev12s_st36b` a 36 MHz: 16/16 OK.** Sieve nativo 574.888 clocks = 16,0 ms (REV12p: 582.591); FPU (soma
  harmônica) 133.159; sieve Z80 28.478.923 (tempo Z80 exato); sieve R800 4.697.235; teste 16 "(not in this build)" OK (62.436 clocks: o
  tempo de enviar a nota pela UART); sieve nativo **49,53× o modo Z80 e 8,17× o modo R800**. A REV12s é a nova base estável.

## REV12t (09/12/2026): mini-FPU só com as operações básicas

- **Decisão:** a FPU do R8032 fica com as quatro operações, comparação, pilha e sinal, FLDM/FSTM/FSPM, FSTSW e FSAVE/FRSTR. FLN (ED 93) e FATN
  (ED BC 44) voltam a ser opcodes ED indefinidos (NOP de 2 bytes; causa 7 com CR14.TE = 1, para emulação): 76 ids reservados, como na REV12q.
- Revertidos os arquivos da REV12r no núcleo (ROMs de decodificação e microcódigo, vetores `sim_r32`), no montador (R8032AS / `r8isa.py`,
  Apêndice C), no self-test (volta a 15 testes) e na unidade (`fpu_bcd_compact.v` e `fpu_bcd.v` da REV12p, modelo sem FLN/FATN);
  `fpu_bcd_trans.v`, `bcd_trans.py`, `gen_trans_rom.py`, `gen_bvec_trans.py` e a opção `--trans` saíram (ficam no histórico do git, REV12r).
  Fica da REV12s: `XB` = 0 no self-test.
- **Tempos por instrução** (novo `13_soc/sim/fputime/gen.py`, SoC completo, modo nativo): FCHS / FABS / FINIT / FLD / FSTP / FLD1 / FLDZ 5,
  FXCH 6, FSTSW 9, FCOM / FCOPP 13, FADD / FSUB ≈33 (≤65), FMUL ≈269 (≤674), FDIV ≈557 (≤987) clocks.
- **Tabela completa das instruções de FPU do R8032 e do R8064** (flags IE…C3 e correspondência com C, P/V e Z, codificação, clocks):
  `docs/R8032_R8064_FPU.xlsx`.
- Verificação: regressão rápida OK; montador (`run_tests.sh`) OK; unidade compacta 20 mil comandos sem erro; self-test simulado (ID, ALU,
  FPU) OK. As ROMs regeneradas pelos scripts são idênticas às revertidas.
