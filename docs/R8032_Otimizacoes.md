# R8032-REV2 a REV5 — otimização de ciclos por instrução e de clock

**Data:** 27/11/2026 · **Base:** R8032-REV1 · **Escopo:** núcleo `09_core_min/rtl/r8032_core_min.v` (+ `alu_core_s.v`, `r8032_decode.v`), subsistema de memória `13_soc/rtl/r8032_memsys.v` e microcódigo (`gen_z80_rom.py`, `gen_r32_rom.py`).

O conjunto de instruções, o comportamento arquitetural e a temporização exata dos modos Z80/R800 (governador) **não mudaram**. As otimizações valem no modo nativo. As do front end e do espaçamento de emissão estão desligadas nos modos governados (`gov_wait = 1`).

## Resultado

### Programas de benchmark

São seis programas Z80 compilados, rodando em modo nativo no SoC completo (`13_soc/sim/tb_bench.v`).

| Programa | Clocks REV1 | Clocks REV2 | Ganho |
| --- | --- | --- | --- |
| Crivo de Eratóstenes (8.190 posições) | 2.305.802 | 1.093.770 | 2,11× |
| CRC-16 bit a bit (1 KB) | 496.928 | 255.217 | 1,95× |
| Bubble sort (64 bytes) | 186.000 | 108.223 | 1,72× |
| Fibonacci recursivo fib(16) | 343.617 | 163.018 | 2,11× |
| Cópia de memória (LDIR + laço) | 415.667 | 206.930 | 2,01× |
| Multiplicação 16×16 por deslocamento | 178.111 | 105.983 | 1,68× |
| **Média geométrica** | | | **1,92×** |

### Laços de uma instrução

Medidos com `13_soc/sim/tb_wait.v`. Os valores são clocks por instrução.

| Laço | REV1 | REV2 |
| --- | --- | --- |
| NOP | 4,12 | 2,18 |
| LD A,B (cada um depende do anterior) | 6,84 | 2,18 |
| ADD HL,BC (dependentes) | 6,65 | 2,18 |
| ADDL HL,BC | 5,06 | 3,12 |
| LDL HL,(DE) | 6,84 | 3,12 |
| LDL (BC),HL | 5,88 | 3,88 |
| PUSH BC + POP DE | 13,18 | 4,46 |
| CALL + RET | 15,15 | 6,89 |
| CALLL + RETL | 26,94 | 11,66 |

### Custo

| Item | REV1 | REV2 |
| --- | --- | --- |
| LUTs (Yosys) | 9.167 | 11.958 |
| Flip-flops | 5.817 | 6.102 |
| BSRAM | 39 | 39 |
| Ocupação de LUT4 no nextpnr | 60 % | 73 % |
| Fmax roteado no nextpnr | 103,6 MHz | 51,2 MHz |

A REV2 passa em 42,95 MHz com cerca de 3,9 ns de folga e sem violações de hold. A margem de frequência da REV1 foi trocada por menos clocks, porque o clock do cartucho é fixo em 42,95 MHz pela temporização do MSX. A opção de 57,27 MHz (`R8032_CLK57`) deixa de fechar.

## Otimizações (marcadas OPT1–OPT15 nos comentários do RTL)

