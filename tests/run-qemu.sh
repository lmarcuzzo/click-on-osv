#!/bin/bash
# [en] Boots the image with 3 virtio NICs:
#   NIC 1 -> OSv (--maxnic=1): management / REST API, port 8000 on 127.0.0.1:${REST_PORT:-18000}
#   NIC 2 -> DPDK port 0, over UDP: QEMU listens on :5000 and sends to :5001
#   NIC 3 -> DPDK port 1, over UDP: QEMU listens on :5002 and sends to :5003
#   Uses KVM if /dev/kvm exists, otherwise TCG (slow, functional tests only).
#   DPDK is built with -march=core2, so the CPU needs SSSE3 (-cpu host / core2duo).
# [pt] Boota a imagem com 3 NICs virtio:
#   NIC 1 -> OSv (--maxnic=1): gerencia / API REST, porta 8000 em 127.0.0.1:${REST_PORT:-18000}
#   NIC 2 -> porta DPDK 0, via UDP: o QEMU escuta em :5000 e envia para :5001
#   NIC 3 -> porta DPDK 1, via UDP: o QEMU escuta em :5002 e envia para :5003
#   Usa KVM se /dev/kvm existir; senao TCG (lento, so teste funcional).
#   O DPDK e compilado com -march=core2, entao a CPU precisa de SSSE3 (-cpu host / core2duo).
#
# Usage/Uso: tests/run-qemu.sh [image] [optional OSv cmdline]
set -euo pipefail
IMG=${1:-$(dirname "$0")/../images/click-on-osv.img}
TMP=$(mktemp --suffix=.img)
cp "$IMG" "$TMP"
if [ -n "${2:-}" ]; then
  "$(dirname "$0")/../osv/scripts/imgedit.py" setargs "$TMP" "$2"
fi
if [ -w /dev/kvm ]; then ACCEL="-enable-kvm -cpu host"; else ACCEL="-cpu core2duo"; fi
exec qemu-system-x86_64 $ACCEL -m 1G -smp 2 -nographic -display none \
  -drive file="$TMP",if=virtio,cache=unsafe \
  -netdev user,id=mgmt,hostfwd=tcp:127.0.0.1:${REST_PORT:-18000}-:8000 -device virtio-net-pci,netdev=mgmt \
  -netdev socket,id=p0,udp=127.0.0.1:5001,localaddr=127.0.0.1:5000 -device virtio-net-pci,netdev=p0,mac=52:54:00:00:00:10 \
  -netdev socket,id=p1,udp=127.0.0.1:5003,localaddr=127.0.0.1:5002 -device virtio-net-pci,netdev=p1,mac=52:54:00:00:00:11 \
  -serial stdio -monitor none
