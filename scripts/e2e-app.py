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


WAVE_B = ("10-find", "11-find-empty", "13-zoom", "14-plain-log", "15-rich-blocks",
          "16-diagram-hover", "17-diagram-window", "18-pin-inspector", "19-diagram-fallback",
          "20-diagram-loading", "27-narrow-560", "28-narrow-pin-840")


WAVE_C = ("02-resume", "23-source", "24-edit-split", "25-edit-conflict", "26-save-sheet",
          "30-settings-general", "31-settings-reading", "32-settings-diagrams", "33-settings-edit",
          "34-settings-shortcuts", "35-settings-storage", "37-drop-open", "39-folder-find")


def wave_c_workspace(scratch):
    folder = scratch / "文档"
    folder.mkdir()
    document = folder / "resource-metadata.md"
    document.write_text("""# 资源元数据

统一记录逻辑资源、物理承载与引用关系。

## 2 资源关系

关系必须带稳定身份与时间范围。

```mermaid
flowchart LR
  A[控制面] --> D[Pod UID]
  B[集群树] --> D
  C[Kubernetes] --> D
  D --> E[物理节点]
```

### 2.1 识别与映射

```yaml
kind: ResourceRef
namespace: storage
identity: pod-uid
```
""", encoding="utf-8")
    for name, title in (("storage.md", "存储资源"), ("quota-analysis.md", "容量分析"), ("overview.md", "资源概览")):
        (folder / name).write_text(f"# {title}\n\nResourceRef · 资源和承载关系\n\nkind: ResourceRef\n", encoding="utf-8")
    return document


def wave_b_workspace(root):
    document = root / "resource-metadata.md"
    document.write_text("""# 资源元数据

设计文档 / 资源管理

统一记录逻辑资源、物理承载与引用关系。元数据让每一次资源查询、排障和变更都能指向可信的对象。

## 2  资源关系

关系必须带稳定身份与时间范围。以下示例核对三个独立来源。

```mermaid
flowchart LR
    A[控制面] --> P[Pod UID]
    B[集群树] --> P
    C[Kubernetes] --> P
    P --> H[物理节点]
```

### 2.1  识别与映射

引用保留实际命名空间、资源标识与代次。名称相同不等于同一个对象。

### 2.2  资源校验

变更前检查集群树中的标识和控制面的声明是否一致。
""", encoding="utf-8")
    (root / "quota-analysis.md").write_text("""# 容量交付与验证

在实际交付前，保持申请、配额、落位与业务可用量的边界一致。

## 1  分区资源占用

| Account | 地域 | 容量 | P99 | 覆盖 / 状态 |
|---|---|---|---|---|
| search-prod | 广州 | 12 TiB | 18 ms | 15/18  待复检 |
| media-archive | 上海 | 40 TiB | 21 ms | 20/20  已验 |
| feature-store | 北京 | 8 TiB | 46 ms | 19/20  缺证 |

## 2  执行记录

```yaml
operation: expand
resource: account/prod-us-east/collection/12
evidence: https://example.invalid/resource/very-long-identifier-readback/verification/collection/shard-109-query/metadata
state: verifying
```

> 先核对同一目标的业务读回。作业成功不等于交付。
""", encoding="utf-8")
    (root / "diagnostic.md").write_text("""# 资源元数据

如果某张图无法完整布局，保留原始内容及明确的诊断。其他段落仍能连续阅读。

## 2  资源关系

```mermaid
flowchart LR
  A --> B
  linkStyle 8 stroke:#000
```

### 2.1  识别与映射

连续阅读仍然可用，图形诊断只属于这个块。
""", encoding="utf-8")
    rows = ["INFO   leader elected      resource=shard-03 term=284",
            "INFO   snapshot started    job=sync-179 generation=42",
            "WARN   slow response       latency_ms=225 client=reader",
            "INFO   readback complete   samples=20 valid=20",
            "INFO   checkpoint committed version=1849"]
    with (root / "worker.log").open("wb") as log:
        for i in range(163840):
            msg = "ERROR  retry exhausted     job=sync-179" if i == 18030 else rows[(i + 1) % len(rows)]
            log.write(f"19:{i // 60 % 60:02}:{i % 60:02}  {msg}".encode().ljust(63)[:63] + b"\n")
    return document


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
    require(direct or scenario.get("waveB") or scenario.get("waveC") or saved, "PareoDesktop did not request an external atomic save")
    names = result.get("screenshots", [])
    require(len(set(names)) == len(names) >= (1 if direct else 6) and
            set(names) == {p.name for p in output.glob("*.png")}, f"Missing or duplicate screenshots: {names}")
    if scenario.get("waveB"):
        require(set(names) == {f"{key}.png" for key in WAVE_B}, "Incomplete Wave B gallery")
    if scenario.get("waveC"):
        require(set(names) == {f"{key}.png" for key in WAVE_C}, "Incomplete Wave C gallery")
        require(len(set(result["digest"].values())) == len(WAVE_C), "Duplicate Wave C window captures")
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
        gallery = Path(output).resolve() if output else ROOT / ".build/wave-b"
        gallery.mkdir(parents=True, exist_ok=True)
        folder = Path(tempfile.mkdtemp(prefix="capture-", dir=gallery))
        run_scenario(scratch, folder, "wave-b", {"main": str(wave_b_workspace(scratch)), "waveB": True})
        for name in [f"{key}.png" for key in WAVE_B] + ["report.json"]:
            (folder / "wave-b" / name).replace(gallery / name)
        (folder / "wave-b").rmdir()
        folder.rmdir()
        print(f"Wave B gallery: {gallery}", flush=True)
        gallery = Path(output).resolve() / "wave-c" if output else ROOT / ".build/wave-c"
        gallery.mkdir(parents=True, exist_ok=True)
        with tempfile.TemporaryDirectory(prefix="capture-", dir=gallery) as temporary:
            folder = Path(temporary)
            run_scenario(scratch, folder, "wave-c", {"main": str(wave_c_workspace(scratch)), "waveC": True})
            for name in [f"{key}.png" for key in WAVE_C] + ["report.json"]:
                (folder / "wave-c" / name).replace(gallery / name)
        print(f"Wave C gallery: {gallery}", flush=True)
    subprocess.run([sys.executable, "scripts/cli-smoke.py", "dist/pareo"], check=True, timeout=150, cwd=ROOT)


if __name__ == "__main__":
    main()
