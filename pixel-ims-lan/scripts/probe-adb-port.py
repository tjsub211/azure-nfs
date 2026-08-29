#!/usr/bin/env python3
"""扫描手机无线调试端口（最后手段）。

Android 11+ 的 TLS 无线调试端口是随机的，mDNS/邻居表都拿不到时才用它。
先顺序试 hint 与 5555，再并发扫默认窗口，命中即打印并退出、取消其余任务。

用法: probe-adb-port.py <IP> [HINT_PORT]
成功: 打印开放端口，退出 0；否则退出 1。
"""
import asyncio
import os
import sys

# 常见无线调试端口窗口（可用环境变量覆盖）；有时间预算兜底，命中即停。
PORT_LO = int(os.environ.get("PROBE_PORT_LO", "37000"))
PORT_HI = int(os.environ.get("PROBE_PORT_HI", "44000"))
CONCURRENCY = int(os.environ.get("PROBE_CONCURRENCY", "256"))
TIMEOUT = float(os.environ.get("PROBE_TIMEOUT", "0.15"))
BUDGET = float(os.environ.get("PROBE_BUDGET", "4.0"))


async def is_open(ip: str, port: int) -> bool:
    try:
        fut = asyncio.open_connection(ip, port)
        reader, writer = await asyncio.wait_for(fut, timeout=TIMEOUT)
        writer.close()
        try:
            await writer.wait_closed()
        except Exception:
            pass
        return True
    except Exception:
        return False


async def first_open(ip: str, ports) -> int | None:
    sem = asyncio.Semaphore(CONCURRENCY)
    found: asyncio.Future = asyncio.get_event_loop().create_future()

    async def worker(p: int) -> None:
        async with sem:
            if found.done():
                return
            if await is_open(ip, p):
                if not found.done():
                    found.set_result(p)

    tasks = [asyncio.ensure_future(worker(p)) for p in ports]
    if not tasks:
        return None
    try:
        await asyncio.wait_for(found, timeout=BUDGET)
        return found.result()
    except (asyncio.TimeoutError, asyncio.CancelledError):
        return found.result() if found.done() else None
    finally:
        for t in tasks:
            t.cancel()
        await asyncio.gather(*tasks, return_exceptions=True)


async def main() -> int:
    if len(sys.argv) < 2:
        print("用法: probe-adb-port.py <IP> [HINT_PORT]", file=sys.stderr)
        return 2
    ip = sys.argv[1]
    hint = sys.argv[2] if len(sys.argv) > 2 else ""

    # 1) 顺序快试 hint 与 5555
    quick = []
    if hint.isdigit():
        quick.append(int(hint))
    quick.append(5555)
    for p in quick:
        if await is_open(ip, p):
            print(p)
            return 0

    # 2) 并发扫窗口（跳过已试端口）
    skip = set(quick)
    ports = (p for p in range(PORT_LO, PORT_HI + 1) if p not in skip)
    port = await first_open(ip, ports)
    if port is not None:
        print(port)
        return 0
    return 1


if __name__ == "__main__":
    try:
        sys.exit(asyncio.run(main()))
    except KeyboardInterrupt:
        sys.exit(1)
