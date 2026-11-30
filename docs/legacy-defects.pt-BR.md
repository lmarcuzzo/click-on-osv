# Defeitos da versão de 2017 e o que foi feito com eles

*English: [legacy-defects.md](legacy-defects.md)*

Revisão do código de 2017 do click-on-osv e dos seus forks (click, osv, osv-dpdk), no estado da tag `testes-v1`: bugs, problemas de desempenho, código ruim e problemas de repositório. Cada item diz se foi resolvido e como.

Valores de status:
- **Corrigido (testes-v1):** corrigido na recompilação baseada em 2017 ([rebuild-2026.pt-BR.md](rebuild-2026.pt-BR.md)).
- **Corrigido (nativo):** corrigido no porte nativo para o OSv, branch `osv-native` ([native-port-log.pt-BR.md](native-port-log.pt-BR.md)).
- **Obsoleto:** o código não existe mais porque o DPDK saiu.
- **Aberto:** ainda não resolvido.

Referências como `osv@20ddef2:caminho` indicam o commit e o arquivo onde está o problema.

## 1. Build e repositórios

| # | Defeito | Impacto | Status | Solução |
|---|---|---|---|---|
| B1 | O submódulo `osv-dpdk` apontava para o repositório do syuu1228, então o seu commit de configuração `f77da97` (seleção de PMDs para o OSv, `RTE_MACHINE=default`) nunca era compilado. O `build.sh` ainda rodava `git checkout osv-head` dentro do submódulo, passando por cima do commit fixado | A imagem era gerada com um DPDK diferente do pretendido | Corrigido (testes-v1); Obsoleto (nativo) | URL trocada para o fork lmarcuzzo, fixado em `f77da97`, checkout removido. O porte nativo não tem DPDK |
| B2 | O submódulo click estava fixado antes do commit dos elementos DHCP (`55a9f63`) | `simple_dhcp_server.click` não carregava | Corrigido (testes-v1, nativo) | Submódulo atualizado; no porte nativo o commit foi aplicado (cherry-pick) sobre o master do Click |
| B3 | `-lintel_dpdk` antes dos arquivos objeto na linha de link; com `--as-needed` (padrão do Ubuntu) a biblioteca era descartada em silêncio (`click@6cb235d:userlevel/dpdk.mk`). O README culpava a "glibc > 2.19" | Binário `click` sem `libintel_dpdk.so`, inutilizável | Corrigido (testes-v1); Obsoleto (nativo) | `-Wl,--no-as-needed` no `dpdk.mk` |
| B4 | Teste do `librte_eal.a` comentado no `configure.in`, e `dpdk.mk` reduzido a `-lintel_dpdk` (`click@6d9549b`); a própria mensagem do commit diz "Maybe DPDK support is now broken on Linux" | O fork não compilava mais o Click com DPDK no Linux | Obsoleto (nativo) | O porte nativo parte do master do Click e acrescenta um grupo de elementos separado (`--enable-osv`), então o build no Linux não é afetado |
| B5 | Artefatos de build versionados: `.o`, `.so`, `-stripped.so`, `autogen/`, `.d` no osv (`modules/httpserver-click_plugin/obj`, `modules/libtools`, ...); `click-on-osv.qemu` de 35 MB, imagens e binários no click-on-osv | Todo build altera arquivos versionados; repositório grande; os binários podem divergir das fontes | Parcialmente corrigido (nativo) | Os módulos novos só têm fontes e têm `.gitignore`; no `osv-native` a imagem é saída do build e não é versionada, e os binários de 2017 saíram do branch. Os blobs antigos continuam no histórico do click-on-osv (aberto: removê-los exige reescrever o histórico, o que quebraria clones e links existentes) |
| B6 | Envelhecimento: downloads por HTTP simples que hoje redirecionam; LPeg >= 1.0 quebra o luajson 1.3.3 e a CLI derruba a VM | Falha de build, VM cai no boot | Corrigido (testes-v1); Obsoleto (nativo) | HTTPS + `--location`, LPeg fixado em 0.12. O OSv atual usa o Lua 5.3 do host para a CLI |
| B7 | O build só funcionava em Debian 8 / Ubuntu 14.04 com root | Difícil de reproduzir | Corrigido (testes-v1, nativo) | Build sem root num chroot (user namespace); o porte nativo compila no Ubuntu 24.04 / gcc 13 |
| B8 | `osv@devices` (2020): `stop_click()` substituído por código de depuração; `.vscode/` e binários versionados | Esse branch não consegue parar o Click | Não usado | Ficou de fora das duas recompilações; o problema que ele explorava (qual driver fica com qual placa) é resolvido pelo porte nativo (seção 3) |

