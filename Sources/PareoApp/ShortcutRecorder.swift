#if os(macOS)
import AppKit
import SwiftUI

@MainActor final class ShortcutRecorder: ObservableObject {
    struct Warning {
        let message: String
        let replacement: Replacement?
    }

    struct Replacement {
        let target: ActionID
        let key: KeyboardShortcut
        let owners: [ActionID]
        let category: CommandCategory?
    }

    let registry: CommandRegistry
    @Published private(set) var recording: ActionID?
    @Published private(set) var warning: Warning?

    init(registry: CommandRegistry) { self.registry = registry }

    func start(_ action: ActionID) {
        guard action.category != nil else { return }
        warning = nil
        recording = action
    }

    func cancel() {
        if recording != nil { recording = nil }
        if warning != nil { warning = nil }
    }

    func receive(_ event: NSEvent) {
        guard recording != nil, event.type == .keyDown, !event.isARepeat else { return }
        if event.keyCode == 53 { cancel(); return }
        let flags = event.modifierFlags
        var modifiers = EventModifiers()
        if flags.contains(.control) { modifiers.insert(.control) }
        if flags.contains(.option) { modifiers.insert(.option) }
        if flags.contains(.shift) { modifiers.insert(.shift) }
        if flags.contains(.command) { modifiers.insert(.command) }

        // Ask the active keyboard layout for the base key, including shifted
        // punctuation. No US key-code table or characters from IME composition.
        let base = flags.contains(.shift) ? event.characters(byApplyingModifiers: []) : nil
        guard let value = base ?? event.charactersIgnoringModifiers,
              value.count == 1, let character = value.lowercased().first else {
            invalid()
            return
        }
        receive(KeyboardShortcut(KeyEquivalent(character), modifiers: modifiers))
    }

    func receive(_ key: KeyboardShortcut) {
        guard let target = recording else { return }
        if key.key == .escape { cancel(); return }
        do {
            try registry.assign(key, to: target)
            cancel()
        } catch CommandConflict.reserved {
            warning = Warning(message: "\(CommandRegistry.display(key)) 是系统保留键，不可覆盖。", replacement: nil)
        } catch CommandConflict.inUse {
            conflict(target, key, owners: registry.owners(for: target, assigning: key))
        } catch { invalid() }
    }

    private func invalid() {
        warning = Warning(message: "请使用带修饰键的组合或功能键。", replacement: nil)
    }

    private func conflict(_ target: ActionID, _ key: KeyboardShortcut, owners: [ActionID],
                          category: CommandCategory? = nil) {
        let names = owners.map { "「\($0.settingsTitle)」" }.joined(separator: "、")
        let replacement = Replacement(target: target, key: key, owners: owners, category: category)
        warning = Warning(message: "\(CommandRegistry.display(key)) 已被\(names)使用，不会静默覆盖。",
                          replacement: replacement)
        recording = nil
    }

    func replace() {
        guard let request = warning?.replacement else { return }
        // Revalidate after the user has read the warning. Another settings
        // window could have changed the action that would be displaced.
        let owners = registry.owners(for: request.target, assigning: request.key)
        let displaced = owners.filter { request.category == nil || $0.category != request.category }
        guard displaced == request.owners else {
            if let category = request.category { reset(category) }
            else { start(request.target); receive(request.key) }
            return
        }
        do {
            try registry.assign(request.key, to: request.target, replacingConflict: true)
            cancel()
            if let category = request.category { reset(category) }
        } catch { cancel() }
    }

    func reset(_ action: ActionID) {
        cancel()
        if registry.reset(action) != nil, let key = action.defaultShortcut {
            conflict(action, key, owners: registry.owners(for: action, assigning: key))
        }
    }

    func reset(_ category: CommandCategory) {
        cancel()
        if let conflict = registry.firstResetConflict(registry.actions(in: category)),
           let key = conflict.target.defaultShortcut {
            self.conflict(conflict.target, key, owners: conflict.owners, category: category)
        } else { registry.reset(category: category) }
    }
}

// Only mounted while recording. AppKit handles focus changes synchronously,
// including when the user clicks another field or leaves the Settings window.
struct ShortcutCapture: NSViewRepresentable {
    let recorder: ShortcutRecorder

    final class KeyView: NSView {
        weak var recorder: ShortcutRecorder?
        private var monitor: Any?
        var isMonitoring: Bool { monitor != nil }
        override var acceptsFirstResponder: Bool { true }

        isolated deinit { stop() }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { stop(); return }
            DispatchQueue.main.async { [weak self, weak window] in
                guard let self, let window, self.window === window, self.recorder?.recording != nil else { return }
                guard window.isKeyWindow, window.makeFirstResponder(self) else { self.recorder?.cancel(); return }
            }
        }

        override func becomeFirstResponder() -> Bool {
            guard super.becomeFirstResponder(), let window, recorder?.recording != nil else { return false }
            stop()
            let center = NotificationCenter.default
            for name in [NSWindow.didResignKeyNotification, NSWindow.willCloseNotification] {
                center.addObserver(self, selector: #selector(lostFocus), name: name, object: window)
            }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, let window = self.window, window.isKeyWindow,
                      event.window == nil || event.window === window, window.firstResponder === self,
                      let recorder = self.recorder, recorder.recording != nil else { return event }
                recorder.receive(event)
                if recorder.recording == nil { self.stop() }
                return nil
            }
            return true
        }

        override func resignFirstResponder() -> Bool {
            guard super.resignFirstResponder() else { return false }
            lostFocus()
            return true
        }

        @objc private func lostFocus() {
            stop()
            if recorder?.recording != nil { recorder?.cancel() }
        }

        func stop() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            NotificationCenter.default.removeObserver(self)
        }
    }

    func makeNSView(context: Context) -> KeyView {
        let view = KeyView()
        view.recorder = recorder
        return view
    }

    func updateNSView(_ view: KeyView, context: Context) {}
    static func dismantleNSView(_ view: KeyView, coordinator: Void) { view.stop() }
}
#endif
