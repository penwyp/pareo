# 系统菜单、快捷键与状态模型

**目标：** 用户即使不看 toolbar，也可以从系统菜单找到功能、完成操作。快捷键不是额外事件处理器，而是对应菜单的同一 command ID。下面是将要实施的默认表，不是现版本已具备的功能清单。系统/应用共享快捷键优先，使用键盘布局本地化和系统 key equivalents。

## 1. 菜单结构与默认键

| 菜单 | 动作 | 默认键 | 范围/备注 |
|---|---|---|---|
| Pareo | 关于 Pareo | — | 系统 About |
| Pareo | 设置… | ⌘, | General/Reading/Diagrams/Editing/Shortcuts/Storage |
| Pareo | 隐藏 / 隐藏其他 / 退出 | ⌘H / ⌥⌘H / ⌘Q | 系统行为 |
| 文件 | 新建窗口 | ⌘N | P0 新阅读窗口；P1 新建文档另设 ⌥⌘N |
| 文件 | 打开文档… | ⌘O | 原生 NSOpenPanel，多选 |
| 文件 | 打开文件夹… | ⇧⌘O | 选择根目录，不能触发整盘扫描 |
| 文件 | 快速打开… | ⌘K | 查询用户已授予的目录及近期文件，不接管系统 Spotlight |
| 文件 | 最近打开 | — | 原生近期 URL；含清除菜单项 |
| 文件 | 浏览历史… | ⇧⌘Y | 显示左侧历史，聚焦过滤 |
| 文件 | 在新标签页打开 | ⌘T | 新标签空态；对文件链接/历史右键打开 |
| 文件 | 重新打开上个关闭标签 | ⇧⌘T | 仅 session 关闭栈，不等于 Back |
| 文件 | 保存 | ⌘S | P1 dirty 可用；只读禁用 |
| 文件 | 另存为… | ⇧⌘S | P1；不覆盖未确认目标 |
| 文件 | 在 Finder 中显示 | — | 对当前 URL 或选中文件 |
| 文件 | 复制路径 | ⌥⌘C | 文档级；编辑字段优先系统编辑行为 |
| 文件 | 关闭窗口/标签 | ⌘W | 原生关闭，dirty 提示 |
| 编辑 | 撤销/重做 | ⌘Z / ⇧⌘Z | 原生 UndoManager，仅可编辑区 |
| 编辑 | 剪切/复制/粘贴/全选 | ⌘X/C/V/A | 原生 responder chain；只读可 C/A |
| 编辑 | 查找… / 下一项 / 上一项 | ⌘F / ⌘G / ⇧⌘G | 本文档范围，包含源文；不重复自定义全局 |
| 编辑 | 在文件夹中查找 | ⇧⌘F | 已打开目录范围，异步可取消 |
| 编辑 | 跳至行… | ⌘L | 源文/日志；如系统选中标准命令冲突则不绑定 |
| 编辑 | 开始编辑/结束编辑 | — | P1 需明确 action/提示；不因普通点击或输入进入 |
| 显示 | 显示/隐藏侧边栏 | ⌘J | 保持旧行为兼容；默认可更改 |
| 显示 | 目录 / 文件 / 历史 | — | 单个 Sidebar destination，标题同步 |
| 显示 | 阅读 / 源文 / 分栏 | ⌘1 / ⌘2 / ⌘3 | 作用于当前文档，不触发编辑 |
| 显示 | 查看原始 Markdown / 返回阅读预览 | ⌘R | 源文或分栏返回阅读，保留锚点。编辑时先走结束编辑流程，选字期间不切换 |
| 显示 | 放大 / 缩小 / 实际大小 | ⌘+（⌘= 同义）/ ⌘− / ⌘0 | 正文焦点；图焦点时为图形，菜单标签动态 |
| 显示 | 阅读/技术/全宽 | — | Aa 与 View 共用命令 |
| 显示 | 阅读主题… | — | 跟随系统或七款 IDE 主题，可设为默认 |
| 显示 | 阅读外观… | — | Aa 调整当前文档字体、字号和栏宽 |
| 显示 | 专注阅读 | ⇧⌘Enter | 保留系统菜单与退出入口 |
| 显示 | 全屏 | ⌃⌘F | 系统窗口全屏，不拦截 |
| 前往 | 后退 / 前进 | ⌘[ / ⌘] | 标题/文档主动跳转栈，不与 recent 混用 |
| 前往 | 重读当前文件 | ⇧⌘R | 只读可直接；dirty 时提示 |
| 前往 | 文首 / 文末 | ⌘↑ / ⌘↓ | 原生 text responder 优先；阅读区才代理 |
| 前往 | 上一屏/下一屏 | Page Up/Down, ⇧Space/Space | 阅读焦点适用；在编辑或搜索框中不截获 Space |
| 图形 | 固定/取消固定 | — | 非图形焦点禁用；右键与内联按钮一致 |
| 图形 | 放大查看 | ⌘Return | 仅所选图；Esc 返回 |
| 图形 | 适宽 / 100% | — | 图形专用；不重置正文 |
| 图形 | 源文/图形 | — | 仅当前图，不等同文档源文模式 |
| 图形 | 复制图源 | — | 与选择文本复制分开 label |
| 窗口 | 最小化、缩放、全部窗口、标签导航 | 系统默认 | 使用系统 Window 菜单 |
| 帮助 | 快捷键参考 | — | 打开设置 Shortcuts 或可搜索参考 |
| 帮助 | Markdown/Mermaid 诊断与文档 | — | 本地帮助优先，不自动访问网络 |

