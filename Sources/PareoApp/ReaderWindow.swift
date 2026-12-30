#if os(macOS)
import SwiftUI
import AppKit
import UniformTypeIdentifiers
import PareoCore

struct ReaderWindow: View {
    @StateObject private var model: ReaderModel
    private let initialURL: URL?
    init(model: ReaderModel = ReaderModel(), initialURL: URL? = nil) {
        _model = StateObject(wrappedValue: model)
        self.initialURL = initialURL
    }
    @AppStorage("pareo.paper") private var paperChoice = Paper.system
    @Environment(\.colorScheme) private var scheme
    private var paper: Paper { paperChoice == .system ? (scheme == .dark ? .night : .white) : paperChoice }
    @AppStorage("pareo.font") private var font = 16.0
    @AppStorage("pareo.width") private var width = 1000.0
    @State private var narrowDrawer = false
    @State private var isDropTargeted = false
    @State private var appearance = false
    @State private var statusAppearance = false

    var body: some View {
        GeometryReader { geometry in
            let narrow = geometry.size.width < 840
            ZStack(alignment: .leading) {
                HStack(spacing: 0) {
                    if !narrow && model.showOutline && model.document != nil { sidebar }
                    mainArea(horizontal: geometry.size.width >= 920)
                }.accessibilityHidden((narrow && narrowDrawer) || model.commandPalette)
                if narrow && narrowDrawer {
                    Button { narrowDrawer = false } label: {
                        Color.black.opacity(0.22).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityLabel("收起侧栏").accessibilityIdentifier("reader.drawer")
                    sidebar.background(paper.sidebarBackground.shadow(color: .black.opacity(0.13), radius: 18, x: 5))
                        .accessibilityElement(children: .contain).accessibilityHidden(model.commandPalette)
                        .transition(.move(edge: .leading))
                }
                if model.commandPalette { QuickSwitcherOverlay(model: model, paper: paper) }
                if isDropTargeted {
                    RoundedRectangle(cornerRadius: 14).fill(paper.accent.opacity(0.08))
                        .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(paper.accent.opacity(0.7), lineWidth: 3) }
                        .padding(7).allowsHitTesting(false)
                }
            }
            .animation(.easeOut(duration: 0.2), value: narrowDrawer)
            .onChange(of: narrow, initial: true) { _, value in
                model.setNarrow(value)
                narrowDrawer = false
            }
            .onChange(of: model.drawerRequest) { _, _ in
                if narrow { narrowDrawer = model.requestToggle ? !narrowDrawer : true }
            }
        }
        .background(paper.background).foregroundStyle(paper.ink).tint(paper.accent)
        .preferredColorScheme(paperChoice.scheme)
        .environment(\.readerToast, { [weak model] message in model?.showToast(message) })
        .environment(\.openURL, OpenURLAction { url in
            switch model.follow(url) {
            case .handled: .handled
            case .external: .systemAction
            case .rejected: .discarded
            }
        })
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted, perform: drop)
        .navigationTitle(model.openURL?.lastPathComponent ?? "Pareo")
        .navigationSubtitle(model.subtitle)
        .toolbar { controls }
        .focusedSceneObject(model)
        .onOpenURL { model.open($0) }
        .onAppear { if model.openURL == nil, let initialURL { model.open(initialURL) } }
        .onChange(of: model.openURL) { _, _ in narrowDrawer = false }
        .onExitCommand {
            guard !appearance, !statusAppearance, NSApp.keyWindow?.sheetParent == nil,
                  (NSApp.keyWindow?.firstResponder as? NSTextView)?.hasMarkedText() != true else { return }
            if narrowDrawer && !model.commandPalette && !model.search { narrowDrawer = false }
            else { model.handleEscape() }
        }
        .task(id: model.query) { await model.refreshSearch() }
        .task(id: model.openURL) { if let url = model.openURL { await model.watch(url) } }
        .modifier(ScenarioHost(model: model))
    }

    private func drop(_ providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) })
        else { return false }
        provider.loadDataRepresentation(forTypeIdentifier: UTType.fileURL.identifier) { [weak model] data, _ in
            guard let data, let url = URL(dataRepresentation: data, relativeTo: nil) else { return }
            Task { @MainActor in model?.handleDroppedURLs([url]) }
        }
        return true
    }

    private var sidebar: some View {
        ReaderSidebar(model: model, position: model.position, paper: paper) { narrowDrawer = false }
    }

    @ToolbarContentBuilder private var controls: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            Button("切换侧栏", systemImage: "sidebar.left", action: model.toggleOutline)
                .disabled(model.document == nil).help("侧栏 ⌘J").accessibilityIdentifier("reader.sidebar")
            Button("后退", systemImage: "chevron.left", action: model.back)
                .disabled(!model.canGoBack).help("后退 ⌘[").accessibilityIdentifier("reader.back")
            Button("前进", systemImage: "chevron.right", action: model.forward)
                .disabled(!model.canGoForward).help("前进 ⌘]").accessibilityIdentifier("reader.forward")
        }
        ToolbarItemGroup(placement: .primaryAction) {
            Button("快速跳转", systemImage: "rectangle.and.text.magnifyingglass") { model.commandPalette = true }
                .help("快速跳转 ⌘P").accessibilityIdentifier("reader.quick")
            Button("查找", systemImage: "magnifyingglass", action: model.beginSearch)
                .help("查找 ⌘F").disabled(model.document == nil).accessibilityIdentifier("reader.find")
            Button("重读", systemImage: "arrow.clockwise") { model.reload() }
                .help("重读 ⌘R").disabled(model.openURL == nil || model.busy).accessibilityIdentifier("reader.reload")
            Button("打开文档", systemImage: "folder") { model.choose() }.help("打开文档 ⌘O")
            Button("Aa") { appearance.toggle() }.help("阅读外观")
                .accessibilityIdentifier("reader.appearance").popover(isPresented: $appearance) { AppearancePopover() }
            SettingsLink { Image(systemName: "gearshape") }.help("阅读设置 ⌘,")
        }
    }

    private func mainArea(horizontal: Bool) -> some View {
        VStack(spacing: 0) {
            if let document = model.document {
                pane(document, horizontal: horizontal)
                ReaderStatusBar(model: model, position: model.position, paper: paper, font: font,
                                showingAppearance: $statusAppearance)
            } else {
                WelcomeView(model: model, paper: paper)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .bottom) {
            VStack(spacing: 8) {
                if model.busy { LoadingIndicator() }
                if let toast = model.toast {
                    Label(toast.message, systemImage: toast.icon)
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .background(.regularMaterial, in: Capsule()).shadow(color: .black.opacity(0.09), radius: 6)
                        .transition(.opacity).allowsHitTesting(false)
                }
                if let error = model.error {
                    HStack {
                        Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Color.red)
                        Button("关闭", systemImage: "xmark", action: model.dismissError)
                            .buttonStyle(.plain).labelStyle(.iconOnly).accessibilityIdentifier("reader.error.dismiss")
                    }.padding(12).background(paper.elevatedSurface, in: RoundedRectangle(cornerRadius: 10))
                        .shadow(color: .black.opacity(0.12), radius: 8).padding(.horizontal)
                }
            }.padding(.bottom, 42).animation(.easeOut(duration: 0.24), value: model.toast)
        }
    }

    @ViewBuilder private func pane(_ doc: ReadingDocument, horizontal: Bool) -> some View {
        let reader = ReaderPane(model: model, doc: doc, position: model.position, width: width, font: font,
                                paper: paper, query: model.query, selection: model.selection,
                                revision: model.revision, pinnedID: model.pinnedBlockID)
            .overlay(alignment: .top) { ReadingProgressBar(position: model.position, accent: paper.accent) }
            .overlay(alignment: .topTrailing) {
                if model.search { FloatingSearchBar(model: model, paper: paper).padding(14) }
            }
        if let pinned = model.pinned {
            let shared = model.diagramState(for: pinned)
            let card = DiagramCard(source: pinned.text, onPin: { model.pin(nil) }, query: model.query, fill: true,
                                   shared: shared, cache: model.cache, paper: paper, embeddedInPin: true)
                .id(ObjectIdentifier(shared)).padding(8)
            if horizontal {
                HSplitView {
                    reader.frame(minWidth: 320)
                    card.frame(minWidth: 310)
                }
            } else {
                VSplitView {
                    reader.frame(minHeight: 160)
                    card.frame(minHeight: 160)
                }
            }
        } else { reader }
    }
}

