#if os(macOS)
import AppKit
import SwiftUI
import Testing
@testable import PareoApp

@MainActor @Suite(.serialized)
struct WaveCShortcutTests {
    private func withRegistry(_ test: (CommandRegistry, ShortcutRecorder, UserDefaults) throws -> Void) throws {
        let suite = "pareo.shortcuts." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let registry = CommandRegistry(defaults: defaults)
        try test(registry, ShortcutRecorder(registry: registry), defaults)
    }

    @Test func reservedInvalidAndEscapeNeverReplaceBindings() throws {
        try withRegistry { registry, recorder, _ in
            recorder.start(.quickOpen)
            let denied: [KeyboardShortcut] = [
                .init("q"), .init("w"), .init("h"), .init("m"), .init(.tab),
                .init("h", modifiers: [.option, .command]), .init("f", modifiers: [.control, .command]),
                .init("o", modifiers: [.option, .control]), .init(KeyEquivalent("\u{F708}")),
                .init("a", modifiers: []), .init("B", modifiers: .shift)
            ]
            for key in denied {
                recorder.receive(key)
                #expect(recorder.warning != nil && recorder.warning?.replacement == nil)
                recorder.replace()
                #expect(!registry.isModified(.quickOpen))
            }
            recorder.receive(KeyboardShortcut(.escape, modifiers: []))
            #expect(recorder.recording == nil && recorder.warning == nil)
            #expect(registry.label(for: .quickOpen) == "⌘K")
            recorder.start(.quickOpen)
            recorder.receive(KeyboardShortcut(KeyEquivalent("\u{F70C}"), modifiers: []))
            #expect(registry.label(for: .quickOpen) == "F9")
        }
    }

    @Test func nativeInputAndFocusLifecycle() throws {
        try withRegistry { registry, recorder, _ in
            _ = NSApplication.shared
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 240, height: 80),
                                  styleMask: .titled, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            defer { window.close() }
            let target = ShortcutCapture.KeyView()
            target.recorder = recorder
            window.contentView = target
            #expect(!target.isMonitoring)
            recorder.start(.find)
            try #require(window.makeFirstResponder(target))
            #expect(target.isMonitoring)
            #expect(window.makeFirstResponder(nil))
            #expect(!target.isMonitoring && recorder.recording == nil)
            recorder.start(.find)
            try #require(window.makeFirstResponder(target))
            NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: window)
            #expect(!target.isMonitoring && recorder.recording == nil)

