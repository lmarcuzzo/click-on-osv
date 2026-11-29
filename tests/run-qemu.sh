#!/bin/bash
# Sobe a imagem com 3 NICs virtio:
#   NIC 1 -> OSv (--maxnic=1): gerencia/API REST, porta 8000 exposta em 127.0.0.1:${REST_PORT:-18000}
#   NIC 2 -> DPDK porta 0, ligada por UDP: QEMU escuta em :5000 e envia para :5001
#   NIC 3 -> DPDK porta 1, ligada por UDP: QEMU escuta em :5002 e envia para :5003
# Usa KVM se /dev/kvm existir; senao TCG (lento, apenas teste funcional).
# A CPU precisa ter SSSE3 (DPDK compilado com -march=core2), por isso -cpu host/core2duo.
#
# Uso: tests/run-qemu.sh [imagem] [cmdline do OSv opcional]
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
