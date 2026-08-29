#!/usr/bin/env bash
# [PC] 把局域网 ADB 助手链到 ~/bin，并安装用户级单元（不登录自启）。
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
BIN="${HOME}/bin"
ENV_DST="$ROOT/configs/pixel-ims-lan.env"
ENV_REF="$ROOT/configs/pixel-ims-lan.env.reference"
UNIT_SRC="$ROOT/systemd/pixel-ims-lan.service"
UNIT_DST="${HOME}/.config/systemd/user/pixel-ims-lan.service"

mkdir -p "$BIN" "${HOME}/.config/systemd/user"

echo "==> 链接脚本到 ~/bin"
for name in resolve-phone-ip ensure-phone-adb reload-pixel-ims wait-phone-adb; do
  chmod +x "$SCRIPT_DIR/${name}.sh"
  ln -sf "$SCRIPT_DIR/${name}.sh" "$BIN/${name}.sh"
done
chmod +x "$SCRIPT_DIR/probe-adb-port.py"

if [[ ! -f "$ENV_DST" && -f "$ENV_REF" ]]; then
  install -m 644 "$ENV_REF" "$ENV_DST"
  echo "==> 生成 configs/pixel-ims-lan.env（按需编辑）"
fi

echo "==> 安装用户级单元 pixel-ims-lan.service（随热点启停，不登录自启）"
ln -sfn "$UNIT_SRC" "$UNIT_DST"
rm -f "${HOME}/.config/systemd/user/default.target.wants/pixel-ims-lan.service"
systemctl --user daemon-reload 2>/dev/null || \
  echo "提示: 无用户 systemd 会话时可忽略 daemon-reload 警告"

echo ""
echo "已链接: ~/bin/{resolve-phone-ip,ensure-phone-adb,reload-pixel-ims,wait-phone-adb}.sh"
echo "IMS 写入仍由外部 register-pixel-ims.sh（phonemanager）完成。"
echo "开热点后自动后台等待连接；也可手动："
echo "  ~/bin/resolve-phone-ip.sh     # 只打印手机无线调试 IP:port"
echo "  ~/bin/ensure-phone-adb.sh     # 连上但不注册"
echo "  ~/bin/reload-pixel-ims.sh start|stop"

# 若热点已开，立即拉起等待服务
if systemctl is-active --quiet "hostapd@${HOTSPOT_NAME:-pc-hotspot}" 2>/dev/null; then
  "$SCRIPT_DIR/reload-pixel-ims.sh" start || true
else
  "$SCRIPT_DIR/reload-pixel-ims.sh" stop 2>/dev/null || true
fi
