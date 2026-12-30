# 设计系统 · Quiet Technical Reader

**v1.1.0：以 Apple Preview、Books 与 Spotlight 行为收敛；旧 v1.0 视觉稿仅供历史回看。**

## 1. 为什么现在显得不够原生

基线是 `637acc450c81`，详见 [当前 SwiftUI App](../../Sources/PareoApp/PareoApp.swift)。静态审查不是最新 App 实机试用。

| 当前实现 | 问题 | 下一版决策 |
|---|---|---|
| HStack + 条件插入 Outline；无文档时 ContentUnavailableView 与按钮分离 | 启动空态缺少继续工作的入口；目录只能服务当前文档 | 一个 Native Sidebar 可切换目录/文件/历史；冷启动直接打开，无历史展示极简空态，有历史恢复上次阅读 |
| 4 个右方按钮（搜索、刷新、打开、设置）及左侧后退 | 所有功能权重相近；没有前进、模式、阅读外观或最近文件管理 | 领先侧栏与后退/前进、中间系统标题、尾端查找与 Aa；读/源/分栏、刷新、打开、设置全部归入系统菜单 |
| 全局 @AppStorage 的 paper/font/width；preferredColorScheme 绑定 Paper | 通读暖纸/夜读可能意外影响标题栏和侧栏，所有窗口同时缩放 | 应用外观由系统控制；Paper 仅渲染画布，默认值与当前文档覆盖分离 |
| LazyVStack 间距 18pt，全部块用一组 spacing | 标题、段落、表格没有阅读节奏；代码和图形工具各自抢视觉 | 一套块间距/内边距/字级 token，水平同边界 |
| 每个 DiagramCard 常驻多枚控制和文字 Picker | 一屏数张图会变成多工具栏，图本身缩得太小 | 内联仅图与低权重图注；选中/悬停时浮出局部工具（不重排）；点击独立图形窗口，明确固定时才打开 Inspector |
| 打开失败保留旧文档，但错误条在底部；搜索 bar 条件出现 | 错误和忙状态会挤占阅读区域；无统一工具行 | 叠加式非阻塞状态提示与固定导航几何；切换文档时：正文永远先读 |
| 无独立工作区编辑或偏好快捷键记录 | 原只读目标没有发生写入的安全路径 | P1 的原生编辑器与显式编辑状态，不改变只读默认值 |

## 2. 原生窗口骨架

默认 1280×840pt，最小 560×420pt（保持原有可用性）。MacBook 14/16-inch 默认缩放和外接屏幕均要测；逻辑点而非物理像素。系统窗口 titlebar、交通灯、代理文件图标、窗口移动、双击标题、缩放与全屏均不仿制。macOS 14/15 用系统现有材质，26+ 允许系统提供的新材质；不得手画 Liquid Glass 或固定 OS 颜色。标题始终为文件名，副标题可显示父目录，路径菜单显示原始位置。双击标题可用系统语义。

| 区域 | 目标 |
|---|---|
| 标题/工具栏 | 系统 unified toolbar；不规定原生系统标题栏的实际高度；设计母版约 52pt。Leading：侧栏、后退/前进；Trailing：查找、Aa。默认五项（侧栏、后退、前进、查找、Aa）；其他通过菜单，用户可另行自定义 toolbar。窄窗由系统 overflow 收起低频动作。 |
| Sidebar | 236pt 默认，180–320pt 可拖动，关闭后 0；系统 sidebar background、源列表 selection。顶部仅当前导航来源标题和下拉选择（目录、文件、历史），不重复出现同一节点的两份列表。行高约 28–32，层级缩进 16pt，稳定行高。 |
| Reader Canvas | 所有外部块共享内容栏左右边界。阅读 820、技术 1000、全宽（实际 viewport 减去 margin）；阅读默认，段落不另起一套缩进。大图、大表、长代码在块内滚动。边距 32pt，窄窗最小 20pt；上下 36/64pt。 |
| Inspector | 默认隐藏；显式固定图形、查看信息才打开。320–480pt 可拖动；只在可保证正文可读时并排显示；宽度不足临时上下对照或独立图形窗口，恢复原锚点。 |
| Status | 不常驻全窗口第二工具栏。非阻塞状态出现在 toolbar/inline，底部可选状态栏 26pt：只读/修改状态、位置、编码/行列（源文）、操作反馈。默认阅读不显示状态栏及装饰性进度百分比；编辑时显示当前行列/编码/保存状态，访问性状态不依赖隐式 hover。 |

