#!/bin/bash
# [en] End-to-end test through the REST API (VM started with tests/run-qemu.sh):
#      uploads /func.click, starts Click, injects traffic on DPDK port 0 and
#      checks it comes out on port 1.
# [pt] Teste ponta a ponta pela API REST (VM iniciada com tests/run-qemu.sh):
#      grava /func.click, inicia o Click, injeta trafego na porta DPDK 0 e
#      confere a saida na porta 1.
B=http://127.0.0.1:18000/click_plugin
for i in $(seq 60); do curl -s -m 2 $B/version >/dev/null && break; sleep 1; done
echo "version: $(curl -s $B/version)"
echo "running: $(curl -s $B/running)"
CONF='c0::Counter; FromDPDKDevice(0)->c0->ToDPDKDevice(1); FromDPDKDevice(1)->Discard;'
echo "write: $(curl -s -X POST -G $B/write_file --data-urlencode path=/func.click --data-urlencode "content=$CONF")"
echo "read: $(curl -s $B/read_file)"
echo "start: $(curl -s -X POST $B/start)"
sleep 3; echo "running: $(curl -s $B/running)"
python3 $(dirname $0)/traffic.py 20 1
echo "metrics: $(curl -s $B/metrics)"
echo "stop: $(curl -s -m 20 -X POST $B/stop)"
echo "running: $(curl -s $B/running)"