private struct LoadingIndicator: View {
    @State private var visible = false
    var body: some View {
        Color.clear.frame(width: 18, height: 18)
            .overlay { if visible { ProgressView().controlSize(.small) } }
            .task {
                do { try await Task.sleep(for: .milliseconds(180)) } catch { return }
                visible = true
            }
    }
}

private struct ReaderPane: View {
    let model: ReaderModel
    let doc: ReadingDocument
    @ObservedObject var position: ReadingPosition
    let width, font: Double
    let paper: Paper
    let query: String
    let selection: (id: String, occurrence: Int)?
    let revision: UUID
    let pinnedID: String?

    var body: some View {
        GeometryReader { geometry in
            let available = geometry.size.width - (geometry.size.width < 500 ? 32 : 72)
            let column = max(100, width == 0 ? available : min(width, available))
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    ForEach(doc.blocks) { block in
                        BlockView(block: block, document: doc, size: font, paper: paper, columnWidth: column,
                                  query: query, currentHit: block.id == selection?.id ? selection?.occurrence : nil,
                                  revision: revision, onPin: { model.togglePin(block) },
                                  shared: block.kind == .diagram ? model.diagramState(for: block) : nil,
                                  cache: model.cache, isPinned: block.id == pinnedID)
                            .equatable().frame(maxWidth: .infinity, alignment: .leading)
                    }
                }.scrollTargetLayout().frame(width: column)
                    .padding(.top, 32).padding(.bottom, 70).frame(maxWidth: .infinity)
            }.scrollPosition(id: $position.anchor, anchor: .top)
        }
    }
}

