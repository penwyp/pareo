#if os(macOS)
import AppKit
import SwiftUI

// Route text-system commands locally. The field editor gets first refusal for
// marked text, including Return and Esc during Chinese input.
final class ReaderTextField: NSTextField {
    var openTab: (() -> Void)?

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.type == .keyDown, event.keyCode == 36 || event.keyCode == 76,
           event.modifierFlags.intersection([.command, .option, .control, .shift]) == .command,
           let editor = currentEditor() as? NSTextView, !editor.hasMarkedText(), let openTab {
            openTab()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: super.intrinsicContentSize.height)
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { focus() }
    }
    func focus() {
        Task { @MainActor [weak self] in
            guard let self, let window, window.attachedSheet == nil else { return }
            window.makeFirstResponder(self)
        }
    }
}

struct ReaderInput: NSViewRepresentable {
    let id, prompt: String
    @Binding var text: String
    var request = 0
    var move: ((Int) -> Void)?
    var openTab: (() -> Void)?
    let submit: (Bool) -> Void
    let escape: () -> Void

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: ReaderInput
        init(_ parent: ReaderInput) { self.parent = parent }
        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField,
                  (field.currentEditor() as? NSTextView)?.hasMarkedText() != true else { return }
            parent.text = field.stringValue
        }
        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard !textView.hasMarkedText() else { return false }
            switch selector {
            case #selector(NSResponder.cancelOperation(_:)): parent.escape()
            case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)),
                 #selector(NSResponder.insertLineBreak(_:)):
                let flags = NSApp?.currentEvent?.modifierFlags ?? NSEvent.modifierFlags
                if flags.contains(.command), let openTab = parent.openTab { openTab() }
                else { parent.submit(flags.contains(.shift) || selector == #selector(NSResponder.insertLineBreak(_:))) }
            case #selector(NSResponder.moveDown(_:)), #selector(NSResponder.moveUp(_:)):
                guard let move = parent.move else { return false }
                move(selector == #selector(NSResponder.moveDown(_:)) ? 1 : -1)
            default: return false
            }
            return true
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeNSView(context: Context) -> ReaderTextField {
        let field = ReaderTextField()
        field.identifier = NSUserInterfaceItemIdentifier(id)
        field.setAccessibilityIdentifier(id)
        field.cell?.setAccessibilityIdentifier(id)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.usesSingleLineMode = true
        field.placeholderString = prompt
        field.setAccessibilityLabel(prompt)
        field.font = .systemFont(ofSize: id == "quick.input" ? 17 : 13)
        field.delegate = context.coordinator
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }
    func updateNSView(_ field: ReaderTextField, context: Context) {
        let needsFocus = context.coordinator.parent.request != request
        context.coordinator.parent = self
        field.openTab = openTab
        if field.stringValue != text, (field.currentEditor() as? NSTextView)?.hasMarkedText() != true {
            field.stringValue = text
        }
        if needsFocus { field.focus() }
    }
}

struct QuickOpenView: View {
    @ObservedObject var model: ReaderModel
    @ObservedObject private var workspace: WorkspaceFolderStore
    @StateObject private var index = QuickOpenIndex()
    @State private var input = ""
    @State private var selected = 0
    @State private var hovered: URL?

    init(model: ReaderModel) {
        self.model = model
        workspace = model.coordinator.workspace
    }

    private var terms: Binding<String> {
        Binding(get: { input }, set: { text in
            input = text
            selected = 0
            hovered = nil
            index.search(text)
        })
    }

    private func open(_ row: Int, newTab: Bool) {
        guard index.results.indices.contains(row) else { return }
        model.openQuickResult(index.results[row].url, newTab: newTab)
    }

    private func move(_ step: Int) {
        let count = index.results.count
        if count > 0 { selected = (selected + step + count) % count }
    }

    var body: some View {
        GeometryReader { proxy in
            let empty = index.results.isEmpty
            let height = min(empty ? 265 : 373, proxy.size.height - 20)
            ZStack(alignment: .top) {
                Color.clear.contentShape(Rectangle()).onTapGesture { model.commandPalette = false }
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                        ReaderInput(id: "quick.input", prompt: "快速打开", text: terms,
                                    move: move, openTab: { open(selected, newTab: true) },
                                    submit: { _ in open(selected, newTab: false) }, escape: model.handleEscape)
                            .frame(height: 30)
                        if index.isIndexing || index.isMatching {
                            ProgressView().controlSize(.small).accessibilityLabel("正在匹配文件名")
                        }
                    }
                    .padding(.horizontal, 12).frame(height: 44)
                    .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 7))
                    .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(Color.accentColor) }
                    Text("文件名匹配 · 当前文件夹 + 最近打开")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                        .padding(.leading, 8).frame(height: 38)
                    if empty { emptyState } else { results }
                    Divider()
                    HStack {
                        if empty {
                            Button("打开文档…  \(model.coordinator.commands.label(for: .open))") {
                                model.choose()
                            }.buttonStyle(.link)
                        } else {
                            Text("↑↓ 选择   ↩ 打开   ⌘↩ 新标签页")
                        }
                        Spacer()
                        Button("Esc 取消", action: model.handleEscape).buttonStyle(.plain)
                    }.font(.system(size: 12)).foregroundStyle(.secondary)
                        .padding(.horizontal, 8).frame(height: 43)
                    if !empty {
                        Text("只搜索已打开的位置，不扫描整台 Mac。")
                            .font(.system(size: 11)).foregroundStyle(.secondary)
                            .padding(.leading, 8).frame(height: 33)
                    }
                }
                .padding(.horizontal, 16).padding(.vertical, 13)
                .frame(width: min(650, proxy.size.width - 32), height: height)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(Color(nsColor: .separatorColor)) }
                .shadow(color: .black.opacity(0.16), radius: 16, y: 6)
                .padding(.top, min(66, (proxy.size.height - height) / 2))
            }
        }
        .task(id: workspace.roots) {
            await index.index(roots: workspace.roots, recents: model.recentDocuments,
                              openURLs: model.coordinator.openURLs)
        }
        .onChange(of: model.recentDocuments.map(\.url)) { _, _ in
            index.updateRecents(model.recentDocuments, openURLs: model.coordinator.openURLs)
            selected = 0
        }
        .onDisappear { index.cancel() }
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            if index.isIndexing || index.isMatching {
                Text("查找中…").foregroundStyle(.secondary)
            } else {
                Text("没有匹配的文档").font(.system(size: 17, weight: .semibold))
                    .accessibilityIdentifier("quick.empty")
                Text("检查文件名，或用「打开文档」选择其他位置。").foregroundStyle(.secondary)
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var results: some View {
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(spacing: 5) {
                    ForEach(Array(index.results.enumerated()), id: \.element.id) { i, item in
                        let highlight = i == selected ? Color.accentColor.opacity(0.15) :
                            Color.primary.opacity(hovered == item.url ? 0.06 : 0)
                        Button { model.clickQuickResult(item.url) } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "doc").foregroundStyle(.secondary)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(item.url.lastPathComponent).fontWeight(i == selected ? .semibold : .regular)
                                    Text((item.url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath)
                                        .font(.system(size: 11)).foregroundStyle(.secondary)
                                }.lineLimit(1).truncationMode(.middle)
                                Spacer()
                                if item.isOpen { Text("已打开").font(.caption).foregroundStyle(.secondary) }
                                if i == selected { Text("↩ 打开").font(.caption) }
                            }.padding(.horizontal, 10).frame(height: 53).contentShape(Rectangle())
                                .background(highlight, in: RoundedRectangle(cornerRadius: 6))
                        }
                        .buttonStyle(.plain).id(i).help(item.url.path)
                        .onHover { inside in
                            if inside { hovered = item.url }
                            else if hovered == item.url { hovered = nil }
                        }
                        .accessibilityAddTraits(i == selected ? .isSelected : [])
                        .accessibilityIdentifier("quick.item.\(i)")
                    }
                }
            }
            .onChange(of: selected) { _, value in reader.scrollTo(value) }
            .onChange(of: input) { _, _ in reader.scrollTo(0, anchor: .top) }
        }
    }
}

#endif
