#!/usr/bin/env bash
# [PC] 一次性把隔离 adb 连到 pc-hotspot 上的手机；不做 IMS 注册。
# 用法: ensure-phone-adb.sh
# 环境: ENSURE_PHONE_ADB_WAIT（秒，默认 45）
set -euo pipefail

_here="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
# shellcheck disable=SC1091
source "$_here/lib-phone-adb.sh"

if [[ "$(id -u)" -eq 0 && "$(id -un)" != "$PHONE_ADB_USER" ]]; then
  phone_adb_as_user bash "$(readlink -f "$0")" "$@"
  exit $?
fi

wait="${ENSURE_PHONE_ADB_WAIT:-45}"
if wait_and_connect_phone_adb "$wait"; then
  echo "$ANDROID_SERIAL"
  [[ -z "${AZURE_5G_QUIET:-}" ]] && phone_adb_log "已连接 $ANDROID_SERIAL"
  exit 0
fi
phone_adb_log "等待 ${wait}s 后仍无法连接无线调试，跳过"
exit 1