| # | O que mudou | Efeito |
| --- | --- | --- |
| 1 | O resultado parcial (8/16 bits, byte alto) é fundido com o valor antigo do registrador já em X3, e o valor fundido é o que se adianta. O operando "destino antigo" (porta D) também passou a ser adiantado. | Acabou o bloqueio por escrita parcial: LD A,B e ADD HL,BC deixam de esperar o estágio W. |
| 2 | Adiantamento a partir de X3; B recebe a próxima instrução no clock em que a atual é emitida; B emite 1 clock depois de carregado. | Espaçamento de 4 para 3 clocks. |
| 3 | Segunda porta do alinhador, apontando para a próxima instrução (posição + tamanho). | A janela seguinte é capturada 1 clock mais cedo. |
| 4 | O espaçamento após um load só se aplica quando há dependência real. A escrita é confirmada a partir de um registrador. Um store pode gravar seu endereço de volta num registrador. | PUSH, CALL e RST passam a ter uma micro-operação a menos. |
| 5 | Um acerto de leitura na cache é confirmado no clock em que a cache responde. O valor do load é fundido e adiantado já em M. | Load→uso em 4 clocks (antes 5). |
| 6 | Predição da repetição de LDIR, CPIR, INIR, OTIR e das formas decrescentes (alvo = a própria instrução). | As iterações deixam de esvaziar o front end. |
| 7 | Micro-operações saem a cada 2 clocks. O carry de ADC/SBC passa a ser lido em X2. A próxima micro-operação da cadeia é lida da ROM no clock da emissão. | — |
| 8 | Cargas diretas no estágio A a partir do alinhador, sem passar por `win_q`. Instruções da página principal vão para B assim que o tamanho é conhecido. | Uma instrução a cada 2 clocks. |
| 9 | Resultado completo da ALU já em X2, usado só para adiantamento. | Operações dependentes também a cada 2 clocks. |
| 10 | Um store aceito pela cache é confirmado no mesmo clock. | O store ocupa 1 clock em M. |
| 11 | O id do decodificador ED é usado em +1 clock (a REV1 registrava de novo). | Uma instrução ED a cada 3 clocks (antes 4). |
| 12 | A captura exige só os bytes necessários: a instrução inteira na página principal (tabela `mlen`, gerada de `mainctrl.mem` por `sim/gen_mainlen.py`), 3 bytes para ED, 4 para DD/FD ou prefixo de banco. | Retomada mais rápida após um desvio. |
| 13 | Pilha de retornos da predição com 16 entradas (antes 4). | — |
| 14 | "Skip suave": um desvio tomado e não previsto cujo alvo é a instrução seguinte (o SKIP de CALL cc/RET cc com condição falsa) não esvazia o front end; só as micro-operações restantes daquela instrução são descartadas. | — |
| 15 | *Checkpoint* da pilha de retornos junto com cada desvio, restaurado num erro de predição; um RET cc tomado também desempilha. | Fibonacci: de 4.064 para 1.597 redirecionamentos. |

## Limites que restam

- **Emissão:** no máximo 1 micro-operação a cada 2 clocks. O índice dos registradores é registrado antes da leitura do banco, e a ALU tem dois estágios.
- **Busca:** 2 bytes por clock. A cache de instruções aceita um pedido a cada 2 clocks, o que limita instruções longas como LDL imediato (7 bytes).
- **Load:** custa 1 clock extra em M, porque a leitura da cache é síncrona.
- **Erro de predição:** cerca de 9 clocks. Os desvios dependentes de dados (JR NC do CRC e da multiplicação) dominam o tempo de front end que resta.

## Verificação

| Teste | Resultado |
| --- | --- |
| Regressão completa (`modulos/rt_core.sh`) | Idêntica à da REV1 em todos os testes |
| Z80 contra o modelo de referência, incluindo ZEXDOC | 36.000 instruções, 0 divergências |
| Programas Z80 aleatórios das sementes originais 1–100 | 100 / 100 |
| Programas Z80 aleatórios das sementes novas 1001–1300 | 300 / 300 |
| Programas nativos aleatórios das sementes originais (passo a passo e livre) | 0 divergências |
| Programas nativos aleatórios de 30 sementes novas (3.000 instruções, passo a passo e livre) | 0 divergências |
| Temporização exata Z80/R800 do LDIR e das interrupções | OK |
| SoC: exceções Sv32, DMA, boot, monitor, cartucho, R8032.COM, R8032AS | OK |
| Os 6 benchmarks, com resultado conferido | OK, incluídos na regressão (`s_bench`) |

`tb_wait.v` também foi corrigido. Ele contava as iterações pela passagem do PC no início do laço e perdia passagens quando os desvios eram previstos. Agora conta as instruções concluídas.


## REV3 (28/11/2026): busca de instruções mais rápida

