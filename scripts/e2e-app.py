#!/usr/bin/env python3
"""Exercise the signed native bundle. Set PAREO_RENDER_DIR to retain reports and PNGs."""
import json
import os
from pathlib import Path
import statistics
import struct
import subprocess
import sys
import tempfile
import time
import uuid
import zlib


ROOT = Path(__file__).resolve().parents[1]
APP = ROOT / "dist/Pareo.app"
DESKTOP = APP / "Contents/MacOS/PareoDesktop"
PNG = b"\x89PNG\r\n\x1a\n"


def require(condition, message):
    if not condition:
        raise RuntimeError(message)


def write_workspace(root):
    main = root / "Pareo 阅读指南.md"
    sibling = root / "sibling.md"
    main.write_text("""# Pareo 阅读指南

从 **文档** 到图形，试着搜索 needle，或打开[相邻文档](sibling.md)。

## 请求路径

```mermaid
flowchart LR
    A[Start] --> B[needle worker]
    B --> C[Finish]
```

### 阅读清单

- [x] Read the guide
- [ ] Check the workflow and follow a node

> 保存后继续阅读当前章节。

## needle 示例

```swift
let needle = "Pareo"
print(needle)
```

| 步骤 | 内容 |
| --- | --- |
| 读取 | Markdown |
| 搜索 | needle |

![本地配图](palette.png)

## 后台更新

```mermaid
flowchart TD
    X[Save] --> Y[Reload]
    Y --> Z[Continue]
```

## 附录

打开 [sibling.md](sibling.md) 了解更多信息。
""", encoding="utf-8")
    sibling.write_text("# 相关资料\n\nA sibling document.\n\n## 更多示例\n\n返回阅读指南。",
                       encoding="utf-8")

    def chunk(kind, data):
        return (struct.pack(">I", len(data)) + kind + data
                + struct.pack(">I", zlib.crc32(kind + data)))

    # A real RGB illustration above the reader's 32 pt icon threshold.
    header = struct.pack(">IIBBBBB", 240, 64, 8, 2, 0, 0, 0)
    row = b"\0" + b"".join(bytes((35 + x // 3, 120 + x // 3, 191 - x // 5)) for x in range(240))
    (root / "palette.png").write_bytes(PNG + chunk(b"IHDR", header) +
                                       chunk(b"IDAT", zlib.compress(row * 64)) + chunk(b"IEND", b""))
    return main, sibling


def png_variance(path, scratch):
    # Decode with macOS ImageIO via sips, independently of the in-process bitmap check.
    with path.open("rb") as file:
        header = file.read(24)
        require(len(header) == 24 and header[:8] == PNG and header[12:16] == b"IHDR", f"Invalid PNG: {path}")
        width, height = struct.unpack_from(">II", header, 16)
        require(width >= 300 and height >= 200, f"Window capture too small: {path}")
    bitmap = scratch / "preview.bmp"
    bitmap.unlink(missing_ok=True)
    subprocess.run(["/usr/bin/sips", "-Z", "320", "-s", "format", "bmp", path, "--out", bitmap],
                   stdout=subprocess.DEVNULL, timeout=10, check=True)
    data = bitmap.read_bytes()
    offset, = struct.unpack_from("<I", data, 10)
    width, height, planes, bits = struct.unpack_from("<iiHH", data, 18)
    require(data[:2] == b"BM" and width >= 64 and abs(height) >= 64 and planes == 1 and bits in (24, 32),
            f"Unexpected bitmap for {path}")
    stride = (width * bits + 31) // 32 * 4
    samples = []
    for row in range(abs(height)):
        start = offset + row * stride
        for i in range(start, start + width * (bits // 8), bits // 8):
            b, g, r = data[i:i+3]
            samples.append((54 * r + 183 * g + 19 * b) >> 8)
    variance = statistics.pvariance(samples)
    require(variance > 16, f"Blank or nearly uniform window {path} (variance {variance:.2f})")
    return variance


def launch(command, env, scenario):
    deadline = time.monotonic() + 55
    saved = False
    with subprocess.Popen(command, env=env, cwd=ROOT) as process:
        try:
            while process.poll() is None:
                if time.monotonic() >= deadline:
                    raise TimeoutError(f"PareoDesktop timed out after 55s ({command})")
                if not saved and "signal" in scenario and Path(scenario["signal"]).is_file():
                    path = Path(scenario["main"])
                    replacement = path.with_suffix(".tmp")
                    replacement.write_bytes(path.read_bytes() + f"\n\n{scenario['marker']}\n".encode())
                    os.replace(replacement, path)
                    saved = True
                time.sleep(0.05)
        finally:
            if process.poll() is None:
                process.kill()
                process.wait(timeout=5)
    return process.pid, process.returncode, saved


def run_scenario(scratch, artifacts, name, scenario):
    work = scratch / name
    work.mkdir()
    output = artifacts / name
    output.mkdir()
    config = work / "scenario.json"
    report = output / "report.json"
    config.write_text(json.dumps(scenario, ensure_ascii=False), encoding="utf-8")
    suite = "local.penwyp.Pareo.e2e." + uuid.uuid4().hex
    env = dict(os.environ, HOME=str(work), CFFIXED_USER_HOME=str(work),
               PAREO_E2E_OFFSCREEN_DIR=str(work),
               PAREO_E2E_DEFAULTS_SUITE=suite, PAREO_E2E_CACHE_DIR=str(work / "cache"),
               PAREO_E2E_SCENARIO=str(config), PAREO_E2E_REPORT=str(report),
               PAREO_E2E_SCREENSHOT_DIR=str(output), LLVM_PROFILE_FILE=str(work / "%p.profraw"))
    direct = scenario.get("launchOnly", False)
    command = [DESKTOP]
    if direct:
        command.append(scenario["main"])
    command.extend(["-ApplePersistenceIgnoreState", "YES"])
    try:
        pid, code, saved = launch(command, env, scenario)
    finally:
        # Clean up the unique domain even if the process was killed by a watchdog.
        subprocess.run(["/usr/bin/defaults", "delete", suite], check=False, timeout=5,
                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, env=env)

    require(report.is_file(), f"{name} exited {code} without a JSON report")
    result = json.loads(report.read_text(encoding="utf-8"))
    require(result.get("processID") == pid and DESKTOP.samefile(result["executable"]),
            "Report did not come from the launched PareoDesktop executable")
    print(f"{name} windowMode={result.get('windowMode')}", flush=True)
    if (work / "PareoDesktop").exists():
        require(DESKTOP.samefile(work / "PareoDesktop"), "Unexpected offscreen executable")
        print("No GUI session. Using the bundle executable offscreen (same PID and inode).", flush=True)
    else:
        require(result.get("windowMode") == "WindowGroup", "GUI session did not use WindowGroup")
    steps = result.get("steps", [])
    require(code == 0 and result.get("passed") is True and steps and
            all(s.get("passed") is True for s in steps), f"{name} exited {code}: {result}")
    require(direct or saved, "PareoDesktop did not request an external atomic save")
    names = result.get("screenshots", [])
    require(len(set(names)) == len(names) >= (1 if direct else 6) and
            set(names) == {p.name for p in output.glob("*.png")}, f"Missing or duplicate screenshots: {names}")
    variances = [png_variance(output / filename, work) for filename in names]
    print(f"{name} passed: {len(steps)} steps, {len(names)} PNGs, min variance {min(variances):.2f}", flush=True)


def main():
    subprocess.run(["codesign", "--verify", "--deep", "--strict", APP], check=True, timeout=30)
    with tempfile.TemporaryDirectory(prefix="pareo-e2e-") as folder:
        scratch = Path(folder).resolve()
        output = os.environ.get("PAREO_RENDER_DIR")
        if output:
            base = Path(output).resolve()
            base.mkdir(parents=True, exist_ok=True)
            artifacts = Path(tempfile.mkdtemp(prefix="e2e-bundle-", dir=base))
            print(f"Pareo E2E evidence: {artifacts}", flush=True)
        else:
            artifacts = scratch / "artifacts"
            artifacts.mkdir()
        document, sibling = write_workspace(scratch)
        run_scenario(scratch, artifacts, "journey", {
            "main": str(document), "sibling": str(sibling), "query": "needle",
            "signal": str(scratch / "watch-ready"), "marker": "external-save-" + uuid.uuid4().hex,
        })
        run_scenario(scratch, artifacts, "launch", {"main": str(document), "launchOnly": True})
    subprocess.run([sys.executable, "scripts/cli-smoke.py", "dist/pareo"], check=True, timeout=150, cwd=ROOT)


if __name__ == "__main__":
    main()
