# Click on OSv: avaliação de desempenho

*English: [benchmark.md](benchmark.md)*

O kit em [`bench/`](../bench) compara três jeitos de rodar as mesmas funções Click num host KVM:

| DUT | O que é | Elementos do Click |
|---|---|---|
| `native` | este branch: OSv 2026 + Click master, Click ligado à pilha de rede do próprio OSv (sem DPDK) | `FromOSvDevice` / `ToOSvDevice` |
| `native-poll` | a mesma imagem, com `FromOSvDevice(ethN, POLL 20)`: polling adaptativo na recepção (janela de 20 µs) | `FromOSvDevice` / `ToOSvDevice` |
| `dpdk2017` | a imagem de 2017 (OSv + DPDK 2.1, PMD virtio), a plataforma do artigo do IM 2017 | `FromDPDKDevice` / `ToDPDKDevice` |
| `linux` | VM Ubuntu Server 24.04 com o Click userlevel compilado do mesmo commit do Click do `native` | `FromDevice` / `ToDevice` (AF_PACKET) |

A pergunta é: quão rápido é o porte nativo em relação à versão DPDK de 2017 e a uma VM Linux comum, e quanto ele custa em tempo de boot, memória e CPU do host.

## Metodologia

Os testes seguem os três artigos que avaliaram esta plataforma ou suas antecessoras (os PDFs não estão no repositório):

- **IM 2017** (Marcuzzo et al., *Click-on-OSv: A Platform for Running Click-based Middleboxes*): vazão de uma função de encaminhamento por tamanho de quadro, no estilo da RFC 2544, emissor e receptor ligados ao DUT por bridges, um núcleo dedicado e 192 MB por VM.
- **ISCC 2016** (Bondan et al., ClickOS, CoreOS e OSv comparados para gerência de NFV): tempo de boot, tempo de resposta e consumo de memória conforme cresce o número de instâncias (1 a 128).
- **AINA 2018** (Tavares et al., *NIEP*): VNFs Click-on-OSv (roteador estático com 1 núcleo/192 MB, firewall) em cadeia, tempo de boot de 2 a 16 instâncias iniciadas em paralelo, vazão TCP com iperf, 30 execuções por ponto e intervalos de confiança de 99%.

| Teste | Mede | Base | CSV |
|---|---|---|---|
| t1 | taxa máxima de encaminhamento (gerador a toda velocidade) e taxa sem perda da RFC 2544 (busca binária), por tamanho de quadro 64..1500 B, `forward` e `router` | IM 2017, RFC 2544 | `t1_mfr.csv`, `t1_rfc.csv` |
| t2 | tempo de ida e volta (ping) através do DUT por tamanho de quadro; média, p50, p99 | ISCC 2016 (tempo de resposta) | `t2_rtt.csv` |
| t3 | tempo de boot de N VMs iniciadas juntas: até a gerência responder e até o Click rodar; memória (PSS dos processos QEMU, queda do `MemAvailable`) | ISCC 2016, AINA 2018 | `t3_boot.csv`, `t4_mem.csv` |
| t4 | menor memória do convidado que inicia e encaminha | ISCC 2016 (recursos mínimos) | `t4_minmem.csv` |
| t5 | vazão TCP (iperf3) através de `forward`, `firewall` e `router` | AINA 2018 | `t5_tcp.csv` |
| t6 | cadeia de K = 1..4 DUTs: taxa de encaminhamento (64 e 1500 B) e TCP | AINA 2018 (cadeias de serviço) | `t6_chain.csv` |
| t7 | CPU do host gasta por DUT (threads do QEMU + suas threads vhost), ocioso e sob cargas fixas | novo: mostra o custo do polling do DPDK | `t7_cpu.csv` |

Cada repetição é uma linha de CSV; o [`bench/analyze.py`](../bench/analyze.py) calcula médias com intervalos de confiança pela t de Student (95%, ou 99% no perfil `paper`), escreve o `summary.md` e gera os gráficos (matplotlib).

### Topologia

```
 netns cobA          br0            DUT 1            br1   ...   brK          netns cobB
 [ga]--veth--[ga-br]==(bridge)==[tap1a] eth1  eth2 [tap1b]==(bridge)== ... ==[gb-br]--veth--[gb]
```

