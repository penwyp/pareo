# Pareo

原生 Swift 的本地技术文档阅读器。目标是从终端直接读 Markdown、源码和日志，在 macOS 原生窗口看同一文档的图文。新版与 0.2.0 的 Node/WebKit 实现相互独立，旧代码只保留作历史性能、语法和交互对照。

## 构建

Swift 6.2+、macOS 14+（核心与 CLI 也可在 Linux 构建）。依赖锁定在 Package.resolved；无需 Node、Glow 或浏览器进程。

```sh
swift build -c release --product pareo
.build/release/pareo README.md
.build/release/pareo --print --no-color --width 120 README.md
cat README.md | .build/release/pareo -
make bundle                       # macOS: dist/Pareo.app 与 dist/pareo
open dist/Pareo.app
dist/pareo --app README.md        # App 已注册后
dist/pareo --graphics README.md   # Kitty/Ghostty 原生图形（macOS）
```

在 macOS 上运行 `make release` 会打包并签名，请求旧版 Pareo 正常退出，然后安装或原子替换 `/Applications/Pareo.app`。签名校验通过后删除 `dist/Pareo.app`，保留 `dist/pareo`。只需打包时使用 `make bundle`。

安装后，`~/.local/bin/pareo` 链接到 App 内的 CLI。`make release` 不读写 shell 配置，不改 PATH、系统 `/usr/bin/pr`、文件关联或原有 PenRead。

交互式 zsh 的 `pr` 别名由独立函数适配。首次配置时把 [scripts/pr.zsh](scripts/pr.zsh) 的内容放入 Foundry 的 `~/.config/foundry/local.zsh` 或普通 zsh 的 `.zshrc`，新开终端即可使用。后续升级只需 `make release`。

```sh
pr README.md
pr --app README.md
cat README.md | pr -
```

使用 Foundry 时，`pr --web README.md`、`pr 目录` 和交互式无参数 `pr` 沿用第一版预览，`pr-old` 保留原入口。脚本中请直接调用 `pareo`。

## 设计

- Swift Markdown / cmark-gfm 解析成共享的文档块。正文、代码、表格、图形统一栏宽；大文本在块级分段，文件读取和解析不占主线程。
- Mermaid 在正文里直接展示。App 默认适应栏宽，长图随正文滚动，点选或键盘聚焦后显示工具。CLI 按终端列宽排版流程图，超宽时尝试换方向和标签换行，仍放不下时逐条展示连接关系。
- MermaidKit 原生计算、PDF 矢量绘制；仅对可验证平坦 DAG 尝试自动布局。结构解析有缺口时保留源码，不悄悄丢字；未支持的样式显示诊断。
- AppKit/SwiftUI、懒加载阅读栏、系统快捷键、搜索、目录、文件更新、固定图形、作者方向与原生 PDF。
- CLI 为 Swift 原生渲染，交互终端可用系统 less；管道不主动发 ANSI。图形终端默认字符布局/语义说明加原文兜底；macOS 的 Kitty/Ghostty 可显式请求原生 PNG 内联图，非交互输出仍不写控制码。
- 本地只读；关闭自动外网载入，图形采用有界内存/PDF 磁盘缓存（可能包含文档文字，设置可清理）。打开链接、文件由读者发起。

## 验收

```sh
swift test --enable-code-coverage
python3 scripts/benchmark-native.py .build/release/pareo
```

[产品目标](docs/product-overview.md) · [新实现与验收状态](docs/native-rebuild.md) · [0.2.0 历史说明](docs/legacy-readme.md) · [Native UX 视觉与交互规范](docs/ux/README.md)