## 2. Click (fork)

| # | Defeito | Impacto | Status | Solução |
|---|---|---|---|---|
| C1 | `#if HAVE_OS` em vez de `#if HAVE_OSV` (`click@6d9549b:userlevel/click.cc`) | O callback de término nunca era instalado | Corrigido em 2017 (`f4b869b`) | (já corrigido num commit seu posterior) |
| C2 | `freopen("click_errors.txt","w",stderr)` sempre ativo quando compilado para o OSv (`click@f4b869b`) | Todas as mensagens de erro do Click iam para um arquivo: o Click parecia mudo no console, o que dificultava muito a depuração (isso foi atribuído ao OSv por engano no `rebuild-2026.md`) | Corrigido (nativo) | Opcional: o Click só redireciona o stderr se `CLICK_LOG_FILE` estiver definida; o click_plugin a define, então `/click_plugin/log` continua funcionando |
| C3 | O callback de término `stop_on_osv()` chama `rte_eal_mp_wait_lcore()` antes de parar o roteador | Pode bloquear quem chamou enquanto os lcores rodam | Obsoleto (nativo) | O novo callback só põe o contador de execução do roteador em STOP (como o tratador de SIGINT) |
| C4 | `DPDKDevice::NB_MBUF` mudado de 65536 para 8192, fixo no código (`click@fcc4e33`) | Pool de mbufs compartilhado pequeno: descartes sob carga com várias portas | Obsoleto (nativo) | Sem pool de mbufs: os frames são os próprios buffers do driver do OSv |
| C5 | `DPDKDevice::initialize_device` acrescenta o id da porta a um arquivo `clickPorts` a cada início, e ninguém o lê | Escritas inúteis no disco; o arquivo cresce para sempre | Obsoleto (nativo) | Código removido junto com o DPDK |
| C6 | Handlers `in_bytes`/`out_bytes` acrescentados só aos elementos DPDK (`click@f4b869b`), e as métricas achavam as portas pelo índice numérico do elemento | As métricas dependiam de handlers específicos do DPDK | Corrigido (nativo) | Os elementos OSv têm os handlers padrão `count`/`bytes`; as métricas acham as portas pela classe do elemento |
| C7 | O `55a9f63` apagou elementos "local" sem relação (bufconv, chuckcheck, copyflowid, copytcpseq, webgen, ...) ao acrescentar o DHCP; também versionou os arquivos gerados pelo `click-buildtool elem2package` (`dhcp-uelem.*`, `dhcp-umain.cc`) | Esses elementos deixaram de existir | Corrigido (nativo) | Elementos restaurados do kohler/click; arquivos gerados removidos. O branch agora só acrescenta ao Click upstream |

## 3. Caminho de dados e desempenho

