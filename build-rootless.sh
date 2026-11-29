#!/bin/bash
# Build reprodutivel do click-on-osv em distro moderna, sem root.
#
# Compila dentro de um chroot Ubuntu 14.04 (gcc 4.8, mesmo toolchain do Dockerfile)
# executado em um user namespace (unshare -r), entao nao precisa de sudo nem docker.
# Testado em WSL2 Ubuntu 24.04.
#
# Uso:  ./build-rootless.sh            (na raiz do click-on-osv)
# Saida: images/click-on-osv.img e binary/{click,libintel_dpdk.so}
#
# Variaveis: CHROOT (padrao ~/.cache/coov-trusty), J (jobs, padrao nproc)
set -euo pipefail

COOV=$(readlink -f "$(dirname "$0")")
CHROOT=${CHROOT:-$HOME/.cache/coov-trusty}
J=${J:-$(nproc)}

# Executa um comando como "root" dentro do chroot, com o repo montado em /work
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
      RTE_SDK=/work/osv-dpdk RTE_TARGET=x86_64-native-osvapp-gcc OSV_SDK=/work/osv \
      /bin/bash -ec "$0"' "$1"
}

echo "== Submodulos"
cd "$COOV"
git submodule sync
git submodule update --init --recursive

echo "== Chroot Ubuntu 14.04 em $CHROOT"
if [ ! -x "$CHROOT/usr/bin/gcc" ]; then
  mkdir -p "$CHROOT"
  # erros de ownership no tar sao esperados (user namespace mapeia so o uid 0)
  curl -sSL http://cdimage.ubuntu.com/ubuntu-base/releases/14.04/release/ubuntu-base-14.04.6-base-amd64.tar.gz \
    | unshare -r tar xz -C "$CHROOT" --exclude='dev/*' || true
  inroot '
    echo "APT::Sandbox::User \"root\";" > /etc/apt/apt.conf.d/99nosandbox
    # chown/chgrp para uid/gid != 0 falham em user namespace; vira no-op
    for c in chown chgrp; do [ -e /bin/$c.real ] || mv /bin/$c /bin/$c.real
      printf "#!/bin/sh\n/bin/$c.real \"\$@\" 2>/dev/null; exit 0\n" > /bin/$c; chmod +x /bin/$c; done
    apt-get update
    # qemu-system-x86 e necessario: o build do OSv sobe a imagem no QEMU para popular o ZFS
    DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
      build-essential git python libboost-all-dev genromfs autoconf libtool ant qemu-utils \
      maven libmaven-shade-plugin-java python-dpkt gawk gnutls-bin openssl python-requests \
      p11-kit g++-multilib libssl-dev libedit-dev curl libncurses5-dev libyaml-cpp-dev \
      ca-certificates wget unzip qemu-system-x86'
fi

echo "== DPDK"
inroot "cd /work/osv-dpdk && make install T=\$RTE_TARGET OSV_SDK=\$OSV_SDK -j$J"

echo "== Click"
inroot "cd /work/click && ./configure --enable-dpdk --enable-osv --enable-user-multithread \
  --enable-local --enable-wifi --disable-linuxmodule \
  CXXFLAGS='-fPIC -std=gnu++11' CFLAGS='-fPIC' LDFLAGS='-fPIC -std=gnu++11' CPPFLAGS='-fPIC -std=gnu++11' \
  && make elemlist && cd userlevel && rm -f click && make -j$J \
  && readelf -d click | grep -q libintel_dpdk.so"

echo "== OSv + imagem"
mkdir -p binary images
cp -fa osv-dpdk/x86_64-native-osvapp-gcc/lib/libintel_dpdk.so click/userlevel/click binary/
cp -fa binary/* osv/modules/click/
inroot "cd /work/osv && ./scripts/build -j$J modules=click,httpserver-click_plugin"
cp -f osv/build/last/usr.img images/click-on-osv.img
echo "OK -> $COOV/images/click-on-osv.img"