            recorder.start(.find)
            let input = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero,
                modifierFlags: [.command, .option], timestamp: 0, windowNumber: window.windowNumber,
                context: nil, characters: "本", charactersIgnoringModifiers: "b", isARepeat: false, keyCode: 11))
            recorder.receive(input)
            #expect(registry.label(for: .find) == "⌥⌘B")
            recorder.start(.find)
            let esc = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                timestamp: 0, windowNumber: window.windowNumber, context: nil,
                characters: "\u{1B}", charactersIgnoringModifiers: "\u{1B}", isARepeat: false, keyCode: 53))
            recorder.receive(esc)
            #expect(recorder.recording == nil && registry.label(for: .find) == "⌥⌘B")
        }
    }

    @Test func inlineWarningReplaceRestartAndRestore() throws {
        try withRegistry { registry, recorder, defaults in
            recorder.start(.quickOpen)
            recorder.receive(KeyboardShortcut("f"))
            #expect(recorder.warning?.message == "⌘F 已被「查找本文档」使用，不会静默覆盖。")
            recorder.cancel()
            #expect(!registry.isModified(.find) && !registry.isModified(.quickOpen))
            recorder.start(.quickOpen)
            recorder.receive(KeyboardShortcut("f"))
            recorder.replace()
            #expect(registry.help(.quickOpen) == "快速打开… ⌘F")
            #expect(registry.menuShortcut(for: .quickOpen, enabled: true) == KeyboardShortcut("f"))
            #expect(registry.shortcut(for: .find) == nil)
            var saved = try #require(defaults.dictionary(forKey: CommandRegistry.storageKey))
            saved["retired.command"] = saved[ActionID.quickOpen.rawValue]
            defaults.set(saved, forKey: CommandRegistry.storageKey)
            let reloaded = CommandRegistry(defaults: defaults)
            #expect(reloaded.label(for: .quickOpen) == "⌘F" && reloaded.shortcut(for: .find) == nil)

            recorder.reset(ActionID.find)
            #expect(recorder.warning?.replacement?.owners == [.quickOpen])
            recorder.cancel()
            recorder.reset(CommandCategory.find)
            #expect(recorder.warning?.replacement?.category == .find)
            recorder.replace()
            #expect(registry.label(for: .find) == "⌘F" && !registry.isModified(.find))
            recorder.reset(.quickOpen)
            #expect(registry.label(for: .quickOpen) == "⌘K")
            try registry.assign(.init("b"), to: .back)
            try registry.assign(.init("p"), to: .diagramPin)
            recorder.reset(CommandCategory.reading)
            #expect(!registry.isModified(.back) && registry.isModified(.diagramPin))
            let preferences = PreferencesStore(defaults: defaults)
            preferences.defaultPaper = .githubDark
            preferences.allowExplicitEditing = false
            preferences.syncScroll = false
            registry.resetAll()
            #expect(CommandRegistry(defaults: defaults).shortcut(for: .diagramPin) == nil)
            let retained = PreferencesStore(defaults: defaults)
            #expect(retained.defaultPaper == .githubDark && !retained.allowEditing && !retained.syncScrolling)
        }
    }

    @Test func exclusiveScopesAndConcurrentReassignment() throws {
        try withRegistry { registry, recorder, defaults in
            let key = KeyboardShortcut("b")
            try registry.assign(key, to: .pageUp)
            try registry.assign(key, to: .diagramCopy)
            let reloaded = CommandRegistry(defaults: defaults)
            #expect(reloaded.menuShortcut(for: .diagramCopy, enabled: false) == nil)
            #expect(reloaded.menuShortcut(for: .pageUp, enabled: true) == key)
            #expect(reloaded.menuShortcut(for: .pageUp, enabled: false) == nil)
            #expect(reloaded.menuShortcut(for: .diagramCopy, enabled: true) == key)

            recorder.start(.open)
            recorder.receive(key)
            #expect(recorder.warning?.replacement?.owners == [.pageUp, .diagramCopy])
            try registry.assign(key, to: .save, replacingConflict: true)
            recorder.replace()
            #expect(recorder.warning?.replacement?.owners == [.save])
            #expect(registry.shortcut(for: .save) == key && !registry.isModified(.open))
            recorder.replace()
            #expect(registry.shortcut(for: .open) == key && registry.shortcut(for: .save) == nil)
            #expect(!registry.isModified(.diagramCopy))

            try registry.assign(.init("e"), to: .beginEdit)
            try registry.assign(.init("e"), to: .endEdit)
            #expect(registry.menuShortcut(for: .beginEdit, enabled: false) == nil)
            #expect(registry.menuShortcut(for: .endEdit, enabled: true) == KeyboardShortcut("e"))

            try registry.assign(.init("="), to: .zoomIn)
            #expect(!registry.isModified(.zoomIn))
            try registry.assign(.init(.leftArrow, modifiers: .option), to: .quickOpen)
            #expect(registry.menuShortcut(for: .quickOpen, enabled: true, textFocus: true) == nil)
            try registry.assign(.init("a", modifiers: .option), to: .quickOpen)
            #expect(registry.menuShortcut(for: .quickOpen, enabled: true, textFocus: true) == nil)
            #expect(registry.menuShortcut(for: .find, enabled: true, textFocus: true) == KeyboardShortcut("f"))
        }
    }

    @Test func settingsSearchReplaceAndRestoreInNativeWindow() async throws {
        _ = NSApplication.shared
        let suite = "pareo.shortcuts.ui." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        let coordinator = SessionCoordinator(defaults: defaults)
        coordinator.settingsPane = .shortcuts
        let recorder = ShortcutRecorder(registry: coordinator.commands)
        recorder.start(.quickOpen)
        recorder.receive(KeyboardShortcut("f"))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 716, height: 680),
                              styleMask: .titled, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer {
            window.contentViewController = nil
            window.close()
            defaults.removePersistentDomain(forName: suite)
        }
        window.contentViewController = NSHostingController(rootView:
            ReaderSettings(coordinator: coordinator, recorder: recorder).environment(\.accessibilityEnabled, true))
        window.orderFrontRegardless()
        func press(_ id: String) async throws {
            let deadline = ContinuousClock.now.advanced(by: .seconds(3))
            while ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(80))
                window.contentView?.layoutSubtreeIfNeeded()
                if ReaderAccessibility.press("settings.shortcuts." + id, in: window) { return }
            }
            Issue.record("找不到快捷键控件 \(id)")
        }
        try await press("replace")
        #expect(coordinator.commands.label(for: .quickOpen) == "⌘F")
        func searchField(_ view: NSView) -> NSTextField? {
            if let field = view as? NSTextField, field.isEditable { return field }
            for child in view.subviews {
                if let result = searchField(child) { return result }
            }
            return nil
        }
        let content = try #require(window.contentView)
        let field = try #require(searchField(content))
        func search(_ query: String) throws {
            try #require(window.makeFirstResponder(field))
            let editor = try #require(field.currentEditor() as? NSTextView)
            editor.selectAll(nil)
            editor.insertText(query, replacementRange: editor.selectedRange())
        }
        try search("⌘F")
        try await press("restore.quickOpen")
        #expect(coordinator.commands.label(for: .quickOpen) == "⌘K")
        try search("查找本文档")
        try await press("reset.find")
        #expect(coordinator.commands.label(for: .find) == "⌘F")
    }
}
#endif