| # | Defeito | Impacto | Status | Solução |
|---|---|---|---|---|
| P1 | Posse das placas por `--maxnic=1`: o OSv fica com a primeira placa virtio, o DPDK com as demais | A ordem PCI decide qual placa é a gerência; só funciona com virtio; não dá para combinar tráfego do OSv e portas do roteador por placa | Corrigido (nativo) | Todas as placas são do OSv; o Click as abre pelo nome (`eth1`) e assume RX/TX pelos hooks da `ifnet`. O `--dhcp-iface=eth0` mantém as portas do roteador sem IP |
| P2 | O PMD do DPDK 2.1 faz polling o tempo todo | 100% de uma CPU mesmo sem tráfego | Corrigido (nativo) | Por eventos: a task do Click dorme quando a fila está vazia e é acordada por um eventfd (uma escrita por transição de vazio para não vazio) |
| P3 | CPU mínima do DPDK `-march=core2` | O DPDK aborta em CPUs sem SSSE3 (o `qemu64` padrão do QEMU) | Obsoleto (nativo) | Sem DPDK |
| P4 | O EAL do OSv nunca ativava o bus mastering PCI dos dispositivos usados pelo DPDK | Funcionava só porque o virtio legado do QEMU o ativa quando DRIVER_OK é escrito; pode falhar em outros hipervisores | Obsoleto (nativo) | O driver do próprio OSv configura o dispositivo |
| P5 | Porte nativo: o TX copia cada frame para um mbuf (`m_devget`); a fila de captura é um anel protegido por mutex | Uma cópia por pacote transmitido; uma trava por pacote | Aberto (nativo) | Planejado: TX sem cópia (`m_extadd` com um destrutor que libera o Packet) e um anel sem trava de produtor único; a decidir com medições em Linux nativo |
| P6 | Funções de exemplo com `Print` no caminho de dados (caminhos de descarte do firewall, `Print(a)`...`Print(d)` no simple_dhcp_server) | Uma escrita no console por pacote: muito lento sob carga | Corrigido (nativo, funções migradas) | `Print` substituído por `Counter` (lido pelos handlers) |

## 4. click_plugin (API REST) e métricas

