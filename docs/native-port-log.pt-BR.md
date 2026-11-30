# Porte nativo para o OSv: diário de desenvolvimento

*English: [native-port-log.md](native-port-log.md)*

Este diário registra, passo a passo, como o Click on OSv saiu da pilha de 2017 (OSv 2017 + DPDK 2.1 + Click 2017) para as versões upstream atuais, com o Click falando diretamente com a pilha de rede do OSv em vez de passar pelo DPDK. Ele registra o que foi decidido e por quê, o que foi tentado, o que falhou e como foi corrigido. O estado anterior está documentado em [rebuild-2026.pt-BR.md](rebuild-2026.pt-BR.md) (tag `testes-v1`).

## 1. Objetivo e restrições

- **Objetivo:** integrar o Click à pilha de rede e aos drivers do próprio OSv. O DPDK era só um contorno em 2017: na época não dava para escrever um driver do Click sobre a pilha do OSv, então foi usado o driver poll-mode do DPDK.
- **Versões:** OSv `master` (cloudius-systems) e Click `master` (kohler/click). O DPDK sai.
- **Contrato:** o que o sistema faz precisa continuar funcionando; o funcionamento interno pode mudar por completo:
  - a imagem boota; a primeira placa recebe endereço por DHCP e faz a gerência;
  - as demais placas são portas do roteador;
  - a API REST do `click_plugin` (version, running, start, stop, read_file, write_file, vnf_identification, metrics, log) na porta 8000;
  - a interface web e a CLI do console;
  - o ControlSocket do Click na porta 8001;
  - as funções de exemplo (`click_confs`) continuam fazendo o mesmo trabalho.
- **Liberdade:** o Click é o componente central e o roteamento é o objetivo principal. As funções de exemplo podem ser reescritas na linguagem do Click (novos nomes de elementos), e a interface web, a API e a CLI se adequam ao roteador, não o contrário.
- **Testes:** só funcionais, no QEMU sem KVM. Esta máquina é Windows 10 22H2 com CPU AMD, e o WSL2 só oferece virtualização aninhada em AMD a partir do Windows 11 (conferido: `Hyper-V: Nested features: 0x0`, sem a flag `svm`). O desempenho será medido depois, em Linux nativo, possivelmente com placas de 10 Gb (veja a seção 8).

## 2. Levantamento do upstream (2026-11-29)

| Projeto | Estado | Consequência |
|---|---|---|
| OSv (cloudius-systems/osv) | ativo, master atualizado no mesmo dia; última release v0.57.0 (2022) | usar `master` |
| DPDK | 26.11 | o EAL precisa de sysfs, hugetlbfs, VFIO/UIO e `/proc/self/pagemap`, e o OSv não tem nenhum deles; o porte do syuu1228 para o OSv só existe para o DPDK 2.1 e nunca entrou no upstream |
| kohler/click | último commit em 2022 (`9197a594b`) | base do porte, por escolha do usuário |
| FastClick | fork ativo, DPDK moderno | não usado (escolha do usuário) |

O OSv ainda tem `--maxnic`, o sistema de plugins do httpserver (`/usr/mgmt/plugins`), o módulo `cli` e a interface html5 (osv-gui). Não tem suporte a DPDK nem sockets `AF_PACKET`.

## 3. Como funciona o caminho de rede do OSv (e onde o Click se encaixa)

Lido em `drivers/virtio-net.cc` e `bsd/sys/net/if_ethersubr.cc` no OSv `8f018e82`:

- **RX:** cada placa virtio tem uma thread de polling (`net::receiver`, acordada por interrupção). Ela transforma os buffers do vring num mbuf **sem copiar** (`packet_to_mbuf`), tenta o caminho rápido do net channel (só sockets TCP) e então chama `ifp->if_input` (a pilha BSD, `ether_input`).
- **TX:** a pilha chama `ifp->if_transmit(ifp, m)`, e o driver coloca o frame no vring.
- `if_input` e `if_transmit` são ponteiros de função na `struct ifnet` e podem ser trocados em tempo de execução.
- Os hooks `ng_ether_*` do FreeBSD continuam no código. O hook de saída está ativo; o de entrada está sob `#if 0`.
- No build padrão (`conf_hide_symbols=0`), o kernel exporta `ifunit_ref`, `if_rele`, `m_freem`, `m_devget`, `m_extadd`, `ifnet_byindex`, ... O OSv roda aplicação e kernel num só espaço de endereçamento, então uma aplicação pode usar essas funções diretamente.

