# Common functions of the benchmark kit (sourced by bench/run.sh).
# See docs/benchmark.md.  Needs root (bridges, taps, netns, pktgen).
#
# Topology for a chain of K DUTs (K=1 for most tests):
#
#   netns cobA          br0            DUT 1            br1   ...   brK          netns cobB
#   [ga]--veth--[ga-br]==(bridge)==[tap1a] eth1  eth2 [tap1b]==(bridge)== ... ==[gb-br]--veth--[gb]
#
# Every DUT also has eth0 (management) on QEMU user networking, with its
# REST API (OSv) or ssh (Linux) forwarded to 127.0.0.1.  Bridges have
# ageing 0, so they flood like a hub: no MAC rewriting is needed.

BENCH=${BENCH:-$(readlink -f "$(dirname "${BASH_SOURCE[0]}")")}
WORK=${WORK:-/dev/shm/cobench}          # tmpfs (RAM): VM disks, consoles, temporary files
mkdir -p "$WORK"

log() { echo "[$(date +%T)] $*" >&2; }
die() { log "ERROR: $*"; exit 1; }

# ---------------------------------------------------------------- network

NS_A=cobA; NS_B=cobB
IP_A=10.70.0.1; IP_B=10.70.0.2          # forward/firewall functions (one subnet)
R_IP_A=192.168.121.10; R_GW_A=192.168.121.1   # static_router: eth1 side
R_IP_B=192.168.122.10; R_GW_B=192.168.122.1   # static_router: eth2 side

nsA() { ip netns exec $NS_A "$@"; }
nsB() { ip netns exec $NS_B "$@"; }

# net_up K: generator netns, K+1 bridges, taps for K DUTs.
net_up() {
    local k=$1 i
    net_down
    ip netns add $NS_A; ip netns add $NS_B
    for i in $(seq 0 $k); do
        ip link add brcob$i type bridge ageing_time 0 mcast_snooping 0
        ip link set brcob$i up
    done
    # One Tx queue per pktgen thread (GEN_CPU_LIST), so they do not share a queue lock.
    local nq; nq=$(echo ${GEN_CPU_LIST:-0} | wc -w)
    ip link add ga numtxqueues $nq numrxqueues $nq type veth peer name ga-br numtxqueues $nq numrxqueues $nq
    ip link add gb type veth peer name gb-br
    ip link set ga netns $NS_A; ip link set gb netns $NS_B
    ip link set ga-br master brcob0 up
    ip link set gb-br master brcob$k up
    for i in $(seq 1 $k); do
        ip tuntap add tapcob${i}a mode tap; ip link set tapcob${i}a master brcob$((i-1)) up
        ip tuntap add tapcob${i}b mode tap; ip link set tapcob${i}b master brcob$i up
    done
    nsA ip link set lo up; nsA ip link set ga up
    nsB ip link set lo up; nsB ip link set gb up
    # Frames as they are on the wire: no segmentation offload on the generator.
    command -v ethtool >/dev/null && { nsA ethtool -K ga tso off gso off gro off >/dev/null 2>&1
                                       nsB ethtool -K gb tso off gso off gro off >/dev/null 2>&1; }
    net_addr forward
    # A socket on UDP port 9 in the receiver: otherwise its kernel answers every
    # generated frame with ICMP port unreachable, i.e. reverse traffic through the DUT.
    # Started with ip netns exec directly (it execs python, so $! is python's pid;
    # through the nsB function $! would be a subshell and the sink would leak).
    ip netns exec $NS_B python3 -c 'import socket,time; s=socket.socket(2,2); s.bind(("",9)); time.sleep(1e9)' </dev/null >/dev/null 2>&1 &
    echo $! > $WORK/sink.pid
}

# net_addr forward|router: addresses and routes of the generator side.
net_addr() {
    nsA ip addr flush dev ga; nsB ip addr flush dev gb
    if [ "$1" = router ]; then
        nsA ip addr add $R_IP_A/24 dev ga; nsA ip route add default via $R_GW_A
        nsB ip addr add $R_IP_B/24 dev gb; nsB ip route add default via $R_GW_B
    else
        nsA ip addr add $IP_A/24 dev ga; nsB ip addr add $IP_B/24 dev gb
    fi
}

net_down() {
    [ -f $WORK/sink.pid ] && { kill $(cat $WORK/sink.pid) 2>/dev/null; rm -f $WORK/sink.pid; }
    ip netns del $NS_A 2>/dev/null; ip netns del $NS_B 2>/dev/null
    local l
    for l in $(ip -o link show | awk -F': ' '{print $2}' | grep -E '^(brcob[0-9]+|tapcob[0-9]+[ab]|ga-br|gb-br)' | cut -d@ -f1); do
        ip link del "$l" 2>/dev/null
    done
    true
}