struct ReadingProgressBar: View {
    @ObservedObject var position: ReadingPosition
    let accent: Color
    var body: some View {
        GeometryReader { geometry in
            Rectangle().fill(accent).frame(width: geometry.size.width * position.progress)
        }.frame(height: 2).allowsHitTesting(false).accessibilityHidden(true)
    }
}

struct ReaderStatusBar: View {
    @ObservedObject var model: ReaderModel
    @ObservedObject var position: ReadingPosition
    let paper: Paper
    let font: Double
    @Binding var showingAppearance: Bool

    var body: some View {
        HStack(spacing: 12) {
            Text(position.activeHeadingTitle.isEmpty ? model.openURL?.lastPathComponent ?? "" : position.activeHeadingTitle)
                .lineLimit(1).accessibilityIdentifier("status.chapter")
                .contextMenu {
                    Button("复制文件路径") { model.copyFilePath() }
                    Button("在 Finder 中显示", action: model.revealInFinder)
                }
            Text("\(Int((position.progress * 100).rounded()))%").monospacedDigit()
            Spacer()
            Text("\(model.stats.wordCount) 字 · 约 \(model.stats.estimatedMinutes) 分钟")
                .help("\(model.stats.characterCount) 个字符 · \(model.stats.headingCount) 个标题")
                .accessibilityIdentifier("status.stats")
            if model.stats.diagramCount > 0 {
                Button("\(model.stats.diagramCount) 图") { model.selectSidebar(.outline) }
                    .accessibilityIdentifier("status.diagrams")
            }
            Button("\(Int(font)) pt") { showingAppearance.toggle() }
                .popover(isPresented: $showingAppearance) { AppearancePopover() }
                .accessibilityIdentifier("status.appearance")
        }.buttonStyle(.plain).font(.caption).foregroundStyle(paper.secondaryInk)
            .padding(.horizontal, 16).frame(height: 28).background(paper.surface)
            .overlay(alignment: .top) { Rectangle().fill(paper.border).frame(height: 0.6) }
    }
}

struct WelcomeView: View {
    @ObservedObject var model: ReaderModel
    let paper: Paper

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(spacing: 22) {
                    VStack(spacing: 9) {
                        Image(systemName: "book.pages.fill").font(.system(size: 48))
                            .symbolRenderingMode(.hierarchical).foregroundStyle(paper.accent)
                        Text("Pareo").font(.system(size: 35, weight: .bold, design: .serif))
                    }
                    VStack(spacing: 12) {
                        Button("打开文档…   ⌘O") { model.choose() }.buttonStyle(.borderedProminent)
                            .controlSize(.large).accessibilityIdentifier("welcome.open")
                        Text("拖拽 Markdown、Mermaid 或文本文件到窗口即可阅读")
                            .font(.callout).foregroundStyle(paper.secondaryInk)
                    }.frame(maxWidth: .infinity).padding(.vertical, 20)
                        .background(paper.surface, in: RoundedRectangle(cornerRadius: 14))
                        .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(paper.secondaryInk.opacity(0.32),
                                                                            style: StrokeStyle(dash: [5, 4])) }
                    if !model.recentDocuments.isEmpty { recents }
                    HStack(spacing: 14) {
                        ForEach(["⌘O 打开", "⌘P 跳转", "⌘F 查找", "⌘J 侧栏", "⌘, 设置"], id: \.self) { Text($0) }
                    }.font(.caption).foregroundStyle(paper.secondaryInk)
                }.frame(maxWidth: 450).padding(26)
                    .frame(maxWidth: .infinity, minHeight: geometry.size.height)
            }
        }
    }
    private var recents: some View {
        VStack(spacing: 8) {
            HStack {
                Text("最近打开").font(.headline)
                Spacer()
                Button("清空", action: model.clearRecents).foregroundStyle(paper.secondaryInk)
                    .accessibilityIdentifier("recent.clear")
            }
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(model.recentDocuments) { item in
                        HStack(spacing: 12) {
                            Button { model.openRecent(item) } label: {
                                HStack {
                                    Image(systemName: "doc.text").foregroundStyle(paper.accent)
                                    Text(item.url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                                    Spacer()
                                    Text(item.url.deletingLastPathComponent().lastPathComponent)
                                        .lineLimit(1).foregroundStyle(paper.secondaryInk).font(.caption)
                                }.contentShape(Rectangle())
                            }.help(item.url.path).accessibilityIdentifier("recent.\(item.url.lastPathComponent)")
                            Button("移除", systemImage: "xmark") { model.removeRecent(item) }
                                .labelStyle(.iconOnly).foregroundStyle(paper.secondaryInk)
                                .accessibilityIdentifier("remove.\(item.url.lastPathComponent)")
                        }.frame(height: 33)
                    }
                }.padding(.trailing, 6)
            }.frame(height: min(165, CGFloat(model.recentDocuments.count) * 33))
        }.buttonStyle(.plain)
    }
}
#endif
