# 参考研究：不是照搬，而是选择适合 Pareo 的行为

核对日期：2026-12-30。来源为 Apple HIG/API 原文、产品官方帮助及开源项目源代码/发布记录。不是安装并实机对比竞品；不声称跑过性能对照。Apple 控件为规范优先级最高的参考；他人的写作/云同步能力不应直接扩张 Pareo 范围。

| 参考 | 吸收 | 不照搬 |
|---|---|---|
| [Apple macOS HIG](https://developer.apple.com/design/human-interface-guidelines/designing-for-macos) · [Toolbars](https://developer.apple.com/design/human-interface-guidelines/toolbars) · [Sidebars](https://developer.apple.com/design/human-interface-guidelines/sidebars) | 系统窗口、可调尺寸、menu bar 和 toolbar 互补；左侧导航和尾端常用命令，颜色及图标从系统继承 | 不仿造系统窗口和 Liquid Glass；不把全部功能放在工具条 |
| [Apple Settings](https://developer.apple.com/design/human-interface-guidelines/settings) · [Menu Bar](https://developer.apple.com/design/human-interface-guidelines/the-menu-bar) · [File management](https://developer.apple.com/design/human-interface-guidelines/file-management) | Settings 独立窗口、⌘,、系统 OpenPanel、原生文件菜单、历史 | 不用网页设置、导入库和自制文件浏览器替代系统 |
| [Apple Typography](https://developer.apple.com/design/human-interface-guidelines/typography) · [Color](https://developer.apple.com/design/human-interface-guidelines/color) · [Accessibility](https://developer.apple.com/design/human-interface-guidelines/accessibility) · [Focus and selection](https://developer.apple.com/design/human-interface-guidelines/focus-and-selection) · [Keyboards](https://developer.apple.com/design/human-interface-guidelines/keyboards) | 字重层级、系统动态色、焦点与选中区分、键盘布局、可访问性 | 不固定系统色或只靠图标/颜色表达状态 |
| Apple Preview/Finder 的系统范式（[NSDocumentController](https://developer.apple.com/documentation/appkit/nsdocumentcontroller) · [recentDocumentURLs](https://developer.apple.com/documentation/appkit/nsdocumentcontroller/recentdocumenturls) · [noteNewRecentDocumentURL](https://developer.apple.com/documentation/appkit/nsdocumentcontroller/notenewrecentdocumenturl(_:))) | 浏览原始文件、真实窗口标题与路径、近期项目、用户明确保存；系统惯例而不是竞争产品性能宣称 | 不默认接管所有文件关联，Pareo 不变成 Finder 替代品 |
| [Marked 2 Interface](https://marked2app.com/help/Interface_Features.html) · [Previewing](https://marked2app.com/help/Previewing.html) · [Keyboard](https://marked2app.com/help/Keyboard_Shortcuts.html) · [Preview preferences](https://marked2app.com/help/Preferences_Preview.html) | 最接近 Pareo：阅读器独立于作者编辑器，支持 TOC/跳转、主题/缩放、外部改动后同步位置、命令参考 | 不移植它的常驻 gear/底部控制或默认开启小地图；图形是 Pareo 特有重点 |
| [Typora File management](https://support.typora.io/File-Management/) · [Writing modes](https://docs.typora.io/guide/writing-modes) · [Themes](https://docs.typora.io/guide/themes) | 原始工作目录、文件树与目录、源文/只读/专注、主题预览，清楚区分模式 | 不默认 WYSIWYG 编辑；不引入 CSS 主题引擎、云服务、AI 功能 |
| [iA Writer Settings](https://ia.net/writer/support/basics/settings?platform=mac) · [Quick tour](https://ia.net/writer/how-to/quick-tour) · [Preview](https://ia.net/writer/support/preview/modify-preview) | 安静文字排版、隐藏辅助区域；独立预览/源文，Settings 使用分组与样本 | 不是以写作/出版为主，保持技术图表外缘对齐和宽度；不做人工仿网页模板 |
| [MacDown](https://github.com/MacDownApp/macdown) · [原始文档 controller](https://github.com/MacDownApp/macdown/blob/master/MacDown/Code/Document/MPDocument.m) · [MacDown 3000](https://github.com/schuyler/macdown3000/blob/main/CHANGELOG.md) | 原生 document 模型、分栏原稿与预览、以标题/位置作同步参考；最新维护分支重视大文档同步、原生标签和文件夹工作区 | 历史实现使用 HTML WebView 预览，不照搬渲染层；百分比同步无法表达动态图表高度 |
| [MacDown SE](https://github.com/eldris-io/macdown-se) | AppKit/原生窗口、Apple Silicon 维护与双栏可作为实现对照 | 文档自述使用 HTML 预览，不借此违背 Pareo 原生渲染路线 |
| [Inlyne](https://github.com/Inlyne-Project/inlyne) | 无浏览器的 Markdown 渲染思路，减少预览器自身开销 | 不改成 Rust/wgpu UI，不重新做多平台抽象 |

## Apple 实现 API

- [NavigationSplitView](https://developer.apple.com/documentation/swiftui/navigationsplitview)、[Inspectors WWDC23](https://developer.apple.com/videos/play/wwdc2023/10161/)：原生分栏及 Inspector；macOS 下保留用户拖动宽度。
- [NSDocumentController](https://developer.apple.com/documentation/appkit/nsdocumentcontroller)、[NSDocument autosavesInPlace](https://developer.apple.com/documentation/appkit/nsdocument/autosavesinplace)：原生文件文档与保存/关闭语义；是否 autosave 由产品显式设定，不默认覆盖外部编辑。
- [Apple Adding a search interface](https://developer.apple.com/documentation/swiftui/adding-a-search-interface-to-your-app)、[Focus and selection](https://developer.apple.com/design/human-interface-guidelines/focus-and-selection/)：直接利用原生查找、焦点与键盘响应。
- [TextKit](https://developer.apple.com/documentation/uikit/textkit)、[NSTextView](https://developer.apple.com/documentation/appkit/nstextview)、[PDFKit](https://developer.apple.com/documentation/pdfkit)：编辑、排版与原生绘制候选；不使用 UIKit 实现 Mac 窗口。

判断方法：每个借鉴点对应本规范场景和验收项。参考素材只能作为有来源的设计行为，**不引用竞品的品牌图标、截图素材或 CSS/源码来拼 UI**。选型不等于当前运行版本有该能力。

## v1.1 新增系统应用参照（2026-12-30）

- [Apple Books：调整图书外观](https://support.apple.com/en-ca/guide/books/ibks8923126d/mac) 支持页面主题、字体大小与全屏，借鉴独立的阅读外观，不让文档主题改全窗状态。
- [Apple Preview 入门](https://support.apple.com/guide/preview/get-started-prvw846b61d3/mac) 与 [PDF/图像阅读](https://support.apple.com/en-mide/guide/preview/prvw11470/mac) 的系统打开、侧栏和选区放大，启发文档默认单画布与独立图形查看。
- [Spotlight](https://support.apple.com/en-gb/guide/mac-help/mchlp1008/mac) 和 [键盘操作](https://support.apple.com/en-euro/guide/mac-help/mh26783/mac) 启发快速选择；Pareo 的 Quick Open 是本 App scope 的本地文件名匹配，而不是全盘索引、全局快捷键或 Spotlight 替代品。
- [Apple Popovers](https://developer.apple.com/design/human-interface-guidelines/popovers) 与 [Panels](https://developer.apple.com/design/human-interface-guidelines/panels) 用于短时集合与长时补充窗口。Aa 临时关闭，固定图形明确建立；通常不开重叠 modal，窗口由系统管理。
