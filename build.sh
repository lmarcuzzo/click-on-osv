#!/bin/bash
# [en] Build click-on-osv on a Linux host that has OSv's build dependencies
#      (run osv/scripts/setup.py once as root, or see build-rootless.sh for a
#      build that needs no root).  Native port: Click on the OSv network
#      stack, no DPDK.
# [pt] Compila o click-on-osv num Linux com as dependencias de build do OSv
#      (rode osv/scripts/setup.py uma vez como root, ou use build-rootless.sh,
#      que nao precisa de root).  Porte nativo: Click na pilha de rede do OSv,
#      sem DPDK.
#
# Usage/Uso:  ./build.sh   (from the repo root / na raiz do repo)
# Output/Saida: images/click-on-osv.img (qcow2)
set -euo pipefail
COOV=$(readlink -f "$(dirname "$0")")
J=${J:-$(nproc)}
CMDLINE=${CMDLINE:---rootfs=zfs --dhcp-iface=eth0 --plain-iface=eth1,eth2 /cli}
cd "$COOV"
git submodule sync --recursive
git submodule update --init --recursive
cd osv
./scripts/build -j$J image=cli,httpserver-click_plugin
./scripts/imgedit.py setargs build/last/usr.img "$CMDLINE"
mkdir -p "$COOV/images"
cp -f build/last/usr.img "$COOV/images/click-on-osv.img"
echo "OK -> $COOV/images/click-on-osv.img  (cmdline: $CMDLINE)"
