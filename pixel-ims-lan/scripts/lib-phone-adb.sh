# shellcheck shell=bash
# [PC] pc-hotspot 局域网上发现并连接手机无线调试的共享函数库。
# 只做「连上手机」，IMS 写入交给外部 register-pixel-ims.sh（phonemanager）。
# 本文件应被 source，而非直接执行。
#
# 约定：本机只有一台手机在 pc-hotspot 上；关联与无线调试都不保证一定就绪，
# 连不上时所有函数都安静返回失败，绝不阻塞热点 / NFS。

PIXEL_IMS_LAN_ROOT="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/.." && pwd)"

# 可选的系统级 / 项目级覆盖
[[ -f /etc/default/pixel-ims-lan ]] && source /etc/default/pixel-ims-lan
if [[ -f "$PIXEL_IMS_LAN_ROOT/configs/pixel-ims-lan.env" ]]; then
  # shellcheck disable=SC1091
  source "$PIXEL_IMS_LAN_ROOT/configs/pixel-ims-lan.env"
fi

# 默认值与 pc-hotspot/network-share 保持一致（可用环境变量覆盖）
HOTSPOT_IF="${HOTSPOT_IF:-${WLAN_IF:-wlan0}}"
HOTSPOT_NAME="${HOTSPOT_NAME:-pc-hotspot}"
SUBNET_PREFIX="${SUBNET_PREFIX:-10.0.0}"
GW="${GW:-${HOTSPOT_GW:-10.0.0.1}}"
LEASE_FILE="${LEASE_FILE:-/var/lib/NetworkManager/dnsmasq-${HOTSPOT_IF}.leases}"

# 与 phonemanager 共用同一个隔离 adb server，避免污染用户默认 adb、
# 也避免 USB 串号与局域网串号冲突。register-pixel-ims.sh 作为子进程继承此变量。
ADB_SOCK="${ADB_SOCK:-/tmp/adb-phonemanager.sock}"
export ADB_SERVER_SOCKET="${ADB_SERVER_SOCKET:-localfilesystem:${ADB_SOCK}}"

ENSURE_PHONE_ADB_WAIT="${ENSURE_PHONE_ADB_WAIT:-45}"
PHONE_ADB_STATE="${XDG_STATE_HOME:-${HOME}/.local/state}/pixel-ims-lan"
PHONE_ADB_LAST="${PHONE_ADB_STATE}/last-adb"
PROBE_ADB_PORT="${PIXEL_IMS_LAN_ROOT}/scripts/probe-adb-port.py"

# 掉到普通用户执行时用哪个用户（hostapd-ctl 以 root 调用）
PHONE_ADB_USER="${PHONE_ADB_USER:-${SUDO_USER:-$(id -un)}}"

PHONE_ADB_IP=""
PHONE_ADB_PORT=""
PHONE_ADB_SERIAL=""

phone_adb_log() {
  [[ -n "${AZURE_5G_QUIET:-}" && "${1:-}" != !* ]] || echo "pixel-ims-lan: $*" >&2
  command -v logger >/dev/null 2>&1 && logger -t pc-hotspot-pixel-ims "$*" || true
}

# 以目标普通用户重新执行 "$@"（带上隔离 adb server 等环境）
phone_adb_as_user() {
  if [[ "$(id -un)" == "$PHONE_ADB_USER" ]]; then
    "$@"
    return
  fi
  local home uid runtime
  home="$(getent passwd "$PHONE_ADB_USER" | cut -d: -f6)" || return 1
  uid="$(id -u "$PHONE_ADB_USER")" || return 1
  runtime="/run/user/$uid"
  sudo -u "$PHONE_ADB_USER" \
    HOME="$home" \
    USER="$PHONE_ADB_USER" \
    LOGNAME="$PHONE_ADB_USER" \
    XDG_RUNTIME_DIR="$runtime" \
    ADB_SERVER_SOCKET="$ADB_SERVER_SOCKET" \
    AZURE_5G_QUIET="${AZURE_5G_QUIET:-}" \
    ENSURE_PHONE_ADB_WAIT="$ENSURE_PHONE_ADB_WAIT" \
    PATH="/usr/bin:/bin:${home}/bin:${home}/Android/Sdk/platform-tools" \
    "$@"
}

ensure_isolated_adb_server() {
  export ADB_SERVER_SOCKET="localfilesystem:${ADB_SOCK}"
  timeout 5 adb start-server >/dev/null 2>&1 || true
}

