#if os(macOS)
import SwiftUI
import AppKit
import PareoCore

extension Block {
    func diagramTitle(_ number: Int) -> String {
        let first = text.prefix(100).split(whereSeparator: \.isNewline).first ?? "Mermaid"
        return "图形 \(number) · \(first)"
    }
}

struct SwitcherItem {
    enum Action { case navigate(String), file(URL), paper(Paper), size(Double), width(Double) }
    let title, category, icon: String
    let action: Action
    init(_ title: String, _ category: String, _ icon: String, _ action: Action) {
        self.title = title
        self.category = category
        self.icon = icon
        self.action = action
    }
}

extension ReaderModel {
    func switcherItems(matching input: String) -> [SwitcherItem] {
        let term = input.trimmingCharacters(in: .whitespacesAndNewlines)
        var items: [SwitcherItem] = []
        func add(_ item: SwitcherItem, extra: @autoclosure () -> String = "") {
            if term.isEmpty || item.title.localizedStandardContains(term) ||
                item.category.localizedStandardContains(term) || extra().localizedStandardContains(term) {
                items.append(item)
            }
        }
        for heading in document?.headings ?? [] {
            add(.init(heading.text, "标题", "number", .navigate(heading.id)))
        }
        for (offset, block) in diagrams.enumerated() {
            add(.init(block.diagramTitle(offset + 1), "图形", "flowchart", .navigate(block.id)), extra: "Mermaid " + block.text)
        }
        for file in siblingFiles {
            add(.init(file.relativePath, "文件", file.icon, .file(file.url)))
        }
        for recent in recentDocuments {
            add(.init(recent.url.lastPathComponent, "最近", "clock", .file(recent.url)), extra: recent.url.path)
        }
        for paper in Paper.allCases {
            add(.init("纸张 · \(paper.rawValue)", "外观", "paintpalette", .paper(paper)), extra: "主题")
        }
        add(.init("放大字号", "外观", "plus.magnifyingglass", .size(1)))
        add(.init("缩小字号", "外观", "minus.magnifyingglass", .size(-1)))
        add(.init("重置字号", "外观", "textformat.size", .size(0)))
        for (name, width) in [("紧凑", 760.0), ("标准", 1000.0), ("全宽", 0.0)] {
            add(.init("阅读栏宽 · " + name, "外观", "text.alignleft", .width(width)))
        }
        return items
    }

    func perform(_ item: SwitcherItem) {
        commandPalette = false
        switch item.action {
        case .navigate(let id): navigate(id)
        case .file(let url): open(url)
        case .paper(let choice): defaults.set(choice.rawValue, forKey: "pareo.paper")
        case .size(let delta): if delta == 0 { resetFont() } else { changeFont(delta) }
        case .width(let width): defaults.set(width, forKey: "pareo.width")
        }
    }
}

// Route text-system commands locally. The field editor gets first refusal for
// marked text, including Return and Esc during Chinese input.
final class ReaderTextField: NSTextField {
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
                parent.submit(NSEvent.modifierFlags.contains(.shift) || selector == #selector(NSResponder.insertLineBreak(_:)))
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
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.usesSingleLineMode = true
        field.placeholderString = prompt
        field.font = .systemFont(ofSize: move == nil ? 13 : 17)
        field.delegate = context.coordinator
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }
    func updateNSView(_ field: ReaderTextField, context: Context) {
        let needsFocus = context.coordinator.parent.request != request
        context.coordinator.parent = self
        if field.stringValue != text, (field.currentEditor() as? NSTextView)?.hasMarkedText() != true {
            field.stringValue = text
        }
        if needsFocus { field.focus() }
    }
}

struct QuickSwitcherOverlay: View {
    @ObservedObject var model: ReaderModel
    let paper: Paper
    @State private var input = ""
    @State private var index = 0