Opções consideradas (e a escolha do usuário):

| | Abordagem | Escolhida |
|---|---|---|
| A | Trocar `if_input`/`if_transmit` de uma interface; os frames vão para uma fila esvaziada por uma task do Click; RX sem cópia | sim |
| B | API poll-mode no virtio-net (`rx_burst`/`tx_burst`, no estilo DPDK/netmap) | depois, se as medições pedirem |
| C | Como no `bsdmodule` do Click: `ToHost`/`FromHost`, para o Click ficar no caminho do tráfego do próprio OSv | sim |

O `bsdmodule` do Click (driver de kernel do FreeBSD, sem manutenção desde 2015) tem `FromDevice`, `ToDevice`, `ToHost` e `FromHost` construídos sobre os mesmos hooks `ifnet`/`ng_ether`. Como a pilha do OSv vem do FreeBSD, ele serviu de modelo.

## 4. Projeto

### 4.1 `libosvnet` (lado do OSv, `osv/modules/click/`)

Uma pequena API em C (`include/osvnet.h`) compilada contra os headers do kernel. O Click inclui só esse header, nunca headers do kernel BSD, que entrariam em conflito com os da libc, como `<sys/*.h>`.

- `osvnet_open("eth1")`: pega uma referência à ifnet (`ifunit_ref`) e instala os dois hooks. Enquanto nada é capturado, os hooks deixam o tráfego passar sem alteração.
- Duas filas de captura por interface:
  - `OSVNET_DEVICE_RX`: frames vindos do fio, tirados do `if_input`;
  - `OSVNET_HOST_TX`: frames que a pilha do OSv envia, tirados do `if_transmit`.
- `osvnet_burst()` retira frames da fila. Frames de um só mbuf são entregues **sem cópia** (o ponteiro aponta para o buffer do driver, e o cookie é o mbuf). Mbufs encadeados são copiados para um buffer contíguo.
- `osvnet_device_tx()` envia para a placa (`if_transmit` original); `osvnet_host_rx()` entrega um frame à pilha (`if_input` original). Os dois copiam, usando `m_devget`.
- As filas são anéis limitados protegidos por mutex, porque o lado host TX pode ter várias threads produtoras. Um callback de notificação roda depois de cada inserção.
- `osvnet_on_termination()` encapsula `osv::this_application::on_termination_request`, para que o Click também não precise de headers do OSv para o pedido de `stop`.

### 4.2 Elementos do Click (`click/elements/osv/`, grupo `osv`, ativado com `--enable-osv`)

| Elemento | Faz | Portas |
|---|---|---|
| `FromOSvDevice(eth1)` | assume o RX da placa; empurra os frames | 0 entradas / 1 saída push |
| `ToOSvDevice(eth1)` | envia para a placa | 1 entrada agnóstica |
| `ToOSvHost(eth0)` | entrega frames à pilha do OSv | 1 entrada agnóstica |
| `FromOSvHost(eth0)` | pega os frames que a pilha do OSv envia | 0 entradas / 1 saída push |

- Handlers: `count`, `bytes`, `errors`, `dropped`, `mac`, `mtu`, `ifindex`, `reset_counts`.
- Os elementos de captura marcam as anotações de cabeçalho MAC e de tipo de pacote, como o `FromDevice` do Click.
- **Threads:** a thread do driver não pode mexer no escalonador do Click. Cada elemento de captura tem um `eventfd` no laço de select do Click. O `notify()` da thread do driver só escreve nele quando o elemento o armou, isto é, quando a fila dele tinha esvaziado. A thread do roteador então roda `selected()`, que reagenda a task. A task continua rodando enquanto houver frames esperando. (A primeira versão chamava `Task::reschedule()` na thread do driver e travava; veja 5.1.)
- **RX sem cópia:** `Packet::make(data, len, destructor, cookie)`; o destrutor chama `osvnet_frame_free(cookie)`, que libera o mbuf e devolve o buffer ao driver.
- **O TX copia** por enquanto, o que é mais simples e seguro entre threads. TX sem cópia (`m_extadd` com um destrutor que libera o Packet) é uma otimização para depois.

### 4.3 Posse das placas

O OSv agora assume todas as placas (sem `--maxnic`). A primeira (`eth0`) é a gerência; as demais são portas do roteador: `eth1`, `eth2`, ..., ativas e sem endereço IP. Elas aparecem na API REST de rede, como combinado.