Escopo:
- `09_core_min/rtl/r8032_core_min.v`
- `10_mode_gov/rtl/r8032_cpu_gov.v`
- `10_mode_gov/rtl/r8032_msx_sys.v`
- `10_msx_mem/rtl/msx_mem.v`
- `13_soc/rtl/r8032_soc.v`
- `13_soc/rtl/r8032_memsys.v`

Os trechos estão marcados `FETCH2` no RTL. Valem com a MMU desligada; com a MMU ligada a busca continua como na REV2.

| # | O que mudou | Efeito |
| --- | --- | --- |
| F1 | Busca encadeada. No clock em que uma palavra chega, o núcleo oferece a próxima (`i_nxt`, endereço `i_addr_n`) e o memsys a envia à cache de instruções no mesmo clock; a cache passa a aceitar um acesso por clock (`B2B = 1`). Uma cópia do mapeador MSX traduz o endereço seguinte em paralelo, fora do caminho crítico. | 4 bytes por clock (antes 4 bytes a cada 2 clocks). |
| F2 | O memsys só confirma a palavra do endereço que o núcleo está pedindo naquele clock. Depois de um desvio o núcleo simplesmente pede o novo endereço: o alvo de um desvio resolvido em X2 sai no próprio clock do flush, e a palavra em trânsito do caminho antigo é descartada (parâmetro `FMATCH`, ligado no SoC). | Sem o clock de retirada do pedido. |
| F3 | Com o estágio A vazio esperando exatamente a palavra que chega, a instrução é carregada direto do dado da cache, sem esperar a escrita na fila. | — |
| F4 | Toda janela capturada registra quantos bytes válidos tem (`cnb`), então a instrução vai para B assim que o tamanho é conhecido também por esse caminho. Antes, um laço podia cair num regime de 3 clocks por instrução e não sair mais dele. | — |
| F5 | Quando a última micro-operação de uma cadeia é emitida, a ROM já lê a primeira da instrução seguinte. | — |

### Resultado

Benchmarks, em clocks:

| Programa | REV2 | REV3 | Ganho sobre REV2 | Ganho sobre REV1 |
| --- | --- | --- | --- | --- |
| Crivo | 1.093.770 | 973.562 | 1,12× | 2,37× |
| CRC-16 | 255.217 | 216.315 | 1,18× | 2,30× |
| Bubble sort | 108.223 | 91.125 | 1,19× | 2,04× |
| Fibonacci | 163.018 | 134.279 | 1,21× | 2,56× |
| Cópia de memória | 206.930 | 186.429 | 1,11× | 2,23× |
| Multiplicação | 105.983 | 88.725 | 1,19× | 2,01× |
| **Média geométrica** | | | **1,17×** | **2,24×** |

Outros números:
- **Front end:** caiu de 20–34% para 10–20% do tempo.
- **Retomada após desvio resolvido em X2:** cerca de 6 clocks até a primeira micro-operação do alvo (antes 9).
- **Laços de uma instrução:**

| Laço | REV2 | REV3 |
| --- | --- | --- |
| LDL imediato | 4,22 | 3,33 |
| PUSH+POP | 4,46 | 3,95 |
| CALL+RET | 6,89 | 5,91 |
| CALLL+RETL | 11,66 | 9,85 |

Custo:
- **LUTs:** 12.269 (+311 em relação à REV2), 75% das LUT4 no nextpnr.
- **Fmax roteado:** 61,7 MHz (semente 1) a 67,0 MHz (semente 2, sem violações de hold; a semente 1 mostra 4 violações de −0,12 ns já conhecidas da REV1, na ROM do decodificador). A REV2 roteava a 51,2 MHz; agora o caminho crítico é a lógica de emissão, e a opção de 57,27 MHz volta a caber na estimativa.

### Defeito herdado corrigido