    var body: some View {
        let items = model.switcherItems(matching: input)
        ZStack {
            Color.black.opacity(0.20).onTapGesture { model.commandPalette = false }
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    Image(systemName: "magnifyingglass").font(.title3).foregroundStyle(paper.secondaryInk)
                    ReaderInput(id: "quick.input", prompt: "跳转到标题、图形、文件，或搜索命令", text: $input,
                        move: { step in
                            if !items.isEmpty { index = (index + step + items.count) % items.count }
                        }, submit: { _ in
                            if items.indices.contains(index) { model.perform(items[index]) }
                        }, escape: model.handleEscape)
                        .frame(height: 28)
                }.padding(16)
                Divider()
                if items.isEmpty {
                    Text("没有找到匹配项").padding(32).foregroundStyle(paper.secondaryInk)
                } else {
                    ScrollViewReader { reader in
                        ScrollView {
                            LazyVStack(spacing: 2) {
                                ForEach(items.indices, id: \.self) { i in
                                    let item = items[i]
                                    Button { model.perform(item) } label: {
                                        HStack(spacing: 12) {
                                            Image(systemName: item.icon).frame(width: 18)
                                            Text(item.title).lineLimit(1).truncationMode(.middle)
                                            Spacer()
                                            Text(item.category).font(.caption).foregroundStyle(paper.secondaryInk)
                                            if i == index { Image(systemName: "return").font(.caption) }
                                        }.padding(.horizontal, 12).frame(height: 34)
                                            .background(paper.accent.opacity(i == index ? 0.13 : 0), in: RoundedRectangle(cornerRadius: 7))
                                            .contentShape(Rectangle())
                                    }.buttonStyle(.plain).id(i).accessibilityIdentifier("quick.item.\(i)")
                                }
                            }.padding(8)
                        }.frame(maxHeight: 340)
                            .onChange(of: index) { _, value in reader.scrollTo(value) }
                            .onChange(of: input) { _, _ in index = 0; reader.scrollTo(0, anchor: .top) }
                    }
                }
                Divider()
                Text("↑ ↓  选择      ↩  前往      esc  关闭")
                    .font(.caption).foregroundStyle(paper.secondaryInk)
                    .frame(maxWidth: .infinity, alignment: .trailing).padding(10)
            }.frame(maxWidth: 550).background(paper.elevatedSurface)
                .clipShape(RoundedRectangle(cornerRadius: 15))
                .shadow(color: .black.opacity(0.18), radius: 25, y: 12)
                .padding(24)
        }
    }
}

struct FloatingSearchBar: View {
    @ObservedObject var model: ReaderModel
    let paper: Paper

    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: "magnifyingglass").foregroundStyle(paper.secondaryInk)
            ReaderInput(id: "search.input", prompt: "查找文档", text: $model.query, request: model.focusRequest,
                        submit: { model.moveMatch($0 ? -1 : 1) }, escape: model.handleEscape)
                .frame(minWidth: 90, idealWidth: 160, maxWidth: 186, minHeight: 22, maxHeight: 22)
            if !model.query.isEmpty {
                Button { model.query = ""; model.beginSearch() } label: { Image(systemName: "xmark.circle.fill") }
                    .foregroundStyle(paper.secondaryInk).help("清空").accessibilityIdentifier("search.clear")
            }
            Text(model.matchCount).monospacedDigit().lineLimit(1).font(.callout)
                .foregroundStyle(model.hasNoMatches ? Color.red : paper.secondaryInk)
                .accessibilityIdentifier("search.count")
            Divider().frame(height: 14)
            ForEach([-1, 1], id: \.self) { step in
                Button { model.moveMatch(step) } label: { Image(systemName: step < 0 ? "chevron.up" : "chevron.down") }
                    .disabled(model.hitCount == 0)
                    .accessibilityIdentifier(step < 0 ? "search.previous" : "search.next")
                    .help(step < 0 ? "上一个 ⇧↩" : "下一个 ↩")
            }
            Button("完成", action: model.endSearch).foregroundStyle(paper.accent)
                .accessibilityIdentifier("search.done")
        }.buttonStyle(.plain).padding(.horizontal, 13).padding(.vertical, 9)
            .background(paper.elevatedSurface.opacity(0.72)).background(.regularMaterial)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(paper.border) }
            .shadow(color: .black.opacity(0.12), radius: 9, y: 4)
    }
}
#endif
