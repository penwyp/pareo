#if os(macOS)
import SwiftUI

enum SettingsPane: String, CaseIterable {
    case general = "通用", reading = "阅读", diagrams = "图形", editing = "编辑", shortcuts = "快捷键", storage = "存储"

    var title: String {
        switch self {
        case .shortcuts: "键盘快捷键"
        case .storage: "存储与隐私"
        default: rawValue
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .reading: "book"
        case .diagrams: "rectangle.split.2x1"
        case .editing: "square.and.pencil"
        case .shortcuts: "keyboard"
        case .storage: "folder"
        }
    }
}

struct ReaderSettings: View {
    @Environment(\.colorScheme) private var scheme
    @ObservedObject private var coordinator: SessionCoordinator
    @ObservedObject private var preferences: PreferencesStore

    @StateObject private var recorder: ShortcutRecorder

    init(coordinator: SessionCoordinator = SessionCoordinator(), recorder: ShortcutRecorder? = nil) {
        self.coordinator = coordinator
        self.preferences = coordinator.preferences
        _recorder = StateObject(wrappedValue: recorder ?? ShortcutRecorder(registry: coordinator.commands))
    }

    var body: some View {
        VStack(spacing: 0) {
            panePicker
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text(coordinator.settingsPane.title).font(.system(size: 23, weight: .semibold))
                        .accessibilityAddTraits(.isHeader)
                    switch coordinator.settingsPane {
                    case .general: general
                    case .reading: reading
                    case .diagrams: diagrams
                    case .editing: editing
                    case .shortcuts: ShortcutSettings(registry: coordinator.commands, recorder: recorder)
                    case .storage:
                        StorageSettings(cache: coordinator.cache, recents: coordinator.recents,
                                        remoteResources: preferences.remoteResources)
                    }
                }
                .frame(width: 660, alignment: .leading).padding(.vertical, 24)
                .frame(maxWidth: .infinity)
            }
            .id(coordinator.settingsPane)
        }
        .frame(width: 716, height: 680)
        .background(Color(nsColor: .windowBackgroundColor))
        .navigationTitle("Pareo 设置")
        .onChange(of: coordinator.settingsPane) { _, pane in
            if pane != .shortcuts { recorder.cancel() }
        }
    }

    private var panePicker: some View {
        HStack(spacing: 12) {
            ForEach(SettingsPane.allCases, id: \.self) { pane in
                let selected = pane == coordinator.settingsPane
                Button {
                    coordinator.settingsPane = pane
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: pane.symbol)
                            .font(.system(size: 17, weight: .medium)).frame(height: 20)
                            .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                        Text(pane.rawValue).font(.system(size: 11, weight: .medium))
                    }
                    .frame(width: 70, height: 46)
                    .background(selected ? Color.accentColor.opacity(0.14) : .clear,
                                in: RoundedRectangle(cornerRadius: 6))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(pane.rawValue)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("settings.tab.\(pane.rawValue)")
            }
        }
        .frame(maxWidth: .infinity).padding(.vertical, 6)
        .background(Color(nsColor: .windowBackgroundColor))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("设置分类")
    }

    @ViewBuilder private var general: some View {
        settingsGroup("启动与窗口") {
            settingsRow("启动行为", "仅影响未指定文件的冷启动") {
                choice("启动行为", $preferences.startupBehavior, [
                    (.restoreLast, "恢复上一会话"), (.showRecent, "显示最近打开"), (.emptyOpen, "打开空白窗口")
                ])
            }
            Divider()
            settingsRow("打开同一文件", "已有窗口或标签显示该文档时") {
                choice("打开同一文件", $preferences.sameFileBehavior, [(.reuse, "复用"), (.newTab, "新建标签页")])
            }
            Divider()
            settingsRow("多文件打开", "使用系统窗口或原生标签页") {
                choice("多文件打开", $preferences.multipleFileBehavior, [(.tabs, "标签页"), (.windows, "独立窗口")])
            }
        }
        settingsGroup("导航") {
            settingsRow("默认侧栏", "新建窗口或标签时的侧栏状态") {
                choice("默认侧栏", $preferences.defaultSidebar, [
                    (.hidden, "隐藏"), (.outline, "目录"), (.files, "文件"), (.history, "历史")
                ])
            }
            Divider()
            settingsRow("最近文件", "按文件去重，保留最近打开的记录") {
                choice("最近文件", $preferences.recentLimit, PreferencesStore.recentLimits.map { ($0, "\($0) 项") })
            }
        }
    }

    @ViewBuilder private var reading: some View {
        settingsGroup("排版") {
            settingsRow("默认页面主题", "用于阅读预览与源文") {
                choice("默认页面主题", $preferences.defaultPaper, Paper.allCases.map { ($0, $0.rawValue) })
            }
            Divider()
            settingsRow("正文字体", "中文使用系统后备字体") {
                choice("正文字体", $preferences.defaultFontFamily, [
                    (.sans, "系统 Sans"), (.serif, "衬线 Serif"), (.mono, "等宽 Mono")
                ])
            }
            Divider()
            settingsRow("字号 / 行高", "以 16 pt / 25 pt 为基准") {
                HStack(spacing: 18) {
                    Stepper(value: $preferences.defaultFontSize, in: PreferencesStore.fontSizes, step: 1) {
                        Text("\(Int(preferences.defaultFontSize)) pt")
                    }.accessibilityLabel("字号")
                    Stepper(value: $preferences.lineHeight, in: PreferencesStore.lineHeights, step: 0.05) {
                        Text(preferences.lineHeight, format: .number.precision(.fractionLength(2)))
                    }.accessibilityLabel("行高")
                }.monospacedDigit().fixedSize()
            }
            Divider()
            settingsRow("默认栏宽", "阅读 820 / 技术 1000 / 全宽") {
                choice("默认栏宽", $preferences.defaultColumnWidth, ReadingColumnWidth.allCases.map { ($0, $0.title) })
            }
            Divider()
            settingsRow("代码软换行", "关闭后可在代码块内横向滚动") {
                Toggle("代码软换行", isOn: $preferences.codeWrap).labelsHidden()
            }
            Divider()
            settingsRow("外链行为", "点击网页链接时") {
                choice("外链行为", $preferences.linkBehavior, [(.system, "使用默认浏览器"), (.confirm, "打开前询问")])
            }
        }
        VStack(alignment: .leading, spacing: 10) {
            Text("实时样本").font(.headline)
            readingSample
        }
    }

    private var readingSample: some View {
        let paper = preferences.defaultPaper.resolved(for: scheme)
        let design = preferences.defaultFontFamily.design
        let size = preferences.defaultFontSize
        let shape = RoundedRectangle(cornerRadius: 7)
        return VStack(alignment: .leading, spacing: 6) {
            Text("文档导航")
                .font(.system(size: min(34, size * 23 / 16), weight: .semibold, design: design))
            Text("打开\(Text("阅读指南").foregroundColor(paper.link))，了解如何跳转到指定章节。")
                .font(.system(size: size, design: design))
                .frame(minHeight: size * preferences.lineHeight)
            Text(paper.highlightedCode("let page = open(\"guide.md\")", language: "swift"))
                .font(.system(size: max(11, size - 2), design: .monospaced))
                .padding(.horizontal, 12).padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(paper.surface, in: RoundedRectangle(cornerRadius: 5))
        }
        .foregroundStyle(paper.ink)
        .padding(.horizontal, 18).padding(.vertical, 14)
        .background(paper.background, in: shape)
        .overlay { shape.strokeBorder(paper.rule) }
        .accessibilityIdentifier("settings.preview")
    }

    @ViewBuilder private var diagrams: some View {
        settingsGroup("显示") {
            settingsRow("默认配色", "不修改 Mermaid 源码") {
                choice("默认配色", $preferences.diagramPalette, DiagramPalette.allCases.map { ($0, $0.title) })
            }
            Divider()
            settingsRow("默认布局", "仅在能保持语义一致时调整") {
                choice("默认布局", $preferences.diagramLayout, [(.auto, "自动阅读"), (.author, "作者方向")])
            }
            Divider()
            settingsRow("自动适宽", "默认显示完整图宽。保护标签时可横向平移") {
                choice("自动适宽", $preferences.diagramFit, [(.fitContainer, "适应容器"), (.protectLabels, "保护标签")])
            }
            Divider()
            settingsRow("独立窗口", "打开图形时的窗口位置") {
                choice("独立窗口", $preferences.diagramWindowPosition, [(.rememberPosition, "保留位置"), (.center, "居中")])
            }
        }
        settingsGroup("性能") {
            settingsRow("图形缓存", "按内容、主题、布局和版本命中") {
                Text("32 MiB 内存 / 64 MiB 磁盘").foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private var editing: some View {
        settingsGroup("原文编辑") {
            settingsRow("允许显式编辑", "默认阅读始终只读") {
                Toggle("允许显式编辑", isOn: $preferences.allowExplicitEditing).labelsHidden()
                    .accessibilityIdentifier("settings.allowEditing")
            }
            Divider()
            settingsRow("保存方式", "不自动覆盖磁盘新版本") {
                choice("保存方式", $preferences.saveMode, [(.manual, "手动保存")])
            }
            Divider()
            settingsRow("缩进", "仅作用于源文新输入") {
                choice("缩进", $preferences.indentation, [(.twoSpaces, "2 空格"), (.fourSpaces, "4 空格"), (.tab, "Tab")])
            }
            Divider()
            settingsRow("源文件软换行", "不修改原文件换行符") {
                Toggle("源文件软换行", isOn: $preferences.sourceWrap).labelsHidden()
                    .accessibilityIdentifier("settings.sourceWrap")
            }
        }
        settingsGroup("实时预览") {
            settingsRow("源文 / 预览同步滚动", "按源行与块映射，不按百分比") {
                Toggle("源文 / 预览同步滚动", isOn: $preferences.syncScroll).labelsHidden()
                    .accessibilityIdentifier("settings.syncScroll")
            }
        }
    }

    private func choice<T: Hashable>(_ title: String, _ selection: Binding<T>,
                                     _ options: [(T, String)]) -> some View {
        Picker(title, selection: selection) {
            ForEach(options, id: \.0) { option in Text(option.1).tag(option.0) }
        }
        .labelsHidden().frame(width: 164)
    }
}

private func settingsGroup(_ title: String, @ViewBuilder rows: () -> some View) -> some View {
    let shape = RoundedRectangle(cornerRadius: 7)
    return VStack(alignment: .leading, spacing: 10) {
        Text(title).font(.headline)
        VStack(spacing: 0) { rows() }
            .padding(.horizontal, 14)
            .background(Color(nsColor: .controlBackgroundColor), in: shape)
            .overlay { shape.strokeBorder(Color(nsColor: .separatorColor)) }
    }
}

private func settingsRow(_ title: String, _ hint: String, @ViewBuilder control: () -> some View) -> some View {
    HStack {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 13, weight: .medium))
            Text(hint).font(.system(size: 11)).foregroundStyle(.secondary)
        }
        Spacer()
        control()
    }
    .frame(height: 46).toggleStyle(.switch)
}

