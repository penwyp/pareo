#if os(macOS)
import SwiftUI
import AppKit
import UniformTypeIdentifiers
import PareoCore

struct ReaderWindow: View {
    @StateObject private var model: ReaderModel
    @Environment(\.colorScheme) private var scheme
    @State private var dragStart: CGFloat?
    @State private var inspectorWidth: CGFloat = 438
    @State private var inspectorDragStart: CGFloat?

    init(model: ReaderModel = ReaderModel()) {
        _model = StateObject(wrappedValue: model)
    }

    init(coordinator: SessionCoordinator, id: UUID?) {
        _model = StateObject(wrappedValue: coordinator.session(for: id))
    }

    private var paper: Paper {
        model.effectivePaper.resolved(for: scheme)
    }

    var body: some View {
        Group {
            // NSToolbar shares customization among all windows with an identifier.
            // Never insert the welcome-only button into a live reader's toolbar family.
            if model.document == nil {
                shell.toolbar {
                    ToolbarItem(placement: .primaryAction) {
                        Button("打开…", systemImage: "folder") { model.choose() }.labelStyle(.titleAndIcon)
                            .help(model.coordinator.commands.help(.open)).accessibilityIdentifier("welcome.toolbar.open")
                    }
                }
            } else {
                shell.toolbar(id: "pareo.reader.toolbar") { controls }
            }
        }
            .background(ReaderHost(model: model))
            .background(Color(nsColor: .windowBackgroundColor))
            .environment(\.readerToast, { [weak model] message in model?.showToast(message) })
            .environment(\.openURL, OpenURLAction { url in
                switch model.follow(url) {
                case .handled: .handled
                case .external: .systemAction
                case .rejected: .discarded
                }
            })
            .navigationTitle(model.documentTitle)
            .navigationSubtitle(model.subtitle)
            .toolbar(model.isFocusMode ? .hidden : .automatic, for: .windowToolbar)
            .focusedSceneObject(model)
            .onChange(of: model.openURL) { _, _ in model.narrowDrawer = false }
            .onExitCommand {
                guard NSApp.keyWindow?.sheetParent == nil,
                      (NSApp.keyWindow?.firstResponder as? NSTextView)?.hasMarkedText() != true else { return }
                model.handleEscape()
            }
            .task(id: model.searchRequest) { await model.refreshSearch() }
            .task(id: model.openURL) { if let url = model.openURL { await model.watch(url) } }
            .modifier(ReaderKeyAliases(model: model))
            .modifier(ScenarioHost(model: model))
    }

