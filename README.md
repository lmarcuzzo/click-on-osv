# GT-FENDE: VNF Server (click-on-osv)

Este projeto executa o [Click Modular Router](https://github.com/kohler/click) no unikernel [OSv](https://github.com/cloudius-systems/osv). O Click é uma aplicação de nível de usuário ligada diretamente à pilha de rede do OSv. Os pacotes passam pelos drivers do próprio OSv (virtio-net e os demais que ele suporta), e o DPDK não é mais usado.

> **Versão de 2017 (DPDK 2.1 + PMD virtio):** branch [`master`](https://github.com/lmarcuzzo/click-on-osv/tree/master), e branch/tag [`testes`](https://github.com/lmarcuzzo/click-on-osv/tree/testes) / `testes-v1` para recompilá-la numa máquina atual ([docs/rebuild-2026.pt-BR.md](docs/rebuild-2026.pt-BR.md)). O repositório [osv-dpdk](https://github.com/lmarcuzzo/osv-dpdk) só é usado por essa versão.

English: [README_en.md](README_en.md)

## Como funciona

- A **eth0** é a interface de gerência. Ela recebe IP por DHCP e atende a API REST, a interface web (porta 8000) e o ControlSocket do Click (porta 8001). A imagem boota com `--dhcp-iface=eth0 --plain-iface=eth1,eth2`: só a eth0 roda DHCP, e eth1/eth2 não negociam offloads com o host (quadros completos, como o Click precisa).
- **eth1, eth2, ...** são portas do roteador, sem IP. A função abre cada uma pelo nome:
  - `FromOSvDevice(eth1)` assume a entrada da porta (`FromOSvDevice(eth1, POLL 20)`: polling adaptativo na recepção, veja abaixo);
  - `ToOSvDevice(eth2)` transmite por ela;
  - `ToOSvHost` / `FromOSvHost` trocam pacotes com a pilha do próprio OSv.
- Sem tráfego, o Click dorme. Por padrão as portas funcionam por interrupção; com `POLL <µs>`, o driver continua consultando o anel de recepção por esse tempo depois que ele esvazia (menos interrupções e saídas de VM sob carga) e devolve a CPU quando o tráfego para.

O que mudou na versão nativa v2 (otimizações do caminho de dados) está em [docs/release-native-v2.pt-BR.md](docs/release-native-v2.pt-BR.md); o desempenho e como ele é medido, em [docs/benchmark.pt-BR.md](docs/benchmark.pt-BR.md).

O projeto, cada passo do porte e os problemas encontrados estão em [docs/native-port-log.pt-BR.md](docs/native-port-log.pt-BR.md). Os defeitos da versão de 2017 e o que foi feito com cada um estão em [docs/legacy-defects.pt-BR.md](docs/legacy-defects.pt-BR.md).

## Uso

A imagem (`images/click-on-osv.img`, qcow2) e como instalá-la e usá-la (KVM/libvirt, VirtualBox, interface web, CLI, API REST) estão descritas em [images](./images/README.md). As funções de exemplo estão em [click_confs](click_confs) e, dentro da imagem, em `/click_confs`.

## Compilação

Repositórios, como submódulos:

| Caminho | Repositório | Branch |
|---|---|---|
| `click` | [lmarcuzzo/click](https://github.com/lmarcuzzo/click) | `osv-native` (kohler/click master + elementos OSv + elementos DHCP) |
| `osv` | [lmarcuzzo/osv](https://github.com/lmarcuzzo/osv) | `upstream-2026` (cloudius-systems/osv master + módulos `click` e `httpserver-click_plugin`) |
| `osv/modules/httpserver-html5-gui/osv-gui` | [lmarcuzzo/osv-gui](https://github.com/lmarcuzzo/osv-gui) | `osv-native` (interface web com a aba Click) |

**Sem root (recomendado).** Compila num chroot Ubuntu 24.04 via user namespaces, sem sudo nem docker. Foi testado no WSL2 Ubuntu 24.04.
```
git clone --recursive -b osv-native https://github.com/lmarcuzzo/click-on-osv
cd click-on-osv
./build-rootless.sh
```

**Numa máquina que já tem as dependências do OSv** (instale-as uma vez como root com `osv/scripts/setup.py`):
```
./build.sh
```

Os dois geram `images/click-on-osv.img`.

- Para incluir suas próprias funções em `/click_confs`: `CLICK_CONFS_DIRS="tests/confs" ./build-rootless.sh`.
- O Click é compilado pelo módulo `click` do OSv (`osv/modules/click`), fora da árvore, com `--enable-osv --enable-local --enable-wifi --enable-user-multithread --disable-dpdk`.

## Testes

`tests/run-all.sh [imagem]` roda os testes funcionais:
- `tests/rest_client.sh`: API REST ponta a ponta. Grava uma função, inicia o Click, injeta tráfego na eth1 (`tests/traffic.py`) e confere que ele sai na eth2. Depois confere as métricas, a identificação VNF, a parada do Click e que uma função com erro aparece no log.
- `tests/gui_flow.py`: a aba Click da interface web, no Chromium headless (Playwright). Carrega um exemplo, atualiza a função e a para.
- `tests/cli_click.sh`: o comando `click` no console do OSv.

`tests/run-qemu.sh` sobe a imagem com 3 NICs virtio:
- eth0: gerência, em 127.0.0.1:18000;
- eth1 e eth2: sockets UDP 5000/5001 e 5002/5003.

Usa KVM se houver, senão QEMU TCG (lento, mas suficiente para testes funcionais).
