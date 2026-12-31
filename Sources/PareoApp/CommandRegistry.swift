#if os(macOS)
import SwiftUI

enum CommandCategory: String, CaseIterable, Identifiable {
    case file, reading, find, diagram, editing
    var id: Self { self }
    var title: String {
        switch self {
        case .file: "文件"
        case .reading: "阅读与导航"
        case .find: "查找"
        case .diagram: "图形"
        case .editing: "编辑"
        }
    }
}

// The raw value is the persistent identifier. Native commands have no editable category.
enum ActionID: String, CaseIterable, Identifiable {
    case about, settings, hide, hideOthers, quit
    case newWindow, newDocument, open, openFolder, quickOpen, recent, clearRecent, history, newTab, reopenTab
    case save, saveAs, reveal, copyPath, close
    case undo, redo, cut, copy, paste, selectAll, find, findNext, findPrevious, findFolder, goToLine, beginEdit, endEdit
    case toggleSidebar, outline, files, sidebarHistory, reading, source, split, toggleSourcePreview, zoomIn, zoomOut, actualSize
    case readingWidth, technicalWidth, fullWidth, theme, appearance, focus, fullScreen
    case back, forward, reload, beginning, end, pageUp, pageDown
    case diagramPin, diagramExpand, diagramFit, diagramSource, diagramCopy
    case minimize, zoomWindow, bringAllToFront, previousTab, nextTab
    case shortcutReference, diagnostics, help

    var id: Self { self }
    var title: String { spec.title }
    var category: CommandCategory? { spec.category }
    var defaultShortcut: KeyboardShortcut? { spec.shortcut }
    var settingsTitle: String { self == .find ? "查找本文档" : title }

    // These are the only pairs gated by opposite conditions in ReaderCommands.
    func canOverlap(_ other: ActionID) -> Bool {
        switch (self, other) {
        case (.beginEdit, .endEdit), (.endEdit, .beginEdit): false
        case (.beginning, _), (.end, _), (.pageUp, _), (.pageDown, _): other.category != .diagram
        case (_, .beginning), (_, .end), (_, .pageUp), (_, .pageDown): category != .diagram
        default: true
        }
    }

    private struct Spec {
        let title: String
        let category: CommandCategory?
        let shortcut: KeyboardShortcut?
        init(_ title: String, _ category: CommandCategory? = nil, _ key: KeyEquivalent? = nil,
             _ modifiers: EventModifiers = .command) {
            self.title = title
            self.category = category
            shortcut = key.map { KeyboardShortcut($0, modifiers: modifiers) }
        }
    }

