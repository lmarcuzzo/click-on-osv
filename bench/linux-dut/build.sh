#!/bin/bash
# [en] Builds the Linux baseline DUT: Ubuntu Server 24.04 (official cloud image,
#      standard packages) plus only what Click needs: build-essential and git;
#      Click userlevel is built inside the VM from the same commit as this
#      repo's click submodule (without --enable-osv).  Runs without root.
# [pt] Gera o DUT Linux de referencia: Ubuntu Server 24.04 (imagem cloud oficial,
#      pacotes padrao) mais so o que o Click precisa: build-essential e git; o
#      Click userlevel e compilado dentro da VM a partir do mesmo commit do
#      submodulo click deste repo (sem --enable-osv).  Nao precisa de root.
#
# Output/Saida: bench/linux-dut/ubuntu-click.qcow2 and/e id_ed25519 (ssh, user bench)
# Needs/Precisa: curl qemu-img qemu-system-x86_64 cloud-localds ssh-keygen (KVM: much faster)
set -euo pipefail
D=$(readlink -f "$(dirname "$0")")
URL=${UBUNTU_URL:-https://cloud-images.ubuntu.com/releases/24.04/release/ubuntu-24.04-server-cloudimg-amd64.img}
CLICK_REPO=${CLICK_REPO:-https://github.com/lmarcuzzo/click}
CLICK_REF=${CLICK_REF:-$(git -C "$D/../.." ls-tree HEAD click | awk '{print $3}')}  # pinned submodule commit
CLICK_REF=${CLICK_REF:-osv-native}
cd "$D"

[ -f base.img ] || curl -fL --retry 3 -o base.img "$URL"
[ -f id_ed25519 ] || ssh-keygen -q -t ed25519 -N '' -C bench -f id_ed25519
rm -f ubuntu-click.qcow2
qemu-img convert -O qcow2 base.img ubuntu-click.qcow2
qemu-img resize -q ubuntu-click.qcow2 10G

cat > user-data <<EOF
#cloud-config
users:
  - name: bench
    sudo: ALL=(ALL) NOPASSWD:ALL
    shell: /bin/bash
    ssh_authorized_keys: [$(cat id_ed25519.pub)]
package_update: true
packages: [build-essential, git]
write_files:
  # eth0 = management (DHCP); eth1/eth2 = router ports, no IP (as in the OSv image).
  - path: /etc/netplan/90-bench.yaml
    permissions: '0600'
    content: |
      network: {version: 2, ethernets: {eth0: {dhcp4: true}}}
  - path: /etc/cloud/cloud.cfg.d/99-bench.cfg
    content: |
      network: {config: disabled}
runcmd:
  - rm -f /etc/netplan/50-cloud-init.yaml
  # Classic interface names (eth0..), so the functions say eth1/eth2 as on OSv.
  - sed -i 's/^GRUB_CMDLINE_LINUX_DEFAULT="/&net.ifnames=0 biosdevname=0 /' /etc/default/grub.d/50-cloudimg-settings.cfg /etc/default/grub
  - update-grub
  - git clone $CLICK_REPO /opt/click-src && cd /opt/click-src && git checkout $CLICK_REF
  - cd /opt/click-src && ./configure --enable-userlevel --disable-linuxmodule --enable-local --enable-wifi --enable-user-multithread --disable-dpdk && make -j\$(nproc) && make install
  # Measurement hygiene: no background apt runs during tests; boot without cloud-init.
  - systemctl disable --now apt-daily.timer apt-daily-upgrade.timer unattended-upgrades.service || true
  - touch /etc/cloud/cloud-init.disabled
  - command -v click && echo "BENCH-CLICK-OK \$(click --version | head -1)" > /dev/ttyS0
  - poweroff
EOF
printf 'instance-id: click-bench\nlocal-hostname: click-bench\n' > meta-data
cloud-localds seed.img user-data meta-data

if [ -w /dev/kvm ]; then ACCEL="-enable-kvm -cpu host"; else ACCEL="-cpu max"; echo "no KVM: this takes a long time"; fi
# shellcheck disable=SC2086
timeout ${BUILD_TIMEOUT:-7200} qemu-system-x86_64 $ACCEL -m 2048 -smp ${BUILD_SMP:-4} -nographic -display none \
    -drive file=ubuntu-click.qcow2,if=virtio -drive file=seed.img,if=virtio,format=raw \
    -netdev user,id=n -device virtio-net-pci,netdev=n -serial file:build-console.log -monitor none
rm -f seed.img
grep -a "BENCH-CLICK-OK" build-console.log || { echo "FAILED: Click not installed, see $D/build-console.log"; exit 1; }
echo "OK -> $D/ubuntu-click.qcow2 (click $CLICK_REF; console: build-console.log)"
