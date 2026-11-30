#!/bin/bash
# [en] Reproducible, rootless build of click-on-osv (native port: Click on the
#      OSv network stack, no DPDK).  Builds inside an Ubuntu 24.04 chroot run
#      in a user namespace (unshare -r): no sudo or docker needed.
#      Tested on WSL2 Ubuntu 24.04.  See docs/native-port-log.md.
# [pt] Build reprodutivel do click-on-osv, sem root (porte nativo: Click na
#      pilha de rede do OSv, sem DPDK).  Compila num chroot Ubuntu 24.04
#      dentro de um user namespace (unshare -r): sem sudo nem docker.
#      Testado no WSL2 Ubuntu 24.04.  Veja docs/native-port-log.pt-BR.md.
#
# Usage/Uso:  ./build-rootless.sh   (from the repo root / na raiz do repo)
# Output/Saida: images/click-on-osv.img (qcow2)
# Env: CHROOT (default ~/.cache/coov-noble), J (jobs, default nproc),
#      CLICK_CONFS_DIRS (extra function dirs for /click_confs, e.g. tests/confs)
set -euo pipefail

COOV=$(readlink -f "$(dirname "$0")")
CHROOT=${CHROOT:-$HOME/.cache/coov-noble}
J=${J:-$(nproc)}
CONFS="/work/click_confs ${CLICK_CONFS_DIRS:+$(for d in $CLICK_CONFS_DIRS; do echo -n "/work/$d "; done)}"
# [en] Kernel command line of the image: DHCP only on eth0 (management);
#      eth1.. are router ports, without IP and without offloads
#      (--plain-iface: frames complete on the wire).  /cli = console CLI.
# [pt] Linha de comando da imagem: DHCP so na eth0 (gerencia); eth1.. sao
#      portas do roteador, sem IP e sem offloads (--plain-iface: quadros
#      completos no fio).  /cli = CLI do console.
CMDLINE=${CMDLINE:---rootfs=zfs --dhcp-iface=eth0 --plain-iface=eth1,eth2 /cli}

# [en] Run a command as "root" inside the chroot, with the repo mounted at /work
# [pt] Executa um comando como "root" no chroot, com o repo montado em /work
inroot() {
  unshare -r -m -p -f bash -c '
    R='"$CHROOT"'; W='"$COOV"'
    for d in dev sys; do mount --rbind /$d $R/$d; done
    mount -t proc proc $R/proc
    mkdir -p $R/work; mount --bind $W $R/work
    cp /etc/resolv.conf $R/etc/resolv.conf
    exec chroot $R /usr/bin/env -i HOME=/root TERM=dumb LANG=C \
      PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin \
      TAR_OPTIONS=--no-same-owner \
      /bin/bash -ec "$0"' "$1"
}

echo "== Submodules"
cd "$COOV"
git submodule sync --recursive
git submodule update --init --recursive

echo "== Ubuntu 24.04 chroot: $CHROOT"
if [ ! -x "$CHROOT/usr/bin/gcc" ]; then
  mkdir -p "$CHROOT"
  U=http://cdimage.ubuntu.com/ubuntu-base/releases/24.04/release/
  F=$(curl -sSL $U | grep -o 'ubuntu-base-24.04[.0-9]*-base-amd64.tar.gz' | sort -u | tail -1)
  # [en] tar ownership errors are expected (the user namespace maps only uid 0)
  # [pt] erros de ownership no tar sao esperados (o user namespace mapeia so o uid 0)
  curl -sSL "$U$F" | unshare -r tar xz -C "$CHROOT" --exclude='dev/*' || true
  inroot '
    echo "APT::Sandbox::User \"root\";" > /etc/apt/apt.conf.d/99nosandbox
    # [en] chown/chgrp to uid/gid != 0 fail in a user namespace: make them no-ops
    # [pt] chown/chgrp para uid/gid != 0 falham em user namespace: viram no-op
    for c in chown chgrp; do [ -e /usr/bin/$c.real ] || mv /usr/bin/$c /usr/bin/$c.real
      printf "#!/bin/sh\n/usr/bin/$c.real \"\$@\" 2>/dev/null; exit 0\n" > /usr/bin/$c; chmod +x /usr/bin/$c; done
    apt-get update
    # [en] qemu-system-x86 is required: the OSv build boots the image to populate ZFS.
    #      ant pulls in Java, used to minify the web GUI.
    # [pt] qemu-system-x86 e necessario: o build do OSv boota a imagem para popular o ZFS.
    #      O ant traz o Java, usado para minificar a GUI web.
    DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
      ant autoconf automake binutils bison build-essential curl flex gawk gdb genromfs \
      git gnutls-bin grep libboost-all-dev libedit-dev libncurses5-dev libssl-dev libtool \
      libyaml-cpp-dev make openssl p11-kit python3 python3-requests python3-dpkt \
      qemu-system-x86 qemu-utils unzip wget lua5.3 liblua5.3-dev pax-utils \
      ca-certificates xz-utils file'
fi

echo "== Click + OSv + image"
# [en] Click is built by OSv's "click" module (osv/modules/click), out of tree,
#      from ../click; the functions in /click_confs come from $CONFS.
# [pt] O Click e compilado pelo modulo "click" do OSv (osv/modules/click), fora
#      da arvore, a partir de ../click; as funcoes em /click_confs vem de $CONFS.
inroot "cd /work/osv && CLICK_CONFS_DIRS='$CONFS' ./scripts/build -j$J image=cli,httpserver-click_plugin \
  && ./scripts/imgedit.py setargs build/last/usr.img '$CMDLINE'"
mkdir -p images
cp -f osv/build/last/usr.img images/click-on-osv.img
echo "OK -> $COOV/images/click-on-osv.img  (cmdline: $CMDLINE)"