    private var spec: Spec {
        switch self {
        case .about: .init("关于 Pareo")
        case .settings: .init("设置…", nil, ",")
        case .hide: .init("隐藏 Pareo", nil, "h")
        case .hideOthers: .init("隐藏其他", nil, "h", [.option, .command])
        case .quit: .init("退出 Pareo", nil, "q")
        case .newWindow: .init("新建窗口", .file, "n")
        case .newDocument: .init("新建文档", .file, "n", [.option, .command])
        case .open: .init("打开文档…", .file, "o")
        case .openFolder: .init("打开文件夹…", .file, "o", [.shift, .command])
        case .quickOpen: .init("快速打开…", .file, "k")
        case .recent: .init("最近打开")
        case .clearRecent: .init("清除最近记录…", .file)
        case .history: .init("浏览历史…", .file, "y", [.shift, .command])
        case .newTab: .init("在新标签页打开", .file, "t")
        case .reopenTab: .init("重新打开上个关闭标签", .file, "t", [.shift, .command])
        case .save: .init("保存", .file, "s")
        case .saveAs: .init("另存为…", .file, "s", [.shift, .command])
        case .reveal: .init("在 Finder 中显示", .file)
        case .copyPath: .init("复制路径", .file, "c", [.option, .command])
        case .close: .init("关闭", nil, "w")
        case .undo: .init("撤销", nil, "z")
        case .redo: .init("重做", nil, "z", [.shift, .command])
        case .cut: .init("剪切", nil, "x")
        case .copy: .init("复制", nil, "c")
        case .paste: .init("粘贴", nil, "v")
        case .selectAll: .init("全选", nil, "a")
        case .find: .init("查找…", .find, "f")
        case .findNext: .init("下一个匹配", .find, "g")
        case .findPrevious: .init("上一个匹配", .find, "g", [.shift, .command])
        case .findFolder: .init("在文件夹中查找…", .find, "f", [.shift, .command])
        case .goToLine: .init("跳至行…", .find, "l")
        case .beginEdit: .init("开始编辑", .editing)
        case .endEdit: .init("结束编辑", .editing)
        case .toggleSidebar: .init("显示或隐藏侧栏", .reading, "j")
        case .outline: .init("目录", .reading)
        case .files: .init("文件", .reading)
        case .sidebarHistory: .init("历史", .reading)
        case .reading: .init("阅读模式", .reading, "1")
        case .source: .init("源文模式", .reading, "2")
        case .split: .init("分栏预览", .reading, "3")
        case .toggleSourcePreview: .init("切换预览 / 源文", .reading, "r")
        case .zoomIn: .init("放大正文", .reading, "+")
        case .zoomOut: .init("缩小正文", .reading, "-")
        case .actualSize: .init("实际大小", .reading, "0")
        case .readingWidth: .init("阅读", .reading)
        case .technicalWidth: .init("技术", .reading)
        case .fullWidth: .init("全宽", .reading)
        case .theme: .init("阅读主题…", .reading)
        case .appearance: .init("阅读外观…", .reading)
        case .focus: .init("专注阅读", .reading, .return, [.shift, .command])
        case .fullScreen: .init("进入全屏", nil, "f", [.control, .command])
        case .back: .init("后退", .reading, "[")
        case .forward: .init("前进", .reading, "]")
        case .reload: .init("重读当前文件", .reading, "r", [.shift, .command])
        case .beginning: .init("文首", .reading, .upArrow)
        case .end: .init("文末", .reading, .downArrow)
        case .pageUp: .init("上一屏", .reading, .pageUp, [])
        case .pageDown: .init("下一屏", .reading, .pageDown, [])
        case .diagramPin: .init("固定图形", .diagram)
        case .diagramExpand: .init("放大查看", .diagram, .return)
        case .diagramFit: .init("适宽 / 100%", .diagram)
        case .diagramSource: .init("源文 / 图形", .diagram)
        case .diagramCopy: .init("复制图源", .diagram)
        case .minimize: .init("最小化", nil, "m")
        case .zoomWindow: .init("缩放")
        case .bringAllToFront: .init("全部置于顶层")
        case .previousTab: .init("显示上一个标签页", nil, .tab, [.control, .shift])
        case .nextTab: .init("显示下一个标签页", nil, .tab, .control)
        case .shortcutReference: .init("快捷键参考")
        case .diagnostics: .init("Markdown 与 Mermaid 诊断…")
        case .help: .init("Pareo 本地帮助")
        }
    }
}

enum CommandConflict: Error, Equatable {
    case reserved, invalid, inUse(ActionID)
}

@MainActor final class CommandRegistry: ObservableObject {
    private let defaults: UserDefaults
    static let storageKey = "pareo.shortcuts.v1"
    // An empty key represents an explicitly displaced binding. Absent IDs inherit defaults.
    private struct Binding: Codable, Equatable {
        let key: String
        let modifiers: Int

