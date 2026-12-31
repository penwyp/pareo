#if os(macOS)
import AppKit
import SwiftUI
import PareoCore

// The welcome toolbar, the reader toolbar and the narrow drawer have different
// view lifetimes. Filters and positions belong to the tab that owns them.
@MainActor final class SidebarState: ObservableObject {
    @Published fileprivate var outlinePosition = SidebarPosition<String>()
    @Published fileprivate var filePosition = SidebarPosition<URL>()
    @Published fileprivate var historyPosition = SidebarPosition<URL>()
    @Published fileprivate var resultPosition = SidebarPosition<String>()
    @Published fileprivate var toggled = Set<URL>()
    @Published fileprivate var sortByDate = false
    @Published fileprivate var historyFilter = ""
    @Published fileprivate var folderQuery = ""
    @Published fileprivate var sensitive = false
}

struct ReaderSidebar: View {
    @ObservedObject var model: ReaderModel
    @ObservedObject var position: ReadingPosition
    @ObservedObject var state: SidebarState
    let onNavigate: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SourceMenu(model: model)
                .overlay(alignment: .trailing) {
                    Image(systemName: "chevron.up.chevron.down").foregroundStyle(.secondary)
                        .allowsHitTesting(false).accessibilityHidden(true)
                }
                .padding(.horizontal, 16).frame(height: 42)
            Divider().padding(.horizontal, 14)
            switch model.sidebarSource {
            case .outline:
                outline(model.document?.headings ?? [])
            case .files:
                FileSidebar(model: model, workspace: model.coordinator.workspace, position: $state.filePosition,
                            toggled: $state.toggled, sortByDate: $state.sortByDate, onNavigate: onNavigate)
            case .history:
                HistorySidebar(model: model, position: $state.historyPosition, filter: $state.historyFilter, onNavigate: onNavigate)
            case .folderSearch:
                FolderSearchSidebar(model: model, workspace: model.coordinator.workspace, position: $state.resultPosition,
                                    query: $state.folderQuery, sensitive: $state.sensitive, onNavigate: onNavigate)
            }
        }
        .frame(width: model.sidebarWidth).frame(maxHeight: .infinity, alignment: .top)
        .background(SidebarVisualEffect())
        .overlay(alignment: .trailing) { Divider() }
    }

    private func open(_ heading: Block) {
        model.navigate(heading.id)
        onNavigate()
    }

    @ViewBuilder private func outline(_ headings: [Block]) -> some View {
        Text(model.openURL?.lastPathComponent ?? "").lineLimit(1).truncationMode(.middle)
            .font(.system(size: 11)).foregroundStyle(.secondary).padding(.horizontal, 18).frame(height: 37)
        SidebarList(rows: headings, position: $state.outlinePosition, open: open) { block, focused in
            let level = min(5, max(0, block.level - 1))
            SidebarButton(selected: position.active == block.id, focused: focused, action: { open(block) }) {
                Text(block.text).lineLimit(1)
                    .font(.system(size: 13, weight: position.active == block.id ? .semibold : .regular))
                    .padding(.leading, CGFloat(level) * 16)
            }
            .accessibilityIdentifier("outline.\(block.id)").help(block.text)
        }
        .overlay {
            if headings.isEmpty { Text("此文档暂无标题").foregroundStyle(.secondary).accessibilityIdentifier("outline.empty") }
        }
        .onChange(of: position.active, initial: true) { old, id in
            if old != id || state.outlinePosition.top == nil { state.outlinePosition.top = id }
        }
        Button("\(model.coordinator.commands.label(for: .toggleSidebar)) 隐藏侧栏", action: model.toggleOutline)
            .buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(.secondary)
            .padding(.horizontal, 16).frame(height: 52)
    }
}

private struct SidebarVisualEffect: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .sidebar
        view.blendingMode = .withinWindow
        view.state = .followsWindowActiveState
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

// A pull-down button keeps the title independent of the three normal destinations
// when ⇧⌘F temporarily selects folder search.
private struct SourceMenu: NSViewRepresentable {
    @ObservedObject var model: ReaderModel

    final class Coordinator: NSObject {
        let model: ReaderModel
        init(_ model: ReaderModel) { self.model = model }
        @MainActor @objc func select(_ item: NSMenuItem) {
            if let source = item.representedObject as? SidebarSource { model.selectSidebar(source) }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(model) }

