# Click on OSv: notas da reconstrução de 2026

*English: [rebuild-2026.md](rebuild-2026.md)*

Estas notas explicam como o estado de 2017 do projeto voltou a compilar em 2026, como compilar e testar, e o que ainda está quebrado.

## Versões fixadas

As branches `testes` (e as tags `testes-v1`) dos quatro repositórios fixam uma combinação compilada do zero e testada:

| Repositório | Ref | Commit | Conteúdo |
|---|---|---|---|
| [click-on-osv](https://github.com/lmarcuzzo/click-on-osv) | `testes` | (esta árvore) | scripts de build, testes, submódulos |
| [click](https://github.com/lmarcuzzo/click) | `testes` | `afe0ecb` | master `55a9f63` (elementos DHCP) + correção do link com o DPDK |
| [osv](https://github.com/lmarcuzzo/osv) | `testes` | `4000b34` | master `20ddef2` (correção de métricas) + LPeg fixo + downloads HTTPS |
| [osv-dpdk](https://github.com/lmarcuzzo/osv-dpdk) | `osv-head` | `f77da97` | DPDK 2.1-rc0 para OSv (syuu1228) + config para OSv (PMDs EM/IGB/IXGBE/I40E/FM10K desligados, `RTE_MACHINE=default`) |

As branches `master` não foram alteradas.

## Como as NICs são divididas entre OSv e DPDK

O OSv tem um driver virtio-net próprio, que assume as NICs virtio no boot. A opção de kernel `--maxnic=1` limita esse driver à **primeira** NIC virtio do barramento PCI. Essa NIC fica com a rede de gerência (DHCP, API REST na porta 8000). As demais NICs ficam livres. O EAL do DPDK para OSv (`lib/librte_eal/osvapp/eal/eal_pci.cc`) ignora dispositivos que já têm driver (`is_attached()`), então assume as NICs livres, e o PMD virtio as usa como portas DPDK 0, 1, ...

Por isso a ordem das NICs no barramento PCI importa: a NIC de gerência tem de ser a primeira.

## Compilação

### Build sem root em distro atual (recomendado)

```
git clone -b testes https://github.com/lmarcuzzo/click-on-osv
cd click-on-osv
./build-rootless.sh
```

O script:
1. inicializa os submódulos;
2. cria um chroot Ubuntu 14.04 (gcc 4.8, o mesmo toolchain do Dockerfile do projeto) em `~/.cache/coov-trusty` (altere com `CHROOT=`). Ele roda num user namespace (`unshare -r`), então não precisa de sudo nem de docker;
3. compila o DPDK, depois o Click e por fim o OSv com os módulos `click,httpserver-click_plugin`;
4. gera `images/click-on-osv.img` (qcow2, cerca de 19 MB) e `binary/{click,libintel_dpdk.so}`.

Testado no WSL2 com Ubuntu 24.04. Com o chroot já criado, o build completo levou cerca de 5 minutos em 12 núcleos.

### Build original

O `build.sh` continua funcionando num host ou container Debian 8 / Ubuntu 14.04 (veja o Dockerfile da branch `docker`). É preciso ter o `qemu-system-x86` instalado: o build do OSv boota a imagem no QEMU para popular o sistema de arquivos ZFS, e sem ele a imagem sai vazia (cerca de 6 MB).

## O que estava quebrado e as correções

| Sintoma | Causa | Correção |
|---|---|---|
| DPDK errado no build | O submódulo `osv-dpdk` apontava para o repositório do syuu1228, então o commit de config para OSv (`f77da97`) nunca era usado; o `build.sh` ainda fazia checkout do `osv-head` do syuu por cima do commit fixado | A URL do submódulo agora aponta para o fork lmarcuzzo, fixado em `f77da97` |
| Binário `click` sem `NEEDED libintel_dpdk.so` (o "problema de link" citado no README) | O gcc do Ubuntu passa `--as-needed` por padrão e o `-lintel_dpdk` vem antes dos objetos | `-Wl,--no-as-needed` em `click/userlevel/dpdk.mk` |
| `gzip: stdin: not in gzip format` ao compilar lua/ncurses/libedit | Os servidores de download agora redirecionam HTTP para HTTPS | URLs HTTPS e `curl --location` |
| VM aborta no boot: `json/decode/util.lua:107: attempt to call field 'version'` | O luarocks hoje instala LPeg >= 1.0, que quebra o luajson 1.3.3 usado pela CLI | `lpeg 0.12` fixo |
| `simple_dhcp_server.click` não carregava | O submódulo click estava fixado antes do commit dos elementos DHCP | Submódulo atualizado |
| `ERROR: This system does not support "SSSE3"` | O DPDK é compilado com `-march=core2`; a CPU padrão do QEMU (`qemu64`) não tem SSSE3 | Rodar com `-cpu host` (KVM) ou `-cpu core2duo` (sem KVM) |

## Testes

`tests/run-qemu.sh [imagem] [cmdline-do-osv]` boota a imagem com três NICs virtio:

| NIC | Dono | Lado do host |
|---|---|---|
| 1 | OSv (`--maxnic=1`) | rede user do QEMU, API REST encaminhada para `127.0.0.1:18000` |
| 2 | porta DPDK 0 | socket UDP: o QEMU escuta em `:5000` e envia para `:5001` |
| 3 | porta DPDK 1 | socket UDP: o QEMU escuta em `:5002` e envia para `:5003` |

Usa KVM quando `/dev/kvm` existe e TCG puro caso contrário.

Com a VM rodando, `tests/rest_client.sh` percorre a API REST do `click_plugin`: grava uma função de forwarding em `/func.click`, inicia o Click, roda `tests/traffic.py` (injeta frames Ethernet na porta 0 e conta o que sai na porta 1), lê as métricas e para o Click.

Resultado no QEMU/TCG no WSL2: **1973 de 1974 frames encaminhados** da porta DPDK 0 para a porta 1 pelo PMD virtio; `version`, `write_file`, `read_file`, `start`, `running`, `metrics` e `stop` respondem. É só um teste funcional: TCG não diz nada sobre desempenho.

### Testes de desempenho (próximo passo)

Rodar num host Linux com KVM, usando interfaces tap com vhost, por exemplo:

```
qemu-system-x86_64 -enable-kvm -cpu host -m 2G -smp 2 -drive file=click-on-osv.img,if=virtio -netdev user,id=mgmt,hostfwd=tcp::8000-:8000 -device virtio-net-pci,netdev=mgmt -netdev tap,id=p0,ifname=tap0,script=no,downscript=no,vhost=on -device virtio-net-pci,netdev=p0 -netdev tap,id=p1,ifname=tap1,script=no,downscript=no,vhost=on -device virtio-net-pci,netdev=p1
```

No VirtualBox, configure todos os adaptadores como "Paravirtualized Network (virtio-net)" e deixe a rede de gerência no Adapter 1. O caminho via `.ova` não foi testado.

## Problemas conhecidos

- **O stderr do Click não chega ao console do OSv.** *Causa descoberta depois:* o `userlevel/click.cc` do fork (commit `f4b869b`) sempre executa `freopen("click_errors.txt", "w", stderr)` quando compilado para OSv, então as mensagens vão para esse arquivo (servido em `/click_plugin/log`); não é um problema do OSv. Veja [legacy-defects.pt-BR.md](legacy-defects.pt-BR.md), item C2.
- **O OSv usa `;` para separar comandos no cmdline**, então `click -e "a; b"` vira dois programas. Coloque as configurações em arquivos `.click`.
- **A métrica "CPU Usage" está errada** (pode sair negativa): ela mede a thread main, não a lcore do DPDK que roda o loop de pacotes.
- **O `write_file` grava em qualquer caminho passado na query string, sem autenticação.** Use apenas em rede de laboratório isolada.
- Binários, imagens e artefatos de build (`.o`, `.so`) estão versionados nos repositórios; um build altera arquivos versionados em `osv/modules/`.
- Avisos inofensivos no boot: `could not load libicuuc.so.52`, `libicui18n.so.52`, `libssl.so.1.0.0`, `libcrypto.so.1.0.0`.