O OSv inicia DHCP em todas as interfaces, o que mandaria os DHCPDISCOVER do próprio OSv pelas portas do roteador. Uma nova opção de boot, `--dhcp-iface=eth0` (separada por vírgula, pode repetir), limita o DHCP às interfaces listadas (`loader.cc`, `core/dhcp.cc`, `include/osv/dhcp.hh`).

As portas do roteador também não podem negociar offloads com o host. Uma segunda opção de boot, `--plain-iface=eth1,eth2`, faz isso (seção 5.1, offload de checksum).

### 4.4 Integração ao build

- O módulo `click` do OSv (`modules/click/Makefile`) compila a `libosvnet.so` e depois o próprio Click, fora da árvore, a partir de `CLICK_SRC` (padrão: `../click`, o layout de submódulos do click-on-osv):
  - `configure --enable-userlevel --enable-user-multithread --enable-osv --enable-local --enable-wifi`;
  - `make elemlist`, depois `make -C userlevel click LDFLAGS="-shared -L... -Wl,--no-as-needed -losvnet"`.
- O `-shared` vai só para o `make`, não para o `configure`, porque os testes de execução do configure precisam gerar executáveis de verdade.
- No Click:
  - o `configure.in` ganha o grupo de elementos `osv` (`ELEMENTS_ARG_ENABLE(osv, ...)`), que precisa de `OSV_SDK`, define `HAVE_OSV`, acrescenta `-I$OSV_SDK/modules/click/include` e a provisão `osv`;
  - o `userlevel/click.cc` registra `osvnet_on_termination()` para que o pedido de stop do `click_plugin` encerre o roteador (aplicações do OSv não recebem sinais).

## 5. Passos e resultados

| # | Passo | Resultado |
|---|---|---|
| 1 | Ambiente de build: chroot Ubuntu 24.04 (gcc 13, QEMU 8.2) num user namespace, mesmo método do build de 2017 | ok |
| 2 | OSv master, sem alterações, `image=httpserver-html5-gui,cli` | compila; boota em TCG. Dois problemas de composição: o httpserver iniciava duas vezes ("Address in use") e a API REST respondia 404 (plugins da API fora da imagem). Os dois foram corrigidos ao montar a imagem (passo 10, N2) |
| 3 | Branch `osv-native` do Click = kohler master + elementos DHCP (cherry-pick de `55a9f63`) + `--enable-osv` + hook de término | feito |
| 4 | `--dhcp-iface` no OSv | feito; só a `eth0` roda DHCP |
| 5 | `libosvnet` + Makefile do módulo | feito |
| 6 | Elementos FromOSvDevice / ToOSvDevice / ToOSvHost / FromOSvHost | feito |
| 7 | Primeiro teste de boot, encaminhamento eth1 para eth2 (`tests/confs/t_native_fwd.click`) | o encaminhamento funciona, depois trava (veja 5.1) |
| 8 | Despertar por eventfd | estável: 3946/3946 frames encaminhados pelo Click em 40 s, ocioso quando o tráfego para |
| 9 | `httpserver-click_plugin` portado para o `httpserver-api` atual (ponto de entrada `httpserver_plugin_register_routes`), cliente do ControlSocket e métricas reescritos (veja [legacy-defects.pt-BR.md](legacy-defects.pt-BR.md), seção 4) | compila |
| 10 | Imagem `image=cli,httpserver-click_plugin`; boot com `--dhcp-iface=eth0 /cli` | a API REST do OSv e `/click_plugin/*` respondem; a interface web dava 404 até a correção N2, depois `/dashboard/` 200 |
| 11 | Funções de exemplo migradas para `FromOSvDevice`/`ToOSvDevice` com nomes de interface; `click -q` em cada uma no OSv | as seis carregam |
| 12 | Nomes de interface no lugar de MACs (`ARPQuerier(ip, eth1)`) | falhava ("SRC: parse error") até a correção N1 no netlink do OSv; depois `eth1` resolve para `52:54:00:00:00:10` |
| 13 | REST ponta a ponta (`tests/rest_client.sh`): grava função, inicia, tráfego, métricas, id VNF, para, função com erro, log | tudo passa: 1957/1958 frames encaminhados, Net RX/TX 44% com `CLICK_LINK_SPEED_BPS=100000`, função com erro informada em `/click_plugin/log` |

### 5.1 Problemas encontrados e correções