    func makeNSView(context: Context) -> NSPopUpButton {
        let button = NSPopUpButton(frame: .zero, pullsDown: true)
        button.isBordered = false
        button.alignment = .left
        button.setContentHuggingPriority(.defaultLow, for: .horizontal)
        button.font = .systemFont(ofSize: 14, weight: .semibold)
        (button.cell as? NSPopUpButtonCell)?.arrowPosition = .noArrow
        button.identifier = NSUserInterfaceItemIdentifier("sidebar.source")
        button.setAccessibilityIdentifier("sidebar.source")
        button.cell?.setAccessibilityIdentifier("sidebar.source")
        button.toolTip = "选择侧栏来源"
        button.addItem(withTitle: "")
        button.menu?.minimumWidth = 200
        let items: [(SidebarSource, String, String)] = [
            (.outline, "list.bullet", "sidebar.outline"), (.files, "folder", "sidebar.files"),
            (.history, "clock", "sidebar.history")
        ]
        for (source, symbol, identifier) in items {
            let item = NSMenuItem(title: source.rawValue, action: #selector(Coordinator.select(_:)), keyEquivalent: "")
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            item.target = context.coordinator
            item.representedObject = source
            item.setAccessibilityIdentifier(identifier)
            button.menu?.addItem(item)
        }
        return button
    }

    func updateNSView(_ button: NSPopUpButton, context: Context) {
        button.item(at: 0)?.title = model.sidebarSource.rawValue
        button.setAccessibilityLabel(model.sidebarSource.rawValue)
        for item in button.itemArray.dropFirst() {
            item.state = (item.representedObject as? SidebarSource) == model.sidebarSource ? .on : .off
        }
    }
}

// Keep keyboard focus and the scroll anchor separate from the document's passive selection.
private struct SidebarPosition<ID: Hashable> {
    var cursor: ID?
    var top: ID?

    func selected<Row: Identifiable>(in rows: [Row]) -> Row? where Row.ID == ID {
        rows.first { $0.id == cursor } ?? rows.first
    }

    mutating func move<Row: Identifiable>(_ step: Int, in rows: [Row]) where Row.ID == ID {
        guard !rows.isEmpty else { return }
        let index = rows.firstIndex { $0.id == cursor } ?? (step > 0 ? -1 : rows.count)
        cursor = rows[min(rows.count - 1, max(0, index + step))].id
    }
}

private struct SidebarList<Row: Identifiable, Content: View>: View {
    let rows: [Row]
    @Binding var position: SidebarPosition<Row.ID>
    let open: (Row) -> Void
    @ViewBuilder let content: (Row, Bool) -> Content

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(rows) { row in content(row, position.cursor == row.id).id(row.id) }
                }.scrollTargetLayout().padding(.horizontal, 12)
            }
            .scrollPosition(id: $position.top)
            .focusable()
            .onKeyPress(.downArrow) { position.move(1, in: rows); return .handled }
            .onKeyPress(.upArrow) { position.move(-1, in: rows); return .handled }
            .onKeyPress(.return) {
                guard let item = position.selected(in: rows) else { return .ignored }
                open(item)
                return .handled
            }
            .onChange(of: position.cursor) { _, id in if let id { proxy.scrollTo(id) } }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct SidebarButton<Content: View>: View {
    @State private var hovered = false
    var selected = false
    let focused: Bool
    var height: CGFloat = 31
    let action: () -> Void
    @ViewBuilder let content: () -> Content

    var body: some View {
        Button(action: action) {
            content().padding(.horizontal, 8)
                .frame(maxWidth: .infinity, alignment: .leading).frame(height: height)
                .contentShape(Rectangle())
                .background(selected ? Color.accentColor.opacity(0.15) : Color.primary.opacity(hovered ? 0.06 : 0),
                            in: RoundedRectangle(cornerRadius: 6))
                .overlay {
                    if focused { RoundedRectangle(cornerRadius: 6).strokeBorder(Color.accentColor) }
                }
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct SidebarFilter<Row: Identifiable>: View {
    let id, prompt: String
    @Binding var text: String
    let request: Int
    let rows: [Row]
    @Binding var position: SidebarPosition<Row.ID>
    let open: (Row) -> Void
    let escape: () -> Void

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            ReaderInput(id: id, prompt: prompt, text: $text, request: request,
                        move: { position.move($0, in: rows) }, submit: { _ in
                            if let item = position.selected(in: rows) { open(item) }
                        }, escape: {
                            if text.isEmpty { escape() } else { text = "" }
                        })
            if !text.isEmpty {
                Button("清除", systemImage: "xmark.circle.fill") { text = "" }
                    .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary).help("清除")
            }
        }
        .padding(.horizontal, 8).frame(height: 32)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 7))
        .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(Color(nsColor: .separatorColor)) }
        .onChange(of: text) { _, _ in position = SidebarPosition() }
    }
}