        init(_ shortcut: KeyboardShortcut?) {
            key = shortcut.map { String($0.key.character) } ?? ""
            modifiers = shortcut?.modifiers.rawValue ?? 0
        }
        var shortcut: KeyboardShortcut? {
            guard let character = key.first, key.count == 1 else { return nil }
            return KeyboardShortcut(KeyEquivalent(character), modifiers: EventModifiers(rawValue: modifiers))
        }
    }
    @Published private var overrides: [ActionID: Binding] = [:]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let saved = defaults.dictionary(forKey: Self.storageKey) ?? [:]
        for id in ActionID.allCases where id.category != nil {
            guard let data = saved[id.rawValue] as? Data,
                  let item = try? JSONDecoder().decode(Binding.self, from: data),
                  item.key.isEmpty || item.shortcut.map({ Self.validate($0) == nil }) == true else { continue }
            overrides[id] = item
        }
        // Resolve against the whole map so valid swaps survive relaunch. A discarded
        // assignment may reveal a default claimed by another item.
        while let id = ActionID.allCases.first(where: { id in
            guard let shortcut = overrides[id]?.shortcut else { return false }
            return conflict(for: id, assigning: shortcut) != nil
        }) { overrides.removeValue(forKey: id) }
    }

    func actions(in category: CommandCategory) -> [ActionID] { ActionID.allCases.filter { $0.category == category } }

    func shortcut(for id: ActionID) -> KeyboardShortcut? {
        if let binding = overrides[id] { return binding.shortcut }
        return id.defaultShortcut
    }

    func menuShortcut(for id: ActionID, enabled: Bool, textFocus: Bool = false) -> KeyboardShortcut? {
        guard let key = shortcut(for: id) else { return nil }
        // User bindings must leave text navigation, Option input and control
        // sequences to the field editor, even after an action is reassigned.
        if textFocus {
            switch key.key {
            case .upArrow, .downArrow, .leftArrow, .rightArrow, .home, .end,
                 .pageUp, .pageDown, .delete, .deleteForward: return nil
            default:
                let scalar = key.key.character.unicodeScalars.first?.value ?? 0
                if !key.modifiers.contains(.command) && !(0xF704...0xF726).contains(scalar) { return nil }
            }
        }
        // A disabled menu item must not shadow its active sibling.
        if !enabled && ActionID.allCases.contains(where: { other in
            !other.canOverlap(id) && shortcut(for: other).map(Self.canonical) == Self.canonical(key)
        }) { return nil }
        return key
    }

    func label(for id: ActionID) -> String { shortcut(for: id).map(Self.display) ?? "—" }
    func help(_ id: ActionID) -> String {
        guard let shortcut = shortcut(for: id) else { return id.title }
        return id.title + " " + Self.display(shortcut)
    }

    nonisolated static func display(_ shortcut: KeyboardShortcut) -> String {
        var result = ""
        if shortcut.modifiers.contains(.control) { result += "⌃" }
        if shortcut.modifiers.contains(.option) { result += "⌥" }
        if shortcut.modifiers.contains(.shift) { result += "⇧" }
        if shortcut.modifiers.contains(.command) { result += "⌘" }
        switch shortcut.key {
        case .return: result += "↩"
        case .tab: result += "⇥"
        case .space: result += "空格"
        case .upArrow: result += "↑"
        case .downArrow: result += "↓"
        case .leftArrow: result += "←"
        case .rightArrow: result += "→"
        case .pageUp: result += "⇞"
        case .pageDown: result += "⇟"
        case .delete: result += "⌫"
        case .deleteForward: result += "⌦"
        case .home: result += "↖"
        case .end: result += "↘"
        default:
            let key = shortcut.key.character
            if let scalar = key.unicodeScalars.first, (0xF704...0xF726).contains(scalar.value) {
                result += "F\(scalar.value - 0xF704 + 1)"
            } else { result += key.uppercased() }
        }
        return result
    }

    static func isReserved(_ shortcut: KeyboardShortcut) -> Bool {
        let normalized = canonical(shortcut)
        let key = normalized.key, flags = normalized.modifiers
        if key == .escape || key == .tab || key.character == "\u{19}" ||
            flags.isSuperset(of: [.control, .option]) { return true }
        if flags.contains(.command) && key.character == "\u{F708}" { return true } // VoiceOver, ⌘F5
        if flags.contains(.command) && (key == .space || key == "`" || key == "q") { return true }
        if flags.isSuperset(of: [.shift, .command]) && "3456".contains(key.character) { return true }
        if flags == [.option, .command] && (key == "w" || key == "m") { return true }
        return ActionID.allCases.contains { $0.category == nil && $0.defaultShortcut == normalized }
    }

    private static func validate(_ shortcut: KeyboardShortcut) -> CommandConflict? {
        if isReserved(shortcut) { return .reserved }
        guard shortcut.modifiers.isSubset(of: [.control, .option, .shift, .command]),
              shortcut.key.character != "\0" else { return .invalid }
        if shortcut.modifiers.intersection([.control, .option, .command]).isEmpty {
            let key = shortcut.key
            let code = key.character.unicodeScalars.first?.value ?? 0
            guard key == .pageUp || key == .pageDown || (0xF704...0xF726).contains(code) else { return .invalid }
        }
        return nil
    }

    private static func canonical(_ shortcut: KeyboardShortcut) -> KeyboardShortcut {
        // The two zoom-in equivalents share the same command even on a US keyboard.
        if (shortcut.key == "=" || shortcut.key == "+"),
           shortcut.modifiers.subtracting(.shift) == .command {
            return KeyboardShortcut("+")
        }
        if let lower = shortcut.key.character.lowercased().first {
            return KeyboardShortcut(KeyEquivalent(lower), modifiers: shortcut.modifiers)
        }
        return shortcut
    }

    func conflict(for id: ActionID, assigning shortcut: KeyboardShortcut) -> CommandConflict? {
        guard id.category != nil else { return .reserved }
        if let issue = Self.validate(shortcut) { return issue }
        return owners(for: id, assigning: shortcut).first.map(CommandConflict.inUse)
    }

    func owners(for id: ActionID, assigning shortcut: KeyboardShortcut) -> [ActionID] {
        let candidate = Self.canonical(shortcut)
        return ActionID.allCases.filter { other in
            guard other != id, id.canOverlap(other), let bound = self.shortcut(for: other) else { return false }
            return Self.canonical(bound) == candidate
        }
    }

    func assign(_ shortcut: KeyboardShortcut, to id: ActionID, replacingConflict: Bool = false) throws {
        var updated = overrides
        if let issue = conflict(for: id, assigning: shortcut) {
            guard replacingConflict, case .inUse = issue else { throw issue }
            for other in owners(for: id, assigning: shortcut) {
                updated[other] = other.defaultShortcut == nil ? nil : Binding(nil)
            }
        }
        updated[id] = Self.canonical(shortcut) == id.defaultShortcut.map(Self.canonical) ? nil : Binding(shortcut)
        commit(updated)
    }

    func isModified(_ id: ActionID) -> Bool { overrides[id] != nil }
    @discardableResult func reset(_ id: ActionID) -> CommandConflict? { reset([id]) }
    @discardableResult func reset(category: CommandCategory) -> CommandConflict? { reset(actions(in: category)) }
    func resetAll() { commit([:]) }

    func firstResetConflict(_ ids: [ActionID]) -> (target: ActionID, owners: [ActionID])? {
        for id in ids {
            guard let key = id.defaultShortcut else { continue }
            let external = owners(for: id, assigning: key).filter { !ids.contains($0) }
            if !external.isEmpty { return (id, external) }
        }
        return nil
    }

    private func reset(_ ids: [ActionID]) -> CommandConflict? {
        if let owner = firstResetConflict(ids)?.owners.first { return .inUse(owner) }
        commit(overrides.filter { !ids.contains($0.key) })
        return nil
    }

    private func commit(_ updated: [ActionID: Binding]) {
        var saved: [String: Data] = [:]
        for (id, value) in updated { saved[id.rawValue] = try? JSONEncoder().encode(value) }
        defaults.set(saved, forKey: Self.storageKey)
        overrides = updated
    }
}
#endif
