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
"$D/run-qemu.sh" "$IMG" > "$OUT/vm-rest.log" 2>&1 < /dev/zero &
VM=$!
bash "$D/rest_client.sh" | tee "$OUT/rest.log"
if $PY -c 'import playwright' 2>/dev/null; then
  $PY "$D/gui_flow.py" "$OUT/gui.png" | tee "$OUT/gui.log"
else
  echo "(playwright not installed: GUI test skipped)"
fi
kill $VM 2>/dev/null; wait $VM 2>/dev/null

echo "== CLI"
bash "$D/cli_click.sh" "$IMG" > "$OUT/cli.log"
grep -E "^/# |Click:|Function:|Loaded|no such|Success|Sucess|not running|CPU Usage|Net (RX|TX)|error" "$OUT/cli.log"