# nc 端口探测（200ms 超时）；无 nc 时退回 bash /dev/tcp
tcp_open() {
  local ip="${1:-}" port="${2:-}"
  [[ -n "$ip" && "$port" =~ ^[0-9]+$ ]] || return 1
  if command -v nc >/dev/null 2>&1; then
    nc -z -w1 "$ip" "$port" >/dev/null 2>&1
  else
    timeout 1 bash -c "exec 3<>/dev/tcp/${ip}/${port}" >/dev/null 2>&1
  fi
}

set_phone_adb_target() {
  PHONE_ADB_IP="${1:-}"
  PHONE_ADB_PORT="${2:-}"
  PHONE_ADB_SERIAL="${PHONE_ADB_IP}:${PHONE_ADB_PORT}"
}

save_last_phone_adb() {
  local target="${1:-$PHONE_ADB_SERIAL}"
  [[ "$target" == *:* ]] || return 0
  mkdir -p "$PHONE_ADB_STATE"
  printf '%s\n' "$target" >"$PHONE_ADB_LAST"
}

load_last_phone_adb() {
  [[ -s "$PHONE_ADB_LAST" ]] || return 1
  local target
  target="$(tr -d '[:space:]' <"$PHONE_ADB_LAST")"
  [[ "$target" == ${SUBNET_PREFIX}.*:* ]] || return 1
  PHONE_ADB_IP="${target%:*}"
  PHONE_ADB_PORT="${target##*:}"
  PHONE_ADB_SERIAL="$target"
}

# 邻居表里第一台非网关的手机 IP
phone_ap_ip() {
  ip -4 neigh show dev "$HOTSPOT_IF" 2>/dev/null \
    | awk -v gw="$GW" -v pfx="$SUBNET_PREFIX" '
        $1 ~ ("^" pfx "\\.") && $1 != gw &&
        $NF != "FAILED" && $NF != "INCOMPLETE" { print $1; exit }
      '
}

# dnsmasq 租约文件里的手机 IP（邻居表为空时的补充）
phone_lease_ip() {
  [[ -s "$LEASE_FILE" ]] || return 0
  awk -v gw="$GW" -v pfx="$SUBNET_PREFIX" '
      $3 ~ ("^" pfx "\\.") && $3 != gw { ip=$3 } END { if (ip) print ip }
    ' "$LEASE_FILE" 2>/dev/null
}

# 已在跑的局域网 adb 串号（本网段 IP:port device）
existing_lan_serial() {
  local pfx_re="${SUBNET_PREFIX//./\\.}"
  timeout 3 adb devices 2>/dev/null \
    | awk -v re="^${pfx_re}\\.[0-9]+:[0-9]+[[:space:]]+device" '$0 ~ re { print $1; exit }'
}

browse_adb_mdns() {
  command -v avahi-browse >/dev/null 2>&1 || return 0
  {
    timeout 1 avahi-browse -prc -f _adb-tls-connect._tcp
    timeout 1 avahi-browse -prc -f _adb._tcp
    timeout 1 avahi-browse -prf _adb-tls-connect._tcp
    timeout 1 avahi-browse -prf _adb._tcp
  } 2>/dev/null || true
}

# 解析 avahi-browse -p 输出，stdout: "tls|plain IP PORT"
parse_avahi_adb() {
  local line _iface proto _name type _domain _host addr port kind
  while IFS= read -r line; do
    [[ "$line" == =* ]] || continue
    IFS=';' read -r _ _iface proto _name type _domain _host addr port _ <<<"$line"
    [[ "$proto" == IPv4 ]] || continue
    [[ "$addr" == "${SUBNET_PREFIX}".* && "$addr" != "$GW" ]] || continue
    [[ "$port" =~ ^[0-9]+$ ]] || continue
    case "$type" in
      _adb-tls-connect._tcp) kind=tls ;;
      _adb._tcp) kind=plain ;;
      *) continue ;;
    esac
    printf '%s %s %s\n' "$kind" "$addr" "$port"
  done
}

# 对某 IP 扫无线调试常用端口，stdout 首个开放端口
probe_phone_adb_port() {
  local ip="${1:-}" hint="${2:-}"
  [[ -n "$ip" && -f "$PROBE_ADB_PORT" ]] || return 1
  command -v python3 >/dev/null 2>&1 || return 1
  python3 "$PROBE_ADB_PORT" "$ip" "${hint:-}" 2>/dev/null
}

