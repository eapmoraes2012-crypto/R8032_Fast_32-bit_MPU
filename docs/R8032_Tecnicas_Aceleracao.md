# R8032 — Técnicas de aceleração

10/12/2026

## Resumo

O R8032 roda o mesmo código Z80 cerca de 4× mais rápido por clock que na REV1 e, a 36 MHz, faz **6,42 DMIPS**: 72,9× um Z80 de 3,58 MHz e 12,0× um R800. Na placa (Tang Nano 20K, REV12s), o crivo nativo leva 574.888 clocks = 16,0 ms, **49,5× o modo Z80 e 8,2× o modo R800**.

Os ganhos vêm de quatro frentes, todas sem mudar a ISA nem o tempo exato dos modos Z80/R800 (o governador continua contando T-states):

- **Menos clocks por instrução:** pipeline que emite uma micro-operação por clock, bypass entre estágios, fusão ALU + desvio, cadeias de micro-operações a 1 clock, flags adiantadas.
- **Front end que acompanha:** busca de 4 bytes por clock, retomada rápida após desvio, leitura antecipada das ROMs, tamanho de instrução pré-decodificado.
- **Memória:** caches de 4 KB com preenchimento em rajada e leitura especulativa da cache de dados.
- **Clock:** caminhos críticos cortados sem mudar nenhuma contagem de clocks, até 36 MHz (padrão) e 43,2 MHz (sem FPU).

Além disso, código escrito para as extensões de 32 bits do R8032 ganha mais 1,83× (média geométrica de seis programas) sobre o mesmo algoritmo em código Z80.

## Base: pipeline de 32 bits

O núcleo é um pipeline em ordem de 8 estágios com caminho de dados de 32 bits: banco de 64 registradores de 32 bits, ALU de 32 bits em dois estágios (2 × 16 bits em X2/X3), MUL 32×32→64 e DIV 64/32. Cada instrução Z80 vira uma ou mais micro-operações lidas de ROM.

![Pipeline do núcleo REV12s: 8 estágios, 3 bypasses](img/tecnicas_pipeline.png)

As setas em azul são os caminhos de adiantamento: sem eles, uma instrução dependente esperaria o resultado chegar a W, como na REV1.

## Front end: buscar e decodificar uma instrução por clock

O front end entrega a B uma instrução simples por clock em modo nativo. Na REV1 ele buscava 4 bytes a cada 2 clocks e levava 9 clocks para retomar após um desvio.

| Técnica | Rev. | Como funciona | Efeito medido |
| --- | --- | --- | --- |
| Busca encadeada | REV3 | No clock em que uma palavra chega, o núcleo já oferece o endereço seguinte; a I-cache aceita um acesso por clock (`B2B = 1`) e uma cópia do mapeador MSX traduz o próximo endereço em paralelo | 4 bytes por clock (antes 4 a cada 2) |
| Retomada após desvio | REV3 | O alvo é pedido no próprio clock do flush; a palavra em trânsito do caminho antigo é descartada (`FMATCH`) | 9 → 6 clocks até a 1ª micro-operação do alvo |
| Carga direta do dado da cache | REV3 | Com A vazio esperando a palavra que chega, a instrução entra em A sem passar pela fila | — |
| Segunda porta do alinhador | REV2 | Aponta para posição + tamanho: a próxima janela é capturada 1 clock antes | — |
| Captura só dos bytes necessários | REV2 | Tabela `mlen` por opcode: a instrução inteira na página principal, 3 bytes para ED, 4 para DD/FD | retomada mais rápida |
| Leitura antecipada das ROMs | REV4/REV6 | A ROM de controle e a 1ª micro-operação são lidas no clock em que a janela entra em A (`pre_ld`), também a partir do registrador de captura `win_q` | A passa a instrução a B em 1 clock (antes 2) |
| Índices calculados em A | REV4 | Os índices do banco de registradores saem de A na transferência (`idx_a`): B emite no clock em que recebe | B sem clock de registro |
| Decodificação ED antecipada | REV10 | O decodificador ED lê os bytes da janela no clock em que ela entra em A | ADDL / LDL HL,(DE): 3,06 → 2,12 clocks |
| Tamanho pré-decodificado | REV12c/e | Cada byte da fila recebe, quando chega, o tamanho de uma instrução que comece nele (`plf`); tamanho e próxima posição ficam em registradores (`alen_q`, `nq`) | laço do estágio A começa num flip-flop; mesmos clocks |
| Predição de desvios | REV2 | Pilha de retornos de 16 entradas com *checkpoint* por desvio; repetição de LDIR/CPIR/INIR/OTIR prevista; "skip suave" de CALL cc / RET cc falsos | fib(16): 4.064 → 1.597 redirecionamentos |

