#!/usr/bin/env bash
# [PC] 随 pc-hotspot 启停 pixel-ims-lan 后台等待服务（仿 reload-nfs.sh）。
#   start: 启动用户级 pixel-ims-lan.service（后台等无线调试）
#   stop : 停该服务（不动手机上的 IMS）
# 失败绝不影响热点 / NFS。
# 用法: reload-pixel-ims.sh [auto|start|stop]
set -euo pipefail

_here="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
# shellcheck disable=SC1091
source "$_here/lib-phone-adb.sh"

MODE="${1:-auto}"

# root（hostapd-ctl）调用时掉到普通用户，才能操作 --user 服务
if [[ "$(id -u)" -eq 0 && "$(id -un)" != "$PHONE_ADB_USER" ]]; then
  phone_adb_as_user bash "$(readlink -f "$0")" "$MODE" || true
  exit 0
fi

UNIT=pixel-ims-lan.service

user_systemctl() { systemctl --user "$@" 2>/dev/null; }

start_ims() {
  if ! user_systemctl cat "$UNIT" >/dev/null 2>&1; then
    phone_adb_log "!未安装 $UNIT，先运行 setup-pixel-ims-lan.sh；跳过"
    return 0
  fi
  user_systemctl start "$UNIT" || phone_adb_log "!启动 $UNIT 失败（忽略，不影响热点）"
  [[ -z "${AZURE_5G_QUIET:-}" ]] && phone_adb_log "已启动 pixel-ims-lan（后台等无线调试）"
  return 0
}

stop_ims() {
  user_systemctl stop "$UNIT" >/dev/null 2>&1 || true
  [[ -z "${AZURE_5G_QUIET:-}" ]] && phone_adb_log "已停止 pixel-ims-lan（手机 IMS 不受影响）"
  return 0
}

case "$MODE" in
  stop) stop_ims ;;
  start) start_ims ;;
  auto)
    if systemctl is-active --quiet "hostapd@${HOTSPOT_NAME}" 2>/dev/null; then
      start_ims
    else
      stop_ims
    fi
    ;;
  *)
    echo "用法: $(basename "$0") [auto|start|stop]" >&2
    exit 1
    ;;
esac