mac_of() { cat /sys/class/net/$1/address; }            # host side
ns_mac() { ip netns exec $1 cat /sys/class/net/$2/address; }

# ---------------------------------------------------------------- DUTs
# DUT types: native (this repo's image), dpdk2017 (2017 image, DPDK virtio
# PMD), linux (Ubuntu Server VM with Click userlevel, bench/linux-dut).

dut_mac() { printf '52:54:00:c0:%02x:%02x' "$1" "$2"; }   # dut_mac J PORT(1|2)
dut_rest() { echo $((18000 + $1)); }
dut_ctl() { echo $((19000 + $1)); }       # Click ControlSocket (OSv DUTs)
# click_read J HANDLER: reads a Click handler of DUT J (e.g. in1.count).
click_read() {
    python3 -I - "$(dut_ctl $1)" "$2" <<'PY'
import socket, sys
s = socket.create_connection(("127.0.0.1", int(sys.argv[1])), 5); f = s.makefile("rwb")
f.readline(); f.write(b"READ " + sys.argv[2].encode() + b"\n"); f.flush()
st = f.readline().decode()
if not st.startswith("200"): print("ERR " + st.strip()); sys.exit(1)
n = int(f.readline().split()[1]); print(f.read(n).decode().strip())
PY
}
dut_ssh() { echo $((2200 + $1)); }
SSH_KEY=${SSH_KEY:-$BENCH/linux-dut/id_ed25519}
dssh() { local j=$1; shift; ssh -q -i "$SSH_KEY" -p $(dut_ssh $j) -o StrictHostKeyChecking=no \
         -o UserKnownHostsFile=/dev/null -o ConnectTimeout=3 bench@127.0.0.1 "$@"; }

dut_img() {
    case $1 in
        native|native-poll) echo "${IMG_NATIVE:-$BENCH/../images/click-on-osv.img}";;
        dpdk2017) echo "${IMG_DPDK2017:?set IMG_DPDK2017 to the 2017 image}";;
        linux)    echo "${IMG_LINUX:-$BENCH/linux-dut/ubuntu-click.qcow2}";;
    esac
}

