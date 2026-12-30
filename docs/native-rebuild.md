# Pareo Native · 0.3.0 rebuild candidate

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
- 原生 App 代码已加入真实文件重载、主题离屏渲染和 PDF 生成测试，仍需 macOS CI 实跑。Linux 编译只执行 App 的不支持平台入口。
- CLI 支持文件、stdin、--print、--app、--width、--theme、--plain/--markdown、--no-color。旧 Glow 和 Web 模式不属于新版入口。当前 less 支持查找、横移、翻页；窗口变宽后的自动 Mermaid 重排、终端内直接转 App 尚未达到旧版交互。
- 自动布局只针对有向无环、无子图、单汇点且能复原比较的简单流程图。没有达到入口 2pt 或结构/样式不可等价时显示缺口。尚未在完整真实语料和 macOS 字体上验证。
- 目前节点追踪为图内选择菜单的有向关系；未实现通过 PDF 画布点选并高亮路径。矢量缓存仅内存限额，未增加磁盘持久缓存。搜索可定位块，不是跨全文多段选区。
- 1 秒整篇、150ms App 冷首屏、50ms 文档切换、120Hz 帧时、真实兼容率均需明示测量窗口；禁止把先显示正文或命中缓存当全部图完成。脚本只测独立 CLI 进程和内部读取/解析、终端输出阶段，不能代替 App 帧时，更不代表全机语料。
- 新版首发候选不替换原有 PenRead 安装或系统文件关联。