适应策略以**可用内容宽度**计算，不以设备型号判定。单栏 560pt 起仍可阅读；小于 840pt 自动采用不挤压正文的侧栏（隐藏/临时展示），不是强制记住用户关闭状态。自动顶层布局变化只发生于窗口 resize 或明确展示侧栏/Inspector/分栏时。图形固定时正文最小 440pt、画布最小 320pt；装不下使用上下对照。用户手动选择宽栏或关闭 sidebar 时不从图的点击推导全窗口重排。

## 3. 视觉 token

所有外壳颜色必须用系统动态语义：`NSColor.windowBackgroundColor`、`controlBackgroundColor`、`labelColor`、`secondaryLabelColor`、`separatorColor`、`controlAccentColor`、选中状态系统提供。App 自定义色限阅读纸、语法语义、图形配色。下表为 **sRGB 参考值**，固定主题仅在文档画布中使用，system 主题使用系统动态颜色。非活动窗口 selection 由系统处理，不自行写死蓝底白字。

| Token | 素白 | 暖纸 | 夜读 |
|---|---|---|---|
| paper | #FCFCFD | #F5F0E5 | #15171B |
| ink / 正文 | #202124 | #2C2922 | #E7E9ED |
| muted / 次级内容 | #62666D | #686050 | #A5ABB6 |
| rule / 分隔 | #DADCE1 | #D8CFBD | #353A43 |
| surface / 代码与轻填色 | #F1F3F5 | #EBE3D3 | #22262E |
| link / 可操作内容 | #145BBB | #235B92 | #8AB9FF |
| quote / 引用 | #637FAD | #8D7854 | #9BAEC9 |
| search / 普通 | #FFE6A1 | #F4DB9A | #564C25 |
| search / 当前 | #F5BD55 + 边界 | #E7A84E + 边界 | #855D25 + 高亮边界 |

- 状态：成功、失败、未知、兼容都必须有文字和符号，不能只靠颜色；错误只标局部内容，不染红整窗。正文/背景与次级文字/背景对比至少 4.5:1；大字/非文本可识别控件至少 3:1；分隔线装饰不当作焦点边框。系统 Increase Contrast、Reduce Transparency、Differentiate Without Color、Reduce Motion 服从系统。
- 图形配色：保留跟随页面、青瓷、墨色、蓝图、原色。只改渲染图，不改变语义/边型/箭头。固定品牌色不是选中状态。禁止以透明图叠加在动态背景导致低对比；用户指定图颜色未达可读性时提供作者/增强对比选择，不暗改源文。
- **空间节奏** 4、8、12、16、24、32、48pt；文件行与 toolbar action 对齐像素；角半径只用于内容块 6–8pt、稿中视觉组件不得遍地圆角卡片。代码、表格边线 1pt（Retina 对齐）；shadow 仅浮层与原生窗口，无拟物大投影。toolbar icon 以 SF Symbols 系统 weight 和 scale 为准。
- **文字**：macOS UI 使用 `.system` / `NSFont.systemFont`，常规 13pt，侧栏标题 11–12pt semibold，二级 11–12pt，工具符号约 16pt；非装饰文本不小于 11pt。阅读字体默认 SF Pro（中文系统 fallback PingFang SC 等），正文 16pt，行高约 25pt（1.55×）；可选书籍衬线（系统 serif/中文明朝）与可读纯文本 mono（SF Mono）。不打包/拷贝 Apple 字体到仓库。不从 HTML CSS 直接移植字号或图标。
- Typography（默认 100%）：H1 30pt semibold/38pt line，H2 23/32，H3 19/27，H4 17/24，H5/H6 16/24 medium；标题上边距 24–32pt、下 8–12pt，段后 12pt，列表项间 4pt，代码 14/21pt，表格 13–15/22pt。行内 code 用 mono 与轻填色；Markdown 链接悬停下划线、键盘焦点清楚；正文中禁止 ANSI 控制字符污染。
- 视觉对齐：标题、段落、引用外缘、图片容器、代码围栏、表格、Mermaid 外壳都使用同一 `ReaderColumn` x/w。引用的竖线只随实际文本高度；小图天然尺寸居中、不放大。源码/日志的逐行选择不改变阅读窗外壳。