| # | Defeito | Impacto | Status | Solução |
|---|---|---|---|---|
| A1 | `read_file` devolve `InputData.data()` de dentro de uma lambda: um ponteiro para uma `std::string` local que é destruída no retorno (`osv@20ddef2:modules/httpserver-click_plugin/click_plugin.cc`) | Comportamento indefinido: lixo ou travamento na resposta | Corrigido (nativo) | Devolve a `std::string` |
| A2 | `getNetRX`/`getNetTX` somam em `rxValue`/`txValue` não inicializados (`ClickMetrics.cc`) | Comportamento indefinido: métricas de rede aleatórias | Corrigido (nativo) | Reescrito |
| A3 | Fórmula das métricas de rede `((bytes / ms) / 100000) * 100` com divisão inteira | Escala errada (100% em cerca de 8 Mbit/s), quase sempre 0 | Corrigido (nativo) | `% de LINK_SPEED_BPS` a partir da variação de bytes e do tempo decorrido, em ponto flutuante (velocidade do enlace fixa em 1 Gbit/s, veja A12) |
| A4 | `getCPU` usa `clickTime` não inicializado quando a thread não é encontrada | Valores negativos (vistos: -73299, -8407812) | Corrigido (nativo) | Thread ausente dá 0; resultado limitado a 0-100 |
| A5 | Com DPDK, a métrica de CPU media a thread principal enquanto os pacotes rodavam nos lcores do DPDK | A métrica de CPU não refletia o processamento de pacotes | Corrigido (nativo) | Sem DPDK, o roteador roda na thread principal do Click, que é a medida |
| A6 | A classe `ClickMetrics` declara membros, mas o `.cc` usa variáveis globais com os mesmos nomes | Confuso; duas instâncias compartilhariam estado | Corrigido (nativo) | Estado guardado na instância |
| A7 | O cliente do ControlSocket faz um único `read()` de 511 bytes, não consome a linha de saudação `Click::ControlSocket/1.3` e interpreta as respostas partindo strings | Respostas deslocadas ou cortadas; as métricas falham ao acaso | Corrigido (nativo) | Cliente novo: lê a saudação, status por linha, enquadramento `DATA <n>`, timeouts |
| A8 | Nenhuma trava em volta de `running`, `pid`, `click_app`, compartilhados pelos tratadores REST | Disputas entre requisições simultâneas | Corrigido (nativo) | Um mutex em volta do estado do ciclo de vida do Click |
| A9 | `start` dorme 1 s fixo e informa sucesso mesmo se o Click sair por causa de uma função com erro | Status errado; o socket das métricas pode não estar pronto | Corrigido (nativo) | Espera até 5 s pelo ControlSocket; informa "Error: Click exited, see /click_plugin/log" |
| A10 | `stop` nunca faz join da aplicação; `ClickMetrics` e `VNFHeader` alocados com `new` a cada início e nunca liberados (o seu commit `02c87b8` anota "memory is not freed yet") | Vazamento de memória a cada início/parada | Corrigido (nativo) | `join()` depois do término; `unique_ptr` / objetos na pilha |
| A11 | `write_file` grava qualquer caminho vindo da query string, sem autenticação | Qualquer um na rede de gerência pode sobrescrever qualquer arquivo | Aberto | Caminho padrão `/func.click` quando nenhum é dado; restringir caminhos ou acrescentar autenticação ainda está por decidir (muda a API) |
| A12 | Velocidade do enlace das métricas de rede fixa em 1 Gbit/s | Em enlaces de 10 Gb a métrica satura cedo | Corrigido (nativo) | Padrão 1 Gbit/s, sobrescrito pela variável de ambiente `CLICK_LINK_SPEED_BPS` (opção de boot do OSv `--env=CLICK_LINK_SPEED_BPS=10000000000`). Conferido com 100 kbit/s: ~48 kbit/s de tráfego de teste marcam 44% |
| A13 | `log` apaga o arquivo de log quando o Click não está rodando | Perde-se o motivo de o Click ter parado ou falhado | Corrigido (nativo) | O último log continua legível depois que o Click para; por exemplo, iniciar uma função com `FromOSvDevice(eth9)` devolve "Error: Click exited, see /click_plugin/log" e o log mostra "no such network interface 'eth9'" |
| A14 | `VNFHeader` aloca 9 objetos `std::regex` com `new` e nunca os libera (sem destrutor) | Vazamento de memória a cada validação | Corrigido (nativo) | Destrutor acrescentado; cópia desativada |
| A15 | `VNFHeader` guarda só o texto entre o primeiro e o segundo `:` de cada linha do cabeçalho | Valores que contêm `:` são cortados | Corrigido (nativo) | O valor é tudo depois do primeiro `:` |
| A16 | `VNFHeader`: a descrição precisa casar com `[0-9a-zA-Z .,!/\|()]*` | Uma descrição com `-`, `:`, acentos etc. invalida o cabeçalho inteiro, e `vnf_identification` devolve campos vazios | Aberto | Documentado nos cabeçalhos das funções; relaxar a expressão muda o que a API aceita, a decidir |

## 5. Funções de exemplo (click_confs)

| # | Defeito | Impacto | Status | Solução |
|---|---|---|---|---|
| F1 | Portas por índice (`FromDPDKDevice(0)`), presas à ordem PCI | Frágil | Corrigido (nativo) | Interfaces do OSv por nome (`FromOSvDevice(eth1)`) |
| F2 | `shaper.click`: o comentário diz "no more than 200 pkt/s", o código é `RatedSplitter(500)` | Enganoso | Corrigido (nativo) | Comentário corrigido |
| F3 | `static_router.click` e `simple_dhcp_server.click` fixam no código os MACs das portas (VirtualBox `08:00:27:...`, `52:54:00:ea:d9:c6`) | Respostas erradas quando os MACs da VM são outros | Corrigido (nativo) | As funções dão o nome da interface (`ARPQuerier(192.168.121.1, eth1)`, `LeasePool(eth1, ...)`): o Click o resolve para o MAC da interface quando a função carrega. Isso precisou de uma correção no OSv (N1) |
| F4 | `firewall.click`: o tráfego da porta 1 nunca é filtrado | Proposital ("rules only on input 0"), mas não documentado | Corrigido (nativo) | Documentado na função |
| F5 | `simple_dhcp_server.click` passa a sub-rede `192.168.10.0` como argumento `MASK` do `LeasePool` | Os clientes recebem a máscara 192.168.10.0 | Corrigido (nativo) | `MASK 255.255.255.0` |
| F6 | `static_router.click` não decrementa o TTL (sem `DecIPTTL`) | Laços de roteamento nunca terminam; o traceroute não enxerga o roteador; não segue a RFC 1812 | Corrigido (nativo) | `DecIPTTL` nos dois caminhos de saída; pacotes cujo TTL expira são contados em `ttl_expired.count` e descartados. ICMP Time Exceeded ainda não é gerado (aberto) |

