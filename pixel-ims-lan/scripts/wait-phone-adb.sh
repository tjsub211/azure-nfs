#!/usr/bin/env bash
# [PC] 常驻等待：pc-hotspot 开着时，后台等手机无线调试出现→调用 register-pixel-ims.sh。
# 由 pixel-ims-lan.service 拉起；随热点启停，关热点不会关手机上的 IMS。
set -euo pipefail

_here="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
# shellcheck disable=SC1091
source "$_here/lib-phone-adb.sh"

run_register() {
  local register=""
  register="$(find_register_pixel_ims)" || {
    phone_adb_log "未找到 register-pixel-ims.sh（phonemanager），仅完成 adb 连接"
    return 1
  }
  # 调用方串号（IP:port）须压过 phonemanager config.env 里的 USB 串号
  ANDROID_SERIAL="${ANDROID_SERIAL:-}" bash "$register"
}

phone_adb_log "等待手机出现在 ${HOTSPOT_NAME} 无线调试上"

registered=""
while true; do
  # 已注册且连接仍在 → 空转
  if lan_serial_alive "$registered"; then
    sleep 8
    continue
  fi

  if [[ -n "$registered" ]]; then
    phone_adb_log "ADB 已断开，继续等待"
    registered=""
  fi

  if try_connect_phone_adb; then
    phone_adb_log "已连接 $PHONE_ADB_SERIAL，调用 register-pixel-ims.sh"
    export ANDROID_SERIAL="$PHONE_ADB_SERIAL"
    if run_register; then
      registered="$PHONE_ADB_SERIAL"
    else
      phone_adb_log "register 失败（可能锁屏 / 无线调试未就绪），20s 后重试"
      sleep 20
    fi
    continue
  fi

  sleep 1
done