private struct StorageSettings: View {
    let cache: DiagramCache
    @ObservedObject var recents: RecentDocumentsStore
    let remoteResources: Bool
    @State private var stats: CacheStats?
    @State private var clearing = false
    @State private var confirmingClear = false

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            settingsGroup("本地数据") {
                settingsRow("图形缓存", "包含图中文字，仅保存在本机") {
                    if let stats {
                        let bytes = ByteCountFormatter.string(fromByteCount: Int64(stats.bytes), countStyle: .file)
                        Text("\(stats.count) 项 · \(bytes)").monospacedDigit()
                            .accessibilityIdentifier("settings.cache")
                    } else { ProgressView().controlSize(.small) }
                    Button("刷新缓存统计", systemImage: "arrow.clockwise") {
                        Task { stats = await cache.stats() }
                    }.labelStyle(.iconOnly).buttonStyle(.borderless).disabled(clearing)
                        .help("刷新缓存统计").accessibilityIdentifier("settings.refresh")
                }
                Divider()
                settingsRow("最近打开", "保存路径、位置和打开时间，不保存全文") {
                    Text("\(recents.documents.count) 项").monospacedDigit()
                        .accessibilityIdentifier("settings.recents")
                }
                Divider()
                settingsRow("远程资源", "默认不主动加载远程图片或文档") {
                    Text(remoteResources ? "允许" : "关闭")
                }
            }
            HStack(spacing: 12) {
                Button("清除图形缓存…") {
                    clearing = true
                    Task {
                        await cache.clear()
                        stats = await cache.stats()
                        clearing = false
                    }
                }.disabled(clearing).accessibilityIdentifier("settings.clear")
                Button("清除最近记录…") { confirmingClear = true }
                    .disabled(recents.documents.isEmpty).accessibilityIdentifier("settings.clearRecents")
            }
            Text("两项清理互相独立，不删除原始文件。").foregroundStyle(.secondary)
        }
        .alert("清除最近记录？", isPresented: $confirmingClear) {
            Button("取消", role: .cancel) {}
            Button("清除", role: .destructive) { recents.clear() }
        } message: {
            Text("将移除最近打开的记录及阅读位置，保留原始文件和图形缓存。")
        }
        .task { stats = await cache.stats() }
    }
}
#endif