## 4. 组件标准

| 组件 | 原生实现建议 | 验收细节 |
|---|---|---|
| 标题栏与工具 | NSWindow + NSToolbar 或 SwiftUI WindowGroup/.toolbar；FocusedValues/Commands | 标题代理、原生窗口菜单、Tooltips、hover/pressed/disabled 正确；系统 overflow 不丢命令 |
| Sidebar/树 | NSSplitViewController + NSOutlineView/NSTableView 或 NavigationSplitView + List/OutlineGroup | 键盘上下、左右折叠、选中/焦点独立、单击直接打开当前文件，折叠节点不修改文档 |
| 搜索 | NSSearchField 或可聚焦 SwiftUI 搜索框 | \(current / total\)、⌘G/⇧⌘G、Esc、零结果、双向环绕；仅当前 revision 可跳转 |
| 阅读外观 | 原生 NSPopover / .popover；分组选项、slider/stepper | 三主题 swatch + 跟随系统；字号数值、栏宽（阅读/技术/全宽）、恢复默认。预览与确认无额外全窗刷新 |
| 设置 | SwiftUI Settings scene + 原生分类工具栏/TabView | General、Reading、Diagrams、Editing、Shortcuts、Storage；不同 pane 不堆在一张无界长表 |
| 文档选择 | NSOpenPanel（多选，文件或另设打开文件夹） | 系统 Finder 路径、可拖放、最近位置；文件打不开不抹旧文档 |
| 编辑 | NSDocument 或只在显式编辑时启用 NSTextView/TextKit 2；原生 UndoManager、markedText | 只读时不产生写操作；IME、选择、粘贴、撤销不触发整篇重载 |
| Preview | 复用 PareoCore 文档块，LazyVStack/后续经测量迁移虚拟化 AppKit/TextKit | 同一 parser/theme，原生可选择正文、上下文菜单、可点击链接；不要嵌入 WebView |
| 复杂图 | 现有 PDFKit / CoreGraphics renderer，统一图形工具条；Inspector/独立文档辅助窗口 | 平移、pinch、适宽/实际尺寸、节点追踪、源文、复制、诊断；图形语义不丢 |
| Toast / Notice | 行内 Notice、popover 或不改变 layout 的 overlay | 文件重读/权限错误保留旧文档；动作后短确认不影响阅读，重要错误保持可读、可重试 |

所有 icon-only 控件必须有 `accessibilityLabel` 与 help（包含当前绑定键）；菜单项保存对应状态，文本不能依赖 tooltip 才能理解；每项支持 active/inactive, normal, hover, pressed, disabled, keyboard-focus, error/loading。

## 5. 关键页面的用户路径

### 01 欢迎/空态/打开

文件路径已经提供时立即打开，绝不闪欢迎页。普通启动默认直接恢复上次只读会话；若没有可恢复文档，或用户关闭了恢复行为，显示极简空窗。无历史时只有「打开文档…」和次级「打开文件夹…」/拖入提示；有历史时展示一个居中的继续阅读项和至多 3 条最近文件，不另建左栏 dashboard。按 Return 打开当前选项；相同文档复用窗口/标签，历史不重复。取消系统文件选择不出现错误。

