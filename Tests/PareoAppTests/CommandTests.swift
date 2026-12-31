#if os(macOS)
import SwiftUI
import Testing
import PareoCore
@testable import PareoApp

@MainActor struct CommandTests {
    @Test func keyboardContracts() throws {
        let suite = "pareo.commands." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let commands = CommandRegistry(defaults: defaults)

        for id in ActionID.allCases where id.category != nil {
            if let binding = commands.shortcut(for: id) {
                #expect(commands.conflict(for: id, assigning: binding) == nil)
            }
        }
        #expect(commands.shortcut(for: .quickOpen) == KeyboardShortcut("k"))
        #expect(commands.shortcut(for: .toggleSourcePreview) == KeyboardShortcut("r"))
        #expect(commands.menuShortcut(for: .toggleSourcePreview, enabled: true, textFocus: true) == KeyboardShortcut("r"))
        #expect(commands.shortcut(for: .reload) == KeyboardShortcut("r", modifiers: [.shift, .command]))
        #expect(commands.actions(in: .reading).contains(.theme) && commands.shortcut(for: .theme) == nil)
        #expect(!ActionID.allCases.contains { commands.shortcut(for: $0) == KeyboardShortcut("p") })
        #expect(commands.label(for: .focus) == "⇧⌘↩")
        #expect(commands.label(for: .copyPath) == "⌥⌘C")
        #expect(commands.actions(in: .diagram).count == 5)
        #expect(commands.conflict(for: .open, assigning: KeyboardShortcut("=")) == .inUse(.zoomIn))
        #expect(commands.conflict(for: .open, assigning: KeyboardShortcut("f")) == .inUse(.find))
        #expect(commands.conflict(for: .open, assigning: KeyboardShortcut("x", modifiers: [])) == .invalid)
        for key in [KeyEquivalent("Q"), "w", "h", "m", .tab, .space, "c", "z"] {
            #expect(commands.conflict(for: .open, assigning: KeyboardShortcut(key)) == .reserved)
        }
        #expect(CommandRegistry.isReserved(KeyboardShortcut("f", modifiers: [.control, .command])))
        #expect(CommandRegistry.isReserved(KeyboardShortcut("a", modifiers: [.control, .option])))
        #expect(throws: CommandConflict.reserved) {
            try commands.assign(KeyboardShortcut("q"), to: .quickOpen, replacingConflict: true)
        }
    }

    @Test func reassignRestoreAndPersist() throws {
        let suite = "pareo.commands." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let commands = CommandRegistry(defaults: defaults)
        #expect(throws: CommandConflict.inUse(.find)) {
            try commands.assign(KeyboardShortcut("f"), to: .quickOpen)
        }
        #expect(commands.label(for: .quickOpen) == "⌘K")
        try commands.assign(KeyboardShortcut("f"), to: .quickOpen, replacingConflict: true)
        #expect(CommandRegistry(defaults: defaults).shortcut(for: .find) == nil)
        try commands.assign(KeyboardShortcut("k"), to: .find)
        try commands.assign(KeyboardShortcut("b"), to: .back)
        var stored = try #require(defaults.dictionary(forKey: CommandRegistry.storageKey))
        stored["unknown.action"] = stored[ActionID.back.rawValue]
        stored[ActionID.reload.rawValue] = Data("bad binding".utf8)
        defaults.set(stored, forKey: CommandRegistry.storageKey)

        let restored = CommandRegistry(defaults: defaults)
        #expect(restored.help(.quickOpen) == "快速打开… ⌘F")
        #expect(restored.label(for: .find) == "⌘K")
        #expect(restored.label(for: .reload) == "⇧⌘R")
        #expect(restored.reset(.find) == .inUse(.quickOpen))
        #expect(restored.reset(category: .reading) == nil)
        #expect(!restored.isModified(.back))
        #expect(restored.isModified(.find))
        restored.resetAll()
        #expect(CommandRegistry(defaults: defaults).label(for: .quickOpen) == "⌘K")
    }

    @Test func localDiagnosticsReportSourceLocations() async {
        let source = "unsupported\nX --> Y"
        let malformed = Block(id: "diagram", kind: .diagram, line: 13, runs: [Run(source)])
        let document = ReadingDocument(url: nil, kind: .markdown, byteCount: source.utf8.count, blocks: [malformed])
        let report = await ReaderModel.diagnosticReport(document)
        #expect(report.contains("第 13 行"))
    }
}
#endif