    private var shell: some View {
        GeometryReader { geometry in
            let narrow = geometry.size.width < 840
            let width = !narrow && model.showSidebar && !model.isFocusMode ? model.sidebarWidth : 0
            ZStack(alignment: .leading) {
                HStack(spacing: 0) {
                    if width > 0 { sidebar.overlay(alignment: .trailing) { resizeHandle } }
                    mainArea(available: geometry.size.width - width)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                if narrow && model.narrowDrawer {
                    Button { model.narrowDrawer = false } label: {
                        Color.black.opacity(0.13).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityLabel("收起侧栏").accessibilityIdentifier("reader.drawer")
                    sidebar.shadow(color: .black.opacity(0.13), radius: 18, x: 5)
                        .accessibilityElement(children: .contain).accessibilityAddTraits(.isModal)
                }
                if model.commandPalette {
                    QuickOpenView(model: model)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if model.isFocusMode {
                    Text("Esc 退出专注").font(.system(size: 11)).foregroundStyle(paper.muted)
                        .padding(22).allowsHitTesting(false).accessibilityIdentifier("reader.focus.exit")
                }
            }
            .overlay(alignment: .topTrailing) { notices.padding(.trailing, 24).padding(.top, model.search ? 72 : 10) }
            // The menu commands also work when either toolbar item has been removed.
            .overlay(alignment: .topTrailing) {
                HStack(spacing: 32) {
                    Color.clear.frame(width: 1, height: 1)
                        .popover(isPresented: $model.showTheme) { ThemePopover(model: model) }
                    Color.clear.frame(width: 1, height: 1)
                        .popover(isPresented: $model.showAppearance) { AppearancePopover(model: model) }
                }.padding(.trailing, 32)
            }
            .overlay(alignment: .bottom) {
                if let toast = model.toast {
                    Label(toast.message, systemImage: toast.icon)
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .background(.regularMaterial, in: Capsule()).shadow(color: .black.opacity(0.09), radius: 6)
                        .padding(.bottom, 28).allowsHitTesting(false)
                }
            }
            .overlay { if model.dropCount > 0 { dropOverlay.allowsHitTesting(false) } }
            .overlay {
                if model.editPrompt != nil {
                    Color(red: 48 / 255, green: 52 / 255, blue: 58 / 255).opacity(0.24)
                        .accessibilityHidden(true)
                }
            }
            .onDrop(of: [.fileURL], delegate: ReaderDropDelegate(model: model, count: $model.dropCount))
            .onChange(of: narrow, initial: true) { _, value in model.setNarrow(value) }
        }
    }

    private var sidebar: some View {
        ReaderSidebar(model: model, position: model.position, state: model.sidebarState) { model.narrowDrawer = false }
            .frame(width: model.sidebarWidth)
    }

    private var resizeHandle: some View {
        Color.clear.frame(width: 7).contentShape(Rectangle())
            .onHover { inside in
                if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
            }
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { value in
                    let initial = dragStart ?? model.sidebarWidth
                    dragStart = initial
                    model.sidebarWidth = initial + value.translation.width
                }
                .onEnded { _ in dragStart = nil })
            .accessibilityLabel("调整侧栏宽度")
            .accessibilityAdjustableAction { direction in model.sidebarWidth += direction == .increment ? 10 : -10 }
    }

    @ToolbarContentBuilder private var controls: some CustomizableToolbarContent {
        let commands = model.coordinator.commands
        ToolbarItem(id: "reader.sidebar", placement: .navigation) {
            Button("切换侧栏", systemImage: "sidebar.left", action: model.toggleOutline)
                .help(commands.help(.toggleSidebar)).accessibilityIdentifier("reader.sidebar")
        }
        ToolbarItem(id: "reader.back", placement: .navigation) {
            Button("后退", systemImage: "chevron.left", action: model.back)
                .disabled(!model.canGoBack).help(commands.help(.back)).accessibilityIdentifier("reader.back")
        }
        ToolbarItem(id: "reader.forward", placement: .navigation) {
            Button("前进", systemImage: "chevron.right", action: model.forward)
                .disabled(!model.canGoForward).help(commands.help(.forward)).accessibilityIdentifier("reader.forward")
        }
        ToolbarItem(id: "reader.find", placement: .primaryAction) {
            Button("查找", systemImage: "magnifyingglass", action: model.beginSearch)
                .help(commands.help(.find)).accessibilityIdentifier("reader.find")
        }
        ToolbarItem(id: "reader.theme", placement: .primaryAction) {
            Button("主题", systemImage: "paintpalette") { model.toolbarTheme.toggle() }
                .help(commands.help(.theme)).accessibilityLabel("阅读主题")
                .accessibilityIdentifier("reader.theme")
                .popover(isPresented: $model.toolbarTheme) { ThemePopover(model: model) }
        }
        ToolbarItem(id: "reader.appearance", placement: .primaryAction) {
            Button("Aa") { model.toolbarAppearance.toggle() }
                .help(commands.help(.appearance)).accessibilityLabel("阅读外观")
                .accessibilityIdentifier("reader.appearance")
                .popover(isPresented: $model.toolbarAppearance) { AppearancePopover(model: model) }
        }
        ToolbarItem(id: "reader.open", placement: .primaryAction) {
            Button("打开文档", systemImage: "folder") { model.choose() }.help(commands.help(.open))
        }.defaultCustomization(.hidden)
        ToolbarItem(id: "reader.quick", placement: .primaryAction) {
            Button("快速打开", systemImage: "rectangle.and.text.magnifyingglass") { model.commandPalette = true }
                .help(commands.help(.quickOpen))
        }.defaultCustomization(.hidden)
        ToolbarItem(id: "reader.reload", placement: .primaryAction) {
            Button("重读当前文件", systemImage: "arrow.clockwise") { model.reload() }
                .disabled(model.busy).help(commands.help(.reload))
        }.defaultCustomization(.hidden)
    }

    @ViewBuilder private func mainArea(available: CGFloat) -> some View {
        if let doc = model.document {
            let stacked = available < 760
            let width = min(inspectorWidth, max(320, available - 440))
            // Changing the split axis must not replace either scroll view.
            let split = stacked ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
            split {
                SourceWorkspace(model: model, paper: paper, available: available) {
                    if doc.kind == .plain {
                        PlainTextView(model: model, paper: paper)
                    } else {
                        ReaderColumn(model: model, doc: doc, position: model.position, paper: paper).equatable()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                if let pinned = model.pinned, !model.isFocusMode && model.viewMode == .reading {
                    DiagramInspector(model: model, block: pinned, paper: paper, stacked: stacked)
                        .id(pinned.id)
                        .frame(width: stacked ? nil : width, height: stacked ? 330 : nil)
                        .overlay(alignment: .leading) {
                            if !stacked { inspectorHandle(width: width, limit: min(480, available - 440)) }
                        }
                }
            }
        } else if model.busy || model.awaitingStartup {
            ProgressView().controlSize(.small).accessibilityLabel("正在打开文档")
        } else { WelcomeView(model: model).disabled(model.commandPalette || model.narrowDrawer) }
    }

    private func inspectorHandle(width: CGFloat, limit: CGFloat) -> some View {
        Color.clear.frame(width: 7).contentShape(Rectangle())
            .onHover { if $0 { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() } }
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { value in
                    let initial = inspectorDragStart ?? width
                    inspectorDragStart = initial
                    inspectorWidth = min(limit, max(320, initial - value.translation.width))
                }
                .onEnded { _ in inspectorDragStart = nil })
            .accessibilityLabel("调整固定图形宽度")
            .accessibilityAdjustableAction { direction in
                inspectorWidth = min(limit, max(320, width + (direction == .increment ? 10 : -10)))
            }
    }

    @ViewBuilder private var notices: some View {
        if let error = model.openError {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).font(.title3)
                VStack(alignment: .leading, spacing: 6) {
                    Text("无法打开 \(error.fileName)").font(.system(size: 14, weight: .semibold))
                        .lineLimit(1).truncationMode(.middle)
                    Text(error.reason + (model.document == nil ? "" : "。当前文档保持不变。"))
                        .font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(2)
                    Spacer(minLength: 0)
                    HStack {
                        Button("重新选择…", action: error.chooseAgain).buttonStyle(.link)
                        Spacer()
                        Button("关闭", action: model.dismissError).buttonStyle(.plain)
                            .accessibilityIdentifier("reader.error.dismiss")
                    }
                }
            }.padding(.horizontal, 16).padding(.vertical, 13)
                .frame(width: 467, height: 104).noticeCard(radius: 10)
        } else if let notice = model.reloadNotice {
            HStack(spacing: 12) {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).font(.title3)
                Text(notice.message).fontWeight(.semibold)
                Spacer()
                Button("查看更改", action: model.viewChanges).buttonStyle(.link).accessibilityIdentifier("reader.changes")
            }.padding(.horizontal, 16).frame(width: 333, height: 51).noticeCard(radius: 8)
                .task(id: notice.id) {
                    do { try await Task.sleep(for: .seconds(6)) } catch { return }
                    if model.reloadNotice?.id == notice.id { model.reloadNotice = nil }
                }
        } else if model.busy, model.document != nil, let url = model.pendingURL {
            Label("正在打开 \(url.lastPathComponent)", systemImage: "doc")
                .lineLimit(1).padding(12).noticeCard(radius: 8)
        }
    }

    private var dropOverlay: some View {
        RoundedRectangle(cornerRadius: 9)
            .fill(Color.accentColor.opacity(0.06))
            .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(Color.accentColor) }
            .padding(8)
            .overlay {
                VStack(spacing: 10) {
                    Image(systemName: "doc.badge.plus").font(.title2).foregroundStyle(Color.accentColor)
                    Text("松开以打开 \(model.dropCount) 份文档").font(.system(size: 18, weight: .semibold))
                    Text(model.preferences.multipleFileBehavior == .tabs ?
                         "在新标签页打开，保留当前文档" : "在新窗口打开，保留当前文档")
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                }.frame(width: 358, height: 124).noticeCard(radius: 12)
            }
    }
}

private extension View {
    func noticeCard(radius: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius)
        return background(.regularMaterial, in: shape)
            .overlay { shape.strokeBorder(Color(nsColor: .separatorColor)) }
            .shadow(color: .black.opacity(0.12), radius: 10, y: 4)
    }
}

#endif