打开路径、Finder 双击、CLI `pareo --app ~/file.md`、相对文件链接、最近文件与文件夹树均走同一协调器。路径传入时不先闪 Welcome；给文字/小型进度，旧文档仍可读。加载成功才原子提交 title、URL、revision、正文与目录。文件不存在/权限拒绝/二进制：可复查的错误与选其他文件，旧文档不消失。拖文件到非关键窗按用户选择打开而非替换未保存编辑；多文件使用原生窗口标签（不自造网页 tab）。

### 02 文件管理和历史

只提供已打开的工作目录及用户明确添加的位置，不扫描全盘，不建立副本库。根目录可收起、名称/修改时间排序、快速过滤文件名；懒加载子树，排除默认隐藏目录与不支持的类型。双击目录展开；点击文档打开；右键「在 Finder 中显示」「复制路径」「在新标签页打开」「从最近列表移除」。P0 文件管理只涉及视图和入口，不删除原始文档，不把移除历史写作删除文件。目录模式从历史/文件或当前文件的章节切换，保持各模式独立选择和滚动。新增长期高频入口 Quick Open（⌘K）：浮动的 NSPopover/NSPanel，匹配已打开目录与最近项目，输入即筛，↑↓、Return、⌘Return 新标签、Esc；无全盘扫描、无外部网络，空查询只返回最近/当前文件。

最近列表持久化最大 100 项（可配置/清除），时间分组「今天」「昨天」「更早」，显示文件名、缩短父路径、相对打开时间；同名按路径消歧，文件失联标识而非静默移除；支持清除单项/全部以及关掉记录；最近列表与 File > Open Recent 共用 URL/身份去重，原生系统支持的项目用 NSDocumentController。历史不存文档正文。打开历史恢复锚点，若内容变更以旧锚点→同标题/相邻内容→行号→文首兜底，向用户简短提示。应用外部删除不触发自动删除历史。

### 03 阅读、源文与显式编辑

默认阅读；文本可选、链接可交互。阅读/源文/分栏仅在 View 菜单（⌘1/2/3）中出现，不常驻模式选择条。进入源文或编辑才显示上下文控制。模式切换使用同一文档 session 与可逆锚点（稳定 blockID + source range + offset），保留正文/源文两种视图的选区和滚动。预览不是 HTML 导出；表格、代码、图片、数学/不支持语法均按共享 parser 的能力呈现，对不支持的内容保留原文与明确说明。

P1轻编辑：源文初始展示「只读」标签；明确「开始编辑」才开放 NSTextView 写入，提供文件权限检查/Save As。编辑时源文→右侧原生预览默认双向按源行/块匹配同步，而非滚动百分比；当某块高度尚未知时保留最近锚点、不来回抖动。同步可关，用户主动独立滚动后不抢夺控制。编辑默认显式 ⌘S，未保存的副本不能被 watcher 或 CLI 后续打开覆盖；切文档/关闭/退出，使用系统保存/放弃/取消。保留原 BOM、编码、换行及权限；不支持无损写回时要求另存，不自动转换。磁盘更改且本地 dirty：暂停自动重载，提供「重新读取（确认放弃）」「另存副本/继续编辑」；不自动覆盖、合并或强开冲突 UI。IME markedText 不提交预览，编辑结束在 revision-bound 后台 debounce 120–200ms；大文件逐段/明确延迟而非粘贴卡死。纯文本源码使用同一编辑入口，不把普通文件强制 Markdown 化。

### 04 阅读外观、缩放与视觉稳定

`Aa` popover 仅三项主操作：纸色 / 字号 / 栏宽；图形设置在图形的上下文与 Settings。正文缩放范围 12–30pt（默认16）；每次 ±1pt，`⌘0` 恢复16，不改主题、图形比例或窗口大小。图形模式中独立比例 25–400%，默认自适应合理范围；可显式缩小，自动适宽不可把标签变成无法读的小字。以视口中心/选中节点为变换中心，保住位置。源文字号独立或按设置同步，正文重排锚定当前行。系统窗口 zoom（绿色交通灯）与两者都独立。

