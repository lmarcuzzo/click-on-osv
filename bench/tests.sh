# Benchmark tests (sourced by bench/run.sh after lib.sh and the profile).
# Each test writes raw CSV rows to $OUT; bench/analyze.py computes means,
# confidence intervals and plots.  See docs/benchmark.md.

now_ms() { date +%s%3N; }

# Traffic parameters of a function: destination MAC and IPs.
traffic_for() {   # traffic_for FUNC J -> "dst_mac src_ip dst_ip"
    case $1 in
        router) echo "$(dut_mac $2 1) $R_IP_A $R_IP_B";;   # to the router's eth1
        *)      echo "$(ns_mac $NS_B gb) $IP_A $IP_B";;
    esac
}

# One DUT between the generator namespaces, running FUNC.
one_dut() {   # one_dut TYPE FUNC
    net_up 1
    dut_start $1 1
    dut_wait_mgmt 1 300 || die "$1: management did not come up (see $WORK/dut1.console)"
    dut_func 1 $2 || die "$1: Click did not start $2"
    [ $2 = router ] && net_addr router || net_addr forward
    sleep 2
}

# T1: throughput x frame size (IM 2017; RFC 2544).
#  t1_mfr.csv: maximum forwarding rate, generator at full speed.
#  t1_rfc.csv: highest offered rate with loss <= LOSS_TOL (binary search).
t1() {
    local type=$1 fn size rep r tx rx lo hi mid
    for fn in $T1_FUNCS; do
        one_dut $type $fn
        set -- $(traffic_for $fn 1); local dmac=$1 sip=$2 dip=$3
        gen_run 64 0 2 $dmac $sip $dip >/dev/null          # warm-up, ARP
        for size in $SIZES; do
            for rep in $(seq $REPS); do
                read tx rx < <(gen_run $size 0 $TRIAL_SECS $dmac $sip $dip)
                csv $OUT/t1_mfr.csv $type $fn $size $rep $TRIAL_SECS $tx $rx
                log "t1 $type $fn ${size}B rep $rep: tx $((tx / TRIAL_SECS)) pps rx $((rx / TRIAL_SECS)) pps"
            done
            for rep in $(seq $RFC_REPS); do
                lo=0; hi=$((tx / TRIAL_SECS))
                for r in $(seq $RFC_ITERS); do
                    mid=$(( (lo + hi) / 2 )); [ $mid -gt 0 ] || break
                    read tx rx < <(gen_run $size $mid $TRIAL_SECS $dmac $sip $dip)
                    if [ $tx -gt 0 ] && awk -v t=$tx -v r=$rx -v l=$LOSS_TOL 'BEGIN{exit !((t-r)/t <= l)}'
                    then lo=$mid; else hi=$mid; fi
                done
                csv $OUT/t1_rfc.csv $type $fn $size $rep $lo $LOSS_TOL
                log "t1 $type $fn ${size}B RFC 2544: $lo pps"
            done
        done
        dut_stop 1; net_down
    done
}

# T2: round-trip time through the DUT x frame size (Bondan 2016).
t2() {
    local type=$1 size
    one_dut $type forward
    nsA ping -c 3 -W 2 $IP_B >/dev/null || die "$type: no ping through the DUT"
    for size in $SIZES; do
        nsA ping -n -c $PING_COUNT -i $PING_INTERVAL -s $((size - 46)) $IP_B |
            awk -F'[ =]' -v d=$type -v s=$size '/time=/ { for (i = 1; i <= NF; i++)
                if ($i == "icmp_seq") q = $(i+1); else if ($i == "time") t = $(i+1);
                printf "%s,%s,%s,%d\n", d, s, q, t * 1000 }' >> $OUT/t2_rtt.csv
        log "t2 $type ${size}B done"
    done
    dut_stop 1; net_down
}

# T3 + T4a: boot time and memory x number of VMs booted together (Bondan 2016, NIEP).
#  t3_boot.csv: per VM, ms until management answers and until Click runs.
#  t4_mem.csv: per batch, PSS of all QEMU processes and drop of MemAvailable.
t3() {
    local type=$1 n rep j mem m0 m1 t0 pss
    case $type in native|native-poll) mem=$BOOT_MEM_NATIVE;; dpdk2017) mem=$BOOT_MEM_DPDK2017;; linux) mem=$BOOT_MEM_LINUX;; esac
    for n in $BOOT_NS; do
        for rep in $(seq $BOOT_REPS); do
            dut_stop_all; sync; sleep 2
            m0=$(memavail_kb); t0=$(now_ms)
            for j in $(seq $n); do dut_start $type $j $mem; done
            local w=()     # wait only for these: a bare wait would also wait for the QEMUs
            for j in $(seq $n); do
                ( dut_wait_mgmt $j 600 && a=$(now_ms) && dut_func $j forward && b=$(now_ms) &&
                  echo "$j $((a - t0)) $((b - t0))" > $WORK/boot$j ) &
                w+=($!)
            done
            wait "${w[@]}"
            m1=$(memavail_kb); pss=0
            for j in $(seq $n); do
                if [ -s $WORK/boot$j ]; then read jj a b < $WORK/boot$j; csv $OUT/t3_boot.csv $type $n $rep $j $a $b
                else csv $OUT/t3_boot.csv $type $n $rep $j FAIL FAIL; fi
                rm -f $WORK/boot$j
                pss=$((pss + $(pss_kb $(dut_pid $j))))
            done
            csv $OUT/t4_mem.csv $type $n $rep $mem $pss $((m0 - m1))
            log "t3 $type n=$n rep $rep: PSS $((pss / 1024)) MB"
            dut_stop_all
        done
    done
    ip -o link | awk -F': ' '{print $2}' | grep '^tapcob' | xargs -r -n1 ip link del
}