- **O `$(call quiet, ...)` partia as flags de link.** O GNU make separa os argumentos de `$(call ...)` nas vírgulas, e `-Wl,--no-as-needed` tem uma. Correção: manter as flags numa variável (`CLICK_LDFLAGS`).
- **Build antigo do Click dentro da árvore.** O build de 2017 tinha sido configurado dentro da árvore de fontes (`config.status`, objetos). O novo build fora da árvore os encontrava pelo VPATH e falhava (`ar: nameinfo.o: No such file`). Correção: `git clean -fdX` (só arquivos ignorados) no checkout do Click.
- **Travamento: `Spinlock::release(): assertion "owner == click_current_processor()" failed`.** A primeira versão chamava `Task::reschedule()` na thread do driver. Isso disputava com `fast_reschedule()`, que só é seguro na thread da própria task enquanto ela roda. Correção: o padrão canônico do Click userlevel para eventos externos, um descritor de arquivo no laço de select do Click:
  - o elemento tem um `eventfd`, registrado com `add_select()`;
  - quando a fila esvazia, a task *arma* uma flag atômica e confere a fila de novo (assim nenhum frame se perde entre a conferência e o armar);
  - o `notify()` do produtor só escreve no eventfd se a flag estiver armada: no máximo uma escrita por transição de vazio para não vazio, não uma por pacote;
  - `selected()` roda na thread do roteador e chama `reschedule()`.