private struct FileSidebar: View {
    @ObservedObject var model: ReaderModel
    @ObservedObject var workspace: WorkspaceFolderStore
    @Binding var position: SidebarPosition<URL>
    @Binding var toggled: Set<URL>
    @Binding var sortByDate: Bool
    let onNavigate: () -> Void
    @State private var children: [URL: [WorkspaceFile]] = [:]
    @State private var filtered: [WorkspaceFile] = []
    @State private var filtering = false

    private struct Row: Identifiable {
        let file: WorkspaceFile
        let root: URL
        let depth: Int
        var id: URL { file.url }
    }

    private struct Request: Equatable {
        let roots: [URL]
        let name: String
    }

    private func expanded(_ row: Row) -> Bool { (row.depth == 0) != toggled.contains(row.id) }

    private func sorted(_ files: [WorkspaceFile]) -> [WorkspaceFile] {
        files.sorted {
            if $0.isDirectory != $1.isDirectory { return $0.isDirectory }
            if sortByDate && $0.modified != $1.modified { return $0.modified > $1.modified }
            return $0.relativePath.localizedStandardCompare($1.relativePath) == .orderedAscending
        }
    }

    private var rows: [Row] {
        if !model.fileFilter.isEmpty {
            return sorted(filtered).map { Row(file: $0, root: $0.url, depth: 0) }
        }
        var output = [Row](), seen = Set<URL>()
        func append(_ row: Row) {
            guard seen.insert(row.id).inserted else { return }
            output.append(row)
            if row.file.isDirectory && expanded(row) {
                for child in sorted(children[row.id] ?? []) {
                    append(Row(file: child, root: row.root, depth: row.depth + 1))
                }
            }
        }
        for root in workspace.roots {
            let node = WorkspaceFile(url: root, relativePath: root.lastPathComponent, isDirectory: true)
            append(Row(file: node, root: root, depth: 0))
        }
        return output
    }

    private func open(_ row: Row) {
        position.cursor = row.id
        if row.file.isDirectory {
            if !toggled.insert(row.id).inserted { toggled.remove(row.id) }
        } else {
            model.open(row.id)
            onNavigate()
        }
    }

    var body: some View {
        let visible = rows
        let request = Request(roots: workspace.roots, name: model.fileFilter)
        HStack(spacing: 5) {
            SidebarFilter(id: "files.filter", prompt: "过滤文件名", text: $model.fileFilter,
                          request: model.sidebarFocusRequest, rows: visible, position: $position,
                          open: open, escape: model.toggleOutline)
            Menu {
                Picker("排序", selection: $sortByDate) {
                    Text("名称").tag(false)
                    Text("修改时间").tag(true)
                }
            } label: { Image(systemName: "arrow.up.arrow.down") }
            .menuIndicator(.hidden).menuStyle(.borderlessButton).fixedSize()
            .help("排序").accessibilityLabel("排序")
        }.padding(12)
        SidebarList(rows: visible, position: $position, open: open) { row, focused in
            fileRow(row, focused: focused)
        }
        .onKeyPress(.rightArrow) { expandSelection(visible, expand: true) }
        .onKeyPress(.leftArrow) { expandSelection(visible, expand: false) }
        .overlay {
            if visible.isEmpty {
                Text(workspace.roots.isEmpty ? "尚未打开文件夹" : filtering ? "查找中…" : "没有匹配的文件")
                    .foregroundStyle(.secondary)
            }
        }
        .task(id: request) {
            filtered = []
            filtering = !request.name.isEmpty
            guard filtering else { return }
            do { try await Task.sleep(for: .milliseconds(80)) } catch { return }
            await WorkspaceScanner.scan(request.roots, matching: request.name) { batch in
                if !Task.isCancelled { filtered.append(contentsOf: batch) }
            }
            if !Task.isCancelled { filtering = false }
        }
        Divider().padding(.horizontal, 14)
        Button("添加文件夹…", systemImage: "plus", action: model.chooseFolder)
            .buttonStyle(.plain).padding(.horizontal, 16).frame(height: 53)
            .accessibilityIdentifier("files.add")
    }

