#if os(macOS)
import AppKit
import SwiftUI
import PareoCore

struct ReaderCommands: Commands {
    @FocusedObject private var focusedReader: ReaderModel?
    @Environment(\.openSettings) private var openSettings
    @ObservedObject private var registry: CommandRegistry
    @ObservedObject private var preferences: PreferencesStore
    @ObservedObject private var recents: RecentDocumentsStore
    @ObservedObject private var closedTabs: ClosedTabsStore
    private let coordinator: SessionCoordinator

    init(coordinator: SessionCoordinator) {
        self.coordinator = coordinator
        registry = coordinator.commands
        preferences = coordinator.preferences
        recents = coordinator.recents
        closedTabs = coordinator.closedTabs
    }

    // Recheck at dispatch time. Focus can change between menu construction and a key event.
    static func commandTarget(_ reader: ReaderModel?, window: NSWindow?) -> ReaderModel? {
        guard window?.sheetParent == nil, window?.attachedSheet == nil else { return nil }
        if let owner = reader?.window, owner !== window { return nil }
        return reader
    }

    private var model: ReaderModel? {
        guard let window = NSApp.keyWindow else { return nil }
        if let focusedReader, focusedReader.window === window { return Self.commandTarget(focusedReader, window: window) }
        let owner = coordinator.openSessions.first { $0.window === window }
        return Self.commandTarget(owner, window: window)
    }
    private var documentOpen: Bool { model?.document != nil }
    private var canOpen: Bool { NSApp.keyWindow == nil || model != nil }
    private var textFocus: Bool { NSApp.keyWindow?.firstResponder is NSTextView }
    private var typing: Bool { (NSApp.keyWindow?.firstResponder as? NSTextView)?.isEditable == true }
    private var readingActive: Bool { model?.allowsReaderShortcuts == true && model?.viewMode != .source && !typing }
    private var diagramActive: Bool { model?.focusedDiagram != nil && readingActive && model?.search == false }
    private var bodyActive: Bool { readingActive && !diagramActive && !textFocus }

    var body: some Commands {
        // Preserve system About, Settings, Edit, Window, and the .saveItem group
        // which supplies native Close / Close All and their responder validation.
        CommandGroup(replacing: .newItem) { fileCommands }
        CommandGroup(after: .textEditing) { editCommands }
        CommandGroup(after: .toolbar) { viewCommands }
        CommandMenu("前往") { goCommands }
        CommandMenu("图形") { diagramCommands }
        CommandGroup(replacing: .help) {
            item(.shortcutReference) {
                coordinator.settingsPane = .shortcuts
                openSettings()
            }
            item(.diagnostics, enabled: documentOpen) { model?.showDiagnostics() }
            item(.help) { Self.showHelp(registry) }
        }
    }

    @ViewBuilder private var fileCommands: some View {
        item(.newWindow, enabled: NSApp.keyWindow?.attachedSheet == nil && NSApp.keyWindow?.sheetParent == nil) {
            coordinator.newWindow()
        }
        item(.newDocument, enabled: canOpen && preferences.allowExplicitEditing) { coordinator.newDocument() }
        item(.open, enabled: canOpen) { (model ?? coordinator.newWindow()).choose() }
        item(.openFolder, enabled: canOpen) { (model ?? coordinator.newWindow()).chooseFolder() }
        item(.quickOpen, enabled: canOpen) { (model ?? coordinator.newWindow()).commandPalette = true }
        Menu(ActionID.recent.title) {
            ForEach(recents.documents) { entry in
                Button(entry.url.lastPathComponent + "  ·  " + entry.parentDisplayPath) {
                    (model ?? coordinator.newWindow()).openRecent(entry)
                }
            }
            Divider()
            item(.clearRecent, enabled: !recents.documents.isEmpty) {
                let alert = NSAlert()
                alert.messageText = "清除最近记录？"
                alert.informativeText = "原始文件和图形缓存将保留。"
                alert.addButton(withTitle: "清除")
                alert.addButton(withTitle: "取消")
                if alert.runModal() == .alertFirstButtonReturn { recents.clear() }
            }
        }.disabled(!canOpen)
        item(.history, enabled: canOpen) { (model ?? coordinator.newWindow()).selectSidebar(.history) }
        Divider()
        item(.newTab, enabled: canOpen) { coordinator.newTab(from: model) }
        item(.reopenTab, enabled: canOpen && !closedTabs.isEmpty) { coordinator.reopenClosedTab(from: model) }
        Divider()
        let editing = model?.isEditing == true && model?.busy == false
        item(.save, enabled: editing && model?.isDirty == true) { model?.save() }
        item(.saveAs, enabled: editing) { model?.saveAs() }
        Divider()
        item(.reveal, enabled: model?.openURL != nil) { model?.revealInFinder() }
        item(.copyPath, enabled: model?.openURL != nil && !typing) {
            if !typing { model?.copyFilePath() }
        }
    }