- O gerador e o receptor são dois network namespaces do host, `cobA` e `cobB`. O tráfego vai `ga` → bridge → `eth1` do DUT → Click → `eth2` do DUT → bridge → `gb`; com K DUTs, eles ficam encadeados por K+1 bridges.
- As bridges têm ageing 0: inundam como um hub, então as funções não precisam reescrever endereços MAC (a mesma montagem de 2017).
- Cada DUT também tem a `eth0` na rede user do QEMU, só para gerência: API REST (OSv, redirecionada para `127.0.0.1:18000+j`) ou ssh (Linux, `127.0.0.1:2200+j`). A função é carregada por ela (`write_file` + `start` no OSv).
- As NICs de dados são virtio-net com vhost. Cada DUT tem 1 vCPU fixada num núcleo do host (`DUT_CPU_LIST`) e suas threads vhost fixadas em outro (`VHOST_CPU_LIST`; no host de teste, o irmão SMT, então cada DUT ocupa um núcleo físico). A thread do pktgen tem um núcleo físico próprio (`GEN_CPU`).
- Os discos dos DUTs são overlays qcow2 de uma cópia da imagem em `/dev/shm`, para que um disco lento não entre nos tempos de boot.

### Tráfego

- **pktgen** (módulo do kernel) no `cobA`: UDP porta 9, um único fluxo, tamanho de quadro S contando o FCS (o pktgen recebe S−4). Um socket UDP escuta na porta 9 no `cobB`; sem ele, o kernel responderia cada quadro com ICMP e mandaria tráfego de volta pelo DUT.
- Os contadores são o `tx_packets` da `ga` e o `rx_packets` da `gb`; espera-se 1 s pelos quadros em trânsito.
- O `router` usa endereços em duas sub-redes (192.168.121.0/24 e 192.168.122.0/24) e quadros endereçados à `eth1` do DUT; `forward` e `firewall` usam 10.70.0.0/24.
- O t1 não roda o `firewall`: ele só deixa passar TCP, e o pktgen manda UDP. O t5 (TCP) cobre essa função.
- **iperf3** para TCP, **ping** para RTT (carga S−46, para o quadro ter S bytes com FCS).

### Funções

O [`bench/funcs/`](../bench/funcs) tem as três funções escritas com os elementos nativos. O `func_for` em [`bench/lib.sh`](../bench/lib.sh) as traduz para os outros DUTs: `FromDPDKDevice(0|1)` e os MACs das NICs para o `dpdk2017` (o OSv de 2017 não resolve nomes de interface, defeito N1 em [legacy-defects.pt-BR.md](legacy-defects.pt-BR.md)); `FromDevice(ethN, PROMISC true)` e `Queue -> ToDevice` para o Linux.

### Perfis

| Perfil | Uso | Repetições | Ensaio | Tamanhos | VMs no t3 |
|---|---|---|---|---|---|
| `smoke` | confere se o kit funciona; os números não valem nada | 1 | 5 s | 64, 1500 | 1, 2 |
| `quick` | primeira olhada | 10 | 10 s | 64..1500 (7) | 1..8 |
| `paper` | números finais (regra do AINA 2018: 30 execuções, IC de 99%) | 30 | 60 s | 64..1500 (7) | 1..32 |

## Como rodar

Num host Linux com KVM, como root (bridges, taps, namespaces, pktgen):

```sh
sudo apt install qemu-system-x86 qemu-utils iperf3 ethtool python3-matplotlib cloud-image-utils
./build-rootless.sh                                  # images/click-on-osv.img (native)
bench/linux-dut/build.sh                             # bench/linux-dut/ubuntu-click.qcow2 (linux), sem root
sudo IMG_DPDK2017=/caminho/da/2017.img bench/run.sh -p quick
```

- `-d "native dpdk2017 linux"` escolhe os DUTs, `-t "t1 t5"` os testes.
- A imagem de 2017 é gerada a partir do branch `testes` ([rebuild-2026.pt-BR.md](rebuild-2026.pt-BR.md)); o caminho dela vai em `IMG_DPDK2017`.
- Os resultados ficam em `bench/results/<data>-<perfil>/`: CSV bruto, `meta.txt` (kernel, QEMU, CPU, hashes das imagens, commit do repositório), `profile.conf`, `summary.md` e gráficos PNG. `bench/analyze.py DIR` refaz a análise.
- Consoles e logs do QEMU dos DUTs ficam em `/dev/shm/cobench` durante a execução.
- Nada mais deve carregar o host durante uma execução; para números estáveis, fixe o governador de frequência da CPU (`cpupower frequency-set -g performance`).

## Limites