### 05 图形阅读

内联图没有常驻头栏、边框卡片和控制条，仅画布与低权重图注。悬停/键盘聚焦/选中时浮动揭示「固定」「独立查看」「复制」「⋯」，控件位于原图边界之内且不改变任何布局；单击选中、双击或 ⌘Return 打开独立原生图形窗口，Esc/关闭回到原图。通过菜单/AX 可以无鼠标完成。固定是另一个明确动作：才打开可调 Inspector；窄窗转上下对照，图和正文都保留自己的锚点。失败仅在原块内显示诊断、查看源和复制；后续段落仍可读。图形窗口和 Inspector 集中提供 Fit/100%/缩放、作者布局、源文、复制、取消固定。复杂图默认不缩到标签<14pt 的不可读程度，优先原生平移/缩放/独立查看。节点点选按真实几何，无法可靠映射则显示节点选择列表，不猜；上下游只按可证明关系标高亮。图在独立窗口或系统全屏时 Esc/关闭返回原文原位置且继续可读。缓存键必须反映实际皮肤/布局/宽度，不因切换 Sidebar 增加无界重算。

### 06 查找、位置、外部更新、专注

⌘F 是当前文档查找，⌘⇧F 才在打开的文件夹中查找；两者明显标范围，历史搜索不同。正文查找在右上弹出非模态搜索条（覆盖而非推开文档，保留内容锚）、返回次数、下一个/上一个；点击关闭不回文首，Esc 只关闭最内层。章节目录当前标题与焦点/选中同步，但滚动时不不断抢焦点。返回/前进记录用户发起的导航（全文链接、标题跳转和文档切换），普通滚动与查找输入不塞历史。外部原子替换原文件、仅改图、打开失败、快速切换都用 revision guard；旧结果不能覆盖新文档；错误反馈不挤动页面。专注模式只隐藏辅助栏与工具，View 菜单、Esc/系统全屏退出可恢复；不自动暗化正文或改变字重。

### 07 Settings / 工作习惯

General：启动行为（直接打开/显示最近/恢复上一会话；默认恢复上一会话）、默认只读、文件夹过滤、窗口标签/新窗。Reading：默认纸色、字体、字号、行高、阅读/技术/全宽、代码换行、链接行为；显示样本文本。Diagrams：默认布局与主题、适宽策略、缓存占用、清除。Editing（P1）：自动预览、同步滚动、缩进/软换行、显式保存。Shortcuts：按动作分组和搜索、录制、冲突提示、恢复选中/全部默认。Storage/Privacy：最近历史、缓存限制、清除历史/缓存彼此独立；不上传。系统快捷键不能被任意覆盖，用户配置既保留原 app 缩放默认也支持独立文档覆盖。

## 6. 技术路线与变更边界

- 保留 PareoCore/CLI/原生 MermaidKit 的实现和回归约束，UI 拆为 `WindowShell`/`ReaderSession`/`LibraryNavigator`/`ReaderColumn`/`DiagramInspector`/`AppearanceSettings`/`CommandRegistry`。名称为建议，不要求机械创建类。由 session 管理 revision、bookmark、selection、history；视图只订阅需要的信息。
- 选用 SwiftUI 原生 shell/Settings + AppKit 原生控件、NSDocument/Controller、NSOutlineView、NSTextView/TextKit 2、PDFKit；优先系统现有 API。macOS 14 为最低线，26+ 外观变化用 availability，不强迫旧系统模拟。
- 不开发外置 Electron/WebView/HTML UI。SVG 图仅是设计输出。保留 CLI 的无界面特性。不重构 parser 或替换图形引擎来修 margin。
- 分三批实现：A（窗口、Welcome、导航、历史、命令和外观）；B（统一排版/无跳/复杂图）；C（源文、显式编辑、分栏、原生保存与快捷键配置）。UI 真实测验不通过不能靠提升测试计数宣布完成。[验收标准](acceptance.md)。