# T4b: smallest memory size that boots and forwards.
t4() {
    local type=$1 m ok
    for m in $MINMEM_LIST; do
        net_up 1; ok=0
        dut_start $type 1 $m
        if dut_wait_mgmt 1 180 && dut_func 1 forward && nsA ping -c 3 -W 2 $IP_B >/dev/null; then ok=1; fi
        csv $OUT/t4_minmem.csv $type $m $ok
        log "t4 $type ${m} MB: $ok"
        dut_stop 1; net_down
        [ $ok = 1 ] && break
    done
}

# T5: TCP throughput through each example function (iperf3; NIEP used iperf).
t5() {
    local type=$1 fn rep dst g
    for fn in $T5_FUNCS; do
        one_dut $type $fn
        [ $fn = router ] && dst=$R_IP_B || dst=$IP_B
        nsB iperf3 -s -D -1 >/dev/null
        for rep in $(seq $REPS); do
            nsB pgrep -x iperf3 >/dev/null || nsB iperf3 -s -D -1 >/dev/null; sleep 0.5
            g=$(nsA iperf3 -c $dst -t $IPERF_SECS -J 2>/dev/null |
                python3 -c 'import json,sys; print(json.load(sys.stdin)["end"]["sum_received"]["bits_per_second"])' 2>/dev/null || echo FAIL)
            csv $OUT/t5_tcp.csv $type $fn $rep $g
            log "t5 $type $fn rep $rep: $g bit/s"
        done
        nsB pkill -x iperf3; dut_stop 1; net_down
    done
}

# T6: chain of K DUTs (service function chain): forwarding rate and TCP.
t6() {
    local type=$1 k j size rep tx rx g
    for k in $CHAIN_KS; do
        net_up $k
        for j in $(seq $k); do dut_start $type $j; done
        for j in $(seq $k); do dut_wait_mgmt $j 300 && dut_func $j forward || die "$type: chain DUT $j"; done
        sleep 2
        set -- $(traffic_for forward 1); local dmac=$1 sip=$2 dip=$3
        gen_run 64 0 2 $dmac $sip $dip >/dev/null
        for size in $CHAIN_SIZES; do
            for rep in $(seq $REPS); do
                read tx rx < <(gen_run $size 0 $TRIAL_SECS $dmac $sip $dip)
                csv $OUT/t6_chain.csv $type $k mfr$size $rep $((rx / TRIAL_SECS))
            done
        done
        for rep in $(seq $REPS); do
            nsB iperf3 -s -D -1 >/dev/null; sleep 0.5
            g=$(nsA iperf3 -c $IP_B -t $IPERF_SECS -J 2>/dev/null |
                python3 -c 'import json,sys; print(json.load(sys.stdin)["end"]["sum_received"]["bits_per_second"])' 2>/dev/null || echo FAIL)
            csv $OUT/t6_chain.csv $type $k tcp $rep $g
        done
        log "t6 $type k=$k done"
        dut_stop_all; net_down
    done
}

# T7: host CPU used by the DUT, idle and under fixed loads of 64-byte frames.
t7() {
    local type=$1 p pps c0 c1 s0 s1 tx rx hz
    hz=$(getconf CLK_TCK)
    one_dut $type forward
    p=$(dut_pid 1)
    set -- $(traffic_for forward 1); local dmac=$1 sip=$2 dip=$3
    c0=$(cpu_ticks $p); s0=$(date +%s.%N); sleep $IDLE_SECS; c1=$(cpu_ticks $p); s1=$(date +%s.%N)
    csv $OUT/t7_cpu.csv $type 0 0 $(awk -v a=$c0 -v b=$c1 -v x=$s0 -v y=$s1 -v h=$hz 'BEGIN{printf "%.2f", (b-a)/h/(y-x)*100}')
    for pps in $LOAD_PPS; do
        c0=$(cpu_ticks $p); s0=$(date +%s.%N)
        read tx rx < <(gen_run 64 $pps $LOAD_SECS $dmac $sip $dip)
        c1=$(cpu_ticks $p); s1=$(date +%s.%N)
        csv $OUT/t7_cpu.csv $type $pps $((rx / LOAD_SECS)) $(awk -v a=$c0 -v b=$c1 -v x=$s0 -v y=$s1 -v h=$hz 'BEGIN{printf "%.2f", (b-a)/h/(y-x)*100}')
        log "t7 $type $pps pps offered"
    done
    dut_stop 1; net_down
}