As cópias do mapeador usadas na busca de instruções nunca recebiam as escritas nos registradores de banco da MegaRAM (6000h–7800h), porque só a cópia de dados vê escritas na memória. Código executado de uma página da MegaRAM (MegaROMs ASCII8) era buscado sempre do banco 0. Agora a cópia de dados repassa essas escritas (`bw_o`/`bw_i` em `msx_mem.v`). O caso foi coberto por um teste novo na regressão (`s_mega_fetch`, programa `13_soc/sim/bench/mega.asm`): antes da correção o programa não terminava, depois dela dá o resultado certo.

### Verificação da REV3

| Teste | Resultado |
| --- | --- |
| Regressão completa | Idêntica à da referência, mais `s_bench` e `s_mega_fetch` |
| 30 programas nativos aleatórios, sementes novas 2001–2030 (passo a passo e livre) | 0 divergências |
| 300 programas Z80 aleatórios, sementes 2001–2300 | 300 / 300 |
| Testes do módulo do mapeador | OK |

## REV4 (28/11/2026): piso de 1 clock para instruções simples

Na REV3 o pipeline emitia no máximo uma micro-operação a cada 2 clocks, mesmo entre instruções independentes. Agora, em modo nativo, uma instrução simples (página principal, uma micro-operação) é emitida no clock seguinte ao da anterior, dependa dela ou não. As mudanças estão marcadas com "REV4" nos comentários do RTL.

### O que mudou

**Estágio A, uma instrução por clock.**
- Quando uma janela é carregada direto no estágio A, a ROM de controle da página principal e a ROM de micro-operações já são lidas no mesmo clock, com o endereço vindo da própria janela (leitura antecipada, `pre_ld`).
- Com isso, o comprimento e a primeira micro-operação ficam prontos no primeiro clock em A, e A passa a instrução para B um clock depois de recebê-la, em vez de dois.
- Instruções da página ED continuam com o decodificador ED, que leva 2 clocks a mais.

**Estágio B, emissão no primeiro clock.**
- Os índices do banco de registradores (A, B e destino) são calculados a partir do estágio A no clock da transferência (`idx_a`), e B pode emitir no clock em que recebe a instrução.
- Antes, B precisava de um clock só para registrar esses índices.
- As verificações de trap e de falha de busca desse primeiro clock são combinacionais.
- Um teste de simulação confere, a cada instrução, os índices vindos de A contra os que B calcula.

**Emissão a 1 clock da anterior.**
- A primeira micro-operação de uma instrução pode sair no clock seguinte ao da micro-operação anterior.
- Continuam a 2 clocks ou mais: as micro-operações de uma cadeia; quem lê flags em X2 (carry de ADC/SBC/RL/RR, DAA, condição de desvio, F como operando) logo depois de quem escreve flags; e o que vem depois de MUL/DIV.

**Bypass em X1.**
- Uma micro-operação emitida 1 clock depois da que produz seu operando lê o banco de registradores cedo demais.
- No estágio X1 o operando é substituído pelo valor completo que a produtora calcula em X2 (`x2_mrg`), com as mesmas transformações da leitura: byte alto, imediato, F, PC.
- O mesmo vale para o dado de escrita e para o valor antigo usado nas escritas parciais.

**Loads com idade.**
- Como várias micro-operações podem sair em seguida, o bloqueio de uso de load (load, IN, leitura de MUL/DIV) guarda agora os 3 últimos destinos, cada um com sua idade.
- Antes guardava só o da última micro-operação emitida.

**Flags na ALU.**
- O segundo estágio da ALU usa o F atual para os bits que preserva (C de INC/DEC, CPL...), e não o F amostrado um estágio antes.
- Isso é necessário quando duas micro-operações que escrevem flags estão em estágios vizinhos.

### Resultado

Programas de benchmark (mesmo código Z80 compilado, modo nativo, SoC completo em simulação):