    @ViewBuilder private var editCommands: some View {
        let canFind = model?.allowsReaderShortcuts == true
        let matches = canFind && (model?.hitCount ?? 0) > 0
        item(.find, enabled: canFind) { model?.beginSearch() }
        item(.findNext, enabled: matches) { model?.moveMatch(1) }
        item(.findPrevious, enabled: matches) { model?.moveMatch(-1) }
        item(.findFolder, enabled: model != nil) { model?.selectSidebar(.folderSearch) }
        item(.goToLine, enabled: canFind && (model?.viewMode != .reading || model?.plainText != nil)) {
            model?.goToLine()
        }
        Divider()
        let ready = documentOpen && model?.busy == false
        item(.beginEdit, enabled: ready && preferences.allowExplicitEditing && model?.isEditing == false) {
            model?.beginEditing()
        }
        item(.endEdit, enabled: ready && model?.isEditing == true) { model?.endEditing() }
    }

    private var toggleSourcePreviewTitle: String {
        if model?.isEditing == true { return "结束编辑并返回阅读" }
        if model?.viewMode == .reading {
            return model?.plainText != nil ? "查看源文" : "查看原始 Markdown"
        }
        return "返回阅读预览"
    }

    @ViewBuilder private var viewCommands: some View {
        let sidebar = model?.sidebarVisible == true
        item(.toggleSidebar, title: sidebar ? "隐藏侧栏" : "显示侧栏", enabled: model != nil) {
            model?.toggleOutline()
        }
        Menu("侧栏") {
            choice(.outline, selected: sidebar && model?.sidebarSource == .outline) { model?.selectSidebar(.outline) }
            choice(.files, selected: sidebar && model?.sidebarSource == .files) { model?.selectSidebar(.files) }
            choice(.sidebarHistory, selected: sidebar && model?.sidebarSource == .history) { model?.selectSidebar(.history) }
        }.disabled(model == nil)
        Divider()
        Group {
            choice(.reading, selected: documentOpen && model?.viewMode == .reading) { model?.setViewMode(.reading) }
            choice(.source, selected: documentOpen && model?.viewMode == .source) { model?.setViewMode(.source) }
            choice(.split, selected: documentOpen && model?.viewMode == .split) { model?.setViewMode(.split) }
            item(.toggleSourcePreview, title: toggleSourcePreviewTitle,
                 enabled: model?.allowsReaderShortcuts == true && model?.busy == false) {
                model?.toggleSourcePreview()
            }
        }.disabled(!documentOpen || model?.busy == true)
        Divider()
        zoomCommands
        Menu("阅读栏宽") {
            width(.readingWidth, .reading)
            width(.technicalWidth, .technical)
            width(.fullWidth, .full)
        }.disabled(!documentOpen)
        item(.theme, enabled: documentOpen) {
            if model?.isFocusMode == true { model?.toggleFocusMode() }
            model?.showTheme = true
        }
        item(.appearance, enabled: documentOpen) {
            if model?.isFocusMode == true { model?.toggleFocusMode() }
            model?.showAppearance = true
        }
        choice(.focus, selected: model?.isFocusMode == true) { model?.toggleFocusMode() }
            .disabled(!documentOpen || model?.viewMode != .reading)
        Divider()
        item(.fullScreen, title: NSApp.keyWindow?.styleMask.contains(.fullScreen) == true ? "退出全屏" : "进入全屏",
             enabled: model != nil) { model?.window?.toggleFullScreen(nil) }
    }

    @ViewBuilder private var zoomCommands: some View {
        if let viewer = NSApp.keyWindow?.windowController as? DiagramWindowController {
            item(.zoomIn, title: "放大图形") { viewer.zoom(1) }
            item(.zoomOut, title: "缩小图形") { viewer.zoom(-1) }
            item(.actualSize, title: "图形实际大小") { viewer.zoom(0) }
        } else {
            let font = model?.effectiveFontSize ?? 16
            item(.zoomIn, enabled: readingActive && font < 30) { model?.zoom(1) }
            item(.zoomOut, enabled: readingActive && font > 12) { model?.zoom(-1) }
            item(.actualSize, enabled: readingActive && font != 16) { model?.zoom(0) }
        }
    }

    @ViewBuilder private var goCommands: some View {
        item(.back, enabled: model?.canGoBack == true) { model?.back() }
        item(.forward, enabled: model?.canGoForward == true) { model?.forward() }
        item(.reload, enabled: model?.openURL != nil && model?.busy == false) { model?.reload() }
        Divider()
        item(.beginning, enabled: bodyActive) { if bodyActive { model?.goToBoundary(end: false) } }
        item(.end, enabled: bodyActive) { if bodyActive { model?.goToBoundary(end: true) } }
        item(.pageUp, enabled: bodyActive) { if bodyActive { model?.page(-1) } }
        item(.pageDown, enabled: bodyActive) { if bodyActive { model?.page(1) } }
    }

