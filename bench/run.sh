#!/bin/bash
# [en] Benchmark suite of click-on-osv (methodology: docs/benchmark.md).
# [pt] Bateria de desempenho do click-on-osv (metodologia: docs/benchmark.pt-BR.md).
#
# Usage/Uso (as root on a Linux host with KVM):
#   sudo IMG_DPDK2017=/path/2017.img bench/run.sh [-p quick|paper] [-d "native native-poll dpdk2017 linux"] [-t "t1 t2 t3 t4 t5 t6 t7"]
#
#   t1 throughput x frame size (max rate and RFC 2544 zero loss)   t2 RTT x frame size
#   t3 boot time and memory x number of VMs   t4 smallest memory that works
#   t5 TCP through each function   t6 chain of 1..4 DUTs   t7 host CPU idle and under load
#
# Images: IMG_NATIVE (default images/click-on-osv.img), IMG_DPDK2017 (2017 DPDK
# image), IMG_LINUX (default bench/linux-dut/ubuntu-click.qcow2, made by
# bench/linux-dut/build.sh).  Results: bench/results/<date>/ (CSV, plots, summary.md).
set -u
PROFILE=quick; DUTS="native native-poll dpdk2017 linux"; TESTS="t1 t2 t3 t4 t5 t6 t7"
while getopts p:d:t: o; do
    case $o in p) PROFILE=$OPTARG;; d) DUTS=$OPTARG;; t) TESTS=$OPTARG;; *) exit 2;; esac
done
BENCH=$(readlink -f "$(dirname "$0")")
. "$BENCH/profiles/$PROFILE.conf" || exit 2
. "$BENCH/lib.sh"
. "$BENCH/tests.sh"
[ "$(id -u)" = 0 ] || die "run as root (bridges, taps, network namespaces, pktgen)"
[ -w /dev/kvm ] || log "WARNING: no KVM, QEMU uses TCG: the numbers are meaningless"

OUT=${OUT:-$BENCH/results/$(date +%Y%m%d-%H%M%S)-$PROFILE}
mkdir -p "$OUT"
{   echo "date: $(date -Is)"; echo "profile: $PROFILE"; echo "duts: $DUTS"; echo "tests: $TESTS"
    echo "kernel: $(uname -r)"; echo "qemu: $(qemu-system-x86_64 --version | head -1)"
    echo "kvm: $([ -w /dev/kvm ] && echo yes || echo no)"; echo "generator: ${GEN:-pktgen}"
    echo "repo: $(git -C "$BENCH/.." describe --always --dirty 2>/dev/null)"
    for t in $DUTS; do echo "image $t: $(dut_img $t) $(sha256sum "$(dut_img $t)" 2>/dev/null | cut -c1-16)"; done
    echo "cpu:"; lscpu | sed 's/^/  /'
} > "$OUT/meta.txt"
cp "$BENCH/profiles/$PROFILE.conf" "$OUT/profile.conf"

trap 'dut_stop_all; net_down' EXIT
trap 'exit 130' INT TERM
gen_init
for t in $TESTS; do
    for d in $DUTS; do
        log "== $t $d"
        ( $t $d ) || log "$t $d FAILED (see $WORK)"
        dut_stop_all; net_down
    done
done
CI_LEVEL=${CI_LEVEL:-95} python3 "$BENCH/analyze.py" "$OUT" || log "analysis failed; raw CSV in $OUT"
log "results in $OUT"