| Programa | REV3 clocks | REV4 clocks | REV4 / REV3 | REV4 / REV1 |
| --- | --- | --- | --- | --- |
| Crivo de Eratóstenes | 973.562 | 771.682 | 1,26× | 2,99× |
| CRC-16 | 216.315 | 169.034 | 1,28× | 2,94× |
| Bubble sort | 91.125 | 72.247 | 1,26× | 2,57× |
| fib(16) recursivo | 134.279 | 118.326 | 1,13× | 2,90× |
| Cópia de memória | 186.429 | 153.754 | 1,21× | 2,70× |
| Multiplicação 16×16 | 88.725 | 75.194 | 1,18× | 2,37× |
| **Média geométrica** | | | **1,22×** | **2,74×** |

Laços de uma instrução (clocks por instrução, `tb_wait.v`; inclui o JR que fecha o laço a cada 16 instruções):

| Laço | REV3 | REV4 |
| --- | --- | --- |
| NOP | 2,12 | 1,18 |
| LD A,B (cada uma depende da anterior) | 2,12 | 1,18 |
| ADD HL,BC (cada uma depende da anterior) | 2,12 | 1,18 |
| ADDL HL,BC (ED) | 3,06 | 3,06 |
| LDL HL,(DE) | 3,06 | 3,06 |
| LDL BC,imm32 | 3,33 | 3,22 |
| PUSH BC + POP DE | 3,95 | 3,43 |
| CALL + RET | 5,91 | 4,99 |
| CALLL + RETL | 9,85 | 7,01 |

**Comparação com o R800 no mesmo clock:** o crivo leva 919.270 ciclos no R800 do MSX turbo R (medido na placa no modo R800 do autoteste, com refresh e troca de página da DRAM) e 771.682 clocks no R8032-REV4. Por clock, o R8032 passou a ser cerca de 1,19× mais rápido que o R800 (na REV3 era 0,94×).

### Custo

- **LUTs:** 12.924 no Yosys (+655 em relação à REV3); 16.376 LUT4 no nextpnr (79%).
- **Flip-flops:** 6.134.
- **Fmax roteado do cartucho:** 55,4 MHz (semente 1, sem violações de hold); a REV3 dava 61,7–67,0 MHz. Continua acima dos 42,95 MHz do cartucho. O caminho crítico agora é a leitura antecipada do estágio A: posição da instrução → alinhador → bytes necessários → decisão de carga → endereço das ROMs.

### Limites que restam

- **Instruções da página ED** (as extensões de 16/32 bits): 3 clocks por instrução no decodificador.
- **Micro-operações de uma cadeia** (PUSH, POP, CALL, RET, LDIR...): 2 clocks entre elas.
- **Uso de load:** 4 clocks entre um load e quem usa o valor.
- **Desvio resolvido em X2:** cerca de 6 clocks até a primeira micro-operação do alvo.

### Verificação da REV4

| Teste | Resultado |
| --- | --- |
| Regressão completa (`rt_core.sh`) | todos OK; benchmarks 6/6 com o resultado certo |
| 100 programas Z80 aleatórios da regressão + 300 com sementes novas (3001–3300) | 0 erros |
| 30 programas nativos aleatórios, sementes 3001–3030 (passo a passo e livre) | 0 divergências |
| Índices do estágio A contra os do estágio B (verificação em simulação, toda instrução) | nenhuma diferença |

A primeira versão, sem a idade dos loads, falhou em 28 dos 100 programas Z80 aleatórios e no bubble sort. Os testes acharam o defeito, que foi corrigido antes de fechar a revisão.

## REV5 (28/11/2026): sem DMA e clock de 57,27 MHz

O objetivo foi subir o clock sem mexer na temporização das instruções: cada instrução continua levando o mesmo número de clocks que na REV4.

**DMA eliminada.**
- Sobra só o copiador de boot (`r8032_boot`), que copia a imagem do buffer para a SDRAM no reset.
- CR19–CR30 ficaram livres e as portas EDh–EFh deixaram de existir.
- O monitor já detectava a ausência da DMA e passa a copiar com a CPU. WIN_PUT e WIN_GET respondem ST = 04, e o HELLO anuncia "EXEC CRC".
- Economia: 833 LUTs, 214 flip-flops e 82 ALUs.

