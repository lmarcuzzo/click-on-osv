#!/bin/bash
# [en] Reproducible, rootless build of click-on-osv on a modern distro.
#      Builds inside an Ubuntu 14.04 chroot (gcc 4.8, same toolchain as the
#      Dockerfile) run in a user namespace (unshare -r): no sudo or docker needed.
#      Tested on WSL2 Ubuntu 24.04. See docs/rebuild-2026.md.
# [pt] Build reprodutivel do click-on-osv em distro atual, sem root.
#      Compila num chroot Ubuntu 14.04 (gcc 4.8, mesmo toolchain do Dockerfile)
#      dentro de um user namespace (unshare -r): sem sudo nem docker.
#      Testado no WSL2 Ubuntu 24.04. Veja docs/rebuild-2026.pt-BR.md.
#
# Usage/Uso:  ./build-rootless.sh   (from the repo root / na raiz do repo)
# Output/Saida: images/click-on-osv.img, binary/{click,libintel_dpdk.so}
# Env: CHROOT (default ~/.cache/coov-trusty), J (jobs, default nproc)
set -euo pipefail

COOV=$(readlink -f "$(dirname "$0")")
CHROOT=${CHROOT:-$HOME/.cache/coov-trusty}
J=${J:-$(nproc)}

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
      RTE_SDK=/work/osv-dpdk RTE_TARGET=x86_64-native-osvapp-gcc OSV_SDK=/work/osv \
      /bin/bash -ec "$0"' "$1"
}

echo "== Submodules"
cd "$COOV"
git submodule sync
git submodule update --init --recursive

echo "== Ubuntu 14.04 chroot: $CHROOT"
if [ ! -x "$CHROOT/usr/bin/gcc" ]; then
  mkdir -p "$CHROOT"
  # [en] tar ownership errors are expected (the user namespace maps only uid 0)
  # [pt] erros de ownership no tar sao esperados (o user namespace mapeia so o uid 0)
  curl -sSL http://cdimage.ubuntu.com/ubuntu-base/releases/14.04/release/ubuntu-base-14.04.6-base-amd64.tar.gz \
    | unshare -r tar xz -C "$CHROOT" --exclude='dev/*' || true
  inroot '
    echo "APT::Sandbox::User \"root\";" > /etc/apt/apt.conf.d/99nosandbox
    # [en] chown/chgrp to uid/gid != 0 fail in a user namespace: make them no-ops
    # [pt] chown/chgrp para uid/gid != 0 falham em user namespace: viram no-op
    for c in chown chgrp; do [ -e /bin/$c.real ] || mv /bin/$c /bin/$c.real
      printf "#!/bin/sh\n/bin/$c.real \"\$@\" 2>/dev/null; exit 0\n" > /bin/$c; chmod +x /bin/$c; done
    apt-get update
    # [en] qemu-system-x86 is required: the OSv build boots the image in QEMU to populate ZFS
    # [pt] qemu-system-x86 e necessario: o build do OSv boota a imagem no QEMU para popular o ZFS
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

echo "== OSv + image"
mkdir -p binary images
cp -fa osv-dpdk/x86_64-native-osvapp-gcc/lib/libintel_dpdk.so click/userlevel/click binary/
cp -fa binary/* osv/modules/click/
inroot "cd /work/osv && ./scripts/build -j$J modules=click,httpserver-click_plugin"
cp -f osv/build/last/usr.img images/click-on-osv.img
echo "OK -> $COOV/images/click-on-osv.img"