## 6. Problemas do OSv encontrados durante o porte

São problemas do próprio OSv, não do seu código. Estão corrigidos só no seu fork (`lmarcuzzo/osv`, branch `upstream-2026`); nada foi enviado ao projeto OSv.

| # | Defeito | Impacto | Solução |
|---|---|---|---|
| N1 | O netlink do OSv (`bsd/sys/compat/linux/linux_netlink.cc`) põe o tipo de interface BSD (`IFT_ETHER` = 6) em `ifinfomsg.ifi_type`, onde a ABI do Linux espera `ARPHRD_ETHER` = 1. O `getifaddrs()` da musl o copia para `sll_hatype` | Programas Linux enxergam placas Ethernet como ARPHRD 6 (IEEE 802); o Click não conseguia resolver `eth1` para um endereço MAC | Traduzir IFT para ARPHRD (`IFT_ETHER`/`IFT_L2VLAN` para `ARPHRD_ETHER`, `IFT_LOOP` para `ARPHRD_LOOPBACK`) |
| N2 | O módulo `httpserver` inicia o servidor sem `--config-file`, então ele lê `/tmp/httpserver.conf`, que não existe, enquanto o módulo da interface web instala `/etc/httpserver.conf` | A interface web (`/dashboard`, `/api-gui`) responde 404 | `--config-file=/etc/httpserver.conf` em `modules/httpserver/module.py` |
| N3 | O DHCP roda em todas as interfaces | Os DHCPDISCOVER do próprio OSv sairiam pelas portas do roteador | Nova opção de boot `--dhcp-iface=eth0` |
| N4 | No boot, o httpserver imprime 9 vezes "Failed adding path by nickname, no path found for nickname" (nome vazio) | Aviso inofensivo. Já aparece num OSv master sem alterações (`8f018e82`, imagem sem o Click), então não é causado pelo porte | Aberto (OSv upstream); mantido como está |
| N5 | Corrida no carregador ELF (`core/elf.cc`): `get_library()` empilhava os objetos recém-carregados numa pilha única do programa (`_loaded_objects_stack`) e `init_library()` desempilhava "o topo" depois, sem lock. A inicialização adiada de uma aplicação roda na thread dela, então quando o httpserver fazia `dlopen()` dos plugins enquanto o `/cli` iniciava, cada thread podia desempilhar a lista da outra | Cerca de 1 boot em 6: a CLI nunca chegava ao prompt, e os plugins carregados nesse meio tempo (entre eles o `click_plugin.so`) eram descarregados; o `/click_plugin/start` seguinte saltava para memória desmapeada e o OSv abortava (`handle_mmap_fault`). Achado com o gdbstub do QEMU e o `scripts/loader.py` do OSv | Cada carga guarda a própria lista num mapa indexado pelo objeto que `get_library()` devolveu; `init_library(lib, ...)` pega essa lista sob o lock e roda as funções de inicialização sem ele (elas podem carregar mais bibliotecas) |

## 7. Interface web (dashboard do Click no osv-gui) e CLI