O front end caiu de 20–34 % do tempo (REV2) para 10–20 % (REV3). Com a leitura antecipada (REV4), um laço de NOPs ou de LD A,B dependentes roda a 1,18 clock por instrução (REV3: 2,12).

## Execução: uma micro-operação por clock

Em modo nativo, uma instrução simples sai 1 clock depois da anterior, dependa dela ou não; na REV1 eram 4 clocks entre micro-operações. As técnicas abaixo tiraram, uma a uma, as esperas entre instruções dependentes.

| Técnica | Rev. | Como funciona | Efeito medido |
| --- | --- | --- | --- |
| Fusão de escrita parcial | REV2 | O resultado de 8/16 bits é fundido com o valor antigo do registrador já em X3, e o valor fundido é adiantado | LD A,B dependentes: 6,84 → 2,18 clocks |
| Adiantamento a partir de X3 e de M | REV2 | B recebe a próxima instrução no clock da emissão; o valor de um load é adiantado já em M | load → uso 5 → 4 clocks |
| Piso de 1 clock + bypass em X1 | REV4 | A micro-operação emitida 1 clock depois da produtora recebe em X1 o valor completo que esta calcula em X2 (`x2_mrg`), com as mesmas transformações da leitura do banco | NOP, LD A,B, ADD HL,BC: 2,12 → 1,18 clock |
| Loads com idade | REV4 | O bloqueio de uso de load guarda os 3 últimos destinos com sua idade | necessário para o piso de 1 clock |
| Fusão ALU + desvio | REV6 | Uma instrução de uma micro-operação seguida de JR cc / JP cc sai como uma só; o desvio é resolvido em M com o F registrado | crivo 1,21×, fib 1,25× (com as cadeias) |
| Cadeias a 1 clock | REV6 | Segunda porta da ROM de micro-operações, sempre com a próxima micro-operação da cadeia; seus índices são registrados na emissão | PUSH+POP 3,43 → 2,49; CALLL+RETL 7,01 → 4,59 |
| Flags adiantadas | REV10/12 | ADC/SBC, RL/RR e DAA logo após quem muda flags recebem C, H e N de X3 (só de escritores de 8/16 bits) | 2 → 1 clock |
| Load-use em 3 clocks | REV10 | Bypass de M para X1 (`zm_*`) para o valor de load, IN e MUL/DIV; não alimenta os somadores de endereço (REV11) | 4 → 3 clocks |
| Repetição prevista e skip suave | REV2 | LDIR & cia. não esvaziam o front end a cada iteração; um CALL cc / RET cc falso descarta só as próprias micro-operações | — |

Uma opção estudada e descartada foi a emissão dupla (duas instruções por clock): o rastreamento dos seis benchmarks deu só 1,02× de ganho máximo, porque quase toda instrução Z80 depende da anterior por A ou F. A fusão, as cadeias a 1 clock e as flags adiantadas, apontadas pelo mesmo estudo (1,07–1,10× cada), renderam mais com muito menos hardware.

## Memória: caches que respondem no mesmo clock

O núcleo fala com a SDRAM através de duas caches de mapeamento direto de 4 KB (instruções e dados), linhas de 16 bytes, e de um árbitro de 32 bits. Uma falha de cache custa \~12 clocks desde a REV12g (antes \~28).

