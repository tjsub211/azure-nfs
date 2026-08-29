# Agent 入口

NFS 共享：PC `network-share/` + 热点 `pc-hotspot/` → 手机 `nfs-saf/` App。

```bash
~/bin/pc-hotspot-toggle.sh
cd nfs-saf && ./build-and-install.sh
```

查手机 IP：`adb shell ip -4 -o addr show wlan0`（需 USB 调试时）。

`pixel-ims-lan/`：开热点后无线 ADB 触发 Pixel IMS 持久化（`bash pixel-ims-lan/scripts/setup-pixel-ims-lan.sh` 安装；仅做局域网连接，IMS 写入仍走 phonemanager 的 `~/bin/register-pixel-ims.sh`，缺失则跳过）。

`nfs-saf/` 构建需 JDK 17 + Android SDK（platform-tools + platforms;android-34 + build-tools;34.0.0），`assembleDebug` 产物在 `app/build/outputs/apk/debug/app-debug.apk`。
