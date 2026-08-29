#!/usr/bin/env bash
# [PC] 打印 pc-hotspot 上手机无线调试的 IP:port（不连接、不注册）。
# 一次性；手机没在广播时退出 1。
set -euo pipefail

_here="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
# shellcheck disable=SC1091
source "$_here/lib-phone-adb.sh"

if resolve_phone_adb; then
  echo "$PHONE_ADB_SERIAL"
  exit 0
fi
phone_adb_log "未发现无线调试（手机可能未连 ${HOTSPOT_NAME}，或未开无线调试）"
exit 1