- Tudo roda num só host: o gerador, as bridges e o vhost disputam CPU com os DUTs (os núcleos são fixados para reduzir isso). Os números absolutos dependem do host; o que vale é a comparação entre os DUTs no mesmo host. Testes a taxa de linha com NICs físicas de 10 GbE (e TRex) ficam para o futuro.
- O pktgen manda um só fluxo; não há mistura de tráfego (IMIX).
- O artigo de 2017 usou Xen; este kit usa KVM para os três DUTs.
- O DUT `linux` é uma referência funcional, não uma rápida: os elementos `FromDevice`/`ToDevice` do Click userlevel (AF_PACKET) servem para compatibilidade, não para desempenho, como diz a documentação do Click. Taxas baixas ali são esperadas; o `FromDPDKDevice` sempre foi mais rápido.
- O DPDK faz polling: no t7, o `dpdk2017` ocupa o núcleo inteiro mesmo ocioso, por projeto.

## Resultados

Pendente: as execuções `quick` e `paper` serão acrescentadas aqui, com a descrição do host.

### Situação da primeira versão nativa

A primeira versão nativa não supera a imagem DPDK de 2017: nas execuções preliminares (uma repetição, quadros de 64 B, mesmas condições de host) as duas encaminham mais ou menos a mesma taxa, e a nativa ainda descarta muitos quadros dentro do convidado quando sobrecarregada. Nenhuma das duas chega perto do ClickOS, que relatou taxas próximas da taxa de linha de 10 Gbit/s com seu caminho de dados netmap/VALE no Xen (Martins et al., NSDI 2014). O caminho de dados nativo precisa de mais otimização; o que já foi feito:

- as threads vhost de cada DUT herdavam o núcleo da vCPU no host (`taskset` no QEMU), então a vCPU esperava pela thread que move seus pacotes; o kit agora dá a elas um núcleo próprio (`VHOST_CPU_LIST`). Só isso dobrou a taxa do native (de cerca de 160 para 320 kpps) e é uma propriedade da montagem de teste, não da plataforma;
- cada NIC de dados tem sua própria thread vhost; dividindo um núcleo, as duas threads esperavam uma pela outra. O kit agora dá à thread de cada NIC um núcleo próprio (dois por DUT);
- contrapressão no `osvnet` (lado do OSv): quando o anel do Click enche, a thread de recepção do driver dorme em vez de tirar quadros da NIC e descartá-los, então o host descarta o excedente sem custo para o convidado. Antes, 71% dos quadros que o convidado recebia sob sobrecarga eram descartados no anel do Click.

Com essas mudanças, nas execuções preliminares (64 B, uma repetição) tanto o native quanto a imagem de 2017 encaminham cerca de 720 kpps, o limite do gerador de uma thread, o native sem perda; o TCP pelo DUT native passou de 1,4 para cerca de 6,2 Gbit/s. Com duas threads do pktgen (`GEN_CPU_LIST`), o gerador oferece cerca de 1,4 Mpps; as duas imagens então encaminham cerca de 800 kpps, e a thread vhost da NIC de saída fica em cerca de 100% nos dois casos: o teto é o caminho de saída do host, não os DUTs. Acima dele, os DUTs só podem ser comparados pela CPU a taxas fixas (t7). A 500 kpps os dois encaminham sem perda; o laço ocioso do OSv gira antes de parar, então sob carga a vCPU do native parece ocupada como o polling do DPDK, mas ela para quando não há tráfego.

- envio zero-copy: um quadro recebido pelo `FromOSvDevice` e enviado pelo `ToOSvDevice` sem que o Click troque ou compartilhe seu buffer volta ao driver como o mesmo mbuf, em vez de ser copiado para um novo. A 500 kpps a CPU do convidado fora do laço ocioso (amostras fora do laço ocioso do OSv) caiu de 62% para 56%; TCP cerca de 6,4 Gbit/s.

- polling adaptativo na recepção (`FromOSvDevice(ethN, POLL <µs>)`, DUT `native-poll`): depois que o anel de recepção esvazia, o driver continua consultando-o pela janela antes de religar as interrupções. Saídas de VM por quadro encaminhado: 1,88 → 0,51 a 100 kpps, 0,33 → 0,17 a 500 kpps (janela de 20 µs; 50 e 200 µs não foram melhores); CPU ociosa igual (8%); p50 do RTT igual ou menor; TCP um pouco maior. Sob sobrecarga (acima do teto do host) encaminha 8–13% menos, porque a thread de polling disputa a única vCPU com o Click.

Testado e descartado: avisar o host uma vez por rajada do Click em vez de uma vez por quadro (kicks adiados no xmitter do virtio do OSv). Cortou 20% dos kicks (de 0,14 para 0,11 por quadro a 500 kpps), mas mudou a CPU do vhost de saída em cerca de 3% e a taxa em nada, então foi revertido; o custo restante da imagem nativa no host vem das interrupções (o DPDK faz polling com as interrupções desligadas): 0,31 saídas de VM por quadro contra 0,06.