**Duas mudanças de temporização no estágio A, sem alterar nenhum clock:**
- A remoção de prefixos, a consulta à ROM de controle e o endereço da ROM de micro-operações são calculados em paralelo para as três janelas candidatas (carga direta, segunda porta do alinhador e dado da cache). A escolha só acontece depois da decisão de carga, em vez de passar por esses cálculos depois dela.
- Os bytes disponíveis depois da instrução de A eram 3 somadores em série (posição + comprimento, menos o início da fila, e a fila menos isso). Agora são `avp − comprimento`, com +32 quando dá a volta. `avp` vem pronto dos registradores, e o resultado é o mesmo.

**Clock.**
- O cartucho passa a usar 14,31818 MHz × 4 = 57,27 MHz (CPT 16).
- O governador conta 16 clocks por T-state do Z80 e 8 por ciclo do R800, então os modos Z80 e R800 continuam com o tempo original.
- O refresh da SDRAM acompanha o CPT.
- O autoteste rodava a 57,375 MHz (27 MHz × 17/8). **Na REV5b o padrão voltou a 43,2 / 42,95 MHz** (a 57 MHz falha na placa); 57 MHz fica com `R8032_ST57` / `R8032_CLK57`.

### Resultado

| | REV4 (42,95 MHz) | REV5 (57,27 MHz) |
| --- | --- | --- |
| Fmax roteado do cartucho (nextpnr) | 55,4 MHz | 62,0 MHz (folga de 8% sobre 57,27) |
| Fmax roteado do autoteste | 55,5 MHz (a 43,2) | 66,1 MHz (a 57,375) |
| LUTs (Yosys) | 12.924 | 12.349 |
| LUT4 no nextpnr | 79% | 76% |
| Crivo nativo (benchmark) | 771.682 clocks = 18,0 ms | 771.682 clocks = 13,5 ms |
| Ganho em tempo, modo nativo | — | 1,33× |
| Modos Z80 e R800 | tempo original | tempo original (mesmos µs) |

No autoteste simulado a 57,375 MHz, o crivo nativo fica 57,78× mais rápido que no modo Z80 e 9,29× mais rápido que no modo R800 (na REV4, a 43,2 MHz, eram 44,25× e 7,14×). Os modos Z80 e R800 rodam no tempo original; o modo nativo ganha com o clock.

Sem as duas mudanças de temporização, o mesmo cartucho a 57,27 MHz roteava entre 55,5 MHz (semente 1, não fecha) e 60,1 MHz (semente 2), e o autoteste não fechava nas sementes 1 e 2.

### Verificação da REV5

| Teste | Resultado |
| --- | --- |
| Regressão completa (sem os 4 testes da DMA, removidos) | todos OK; benchmarks com os mesmos clocks da REV4 |
| Laços de uma instrução (`tb_wait.v`) | idênticos à REV4 |
| 300 programas Z80 aleatórios (sementes 4001–4300) e 20 nativos (4001–4020, passo a passo e livre) | 0 erros, 0 divergências |
| Autoteste simulado a 57,375 MHz (CPT 16) | 14/14 OK; crivo no modo Z80 = 4/3 dos clocks de CPT 12, ou seja, o mesmo tempo |
| R8032.COM contra o modelo do cartucho | 17/17 (o HELLO agora anuncia "EXEC CRC") |
| Testes do governador (LDIR e IRQ exatos nos modos Z80 e R800) | OK; esses testes já rodam com CPT 16 |

## REV5b (28/11/2026): caminhos lentos do Gowin

O relatório de temporização do Gowin (pior caso, build de 57,375 MHz) mostrou dois caminhos longos que o nextpnr subestimava:

1. **Busca (30,4 ns):** `fa` → somador `fa + 4` → tradução do mapper → comparação `i_match` da memsys → mux `ic_addr` → leitura assíncrona da tag da I-cache → comparação → `hit0`.
2. **Decodificador ED (29,6 ns):** saída da BSRAM `b32_q` → `ed_ill` → comprimento `clen_rawa` → somador da fila → leitura da fila em LUT RAM → deslocador → comparação de opcode → endereço da ROM de micro-operações.

