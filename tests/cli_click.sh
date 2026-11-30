#!/bin/bash
# [en] Console CLI test: boots the image (tests/run-qemu.sh) and types the
#      'click' commands on the serial console; prints the console output.
# [pt] Teste da CLI do console: boota a imagem (tests/run-qemu.sh) e digita os
#      comandos 'click' no console serial; mostra a saida do console.
# Usage/Uso: tests/cli_click.sh [image]
D=$(dirname "$0")
( sleep ${BOOT_WAIT:-25}
  for c in "help" "click" "click list" "click load firewall" "click show" "click start" \
           "click status" "click metrics" "click stop" "click status" \
           "click load nao_existe" "click log"; do
    printf '%s\n' "$c"; sleep ${CMD_WAIT:-4}
  done
  sleep 2 ) | timeout ${TIMEOUT:-90} "$D/run-qemu.sh" "$@" 2>&1
true
