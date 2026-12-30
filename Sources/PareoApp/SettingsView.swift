#if os(macOS)
import SwiftUI

struct AppearancePopover: View {
    @AppStorage("pareo.paper") private var paper = Paper.system
    @AppStorage("pareo.font") private var font = 16.0
    @AppStorage("pareo.width") private var width = 1000.0
    @AppStorage("pareo.diagramPalette") private var palette = DiagramPalette.auto
    @AppStorage("pareo.diagramLayout") private var layout = DiagramLayoutMode.auto
    var inSettings = false

    private func swatch(_ choice: Paper, color: KeyPath<Paper, Color>) -> LinearGradient {
        let left = choice == .system ? Paper.white : choice
        let right = choice == .system ? Paper.night : choice
        return LinearGradient(stops: [.init(color: left[keyPath: color], location: 0.5),
                                      .init(color: right[keyPath: color], location: 0.5)],
                              startPoint: .leading, endPoint: .trailing)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack {
                Text("阅读外观").font(.headline)
                Spacer()
                if !inSettings {
                    SettingsLink { Label("完整设置", systemImage: "gearshape") }
                        .buttonStyle(.borderless).font(.caption)
                }
            }
            HStack(spacing: 9) {
                ForEach(Paper.allCases, id: \.self) { choice in
                    Button { paper = choice } label: {
                        VStack(spacing: 4) {
                            Text("Aa").font(.system(size: 21, weight: .medium, design: .serif))
                            Text(choice.rawValue).font(.caption)
                        }
                        .frame(maxWidth: .infinity).padding(.vertical, 9)
                        .foregroundStyle(swatch(choice, color: \.ink))
                        .background(swatch(choice, color: \.background), in: RoundedRectangle(cornerRadius: 9))
                        .overlay {
                            RoundedRectangle(cornerRadius: 9)
                                .strokeBorder(paper == choice ? paper.accent : paper.border, lineWidth: paper == choice ? 2 : 1)
                        }
                    }.buttonStyle(.plain).accessibilityIdentifier("paper.\(choice.rawValue)")
                        .accessibilityAddTraits(paper == choice ? .isSelected : [])
                }
            }
            Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 13) {
                GridRow {
                    Text("正文字号")
                    HStack(spacing: 8) {
                        Button("A−") { font -= 1 }.disabled(font <= 12).accessibilityIdentifier("font.decrease")
                        Text("\(Int(font)) pt").monospacedDigit().frame(minWidth: 38)
                        Button("A+") { font += 1 }.disabled(font >= 26).accessibilityIdentifier("font.increase")
                        Spacer()
                        Button("重置") { font = 16 }.buttonStyle(.borderless).disabled(font == 16)
                            .accessibilityIdentifier("font.reset")
                    }
                }
                GridRow {
                    Text("阅读栏宽")
                    Picker("阅读栏宽", selection: $width) {
                        Text("紧凑").tag(760.0)
                        Text("标准").tag(1000.0)
                        Text("全宽").tag(0.0)
                    }.pickerStyle(.segmented).labelsHidden()
                }
                GridRow {
                    Text("图形配色")
                    Picker("图形配色", selection: $palette) {
                        ForEach(DiagramPalette.allCases, id: \.self) { Text($0.title).tag($0) }
                    }.labelsHidden()
                }
                GridRow {
                    Text("默认布局")
                    Picker("默认布局", selection: $layout) {
                        Text("自动布局").tag(DiagramLayoutMode.auto)
                        Text("作者方向").tag(DiagramLayoutMode.author)
                    }.pickerStyle(.segmented).labelsHidden()
                }
            }
        }.tint(paper.accent).foregroundStyle(paper.ink)
            .padding(inSettings ? 0 : 18).frame(width: inSettings ? nil : 352)
            .background(paper.elevatedSurface)
    }
}

struct ReaderSettings: View {
    var cache: DiagramCache = .shared
    @AppStorage("pareo.paper") private var paper = Paper.system
    @State private var stats: CacheStats?
    @State private var clearing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            AppearancePopover(inSettings: true)
            Divider()
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("图形磁盘缓存").font(.headline)
                    if let stats {
                        let bytes = Int64(stats.bytes)
                        Text("\(stats.count) 项 · " + ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))
                            .font(.caption).foregroundStyle(paper.secondaryInk)
                            .accessibilityIdentifier("settings.cache")
                    }
                }
                Spacer()
                Button("清除图形缓存") {
                    clearing = true
                    Task {
                        await cache.clear()
                        stats = await cache.stats()
                        clearing = false
                    }
                }.disabled(clearing).accessibilityIdentifier("settings.clear")
            }
            Divider()
            Text("常用快捷键").font(.headline)
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 9) {
                shortcut("打开文档", "⌘O", "快速跳转", "⌘P / ⌘K")
                shortcut("查找", "⌘F", "上 / 下一项", "⇧⌘G / ⌘G")
                shortcut("后退 / 前进", "⌘[ / ⌘]", "显示侧栏", "⌘J")
                shortcut("大纲 / 文件", "⌘1 / ⌘2", "重读", "⌘R")
                shortcut("放大 / 缩小", "⌘= / ⌘−", "重置字号", "⌘0")
            }.font(.callout)
        }.foregroundStyle(paper.ink).padding(22).frame(width: 448).background(paper.elevatedSurface)
            .preferredColorScheme(paper.scheme).task { stats = await cache.stats() }
    }
    private func shortcut(_ name: String, _ key: String, _ other: String, _ keys: String) -> some View {
        GridRow {
            Text(name)
            Text(key).foregroundStyle(paper.secondaryInk).frame(maxWidth: .infinity, alignment: .leading)
            Text(other)
            Text(keys).foregroundStyle(paper.secondaryInk)
        }
    }
}
#endif
