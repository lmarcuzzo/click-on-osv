#!/bin/bash
# [en] Functional tests of an image: REST API end to end with traffic
#      (rest_client.sh), web GUI in a headless browser (gui_flow.py, if
#      Playwright is installed) and console CLI (cli_click.sh).
# [pt] Testes funcionais de uma imagem: API REST ponta a ponta com trafego
#      (rest_client.sh), GUI web num navegador headless (gui_flow.py, se o
#      Playwright estiver instalado) e CLI do console (cli_click.sh).
# Usage/Uso: tests/run-all.sh [image] [outdir]   (PYTHON=/opt/pw/bin/python for Playwright)
set -u
D=$(readlink -f "$(dirname "$0")")
IMG=${1:-$D/../images/click-on-osv.img}
OUT=${2:-$(mktemp -d)}
PY=${PYTHON:-python3}
mkdir -p "$OUT"
echo "== logs in $OUT"

echo "== REST + GUI"
# stderr apart: QEMU reopens the console file, and a shared fd would overwrite its start.
CONSOLE_INPUT=0 "$D/run-qemu.sh" "$IMG" > "$OUT/vm-rest.log" 2> "$OUT/vm-rest.err" < /dev/null &
VM=$!
bash "$D/rest_client.sh" | tee "$OUT/rest.log"
GUI=0
if $PY -c 'import playwright' 2>/dev/null; then
  GUI=1
  $PY "$D/gui_flow.py" "$OUT/gui.png" | tee "$OUT/gui.log"
else
  echo "(playwright not installed: GUI test skipped)"
fi
kill $VM 2>/dev/null; wait $VM 2>/dev/null
for i in $(seq 20); do curl -s -m 1 127.0.0.1:${REST_PORT:-18000} >/dev/null || break; sleep 1; done

echo "== CLI"
bash "$D/cli_click.sh" "$IMG" > "$OUT/cli.log"
grep -E "^/# |Click:|Function:|Loaded|no such|Success|Sucess|not running|CPU Usage|Net (RX|TX)|error" "$OUT/cli.log"

echo "== Result"
fail=0
check() { grep -q "$2" "$OUT/$1" || { echo "FAIL: $1 lacks: $2"; fail=1; }; }
check rest.log 'stop: "Success"'
check rest.log '^metrics: {'
check rest.log 'start bad: "Error: Click exited'
[ $GUI = 1 ] && check gui.log 'page errors: \[\]'
check cli.log 'Click: running'
check cli.log 'Loaded firewall.click'
[ $fail = 0 ] && echo PASS
exit $fail
