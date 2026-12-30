# Pareo Native · 0.3.0

**2026-12-30 已合入 master：** `3d47ec7` 双架构原生构建、565 个具体用例及整个自有产品 92.62% 行覆盖率均已通过。下方保留早期候选失败与后续性能边界。

基线：docs/product-overview.md (2026-12-30；0.2.0 历史证据)。本文件区分实际观察与尚未验证的目标，不将旧版 30,977 份文档成绩计入新版。

## 技术选择

| 项 | 实现 |
|---|---|
| 语言与工具链 | Swift 6.2+；macOS 14+ |
| Markdown | [Swift Markdown 0.9.0](https://github.com/swiftlang/swift-markdown/releases/tag/0.9.0)，底层 cmark-gfm |
| 图形 | [MermaidKit 2.13.0](https://github.com/2389-research/MermaidKit/releases/tag/v2.13.0)，共同解析/布局，原生 PDFKit 阅读 |
| 其他候选 | [Beautiful Mermaid Swift](https://github.com/lukilabs/beautiful-mermaid-swift)，原生 ELK/字符图但图种较少；[Mermaid 13](https://github.com/mermaid-js/mermaid) DOM-free 路线还需 JSC 兼容核实 |
| 桌面 | SwiftUI + AppKit + PDFKit + ImageIO，异步解析、LazyVStack、统一宽度 |
| 终端 | Swift；系统 less 只承担互动翻页，非交互输出无需外部程序 |

MermaidKit 的 30 图种是上游支持声明，不能当作 Pareo 的 30 图种逐图验收结果。其结构诊断用来拒绝不完整图；样式和近似字符图不是 Mermaid.js 的逐像素等价。

## 验收边界

- 现已在 Linux Swift 6.2.3 对原生共享内核和 CLI 编译，参数化测试覆盖 Markdown、行宽、Unicode、表格、图片路径、二进制拒绝、锚点、图源回退及近 10 MiB Markdown / 10 MiB 纯文本。
- 原生 App 的文件重载、主题与窗口离屏渲染、原生 PDF/缓存已在 Intel 和 Apple Silicon macOS CI 执行通过。Linux 编译仅执行 App 的不支持平台入口。
- CLI 支持文件、stdin、--print、--app、--width、--theme、--plain/--markdown、--no-color。旧 Glow 和 Web 模式不属于新版入口。当前 less 支持查找、横移、翻页；窗口变宽后的自动 Mermaid 重排、终端内直接转 App 尚未达到旧版交互。
- 自动布局只针对有向无环、无子图、单汇点且能复原比较的简单流程图。没有达到入口 2pt 或结构/样式不可等价时显示缺口。尚未在完整真实语料和 macOS 字体上验证。
- 节点追踪同时提供选择菜单、可证明尺寸映射的简单流程图画布点选及 PDF 文字高亮；复杂图或无法确认几何映射时保留菜单，不猜坐标。点击与高亮仍须原生交互验证。矢量缓存增加 32MiB 内存及 64MiB/7 天磁盘限额（macOS 双架构测试已通过），设置可清理。搜索可定位块，不是跨全文多段选区。
- 1 秒整篇、150ms App 冷首屏、50ms 文档切换、120Hz 帧时、真实兼容率均需明示测量窗口；禁止把先显示正文或命中缓存当全部图完成。脚本只测独立 CLI 进程和内部读取/解析、终端输出阶段，不能代替 App 帧时，更不代表全机语料。
- 新版首发候选不替换原有 PenRead 安装或系统文件关联。

### 2026-12-30 共享内核实跑

Linux x86_64，Swift 6.2.3，`swift test --enable-code-coverage` 执行 25 个测试函数、469 个具体参数化/独立用例，全部通过。包含 12 个方向候选/拒绝变换用例。LLVM 覆盖回读（仅 PareoCore 自有四个 Swift 文件，排除第三方依赖）：586 行、28 行未覆盖，**95.22% 行覆盖率**；区域 87.58%、函数 85.53%。未计未运行的 macOS App UI，也未把 CLI 入口单独进程计入同一覆盖报告；因此不能宣称全项目 >80% 已验收。

首次 Intel macOS CI 在拉取 SHA-256 仓库时失败，尚未启动 Swift。改用 Git 原生 clone 后精确 checkout 对照，实际 App 构建和原生测试待回查。原生界面源码通过 Swift ARM macOS target 的语法解析，不是实际链接或窗口验收。


### CLI release 基准：先验失败再优化

合成文件、Linux x86_64、Swift 6.2.3 release、每种 7 个独立进程；输出实际生成后重定向到 /dev/null，不含 TTY 屏幕绘制，也不是 Mac 冷文件缓存。ASCII 快路径保留原字符，不影响 Unicode 路径；10MiB 长文本最初进程 P50 约 2.10s（Markdown）/1.50s（纯文本），定位为逐字符安全过滤和换行开销，优化后如下（毫秒）：

| 输入 | 字节 | 读/解析 P50 | 终端生成 P50 | 进程 P50 / P95 |
|---|---:|---:|---:|---:|
| 普通 Markdown | 81 | 1.90 | 0.12 | 11.52 / 21.81 |
| 24 张简单图 | 2330 | 2.72 | 69.34 | 91.33 / 142.99 |
| 434 条边 | 5885 | 3.01 | 136.63 | 161.72 / 172.19 |
| 近 10MiB Markdown | 10483611 | 473.59 | 131.62 | 615.86 / 791.23 |
| 10MiB 纯文本 | 10485760 | 477.07 | 65.67 | 556.87 / 940.34 |

434 边样本为超大图语义说明及原文保底，不假称绘制一张完整字符图。上述不是含巨大 Unicode 文档、全部图种与原生 App 的验收。

### 阅读一致性

文档和活动标题同时提交；新文档打开失败时保留原文和原标题，单列新文件错误。全文查找绑定文档修订（而不只路径）；过期任务不能移动新文档。加载并发上限为 2，旧工作不可抢占、过期结果不提交，第二次切换不必等待正在运行的旧解析，但更密集切换仍可能排队。需在真实 Mac 上验证交互和第一帧延迟。CI 增加原生图缓存重启、错误打开、同路径更新及快切案例，另加整个自有产品的覆盖率检查，未跑通不得称达标。

第二次性能修正：混合中文/ASCII/单码点 emoji（10,484,320 字节），最初独立进程 P50 2306.66ms（3 次）。新增仅适用于可证明安全的 Unicode scalar UTF-8 快路径；遇到 ZWJ、组合符、变体选择、肤色、地区旗帜等退回 Character，不切断字素。优化后 7 个独立进程 P50 **818.96ms**、P95 **967.90ms**，终端生成阶段 P50 73.20ms。此项仍为合成输出，Mac 首屏与全部图仍独立验收。

### 最新 Linux 回归
28 个测试函数、**492 个具体用例全部通过**（包括新增长字素与近 10MiB 混排、解析失败而继续阅读）。PareoCore 自有 647 行，未覆盖 28 行：**95.67% 行覆盖率**，区域 89.01%，函数 87.29%。另由可执行 CLI 入口测试中文路径、stdin、非法参数、退出码、原生图源码及无色管道，全部通过。Mac Intel 首轮旧候选的 Native App and core tests 与 Core line coverage 步骤已通过；目前新版加入缓存持久化、文档修订绑定及整体覆盖率检查，需按新提交重验。

CLI 增加显式 `--graphics`：macOS 且检测到 Kitty/Ghostty 图形能力时，复用同一 MermaidKit 原生图形管线输出 PNG；禁色、管道或不支持图形协议时保持正常文本/源码输出。该模式为直接终端显示（不送给 less），真实 Ghostty 使用体验仍须实机验证。

### 候选最新提交前回归

Swift 6.2.3、Linux x86_64：30 个测试函数、**523 个具体用例全部通过**（追加 30 种 MermaidKit v2.13.0 的上游 MIT 合成图形，解析及终端保留源语义测试；尚不能宣称所有 30 种图的真实 Mac 矢量输出均通过）。计算层 665 行、28 行未覆盖，**95.79% 行覆盖率**、89.25% 区域覆盖率、88.02% 函数执行率。另将真实 CLI smoke 的 instrumented profile 与单测合并，计算层+Linux CLI 自有 729 行、49 行未覆盖，**93.28% 行覆盖率**。此口径仍不含 macOS 特有 UI 和 Kitty 路径；全产品需要 CI 原生覆盖率确认。最新原生源码通过 Swift ARM macOS target 的语法解析。


### 2026-12-30 原生门槛与交互回归

提交 24deac0 的 [Intel macOS 15/Xcode CI](https://github.com/penwyp/pareo/actions/runs/52675100325/job/163015404189)：Native App/core tests、30 种图形目录的 PDF 或明确回退验收、CLI smoke、release App 构建均通过；自有核心行覆盖 95.80%，但全产品仅 **69.47%**（1798 行，549 行未覆盖），这是有效失败，不合入 master。Apple Silicon 未验证。该候选的 UI 离屏证据不能代替实机滚动帧时。

下一轮把查找/定位/链接/固定图和图形缩放、适宽、源文切换等真实 UI 动作集中到可测状态对象，并增加挂载原生窗口后的状态截图、路径/热更新、图片失败与成功、PDF 几何命中、磁盘过期/容量、实际 CLI PTY 的用例。新版不缩减覆盖分母；追加逐行 coverage 输出便于定位。

真实 Linux PTY 回归：旧 less 子进程经 Foundation Process + pipe 启动时，测试在 20 秒内无输出、被终止；改为 POSIX spawn 继承当前终端进程组，读取已立即 unlink 的私有临时 spool，真实 PTY 翻页、退出通过。523 个核心用例仍通过；合并 Linux CLI 的实际进程 profile，自有核心+CLI 行覆盖 95.54%（762 行，34 未覆盖）。Mac 的完整产品门槛需重新运行，不以这一口径替代。


第5轮 `14a3f62` 的 [双架构 CI](https://github.com/penwyp/pareo/actions/runs/52677760504) 均已完成 release App 构建，但新增图像测试的 `NSBitmapImageRep` 缺少 `isPlanar`，导致测试目标编译失败、覆盖率跳过。第6轮补齐非平面 RGBA 测试图像参数、使用明确类型与独立宏绑定，未改产品图像实现或覆盖范围；双架构待重新运行。逐行覆盖缺口也追加到 CI 日志，便于下一轮精准补足。


### 第6轮实际验收及 master 合并

2026-12-30 12:44（北京时间）将 `3d47ec7b623138a68c495bb05cfe8977da176744f3f537883ba67f70af306cc6` fast-forward 至 master，远端回读一致。master 的 [CI #7](https://github.com/penwyp/pareo/actions/runs/52681267373) 两个 runner 全绿，均使用 Apple Swift 6.2.4 / Xcode 26.3：

| 口径 | Intel | Apple Silicon |
|---|---:|---:|
| 独立用例 + 参数化具体用例 | 565/565 | 565/565 |
| 自有全部 Swift 行覆盖 | 92.62% | 92.62% |
| PareoCore | 95.80% | 95.80% |
| PareoApp | 90.99% | 90.99% |
| PareoCLI | 88.28% | 88.28% |
| CLI smoke、release App/CLI | 通过 | 通过 |

39 个测试函数，21 个参数化函数合计 547 个具体参数组，18 个独立用例。全产品 1816 行 / 134 行未执行，合并真实 CLI 进程与原生单测覆盖数据；第三方依赖不计分母。完整报告见 [Intel job](https://github.com/penwyp/pareo/actions/runs/52681267373/job/163035668270) 与 [ARM job](https://github.com/penwyp/pareo/actions/runs/52681267373/job/163035668642)，产物名分别是 pareo-macos-15-intel、pareo-macos-15。30 类上游图源逐一检验 PDF 或明确的结构诊断回退，并非承诺任意 Mermaid 全量兼容。在该 CI 的 native-render 产物可查窗口及主题的离屏截图，不能代替硬件交互或完整像素级审查。

### 原生 release 性能基准的复测口径

`PAREO_PERF_DIR="$PWD/native-performance" swift test -c release --filter NativePerformance`，在 macOS 运行。仅使用合成文档和临时独立缓存。输出 report.json 与 P50/P95/max，包含模型打开及切换、真实 ReaderWindow 离屏布局与取样位图、普通/近10MiB Markdown/10MiB 文本、普通图新缓存/PDF、内存与磁盘热缓存、24 张独立普通图完整 PDF。首次样本与后续样本分别保留；这不是独立 App 进程冷启动、不是实机屏幕呈现延迟，也不测滚动 120Hz compositor。CI 共享 VM 的结果不当作 M3 Max 性能承诺。目标与实测数值按实际报告比较，不将诊断回退当成成功生成图形。此新增基准运行结果待 CI，默认测试不会把跳过的基准计入具体通过用例。