- **stderr fora do console (problema de 2017): explicado e resolvido.** O `click.cc` do fork de 2017 sempre redirecionava o stderr para `click_errors.txt` quando compilado para o OSv (`freopen`, commit `f4b869b`); o OSv não era a causa. O porte nativo só redireciona quando `CLICK_LOG_FILE` está definida (o click_plugin a define), então o Click rodado pela linha de comando mostra seus erros (`No such file or directory`, `unrecognized option`) no console. Note que o comando `print >stderr` do elemento `Script` do Click grava num *arquivo* chamado `stderr`, não na saída de erro.
- **O Click não conseguia resolver nomes de interface para endereços MAC.** O `AddressInfo` do Click lê as interfaces com `getifaddrs()` e só aceita entradas `AF_PACKET` com `sll_hatype == ARPHRD_ETHER`. O `getifaddrs()` da musl as monta a partir do `RTM_NEWLINK` do netlink, e o netlink do OSv colocava o tipo BSD `IFT_ETHER` (6) em `ifi_type`; no Linux, 6 é `ARPHRD_IEEE802`. Correção no OSv: traduzir IFT para ARPHRD (N1 em legacy-defects.pt-BR.md).
- **`vnf_identification` devolvia todos os campos como `"provider"`.** Bug do próprio plugin novo: uma atribuição encadeada `a = b = ""` de `json_element`s. A atribuição por cópia deles também copia o nome do campo, então todos foram renomeados. Correção: atribuir um a um.
- **As métricas de rede davam 0** com o tráfego de teste (cerca de 50 kbit/s é 0,005% de 1 Gbit/s). Não era bug, mas escondia se a conta estava certa. A velocidade do enlace agora é configurável (`CLICK_LINK_SPEED_BPS`), o que também resolve o A12; com 100 kbit/s o tráfego de teste marca 44%.
- **Atribuição errada, corrigida:** o item C2 foi primeiro atribuído ao OSv no `rebuild-2026.md`; os documentos agora apontam a causa real.
- **O TCP não passava pelo Click (offload de checksum; o mesmo problema do ClickOS em 2016).** Ping e UDP do pktgen passavam, o TCP do iperf3 falhava (t5 do benchmark); a imagem DPDK de 2017 passava. O virtio-net do OSv negociava `GUEST_CSUM`, `GUEST_TSO4` e `GUEST_UFO`, então o host entregava quadros TCP com checksum parcial (só o pseudo-cabeçalho, flag `NEEDS_CSUM`) e, com tráfego TSO, quadros de 64 KB; o OSv só os marcava como válidos. O Click os encaminhava como estavam e o receptor os descartava. No outro sentido, a pilha do próprio OSv entregava checksums parciais e quadros TSO ao `FromOSvHost`. A imagem de 2017 funcionava porque o PMD virtio do DPDK não negocia offloads. O mesmo sintoma, com a mesma causa, foi discutido com os desenvolvedores do ClickOS em 2016 ([sysml/clickos#33](https://github.com/sysml/clickos/issues/33)). Correção no OSv: opção de boot `--plain-iface` (`loader.cc`, `drivers/virtio-net.cc`); as NICs listadas negociam só MAC, MRG_RXBUF e STATUS, então o host completa e segmenta os quadros e a pilha do OSv calcula os próprios checksums (`if_hwassist` = 0). A imagem boota com `--plain-iface=eth1,eth2`; a `eth0` mantém os offloads. Os testes funcionais não enxergam isso (as NICs de socket do QEMU não têm offload); o t5 do benchmark é o teste de regressão.

### 5.2 Interface web, CLI e empacotamento

| # | Passo | Resultado |
|---|---|---|
| 14 | Interface web do fork osv-gui do usuário (aba Click), como submódulo do OSv (`modules/httpserver-html5-gui/osv-gui`, branch `osv-native`). O código do dashboard foi revisado e corrigido (G1 a G11 em legacy-defects.pt-BR.md) | a aba Click funciona com o plugin nativo |
| 15 | Teste no navegador: Chromium headless via Playwright no chroot de build (`tests/gui_flow.py`, `tests/gui_shot.py`). Uma captura mostrou a linha de exemplos por cima do editor (G9) | depois da correção, nada se sobrepõe; o fluxo "carregar exemplo, Update NF, Stop NF" passa sem erros na página |
| 16 | Seletor de exemplos no editor: lista `/click_confs` pela API de arquivos do OSv e carrega a função escolhida no editor (aplicada com Update NF) | feito |
| 17 | Comando `click` na CLI do console (`osv/modules/cli/commands/click.lua`): status, start, stop, restart, log, metrics, show, list, load | feito; testado no console serial (`tests/cli_click.sh`) |
| 18 | click-on-osv: `build-rootless.sh` (chroot Ubuntu 24.04, sem root), `build.sh` (máquina com as dependências do OSv), `tests/run-qemu.sh` (eth0 de gerência, eth1/eth2 em sockets UDP, `-cpu max` sem KVM), `tests/run-all.sh` | feito |
| 19 | Limpeza dos branches novos (seção 6) | feito |
| 20 | Clone limpo do GitHub, build e todos os testes | veja a seção 7 |

Problemas encontrados nesta fase:

- **Esperas do Playwright.** O `networkidle` nunca acontece porque a interface consulta o servidor o tempo todo; é preciso esperar o `load` e elementos específicos. Elementos `<option>` nunca contam como visíveis, então se espera `state="attached"`.
- **O layout do editor (G9).** O cabeçalho da caixa é flutuante. O textarea começava atrás dele e era empurrado para baixo, transbordava da própria linha, e a linha de baixo era desenhada por cima. Correção: limpar o float e montar a caixa como coluna flex.
- **Bug do osv-gui upstream achado pelo teste no navegador:** `BatchRequests.reject` usava um `err` indefinido, então um lote de requisições com falha gerava `err is not defined` em vez de informar o erro.
- **O build a partir de um clone limpo falhou: `--enable-osv requires OSV_SDK`.** O workspace de desenvolvimento escondia isso. Num clone novo, as datas dos arquivos são arbitrárias, e o `configure.in` ficou mais novo que o `configure`. O Makefile do Click então rodou de novo o autoconf do host (2.71) e o `configure` pelo `config.status`, e essa segunda rodada não tinha `OSV_SDK`. Correções:
  - no Click, `OSV_SDK` agora é uma variável preciosa (`AC_ARG_VAR`), então o `config.status --recheck` a mantém;
  - o módulo do OSv chama o make do Click com `AUTOCONF=:` e com `OSV_SDK` definida, então o `configure` versionado nunca é regerado.

  Conferido tocando o `configure.in` antes de um build, e depois com um novo clone limpo (seção 7).

## 6. Limpeza

O código antigo continua nos branches e tags de 2017 (`master`, `testes`, `testes-v1`), que não foram alterados. Nenhum repositório foi apagado ou renomeado, então links para eles continuam funcionando. Nos branches novos:

- **click-on-osv `osv-native`:**
  - o submódulo `osv-dpdk` saiu, e o repositório [lmarcuzzo/osv-dpdk](https://github.com/lmarcuzzo/osv-dpdk) só é necessário para a versão de 2017;
  - os binários de 2017 saíram: `images/click-on-osv.img` e `.ova` (build com DPDK) e `click-on-osv.qemu`. A imagem agora é saída do build e não é versionada, porque cada build acrescentaria cerca de 20 MB ao histórico (B5);
  - as instruções de build com DPDK foram substituídas.
- **click `osv-native`:**
  - os elementos de `elements/local` do upstream que o commit DHCP de 2017 tinha apagado foram restaurados (C7);
  - os arquivos gerados `dhcp-uelem.*` e `dhcp-umain.cc` saíram;
  - o `configure` foi regerado com o autoconf 2.69, a versão que o upstream usa, e só difere do upstream nas partes do `osv`;
  - os workflows de GitHub Actions do upstream (`.github/workflows`) saíram. O fork não os usa, e o GitHub recusa o push de arquivos de workflow sem o escopo `workflow` no token.
- **osv-gui `osv-native`:**
  - arquivos do upstream alterados em 2017 sem efeito voltaram ao original: um `console.log` no gráfico de threads, logs de depuração comentados, espaços;
  - o `logo_osv_bkp.png`, sem uso, saiu;
  - o título da página não tem mais o nome da VM de teste de 2017.
- **osv `upstream-2026`:** o `modules/click/usr.manifest` é gerado pelo build e não é mais versionado.

## 7. Verificação a partir de um clone limpo

O workspace usado no desenvolvimento tinha restos (árvores já configuradas, builds anteriores) que podem esconder problemas. Por isso o resultado foi conferido do jeito que um usuário novo o obteria: um clone novo do GitHub, compilado com o `build-rootless.sh` num chroot Ubuntu 24.04 novo, criado pelo próprio script.

```
git clone --recursive -b osv-native https://github.com/lmarcuzzo/click-on-osv
cd click-on-osv
./build-rootless.sh
tests/run-all.sh images/click-on-osv.img
```

O que isso encontrou, em ordem:

| # | Problema | Causa | Correção |
|---|---|---|---|
| 1 | O build falhou: `--enable-osv requires OSV_SDK` | Num clone novo o `configure.in` pode ficar mais novo que o `configure`; o Makefile do Click rodou de novo o autoconf e o configure, e essa segunda rodada perdeu o `OSV_SDK` (5.1) | `OSV_SDK` virou variável preciosa no `configure` do Click; o módulo do OSv chama o make do Click com `AUTOCONF=:` |
| 2 | Os testes de REST, GUI e CLI falharam depois do tráfego | Scripts de teste: a VM em segundo plano lia `/dev/zero` como entrada do console, e matar o `run-qemu.sh` deixava o QEMU na porta 18000 | `CONSOLE_INPUT=0` (console só como saída); o `run-qemu.sh` para o QEMU quando é morto |
| 3 | O `run-all.sh` não acusava nada mesmo quando tudo falhava | Ele sempre saía com código 0 | Ele confere os resultados e mostra `PASS`, ou `FAIL` com código 1 |
| 4 | Cerca de 1 rodada em 6: o OSv abortava no `/click_plugin/start` | Corrida no carregador ELF do OSv entre o início da CLI e os plugins do httpserver (N5 em legacy-defects.pt-BR.md). Achada repetindo o teste de REST até falhar e lendo a VM parada com o gdbstub do QEMU e o `scripts/loader.py` do OSv (`osv syms`, `bt`, `osv info threads`) | `core/elf.cc`: cada `init_library()` adiado pega a lista da sua própria carga |
| 5 | Uma VM morta travava o teste de REST | `curl` sem timeout | Timeout de 30 s em todas as requisições |

Resultado depois das correções: o clone limpo compila, e o `tests/run-all.sh` passa em REST (tráfego encaminhado da eth1 para a eth2, métricas, identificação VNF, parada, função com erro no log), GUI (exemplos, Load example, Update NF, Stop NF, sem erros na página) e CLI (comandos `click`). O teste de REST passou 20 vezes seguidas com a correção do carregador (antes: 2 abortos em 11 rodadas).

## 8. Notas para depois

- **Placas de 10 Gb em Linux nativo:** o OSv só tem drivers para virtio-net, vmxnet3 e ENA, não para Intel ixgbe/i40e/ice. Num host Linux com placa de 10G, a VM do OSv deve receber virtio-net com backend vhost-net ou vhost-user, em bridge ou switch com a placa física. Entregar a própria placa ao OSv (PCI passthrough, SR-IOV) exigiria um driver novo no OSv. Como o Click se conecta no nível da `ifnet`, ele funciona com qualquer driver do OSv.
- **Offloads:** se o backend do host entregar ao convidado frames GSO/LRO grandes (vnet_hdr com guest TSO), as portas do roteador veriam frames maiores que a MTU. A conferir; a correção provável é desligar os offloads do convidado nas portas do roteador.
- **Click no Linux:** o grupo de elementos `osv` fica desligado sem `--enable-osv`, então o Click continua compilando e rodando no Linux como antes.