# dut_cpu J: host core of DUT J, word J of DUT_CPU_LIST (wraps around).
dut_cpu() { local l=(${DUT_CPU_LIST:-1}); echo ${l[$(( ($1 - 1) % ${#l[@]} ))]}; }
# dut_vhost_cpu J N: host core of the vhost thread of DUT J's data NIC N (1|2):
# word 2J-2+N of VHOST_CPU_LIST (wraps around; with more DUTs than pairs of
# cores, vhost threads share cores).
dut_vhost_cpu() { local l=(${VHOST_CPU_LIST:-$(dut_cpu $1)}); echo ${l[$(( (2 * ($1 - 1) + $2 - 1) % ${#l[@]} ))]}; }

# dut_pin_vhost J: moves DUT J's vhost threads (threads "vhost-<pid>" of the
# QEMU process, one per tap NIC, created in NIC order once the guest starts
# its NICs) to their own cores.  They inherit the vCPU's core from taskset
# otherwise: the vCPU then waits for the threads that move its packets, and
# the two NICs' threads wait for each other.
dut_pin_vhost() {
    local j=$1 t n=0
    for t in /proc/$(dut_pid $j)/task/*; do
        case $(cat $t/comm 2>/dev/null) in
            vhost-*) n=$((n + 1)); taskset -pc $(dut_vhost_cpu $j $n) ${t##*/} >/dev/null;;
        esac
    done
}

accel() { if [ -w /dev/kvm ]; then echo "-enable-kvm -cpu host"; else echo "-cpu max"; fi; }

# dut_start TYPE J [MEM_MB] [connected: 1|0]: boots DUT J in the background.
# Not connected (boot/memory test): its data taps are created but not bridged.
dut_start() {
    local type=$1 j=$2 mem=${3:-$DUT_MEM} img ov vh=${VHOST:-on}
    img=$(readlink -f "$(dut_img $type)"); [ -f "$img" ] || die "image not found: $img"
    # Boot from a copy in RAM ($WORK): a slow disk (e.g. a USB stick) must not
    # end up in the boot-time measurements.  Copied once per run.
    if [ ! -f $WORK/base-$type.img ] || [ "$img" -nt $WORK/base-$type.img ]; then
        cp "$img" $WORK/base-$type.img
    fi
    img=$WORK/base-$type.img
    ov=$WORK/dut$j.qcow2
    qemu-img create -q -f qcow2 -F qcow2 -b "$img" "$ov"
    ip link show tapcob${j}a >/dev/null 2>&1 || { ip tuntap add tapcob${j}a mode tap; ip link set tapcob${j}a up; }
    ip link show tapcob${j}b >/dev/null 2>&1 || { ip tuntap add tapcob${j}b mode tap; ip link set tapcob${j}b up; }
    # OSv: REST API (8000) and Click's ControlSocket (8001, counters).
    local mgmt="hostfwd=tcp:127.0.0.1:$(dut_rest $j)-:8000,hostfwd=tcp:127.0.0.1:$(dut_ctl $j)-:8001"
    [ $type = linux ] && mgmt="hostfwd=tcp:127.0.0.1:$(dut_ssh $j)-:22"
    # shellcheck disable=SC2046
    taskset -c "$(dut_cpu $j)" qemu-system-x86_64 $(accel) -m $mem -smp ${DUT_SMP:-1} \
        -nographic -display none -monitor none -serial file:$WORK/dut$j.console \
        -drive file=$ov,if=virtio,cache=unsafe \
        -netdev user,id=m,$mgmt -device virtio-net-pci,netdev=m \
        -netdev tap,id=p1,ifname=tapcob${j}a,script=no,downscript=no,vhost=$vh \
        -device virtio-net-pci,netdev=p1,mac=$(dut_mac $j 1) \
        -netdev tap,id=p2,ifname=tapcob${j}b,script=no,downscript=no,vhost=$vh \
        -device virtio-net-pci,netdev=p2,mac=$(dut_mac $j 2) \
        < /dev/null > $WORK/dut$j.qemu.log 2>&1 &
    echo $! > $WORK/dut$j.pid
    echo $type > $WORK/dut$j.type
}

dut_pid() { cat $WORK/dut$1.pid; }

dut_stop() {
    local p; p=$(cat $WORK/dut$1.pid 2>/dev/null) || return 0
    kill $p 2>/dev/null; wait $p 2>/dev/null
    rm -f $WORK/dut$1.pid $WORK/dut$1.qcow2
}

dut_stop_all() { local f; for f in $WORK/dut*.pid; do [ -e "$f" ] && dut_stop "$(basename $f .pid | tr -dc 0-9)"; done; true; }

# dut_wait_mgmt J TIMEOUT_S: management plane up (REST answers / ssh works).
dut_wait_mgmt() {
    local j=$1 t=${2:-180} type; type=$(cat $WORK/dut$j.type)
    local end=$((SECONDS + t))
    while [ $SECONDS -lt $end ]; do
        if [ $type = linux ]; then dssh $j true 2>/dev/null && { dut_pin_vhost $j; return 0; }
        else curl -s -m 2 -o /dev/null "http://127.0.0.1:$(dut_rest $j)/os/version" && { dut_pin_vhost $j; return 0; }; fi
        sleep 0.2
    done
    return 1
}

# func_for TYPE FUNC J: prints the Click function FUNC (bench/funcs/FUNC.click,
# written for the native elements) translated for DUT type TYPE.
func_for() {
    local type=$1 f=$BENCH/funcs/$2.click j=$3
    case $type in
        native) cat "$f";;
        native-poll)  # same image, receive polling window on every FromOSvDevice
            sed "s/FromOSvDevice(\(eth[0-9]\))/FromOSvDevice(\1, POLL ${POLL_US:-20})/g" "$f";;
        linux)  # FromDevice/ToDevice (AF_PACKET); ToDevice pulls, so a Queue in front.
            sed -e 's/FromOSvDevice(\(eth[0-9]\))/FromDevice(\1, PROMISC true)/g' \
                -e 's/ToOSvDevice(\(eth[0-9]\))/Queue(1024) -> ToDevice(\1)/g' "$f";;
        dpdk2017) # 2017 elements take DPDK port numbers (eth1 = port 0); 2017 OSv
                  # cannot resolve interface names to MACs (N1), so use the MACs.
            sed -e 's/FromOSvDevice(eth1)/FromDPDKDevice(0)/g; s/FromOSvDevice(eth2)/FromDPDKDevice(1)/g' \
                -e 's/ToOSvDevice(eth1)/ToDPDKDevice(0)/g; s/ToOSvDevice(eth2)/ToDPDKDevice(1)/g' \
                -e "s/\([ ,(]\)eth1\([,)]\)/\1$(dut_mac $j 1)\2/g; s/\([ ,(]\)eth2\([,)]\)/\1$(dut_mac $j 2)\2/g" "$f";;
    esac
}

# dut_func J FUNC: loads FUNC on DUT J and starts Click; returns when Click runs.
dut_func() {
    local j=$1 fn=$2 type; type=$(cat $WORK/dut$j.type)
    func_for $type $fn $j > $WORK/dut$j.click
    if [ $type = linux ]; then
        dssh $j 'sudo pkill -x click; sudo ip link set eth1 up; sudo ip link set eth2 up' || true
        dssh $j 'cat > /tmp/f.click' < $WORK/dut$j.click
        dssh $j 'sudo setsid click -p 8001 /tmp/f.click > /tmp/click.log 2>&1 < /dev/null &'
        local i; for i in $(seq 100); do
            dssh $j 'ss -ltn | grep -q ":8001 "' && return 0; sleep 0.1; done
        dssh $j cat /tmp/click.log >&2; return 1
    else
        local B=http://127.0.0.1:$(dut_rest $j)/click_plugin
        curl -s -m 30 -X POST $B/stop >/dev/null
        curl -s -m 30 -X POST -G $B/write_file --data-urlencode path=/func.click \
             --data-urlencode "content@$WORK/dut$j.click" >/dev/null
        curl -s -m 60 -X POST $B/start >/dev/null
        [ "$(curl -s -m 10 $B/running)" = true ] && return 0
        curl -s -m 10 $B/log >&2; return 1
    fi
}

# ---------------------------------------------------------------- generator
# pktgen (kernel module): GEN=pktgen.  GEN=python: slow AF_PACKET sender for
# smoke tests where pktgen is missing (e.g. WSL); its numbers mean nothing.

PG=/proc/net/pktgen
pgset() { local f=$1; shift; nsA sh -c "echo '$*' > $PG/$f" || die "pktgen: $f: $*"; }

gen_init() {
    [ "${GEN:-pktgen}" = pktgen ] || return 0
    modprobe pktgen 2>/dev/null
    # Checked in the host namespace: each network namespace gets its own /proc/net/pktgen.
    test -d $PG || die "pktgen not available (modprobe pktgen failed)"
}

rx_count() { nsB cat /sys/class/net/gb/statistics/rx_packets; }
tx_count() { nsA cat /sys/class/net/ga/statistics/tx_packets; }

# gen_run SIZE PPS SECONDS DST_MAC SRC_IP DST_IP -> "tx rx" (frames, FCS included in SIZE).
# PPS=0: as fast as possible.
gen_run() {
    local size=$1 pps=$2 secs=$3 dmac=$4 sip=$5 dip=$6 tx0 rx0 tx1 rx1
    tx0=$(tx_count); rx0=$(rx_count)
    if [ "${GEN:-pktgen}" = pktgen ]; then
        # One pktgen thread per core of GEN_CPU_LIST, each on its own Tx
        # queue of ga (device ga@i); a fixed rate is split among them.
        local cpus=(${GEN_CPU_LIST:-0}) i d n
        n=${#cpus[@]}
        for c in "${cpus[@]}"; do pgset kpktgend_$c rem_device_all; done
        for i in $(seq 0 $((n - 1))); do
            d=ga@$i
            pgset kpktgend_${cpus[$i]} add_device $d
            pgset $d count 0
            pgset $d clone_skb 0
            pgset $d pkt_size $((size - 4))
            if [ "$pps" -gt 0 ]; then pgset $d ratep $(( (pps + n - 1) / n )); else pgset $d delay 0; fi
            pgset $d queue_map_min $i; pgset $d queue_map_max $i
            pgset $d dst_mac $dmac
            pgset $d src_min $sip; pgset $d src_max $sip
            pgset $d dst_min $dip; pgset $d dst_max $dip
            pgset $d udp_src_min 9; pgset $d udp_src_max 9
            pgset $d udp_dst_min 9; pgset $d udp_dst_max 9
        done
        nsA sh -c "echo start > $PG/pgctrl" &
        local g=$!
        sleep $secs
        nsA sh -c "echo stop > $PG/pgctrl"; wait $g 2>/dev/null
    else
        nsA python3 -I "$BENCH/gen_py.py" ga $size $pps $secs $dmac $sip $dip
    fi
    sleep 1   # frames still in flight
    tx1=$(tx_count); rx1=$(rx_count)
    echo $((tx1 - tx0)) $((rx1 - rx0))
}

# ---------------------------------------------------------------- CPU and memory

# cpu_ticks PID: user+system ticks of the QEMU process, all its threads
# (vCPU, I/O, and the vhost workers, which are QEMU threads on current kernels).
cpu_ticks() { awk '{print $14 + $15}' /proc/$1/stat; }

pss_kb() { awk '/^Pss:/ {print $2}' /proc/$1/smaps_rollup; }
memavail_kb() { awk '/^MemAvailable:/ {print $2}' /proc/meminfo; }

# t-distribution critical values are in analyze.py; scripts only write raw CSV.
csv() { local f=$1; shift; local IFS=,; echo "$*" >> "$f"; }
