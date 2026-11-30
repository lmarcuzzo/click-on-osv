#!/bin/bash
# [en] End-to-end test through the click_plugin REST API (VM started with
#      tests/run-qemu.sh): uploads a function to /func.click, starts Click,
#      injects traffic on eth1 and checks it comes out on eth2, reads metrics,
#      VNF identification and log, stops Click, then checks that a broken
#      function is reported through /click_plugin/log.
# [pt] Teste ponta a ponta pela API REST do click_plugin (VM iniciada com
#      tests/run-qemu.sh): grava uma funcao em /func.click, inicia o Click,
#      injeta trafego na eth1 e confere a saida na eth2, le metricas,
#      identificacao VNF e log, para o Click e confere que uma funcao com erro
#      aparece em /click_plugin/log.
B=http://127.0.0.1:${REST_PORT:-18000}/click_plugin
D=$(dirname "$0")
for i in $(seq 90); do curl -s -m 2 $B/version >/dev/null && break; sleep 1; done
echo "version: $(curl -s -m 30 $B/version)"
echo "running: $(curl -s -m 30 $B/running)"
CONF='//VNF_HEADER
//VNF_VERSION: 1.0
//VNF_ID:6adb06e8-2cfb-491a-bebd-f5cb87830b28
//VNF_PROVIDER:Test
//VNF_NAME:REST test
//VNF_RELEASE_DATE:2026-11-30 00-00-00
//VNF_RELEASE_VERSION:1.0
//VNF_RELEASE_LIFESPAN:2027-11-30 00-00
//VNF_DESCRIPTION: Forward eth1 to eth2
FromOSvDevice(eth1) -> c0 :: Counter -> ToOSvDevice(eth2);
FromOSvDevice(eth2) -> Discard;'
echo "write: $(curl -s -m 30 -X POST -G $B/write_file --data-urlencode path=/func.click --data-urlencode "content=$CONF")"
echo "read: $(curl -s -m 30 $B/read_file | tail -c 80)"
echo "start: $(curl -s -m 30 -X POST $B/start)"
echo "running: $(curl -s -m 30 $B/running)"
echo "vnf: $(curl -s -m 30 $B/vnf_identification)"
curl -s -m 30 $B/metrics >/dev/null
python3 $D/traffic.py 20 1
echo "metrics: $(curl -s -m 30 $B/metrics)"
# Two requests within 400 ms share one sample (same time_ms).
t1=$(curl -s -m 30 $B/metrics | grep -o '"time_ms": [0-9]*'); t2=$(curl -s -m 30 $B/metrics | grep -o '"time_ms": [0-9]*')
[ "$t1" = "$t2" ] && echo "metrics cache: shared sample ok" || echo "metrics cache: FAIL ($t1 / $t2)"
echo "stop: $(curl -s -m 30 -X POST $B/stop)"
echo "running: $(curl -s -m 30 $B/running)"
echo "write bad: $(curl -s -m 30 -X POST -G $B/write_file --data-urlencode path=/func.click --data-urlencode 'content=FromOSvDevice(eth9) -> Discard;')"
echo "start bad: $(curl -s -m 30 -X POST $B/start)"
echo "log: $(curl -s -m 30 $B/log)"
echo "running: $(curl -s -m 30 $B/running)"