    @ViewBuilder private var diagramCommands: some View {
        let pinned = model?.pinnedBlockID != nil && model?.focusedDiagram?.id == model?.pinnedBlockID
        ForEach(registry.actions(in: .diagram)) { id in
            item(id, title: id == .diagramPin && pinned ? "取消固定" : nil, enabled: diagramActive) {
                if diagramActive { model?.performDiagramAction(id) }
            }
        }
    }

    private func item(_ id: ActionID, title: String? = nil, enabled: Bool = true,
                      action: @escaping () -> Void) -> some View {
        Button(title ?? id.title, action: action)
            .keyboardShortcut(registry.menuShortcut(for: id, enabled: enabled, textFocus: textFocus))
            .disabled(!enabled)
    }

    private func choice(_ id: ActionID, selected: Bool, action: @escaping () -> Void) -> some View {
        Toggle(id.title, isOn: Binding(get: { selected }, set: { _ in action() }))
            .keyboardShortcut(registry.menuShortcut(for: id, enabled: true, textFocus: textFocus))
    }

    private func width(_ id: ActionID, _ value: ReadingColumnWidth) -> some View {
        choice(id, selected: model?.effectiveColumnWidth == value) { model?.columnWidthOverride = value }
    }

    private static func showHelp(_ registry: CommandRegistry) {
        let alert = NSAlert()
        alert.messageText = "Pareo 本地帮助"
        alert.informativeText = """
        用「\(registry.help(.open))」阅读本地 Markdown、文本、日志和 Mermaid。文件保留在原处。

        「\(registry.help(.quickOpen))」按文件名或路径查找。先通过「\(registry.help(.openFolder))」添加目录，再用「\(registry.help(.findFolder))」搜索正文。

        在 Markdown 中，将图源放在标记为 mermaid 的代码围栏内。选择图形后用「\(registry.help(.diagramExpand))」查看大图。图形无法显示时，可从帮助菜单运行诊断并查看源行。
        """
        alert.runModal()
    }
}

// Only the alternate equivalents need a local bridge. Keep the menu's primary
// shortcut authoritative and let text controls handle their own key events.
struct ReaderKeyAliases: ViewModifier {
    let model: ReaderModel

    func body(content: Content) -> some View {
        content.background(ReaderAlternateKeys(model: model).frame(width: 0, height: 0).accessibilityHidden(true))
    }
}

private struct ReaderAlternateKeys: NSViewRepresentable {
    let model: ReaderModel

    final class KeyView: NSView {
        weak var reader: ReaderModel?
        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            guard event.type == .keyDown, let window, window === NSApp.keyWindow,
                  let model = ReaderCommands.commandTarget(reader, window: window),
                  model.allowsReaderShortcuts, model.viewMode != .source,
                  (window.firstResponder as? NSTextView)?.isEditable != true else { return false }
            let modifiers = event.modifierFlags.intersection([.command, .option, .shift, .control])
            let commands = model.coordinator.commands
            switch event.charactersIgnoringModifiers {
            case "=", "+":
                guard modifiers == .command || modifiers == [.command, .shift],
                      commands.shortcut(for: .zoomIn) == ActionID.zoomIn.defaultShortcut else { return false }
                model.zoom(1)
            case " ":
                guard modifiers.isEmpty || modifiers == .shift,
                      model.focusedDiagram == nil, !(window.firstResponder is NSControl),
                      !(window.firstResponder is NSTextView) else { return false }
                let id: ActionID = modifiers.isEmpty ? .pageDown : .pageUp
                guard commands.shortcut(for: id) == id.defaultShortcut else { return false }
                model.page(id == .pageDown ? 1 : -1)
            default: return false
            }
            return true
        }
    }

    func makeNSView(context: Context) -> KeyView { KeyView() }
    func updateNSView(_ view: KeyView, context: Context) { view.reader = model }
}

extension ReaderModel {
    fileprivate func showDiagnostics() {
        guard let document else { return }
        let requested = revision
        Task { [weak self] in
            let report = await Self.diagnosticReport(document)
            guard let self, revision == requested, let window, window.attachedSheet == nil else { return }
            let alert = NSAlert()
            alert.messageText = document.url?.lastPathComponent ?? "文档诊断"
            alert.informativeText = report
            await alert.beginSheetModal(for: window)
        }
    }

    @concurrent static func diagnosticReport(_ document: ReadingDocument) async -> String {
        var notes = ["\(document.blocks.count) 个内容块 · \(document.headings.count) 个标题 · \(document.diagramCount) 张图"]
        for block in document.blocks where block.kind == .diagram {
            let review = Diagrams.review(block.text)
            if !review.messages.isEmpty || review.structuralLoss {
                let reason = review.messages.first ?? "无法完整解析图形，请检查 Mermaid 源文。"
                notes.append("第 \(block.line) 行 · \(reason)")
            }
            if notes.count == 9 { break }
        }
        if document.diagramCount > 0 && notes.count == 1 { notes.append("未发现 Mermaid 结构问题。") }
        return notes.joined(separator: "\n")
    }
}
#endif