默认工具栏只保留侧栏、后退、前进、查找、主题（`reader.theme`）、Aa 六个动作，其他通过 View/File/Go/Diagram 菜单及快捷键，用户可自定义。Quick Open 与 OS Spotlight 范围不相同；⌘K 仅 App 内打开。阅读/源文/分栏不常驻选择条。所有自定义 shortcut 只能作用于当前 key window/focused session；窗口关闭后不遗留监听，CLI 模式不读取 UI 绑定。

## 2. 快捷键设置

设置窗口里的列表分为「文件」「阅读与导航」「查找」「图形」「编辑」，列为 动作 / 当前快捷键 / 恢复默认（只在修改时显示）。搜索动作名和当前键；点击记录按钮进入原生 focus 状态，输入实际组合键后立即检查冲突。

1. 接受带修饰键的组合和允许的功能键，字符键按系统输入源解析；不记录裸字母用于全 App。Esc 取消录制，不修改绑定。
2. 系统保留如 ⌘Q/W/H/M、⌘Tab、⌃⌘F、VoiceOver 等不能被覆盖；标准文本编辑、搜索场景不得被图形命令抢用。用户更改应记录稳定 action ID，而不是本地化菜单标题。
3. 同时可用的动作冲突时不静默覆盖。显示冲突项、原快捷键，提供「取消」「替换该绑定」（若允许）两项；仅在两个范围确定不重叠时允许复用。系统保留冲突不能替换。
4. 单项回默认、分类恢复、全部恢复；全恢复前明示只改快捷键，不触碰主题历史。设置更改后，菜单、help、命令状态立即一致；持久化本地，版本迁移忽略未知 action ID，保留已知有效绑定。
5. UI 显示 modifier 顺序为 macOS 约定，同一 command 所有入口共享 registry；测试菜单 keyEquivalent 和实按响应，包括系统中英文输入法、键盘焦点、辅助功能。

## 3. 会话状态

```mermaid
stateDiagram-v2
    [*] --> Welcome
    Welcome --> Loading: open(URL)
    Loading --> Reading: success(revision)
    Loading --> Welcome: failed/no prior doc
    Reading --> Loading: open another
    Loading --> Reading: failed/restore old
    Reading --> SourceReadonly: View Source
    SourceReadonly --> Reading: View Reading
    SourceReadonly --> SplitReadonly: View Split
    SplitReadonly --> Reading: View Reading
    SourceReadonly --> Editing: Explicit Edit (P1)
    SplitReadonly --> Editing: Explicit Edit (P1)
    Editing --> Editing: undo/redo/type/save
    Editing --> Conflict: disk changed while dirty
    Conflict --> Editing: Save Copy/keep draft
    Conflict --> SourceReadonly: discard+reload confirmed
    Editing --> Reading: end edit with save/discard
```

- App session：窗口、标签、最近文件、用户偏好、快捷键。 
- Document session：稳定 URL 身份、revision、document model、mode、dirty/encoding/EOL、anchor、source selection、preview selection、navBack/navForward、search state、pin ID。所有视图引用同一个 session。
- View-local：某次 hover/focus/popover 和图单独 zoom/pan/layout；不写进全局 UserDefaults。切换外观是全局默认与文档覆盖两种明确操作，不因为调一篇而重排所有窗口。
- 每次异步 open、reload、search、diagram render、编辑预览有 revision/request token；提交必须匹配当前会话。先取锚点，再围绕新内容恢复，不拿旧 NSIndexPath 导航。
- 区分四个列表：打开窗口/标签、文件夹树、最近打开（local MRU）、前后导航栈。不能把 MRU 当书签历史，不将每次 scroll 记录成一项，不允许打开失联项目后清空原文。
- 关闭或更新文档时取消不必要 background task；两个窗口可独立呈现同一文件的只读版本，P1 编辑应复用同一 canonical document（NSDocumentController/统一会话）避免两份无协调 dirty buffer。

## 4. 权限与持久化

文件长期归用户，不转移到私库。使用 URL/适用时 security-scoped bookmark，绝不通过打开文件夹扩大权限到文件系统以外；历史仅记录身份、路径、锚点、阅读时间等元数据，不记录全文。默认无网络；外链由用户主动触发。清除历史不删文件、不清除缓存；清除缓存不删源文。命令行 stdin 临时文档不自动进入近期列表。原文写入只在 P1 编辑主动保存且检查权限及磁盘版本后进行，错误可恢复，不掩盖失败。