    private func expandSelection(_ visible: [Row], expand: Bool) -> KeyPress.Result {
        guard let row = position.selected(in: visible), row.file.isDirectory else { return .ignored }
        if expanded(row) != expand { open(row) }
        return .handled
    }

    private func fileRow(_ row: Row, focused: Bool) -> some View {
        let file = row.file
        return SidebarButton(selected: file.url == model.openURL, focused: focused, action: { open(row) }) {
            HStack(spacing: 5) {
                if file.isDirectory {
                    Image(systemName: expanded(row) ? "chevron.down" : "chevron.right").font(.caption)
                }
                Image(systemName: file.icon).foregroundStyle(.secondary)
                Text(model.fileFilter.isEmpty ? file.url.lastPathComponent : file.relativePath)
                    .lineLimit(1).truncationMode(.middle)
            }.padding(.leading, min(CGFloat(row.depth * 14), model.sidebarWidth * 0.38))
        }
        .task(id: expanded(row)) {
            guard file.isDirectory, expanded(row) else { return }
            let result = await WorkspaceScanner.children(of: file.url, in: row.root)
            if !Task.isCancelled { children[file.url] = result }
        }
        .help(file.url.path)
        .accessibilityIdentifier((file.isDirectory ? "folder." : "file.") + file.relativePath)
        .contextMenu {
            if !file.isDirectory {
                Button("在新标签页打开") { model.openInNewTab(file.url) }
            }
            Button("在 Finder 中显示") { NSWorkspace.shared.activateFileViewerSelecting([file.url]) }
            Button("复制路径") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(file.url.path, forType: .string)
            }
            if file.isDirectory && row.depth == 0 {
                Divider()
                Button("移除文件夹") { workspace.remove(file.url) }
            }
        }
    }
}

private struct HistorySidebar: View {
    @ObservedObject var model: ReaderModel
    @Binding var position: SidebarPosition<URL>
    @Binding var filter: String
    let onNavigate: () -> Void
    @State private var confirmClear = false

    private func open(_ item: RecentDocument) {
        guard !model.recents.missingURLs.contains(item.url) else { return }
        position.cursor = item.id
        model.openRecent(item)
        onNavigate()
    }

    private func relocate(_ item: RecentDocument) {
        let picker = NSOpenPanel()
        picker.message = "重新定位 \(item.url.lastPathComponent)"
        picker.canChooseDirectories = false
        picker.allowsMultipleSelection = false
        guard picker.runModal() == .OK, let url = picker.url else { return }
        guard WorkspaceScanner.supports(url) else {
            model.showToast("请选择 Markdown、文本、日志或 Mermaid 文件", icon: "exclamationmark.triangle")
            return
        }
        model.recents.relocate(item, to: url)
    }

    var body: some View {
        let matches = model.recentDocuments.filter { filter.isEmpty || $0.url.path.localizedStandardContains(filter) }
        let groups = Dictionary(grouping: matches, by: \.group)
        let rows = RecentDocument.Group.allCases.flatMap { groups[$0] ?? [] }
        SidebarFilter(id: "history.filter", prompt: "筛选历史", text: $filter, request: model.sidebarFocusRequest,
                      rows: rows, position: $position, open: open, escape: model.toggleOutline)
            .padding(12)
        SidebarList(rows: rows, position: $position, open: open) { entry, focused in
            VStack(alignment: .leading, spacing: 0) {
                if groups[entry.group]?.first?.id == entry.id {
                    Text(entry.group.rawValue).font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary).padding(.leading, 4).frame(height: 30)
                }
                historyRow(entry, focused: focused)
            }
        }
        .overlay {
            if matches.isEmpty { Text(filter.isEmpty ? "暂无历史记录" : "没有匹配的记录").foregroundStyle(.secondary) }
        }
        Button("清除最近记录…") { confirmClear = true }
            .buttonStyle(.link).padding(.horizontal, 16).frame(height: 53)
            .disabled(model.recentDocuments.isEmpty)
            .accessibilityIdentifier("recent.clear")
            .task(id: model.recentDocuments.map(\.url)) { await model.recents.refreshMissing() }
            .alert("清除最近记录？", isPresented: $confirmClear) {
                Button("清除", role: .destructive, action: model.clearRecents)
                Button("取消", role: .cancel) {}
            } message: { Text("仅移除阅读历史，原始文件和图形缓存都会保留。") }
    }

    private func historyRow(_ item: RecentDocument, focused: Bool) -> some View {
        let missing = model.recents.missingURLs.contains(item.url)
        return SidebarButton(selected: item.url == model.openURL, focused: focused, height: 53, action: { open(item) }) {
            HStack(spacing: 7) {
                Image(systemName: missing ? "doc.badge.ellipsis" : "doc").foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 4) {
                        Text(item.url.lastPathComponent).truncationMode(.middle)
                        Spacer(minLength: 0)
                        Text(item.relativeTime).font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                    Text(missing ? "文件已移动 · \(item.parentDisplayPath)" : item.parentDisplayPath)
                        .font(.system(size: 11)).foregroundStyle(.secondary).truncationMode(.middle)
                }.lineLimit(1)
            }
        }
        .padding(.vertical, 2)
        .foregroundStyle(missing ? Color.secondary : Color.primary)
        .help(item.url.path).accessibilityIdentifier("history.\(item.url.lastPathComponent)")
        .contextMenu {
            Button("重新定位文件…") { relocate(item) }
            Button("在新标签页打开") { model.openInNewTab(item.url) }.disabled(missing)
            Button("在 Finder 中显示") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }.disabled(missing)
            Button("从最近记录移除") { model.removeRecent(item) }
        }
    }
}