Mudanças, todas sem custo em clocks:

- **Comprimento ED registrado (`edl_q`):** o decodificador ganha uma cópia em LUT ROM do campo de comprimento da ROM de controle, endereçada pelo id de +1 clock; o núcleo registra `ill ? 2 : len`, que é exatamente o valor de +2 clocks usado antes. O caminho 2 passa a começar num flip-flop.
- **`fa + 4` registrado (`fa4`):** atualizado junto com `fa` (reset, flush, desvio previsto, avanço). O endereço da próxima palavra vai direto para o mapper e a I-cache. Uma verificação só de simulação confere `fa4 == fa + 4` em todo clock.
- **Verificação:** regressão rápida idêntica à da REV5 (mesmos clocks em todos os testes, inclusive CPI e benchmarks), sem nenhuma divergência de `fa4`.
- **Próximo passo:** medir o Fmax do Gowin com o pacote `gowin/selftest57b`. Se a busca continuar limitando, a ideia seguinte é comparar o endereço em voo no domínio virtual (antes do mapper), o que tira a comparação de 21 bits do caminho da tag.

## Estudo: duas instruções por clock e outras opções (28/11/2026)

Um testbench instrumentado (`13_soc/sim/estudo/tb_trace.v`) grava o que o núcleo faz em cada clock dos 6 benchmarks (REV5b, modo nativo) e `analisa.py` atribui cada clock a uma causa. Os ganhos são limites superiores calculados sobre a temporização atual e **não se somam**.

**Onde vão os clocks:** 42–54% emitem uma micro-operação; 18–28% são espera em B (cadeia de uops, uso de load, leitor de flag logo após escritor); 13–35% são front end, quase tudo bolha entre A e B (a instrução chega tarde em A) e reinício da busca após desvio previsto; 0–16% são espera de memória.

| Mudança | crivo | CRC | bubble | fib | cópia | mult | média geo. |
| --- | --- | --- | --- | --- | --- | --- | --- |
| Duas instruções por clock (pares vizinhos independentes) | 1,3% | 1,2% | 3,0% | 0,0% | 5,3% | 0,7% | 1,02× |
| Fusão ALU + JR/JP cc numa uop | 8,7% | 10,9% | 0,2% | 5,4% | 5,3% | 22,5% | 1,10× |
| Cadeia de uops a 1 clock | 8,8% | 4,8% | 8,6% | 10,8% | 13,3% | 0,7% | 1,09× |
| Leitor de flag a 1 clock do escritor | 3,3% | 10,3% | 2,8% | 5,4% | 0,0% | 16,7% | 1,07× |
| Uso de load 4 → 3 clocks | 4,6% | 1,2% | 8,5% | 5,4% | 5,3% | 0,3% | 1,05× |
| ED 3 → 2 clocks | 1,1% | 0 | 0 | 0 | 2,7% | 0 | 1,01× |

**Conclusão:** a emissão dupla rende cerca de 2% (no máximo uns 6% mesmo contando todo par de instruções simples independentes vizinhas, em qualquer distância), porque quase toda instrução Z80 depende da anterior por A ou F e porque o front end ainda não sustenta nem uma instrução por clock. A fusão de comparação/ALU com o desvio condicional, as cadeias a 1 clock e a bolha A→B do front end valem bem mais, com muito menos hardware.


## REV6 (29/11/2026): fusão ALU + desvio e cadeias a 1 clock

As duas mudanças vieram do estudo acima. Valem no modo nativo; os modos Z80 e R800 continuam com a temporização do governador. As mudanças estão marcadas "REV6" no RTL.

