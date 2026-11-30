# Instalação

O `./build-rootless.sh` (ou `./build.sh`) grava a imagem nesta pasta como `click-on-osv.img`, um disco qcow2. Ela é usada como está no KVM/QEMU, ou convertida para o VirtualBox.

A VM precisa de pelo menos duas placas de rede:

| Placa | Papel |
|---|---|
| 1ª (eth0) | Gerência: DHCP, interface web e API REST na porta 8000, ControlSocket do Click na porta 8001 |
| 2ª, 3ª, ... (eth1, eth2, ...) | Portas do roteador: sem IP, usadas pela função do Click (`FromOSvDevice(eth1)`, `ToOSvDevice(eth2)`) |

O Click abre as portas do roteador em modo promíscuo. Os exemplos em `/click_confs` usam eth1 e eth2.

## Instalação no KVM

O comando abaixo instala a VM com o nome click-on-osv, 512 MB de RAM, 1 vCPU e 3 placas virtio: uma de gerência na rede padrão (normalmente virbr0) e duas portas do roteador. Troque a rede das portas do roteador para onde estiver o tráfego. O parâmetro **--disk path=** deve apontar para a imagem no servidor. A configuração pode ser alterada depois com `virsh edit`.

>sudo virt-install --import --noreboot --name=click-on-osv --ram=512 --vcpus=1 --disk path=/var/lib/libvirt/images/click-on-osv.img,format=qcow2,bus=virtio --os-variant=none --network=network:default,model=virtio --network=network:default,model=virtio --network=network:default,model=virtio --serial pty --cpu host --rng=/dev/random

## Instalação no VirtualBox

Converta a imagem para VDI:

>qemu-img convert -O vdi images/click-on-osv.img images/click-on-osv.vdi

Depois crie uma VM:
- tipo Linux 64-bit, com o VDI como disco num controlador SATA;
- porta serial COM1 ativada, para ver o console.

Configure os adaptadores de rede:
- o **Adaptador 1** é a gerência: ligue-o a uma rede exclusiva de hospedeiro (host-only);
- os demais são portas do roteador: ligue-os onde estiver o tráfego, com modo promíscuo em *Permitir Tudo*;
- use o tipo **virtio-net** em todos os adaptadores.

Também é possível gerar um `.ova` com `osv/scripts/gen-vbox-ova.sh`, que precisa do VirtualBox instalado.

## Instalação no Xen

A imagem qcow2 pode ser usada no Xen. Há uma configuração de exemplo em [xen-config](./xen-config), mas o Xen não é completamente suportado.

# Utilização

Quando a VM sobe, o console mostra o IP de gerência:
```
OSv v0.24-2087-g063a3f20
eth0: 10.0.2.15
Booted up in 0.00 ms
Cmdline: /cli
Rest API server running on port 8000
/#
```
Neste exemplo, a interface web fica em http://10.0.2.15:8000. Só a eth0 recebe IP; a eth1 e a eth2 ficam livres para o Click.

O Click inicia quando pedido, pela interface web, pela CLI ou pela API REST. Ele executa a função em `/func.click`.

### Interface web

A aba Click (`/dashboard/click/`) é uma extensão da interface web do OSv. Ela mostra:
- a VNF em execução (pelo cabeçalho ETSI NFV da função);
- botões de ciclo de vida do Click (iniciar, parar, reiniciar) e da VM (reiniciar, desligar);
- estatísticas de CPU, disco, memória e rede;
- um editor da função, com:
  - **Update NF** (para, grava e inicia);
  - upload de arquivo;
  - um seletor **Example** que carrega uma das funções de `/click_confs`;
- o log do Click, com os erros.

### Console (CLI)

```
click                 estado (rodando?, função carregada)
click list            funções de exemplo em /click_confs
click load firewall   copia /click_confs/firewall.click para /func.click
click start | stop | restart
click show            mostra /func.click
click metrics | log
```

### API REST

A API fica em `/click_plugin`:

| Método | Caminho | O que faz |
|---|---|---|
| GET | `version` | Versão do plugin |
| GET | `running` | Diz se o Click está rodando |
| POST | `start` | Inicia o Click |
| POST | `stop` | Para o Click |
| GET | `read_file` | Lê a função |
| POST | `write_file` | Grava a função (`?path=&content=`) |
| GET | `vnf_identification` | Cabeçalho VNF da função |
| GET | `metrics` | Estatísticas de CPU, disco, memória e rede |
| GET | `log` | Log do Click |

Ela está documentada no Swagger em `/dashboard/swagger/`. O ControlSocket do Click escuta na porta 8001 (`telnet <ip> 8001`, depois `read c0.count`).

> A velocidade de enlace usada nas porcentagens "Net RX/TX" é 1 Gbit/s por padrão. Mude-a com a variável de ambiente `CLICK_LINK_SPEED_BPS`, por exemplo bootando com `--env=CLICK_LINK_SPEED_BPS=10000000000`.