O seu código do dashboard podia ser otimizado, desde que fizesse o mesmo. As correções estão no branch `osv-native` do osv-gui.

| # | Defeito | Impacto | Status | Solução |
|---|---|---|---|---|
| G1 | Os botões do editor disparam seus passos ao mesmo tempo: Update NF manda stop, upload e start juntos e mostra "Function updated" na hora; Clean NF e Upload NF fazem o mesmo (`osv-gui@master:osv/PageHandlers/Dashboard/Click.js`) | O Click podia reiniciar com a função antiga; o alerta não quer dizer que algo aconteceu; erros não são informados | Corrigido (nativo) | Cada ação é uma cadeia de promises (stop, depois upload, depois start), e o alerta mostra o resultado do último passo ou a falha |
| G2 | As séries das métricas (arrays `cpu`, `disk`, ... no prototype) crescem sem limite | A página usa mais memória e fica mais lenta quanto mais tempo fica aberta | Corrigido (nativo) | No máximo `Settings.Graph.MaxTicks` pontos por série |
| G3 | As métricas são consultadas desde o carregamento da página, em todas as páginas do dashboard, mesmo sem a aba Click aberta | Requisições à toa; e como o servidor calcula as taxas entre duas requisições, cada cliente extra encurta a janela de medição dos outros | Corrigido (nativo) | A consulta começa na primeira vez que o gráfico pede dados. No servidor, requisições com menos de 400 ms de intervalo compartilham a última amostra |
| G4 | Os valores são associados pela posição na lista de métricas | Uma mudança na ordem da lista mistura as séries | Corrigido (nativo) | Associados pelo id da métrica |
| G5 | A caixa de log preenche o textarea com `.html(data)` | Isso define o texto padrão do textarea, não o valor: depois que o valor muda a caixa para de mostrar atualizações, e entidades HTML na saída do Click são decodificadas | Corrigido (nativo) | `.val(data)` |
| G6 | A caixa de log rola até o fim *antes* de escrever o texto novo | Rola até o fim antigo, e as linhas mais novas ficam escondidas | Corrigido (nativo) | Rola depois da atualização |
| G7 | Saída de depuração: `console.log` em `helpers.js` e `BatchRequest.js`, e um em `ThreadsGraphAPI.getThreads`, que roda a cada consulta das threads; logs comentados e alterações só de espaço em arquivos do upstream | Ruído no console; diferença maior em relação ao upstream | Corrigido (nativo) | Removidos; arquivos do upstream sem alteração real restaurados |
| G8 | Título da página fixo na VM de teste de 2017 (`Click-on-OSv: vmTest01-20170428`); `logo_osv_bkp.png` sem uso | Cosmético | Corrigido (nativo) | Título `Click-on-OSv` (o nome da VM aparece no cabeçalho); arquivo removido |
| G9 | Layout do editor: o cabeçalho da caixa é flutuante, então o textarea é empurrado para baixo e transborda da linha. Ficava escondido em 2017 e apareceu quando a linha do seletor de exemplos foi acrescentada | Botões desenhados por cima do editor | Corrigido (nativo) | O float do cabeçalho é limpo e a caixa é uma coluna flex: o editor ocupa a altura livre e os controles ficam embaixo |
| G10 | osv-gui upstream: `BatchRequests.reject` usa um `err` indefinido | Um lote de requisições com falha gera `err is not defined` em vez de informar o erro | Corrigido (nativo, só no seu fork) | Usa o argumento `error` |
| G11 | O osv-gui upstream chama `/os/manufactor`, que a API atual do OSv não tem | Um 404 no console do navegador; nada visível | Aberto (upstream, inofensivo) | — |
| L1 | A CLI do console não tinha comando para o Click; ele só podia ser controlado pela interface web ou pela REST | Sem navegador, gerenciar a VM exigia `curl` | Corrigido (nativo) | Comando `click` (`osv/modules/cli/commands/click.lua`): status, start, stop, restart, log, metrics, show, list, load |