private struct FolderSearchSidebar: View {
    @ObservedObject var model: ReaderModel
    @ObservedObject var workspace: WorkspaceFolderStore
    @Binding var position: SidebarPosition<String>
    @Binding var query: String
    @Binding var sensitive: Bool
    let onNavigate: () -> Void
    @State private var results: [FolderMatch] = []
    @State private var running = false

    private struct Request: Equatable {
        let query: String
        let sensitive: Bool
        let roots: [URL]
    }

    private func open(_ item: FolderMatch) {
        position.cursor = item.id
        model.openSearchResult(item.url, line: item.line, query: query)
        onNavigate()
    }

    var body: some View {
        let request = Request(query: query, sensitive: sensitive, roots: workspace.roots)
        let path = workspace.roots.map { ($0.path as NSString).abbreviatingWithTildeInPath }.joined(separator: "、")
        HStack(spacing: 6) {
            SidebarFilter(id: "folder.input", prompt: "查找内容", text: $query, request: model.sidebarFocusRequest,
                          rows: results, position: $position, open: open, escape: model.toggleOutline)
            Toggle("Aa", isOn: $sensitive).toggleStyle(.button).controlSize(.small)
                .help("区分大小写").accessibilityLabel("区分大小写")
        }.padding(12)
        if workspace.roots.isEmpty {
            Button("打开文件夹…", action: model.chooseFolder).buttonStyle(.link).padding(.horizontal, 16)
            Spacer()
        } else {
            VStack(alignment: .leading, spacing: 10) {
                Text(path).lineLimit(1).truncationMode(.middle).help(path)
                Text(running ? "查找中…" : "\(results.reduce(0) { $0 + $1.count }) 个匹配 · \(Set(results.map(\.url)).count) 份文件")
                    .fontWeight(.semibold).accessibilityIdentifier("folder.count")
            }.font(.system(size: 11)).foregroundStyle(.secondary).padding(.horizontal, 16).padding(.bottom, 12)
            SidebarList(rows: results, position: $position, open: open) { item, focused in
                SidebarButton(selected: focused, focused: false, height: 53, action: { open(item) }) {
                    HStack(spacing: 7) {
                        Image(systemName: "doc").foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.url.lastPathComponent).truncationMode(.middle)
                            Text(item.subtitle).font(.system(size: 11)).foregroundStyle(.secondary)
                        }.lineLimit(1)
                    }
                }
                .padding(.vertical, 2)
                .help("\(item.url.path) · \(item.subtitle)")
                .accessibilityIdentifier("folder.result.\(results.firstIndex { $0.id == item.id } ?? 0)")
            }
        }
        Button("清除搜索") { query = "" }
            .buttonStyle(.link).disabled(query.isEmpty).padding(.horizontal, 16).frame(height: 53)
            .accessibilityIdentifier("folder.clear")
            .onChange(of: request) { _, _ in model.clearFolderHit() }
            .task(id: request) {
                results = []
                running = !request.query.isEmpty && !request.roots.isEmpty
                guard running else { return }
                do { try await Task.sleep(for: .milliseconds(140)) } catch { return }
                _ = await FolderSearchEngine.search(request.query, roots: request.roots, caseSensitive: request.sensitive) { batch in
                    if !Task.isCancelled { results.append(contentsOf: batch) }
                }
                if !Task.isCancelled { running = false }
            }
    }
}
#endif