# 主动发现：已有设备 → 上次成功 IP:port → 邻居/租约 IP 试 5555 → mDNS → 端口扫
# 命中即写 PHONE_ADB_* 并返回 0。
resolve_phone_adb() {
  local kind addr port ip="" hint="" last_ip="" last_port=""
  PHONE_ADB_IP=""; PHONE_ADB_PORT=""; PHONE_ADB_SERIAL=""

  # 1) 上次成功的 IP:port（约 60ms，命中率最高）
  if load_last_phone_adb; then
    last_ip="$PHONE_ADB_IP"; last_port="$PHONE_ADB_PORT"
    if tcp_open "$last_ip" "$last_port"; then
      set_phone_adb_target "$last_ip" "$last_port"
      return 0
    fi
  fi
  PHONE_ADB_IP=""; PHONE_ADB_PORT=""; PHONE_ADB_SERIAL=""

  # 2) 邻居表 / 租约里的手机 IP：先试上次端口，再试 5555
  ip="$(phone_ap_ip)"; [[ -n "$ip" ]] || ip="$(phone_lease_ip)"
  if [[ -n "$ip" ]]; then
    hint="$last_port"; [[ "$last_ip" == "$ip" ]] || hint=""
    if [[ -n "$hint" ]] && tcp_open "$ip" "$hint"; then
      set_phone_adb_target "$ip" "$hint"; return 0
    fi
    if tcp_open "$ip" 5555; then
      set_phone_adb_target "$ip" 5555; return 0
    fi
  fi

  # 3) mDNS：TLS 优先，再 plain
  while read -r kind addr port; do
    [[ "$kind" == tls ]] || continue
    if tcp_open "$addr" "$port"; then set_phone_adb_target "$addr" "$port"; return 0; fi
  done < <(parse_avahi_adb < <(browse_adb_mdns))
  while read -r kind addr port; do
    [[ "$kind" == plain ]] || continue
    if tcp_open "$addr" "$port"; then set_phone_adb_target "$addr" "$port"; return 0; fi
  done < <(parse_avahi_adb < <(browse_adb_mdns))

  # 4) 端口扫（最后手段）
  [[ -n "$ip" ]] || return 1
  port="$(probe_phone_adb_port "$ip" "$hint")" || return 1
  if tcp_open "$ip" "$port"; then set_phone_adb_target "$ip" "$port"; return 0; fi
  return 1
}

adb_has_device() {
  ensure_isolated_adb_server
  timeout 5 adb get-state >/dev/null 2>&1
}

connect_phone_adb() {
  local target="${1:-}" i
  [[ -n "$target" ]] || return 1
  ensure_isolated_adb_server
  for i in 1 2 3; do
    if timeout 4 adb connect "$target" >/dev/null 2>&1 \
      && timeout 3 adb -s "$target" get-state >/dev/null 2>&1; then
      export ANDROID_SERIAL="$target"
      set_phone_adb_target "${target%:*}" "${target##*:}"
      save_last_phone_adb "$target"
      return 0
    fi
    sleep 0.2
  done
  return 1
}

# 一次发现+连接：先看已在跑的局域网设备，否则发现后 adb connect
try_connect_phone_adb() {
  local serial
  ensure_isolated_adb_server
  serial="$(existing_lan_serial)"
  if [[ -n "$serial" ]]; then
    export ANDROID_SERIAL="$serial"
    set_phone_adb_target "${serial%:*}" "${serial##*:}"
    save_last_phone_adb "$serial"
    return 0
  fi
  resolve_phone_adb && connect_phone_adb "$PHONE_ADB_SERIAL"
}

lan_serial_alive() {
  local serial="${1:-}"
  [[ -n "$serial" ]] || return 1
  timeout 3 adb -s "$serial" get-state >/dev/null 2>&1
}

# 循环最多 deadline 秒，每秒尝试一次
wait_and_connect_phone_adb() {
  local deadline i
  deadline="${1:-$ENSURE_PHONE_ADB_WAIT}"
  ensure_isolated_adb_server
  for ((i = 0; i < deadline; i += 1)); do
    if try_connect_phone_adb; then return 0; fi
    sleep 1
  done
  return 1
}

# 找到 phonemanager 的 IMS 注册脚本（不在本仓库；找不到则跳过）
find_register_pixel_ims() {
  local cand
  for cand in \
    "${REGISTER_PIXEL_IMS:-}" \
    "${HOME}/bin/register-pixel-ims.sh" \
    "${HOME}/Projects/phonemanager/pixel-ims/scripts/register-pixel-ims.sh"; do
    [[ -n "$cand" && -x "$cand" ]] && { echo "$cand"; return 0; }
  done
  return 1
}