| Técnica | Rev. | Como funciona | Efeito medido |
| --- | --- | --- | --- |
| Acerto confirmado no clock da resposta | REV2 | Um acerto de leitura é confirmado no clock em que a cache responde | load → uso 5 → 4 clocks |
| Store em 1 clock | REV2 | Um store aceito pela cache é confirmado no mesmo clock | store ocupa 1 clock em M |
| I-cache de 1 acesso por clock | REV3 | Pedidos encadeados, sem clock de retirada | busca de 4 bytes por clock |
| Preenchimento em rajada | REV12g | A cache pede as 4 palavras da linha num pedido só; a SDRAM recebe um READ por clock na mesma linha aberta | falha \~28 → \~12 clocks; cópia de memória −12,4 % |
| Leitura especulativa da D-cache | REV12g | O load em X3 oferece o endereço (traduzido por uma cópia do mapeador); se a porta está livre, palavra e tag são lidas antes, e um acerto é respondido no 1º clock em M | sem o clock de espera do load; crivo −5,5 % |
| Comparação pelo endereço virtual (`VMATCH`) | REV12/12m | A palavra em trânsito é comparada com o pedido pelo endereço não traduzido do núcleo, e com os dois candidatos (`fa` e o destino do flush); qualquer mudança de tradução invalida a comparação | tira o mapeador do caminho crítico; mesmos clocks |

A leitura especulativa só vale em modo nativo, com a MMU desligada e sem cruzar palavra; uma escrita de mapeador ou de modo no mesmo clock a cancela. Na placa, a REV12g deu −9 % na cópia de memória, −7 % no bubble sort e −5 % no fib(16).

## Extensões da ISA: código escrito para o R8032

Reescritos com as extensões de 32 bits, seis programas ficam em média **1,83×** mais rápidos que o mesmo algoritmo em código Z80, no mesmo R8032 (simulação do SoC, REV12r). O ganho vem de fazer em uma instrução o que o Z80 faz em várias:

- **Registradores e operações de 32 bits** (formas L: ADDL, LDL, LDL imediato de 32 bits): um contador ou ponteiro de 32 bits numa instrução, em vez de pares de 16 bits com carry.
- **Endereçamento (rr) com o registrador de 32 bits inteiro** e endereços absolutos de 4 bytes: dados além de 64 KB sem troca de página.
- **CALLL / RETL, JRW**: chamadas e desvios longos.
- **MLTUL / MLTSL** (DE:AX ← AX × rr, 64 bits) e **DIVUL / DIVSL** (64/32): multiplicação e divisão em hardware.
- **Mini-FPU BCD** (FADD/FSUB/FMUL/FDIV no formato double do MSX): cerca de 10× mais rápida que as rotinas do math-pack rodando no próprio R8032.

| Programa | Código Z80 (clocks) | Código R8032 (clocks) | Ganho |
| --- | --- | --- | --- |
| Multiplicação 16×16 ×256 | 62.216 | 5.673 | 10,97× |
| Cópia de memória | 113.361 | 68.653 | 1,65× |
| Crivo | 580.818 | 412.545 | 1,41× |
| Bubble sort | 57.628 | 45.142 | 1,28× |
| CRC-16 | 143.356 | 126.728 | 1,13× |
| fib(16) | 87.900 | 87.900 | 1,00× |

Sem a multiplicação, a média geométrica é 1,28×. Não há compilador C que gere as extensões: o Dhrystone (seção Resultados) foi medido com código Z80 do SDCC.

## Clock: caminhos mais curtos sem mudar os clocks

O clock sobe só se cada caminho entre dois flip-flops cabe no período; o R8032 encurtou os seus sem mudar nenhuma contagem de clocks (benchmarks e CPI idênticos a cada passo). O clock é sempre múltiplo de 3,58 MHz (CPT = clocks por T-state do Z80), para o governador manter o tempo exato dos modos Z80 e R800.

Quatro truques se repetem:

