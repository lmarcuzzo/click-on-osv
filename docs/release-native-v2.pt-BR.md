# Click on OSv: versão nativa v2

*English: [release-native-v2.md](release-native-v2.md)*

A versão nativa v2 é a primeira rodada de otimização do porte nativo (Click na pilha de rede do próprio OSv, sem DPDK). O estado anterior dos branches fica guardado na tag `osv-native-v1` nos três repositórios.

| Repositório | Branch | v1 (tag `osv-native-v1`) | v2 (tag `osv-native-v2`) |
|---|---|---|---|
| click-on-osv | `osv-native` | `abf8a96` | este commit |
| osv | `upstream-2026` | `8f536621` | `b004ebe5` |
| click | `osv-native` | `4bc80eac4` | `814e70e04` |

## Mudanças

**Correção**
- O TCP não passava pelo Click: as portas do roteador negociavam offloads de checksum/TSO com o host, e os quadros chegavam com checksum parcial (o mesmo problema do ClickOS em 2016, [sysml/clickos#33](https://github.com/sysml/clickos/issues/33)). Nova opção de boot do OSv `--plain-iface`; a imagem boota com `--plain-iface=eth1,eth2`.
- `libosvnet` ligada com `-z now` (uma resolução preguiçosa de símbolo com a preempção desligada abortava o OSv).
- Parar a captura podia disputar com um quadro sendo enfileirado (quadro perdido, aviso a um elemento já destruído); corrigido.

**Caminho de dados (`osvnet` do OSv + elementos `osv` do Click)**
- Contrapressão: com o anel de recepção do Click cheio, a thread de recepção do driver dorme em vez de tirar quadros da NIC e descartá-los; o host descarta o excedente sem custo para o convidado.
- Envio zero-copy: um quadro recebido pelo `FromOSvDevice` e enviado sem alteração pelo `ToOSvDevice` volta ao driver como o mesmo mbuf.
- Anel de recepção sem lock (o `ring_spsc` do OSv, o anel por trás dos net channels).
- Polling adaptativo opcional na recepção: `FromOSvDevice(ethN, POLL <µs>)` (novo gancho `if_set_rx_poll` na `ifnet` do OSv). Desligado por padrão.

**Kit de benchmark (`bench/`)**: metodologia baseada no IM 2017, ISCC 2016 e AINA 2018 ([benchmark.pt-BR.md](benchmark.pt-BR.md)); DUTs `native`, `native-poll`, `dpdk2017`, `linux`; threads vhost em núcleos próprios; pktgen com duas threads; várias correções no kit.

## Resultados (preliminares: quadros de 64 B, uma repetição, um host)

| | native v1 | native v2 | imagem DPDK de 2017 |
|---|---|---|---|
| Taxa de encaminhamento, gerador a toda velocidade | ~160 kpps | ~770–790 kpps (teto do host) | ~800 kpps (teto do host) |
| TCP, forward | falhava | ~6,3 Gbit/s | ~2,1 Gbit/s* |
| Saídas de VM por quadro, 500 kpps | — | 0,33 (0,17 com `POLL 20`) | 0,06 |
| CPU do host sem tráfego | — | 8% | 100% de um núcleo (polling) |

\* medido antes das correções do kit. As duas imagens agora param no teto do host (a thread vhost de saída); o número da v1 também era limitado pelo kit (threads vhost dividindo o núcleo da vCPU). Os números finais virão dos perfis `quick` e `paper`. A versão nativa v2 ainda não supera a imagem DPDK de 2017 em vazão, e está longe do ClickOS; a próxima rodada mira o próprio Click (lotes e elementos específicos do OSv).
