# pixel-ims-lan（无线调试版 IMS 持久化触发）

给 Pixel 做的 IMS（VoLTE/VoWiFi + 5G SA 载波配置）在重启后会丢，需要每次重连时重新下发。
原来只能**有线（USB）调试**触发；本子项目让它走 **pc-hotspot 局域网的无线调试（wireless ADB）**：
开热点后后台等手机出现 → `adb connect` → 调用 phonemanager 的 `register-pixel-ims.sh`。
仿 `network-share` 的 `reload-nfs.sh`，作为随热点启停的「等连接」后台服务。

> 本仓库**只负责局域网连上手机**。所有 IMS / CarrierConfig / Shizuku / APN 逻辑仍在
> 独立的 `phonemanager` 项目里，通过 `~/bin/register-pixel-ims.sh` 调用，绝不拷进这里。
> 找不到该脚本时只完成 adb 连接并跳过注册，不影响热点 / NFS。

## 为什么

- Android 11+ 无线调试端口是**随机**的，`adb tcpip 5555` 重启不保留 → 用 TLS 无线调试 + mDNS/端口发现。
- CarrierConfig 只能**会话级覆盖**（`persistent=false`），每次手机重启后都得重跑注册——这是系统限制，不是 bug。
- 连不上、锁屏、手机没开无线调试都属正常：脚本安静跳过，**永不阻塞热点 / NFS / Sunshine**。

## 组成

| 文件 | 用途 |
|------|------|
| `scripts/lib-phone-adb.sh` | 发现 + 连接共享函数库（被 source） |
| `scripts/wait-phone-adb.sh` | 常驻等待循环（`pixel-ims-lan.service` 的 ExecStart） |
| `scripts/reload-pixel-ims.sh` | `start\|stop` 随热点启停上面的服务（被 hostapd-ctl 调用） |
| `scripts/ensure-phone-adb.sh` | 一次性连上（不注册） |
| `scripts/resolve-phone-ip.sh` | 只打印手机无线调试 `IP:port` |
| `scripts/probe-adb-port.py` | 无线调试端口并发扫描（最后手段） |
| `scripts/setup-pixel-ims-lan.sh` | 链接到 `~/bin` + 安装用户级单元 |
| `systemd/pixel-ims-lan.service` | 用户级单元（随热点启停，不登录自启） |
| `configs/pixel-ims-lan.env.reference` | 可选覆盖 |

## 连接顺序（激进式，手机默认信任 pc-hotspot 调试）

1. 已挂在本网段 `IP:port` 上的 adb 设备
2. 上次成功的 `IP:port`（约 60ms）
3. 邻居表 / dnsmasq 租约里的手机 IP，试上次端口再试 5555
4. mDNS（`avahi-browse` `_adb-tls-connect._tcp` 优先，再 `_adb._tcp`）
5. 对该 IP 扫无线调试常用端口
连不上时每秒重试一次。

## 安装

```bash
bash scripts/setup-pixel-ims-lan.sh
```

之后开热点（`~/bin/pc-hotspot-toggle.sh`）即自动在后台等待并注册。手动：

```bash
~/bin/resolve-phone-ip.sh          # 只发现，不连
~/bin/ensure-phone-adb.sh          # 连上但不注册
~/bin/reload-pixel-ims.sh start    # 手动拉起等待服务
journalctl --user -u pixel-ims-lan.service -n 30
```

## 手机侧前提（无法自动化）

- 打开**开发者选项 → 无线调试**，首次在本机配对一次（重启后有时需重开或插一次 USB）。
- 写 IMS 时需**解锁屏幕**；锁屏导致注册失败时等待循环每 20s 重试。