1. **Calcular para todos os candidatos e escolher no fim** (especulação): prefixos, ROM de controle e endereço da micro-operação são calculados em paralelo para as janelas candidatas, e a escolha vem depois da decisão de carga (REV5, REV12); a memória compara a palavra em trânsito com os dois endereços possíveis (REV12m).
2. **Guardar em registrador o que antes era calculado no caminho**: `fa + 4` (`fa4`), o tamanho ED (`edl_q`), prefixos somados uma vez (`pfxa`), tamanho e próxima posição da instrução de A (`alen_q`, `nq`), seletores de flags decodificados na entrada de X3 (`fw_x3`, `ck_x3`).
3. **Copiar lógica para separar destinos**: cópias do mapeador MSX para a busca, cópia privada de `flush_q` (`flush_qf`), campo de tamanho da ROM de controle como LUT em vez de BSRAM (2,3 ns de clock-to-out a menos).
4. **Tirar do caminho o que não precisa estar lá**: o bypass M → X1 não alimenta os somadores de endereço; as flags adiantadas não esperam o teste de desvio errado (`br_fm`); o endereço da I-cache não espera a comparação de código automodificável.

| Rev. | Clock na placa | Fmax (Gowin) | O que mudou no tempo |
| --- | --- | --- | --- |
| REV12s | 36 MHz, 16/16 | 36,52 MHz | `XB` = 0 no self-test: buffer volta a 2 BSRAM (lógica 97 % → 87 %) |
| REV12f/g | 43,2 MHz, 14/14 (sem FPU) | 43,20 / 43,47 MHz | `apf`, `br_fm`, endereço da I-cache antecipado |
| REV12e | — | 41,06 MHz | tamanho e próxima posição em registradores |
| REV12 | — | 37,17 MHz | janela ED candidata, `pfxa`, `VMATCH` |
| REV11 | 36 MHz, 14/14 | 36,00 MHz | `clen` em LUT, `flush_qf`, bypass fora dos somadores |
| REV8–10 | 27 MHz, 14/14 | 34,96 MHz (REV10) | núcleo REV6 passa a 27 MHz; a 43 MHz falhava por tempo |
| REV5b | 43,2 MHz, 14/14 | 32,9 MHz | `edl_q`, `fa4`; 57 MHz falhou na placa |

O nextpnr foi otimista em toda a série (62–67 MHz para o que o Gowin dava 33 MHz); desde a REV11 as decisões de clock seguem o relatório do Gowin. Com a mini-FPU compacta o Gowin chega a 38–40 MHz (não fecha 43,2), por isso o padrão é 36 MHz; 43,2 MHz fica para o build sem FPU.

## Resultados medidos

O mesmo crivo em código Z80 caiu de 2,31 milhões para 581 mil clocks entre a REV1 e a REV12g; desde então as mudanças foram de clock e de área, não de clocks por instrução.

![Crivo de 8.190 posições por revisão, REV1–REV12g](img/tecnicas_crivo_por_rev.png)

Em tempo, na placa, o crivo nativo levou 18,3 ms na REV5b (43,2 MHz), 14,1 ms na REV12f e 13,3 ms na REV12g (43,2 MHz, sem FPU) e 16,0 ms na REV12s (36 MHz, com FPU).

**Dhrystone 2.1** (SDCC, código Z80 puro, o mesmo binário nos três modos, 36 MHz, REV12s):

| Modo | Clocks por volta | Dhrystones/s | DMIPS |
| --- | --- | --- | --- |
| Nativo | 3.191 | 11.281 | 6,42 |
| R800 | 38.294 | 940 | 0,535 |
| Z80 (3,58 MHz) | 232.795 | 155 | 0,088 |

**Limites que restam:** cerca de 6 clocks de retomada após um desvio mal previsto (dominam CRC e multiplicação); instruções ED a 2 clocks; uso de load a 3 clocks; e o FPGA cheio (87 % da lógica e 46/46 BSRAM), que limita o que ainda cabe sem tirar outra coisa.

## Fontes

- `docs/R8032_Otimizacoes.md` (REV2–REV6, estudo de emissão dupla) e `docs/R8032_Mudancas.md` (REV8–REV12t), repositório R8032\_Fast\_32-bit\_MPU
- Medidas de placa: self-tests na Tang Nano 20K; Dhrystone e benchmarks de código R8032: `13_soc/sim/dhry/` e `13_soc/sim/bench/`