**Fusão.**
- Quando B emite uma instrução de uma micro-operação sem memória, desvio, MUL/DIV, E/S ou serialização, e A tem um JR cc ou JP cc completo e sem prefixo, os dois saem juntos.
- A micro-operação leva o desvio: condição, predição e o endereço para onde ir se a predição estiver errada.
- O desvio é resolvido em M com o F registrado, que já contém as flags da própria micro-operação e de todas as anteriores. É o mesmo instante em que o desvio separado seria resolvido em X2, dois clocks depois; só some o clock de emissão dele.
- Predição errada: flush a partir de M. A micro-operação mais nova, que está em X3, não entra em M nem escreve F.
- Só funde quando a primeira instrução escreve flags ou quando o desvio é previsto tomado. Nos outros casos o desvio separado resolve 1 clock antes, o que pesa quando ele erra (a cópia de memória ficava 1,3% mais lenta).
- Sozinha, a fusão quase não rendia: o front end levava 2 clocks para pôr em B a instrução depois do desvio. Por isso entrou junto uma terceira mudança: a janela carregada em A a partir do registrador de captura (`win_q`) também ganha a leitura antecipada da ROM de controle e da primeira micro-operação, como as cargas diretas.

**Cadeias a 1 clock.**
- A ROM de micro-operações ganhou uma segunda porta de leitura (BSRAM de porta dupla, sem blocos a mais). Ela sempre contém a micro-operação seguinte à atual: é lida quando B é carregado e a cada emissão.
- Os índices de registradores da próxima micro-operação saem dessa porta e são registrados na emissão, então ela pode sair no clock seguinte, com o bypass em X1 e as regras normais de load e de flags.
- A primeira porta ficou só para o estágio A, que não perde mais a leitura durante uma cadeia.
- Exceção: depois de uma micro-operação de desvio no meio da cadeia (o SKIP de CALL cc / RET cc) a próxima continua a 2 clocks. Os testes aleatórios Z80 acharam esse caso (10 de 100 programas falhavam): o SKIP mata as micro-operações mais novas da instrução pelo PC um clock depois de X2, e uma micro-operação emitida 1 clock depois dele ainda adiantava seu valor (o SP) para a instrução seguinte.

### Resultado

| Programa | REV4/REV5 | REV6 | Ganho |
| --- | --- | --- | --- |
| Crivo | 771.682 | 636.617 | 1,21× |
| CRC-16 | 169.034 | 156.663 | 1,08× |
| Bubble sort | 72.247 | 68.036 | 1,06× |
| fib(16) | 118.326 | 94.407 | 1,25× |
| Cópia de memória | 153.754 | 137.282 | 1,12× |
| Multiplicação 16×16 | 75.194 | 70.994 | 1,06× |
| **Média geométrica** | | | **1,13×** |

Laços: PUSH+POP 3,43 → 2,49 clocks; CALL+RET 4,99 → 4,25; CALLL+RETL 7,01 → 4,59. Por clock, o crivo fica cerca de 1,44× mais rápido que no R800 (REV4: 1,19×). Separando as contribuições no conjunto: a leitura antecipada do `win_q` sozinha dá cerca de 1,03×, a fusão mais 1,01×, e as cadeias a 1 clock o resto.

### Verificação da REV6

| Teste | Resultado |
| --- | --- |
| Regressão completa (`rt_core.sh`) | todos OK; benchmarks 6/6 com resultado certo |
| Z80 passo a passo + ZEXDOC | 36.000 instruções, 0 divergências (2.530 pares fundidos; o testbench compara o par como uma instrução) |
| 100 programas Z80 aleatórios + 300 com sementes novas (5001–5300) | 0 erros |
| 20 programas nativos aleatórios novos (6001–6020, passo a passo e livre) | 0 divergências |
| Índices e micro-operação da porta 2 contra os calculados da própria micro-operação (verificação em simulação, toda cadeia) | nenhuma diferença |
| Autoteste da Tang Nano simulado (SoC + SDRAM) | 14/14 OK |
| Temporização exata Z80/R800 (LDIR e interrupções) | OK |

Macros de diagnóstico: `R8032_NO_FUSE` (sem fusão), `R8032_NO_WQPRE` (sem a leitura antecipada do `win_q`), `R8032_CHAIN2` (cadeias a 2 clocks, porta única).
