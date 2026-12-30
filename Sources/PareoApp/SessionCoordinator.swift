#if os(macOS)
import AppKit
import Combine
import SwiftUI

/// All views of a file share this identity. An editor can attach its buffer
/// here without sharing a reader's anchor, selection or appearance.
@MainActor final class CanonicalDocument {
    let url: URL
    weak var buffer: (any DocumentBuffer)?
    init(url: URL) { self.url = url }
}

@MainActor protocol DocumentBuffer: AnyObject {
    var isDirty: Bool { get }
}

@MainActor final class SessionCoordinator: ObservableObject {
    let defaults: UserDefaults
    let cache: DiagramCache
    let preferences: PreferencesStore
    let recents: RecentDocumentsStore
    let workspace = WorkspaceFolderStore()
    let closedTabs = ClosedTabsStore()
    let commands: CommandRegistry
    @Published var settingsPane = SettingsPane.general

    private var initialURL: URL?
    private var didLaunch = false
    var waitingForLaunchFiles = false
    private let sessions = NSHashTable<ReaderModel>.weakObjects()
    private let documents = NSMapTable<NSURL, CanonicalDocument>.strongToWeakObjects()
    private var subscriptions = Set<AnyCancellable>()
    private var pending: [UUID: ReaderModel] = [:]
    private var hostedWindows: [UUID: NSWindow] = [:]
    var presentWindow: ((UUID) -> Void)?

    init(defaults: UserDefaults = .standard, cache: DiagramCache = .shared, initialURL: URL? = nil) {
        self.defaults = defaults
        self.cache = cache
        self.initialURL = initialURL
        preferences = PreferencesStore(defaults: defaults)
        recents = RecentDocumentsStore(defaults: defaults, limit: preferences.recentLimit)
        commands = CommandRegistry(defaults: defaults)
        preferences.$recentLimit.filter { PreferencesStore.recentLimits.contains($0) }.removeDuplicates().sink { [weak recents] limit in
            recents?.limit = limit
        }.store(in: &subscriptions)
    }

    func consumeLaunchURL() -> URL? {
        defer { initialURL = nil }
        return initialURL
    }

    /// Only the first implicit scene may restore. Explicit windows are
    /// represented by queued session IDs, never by a shared "next URL".
    func session(for id: UUID? = nil) -> ReaderModel {
        if let id, let requested = pending.removeValue(forKey: id) { return requested }
        let model = ReaderModel(coordinator: self)
        guard !didLaunch else {
            model.showEmptyOpen = true
            return model
        }
        didLaunch = true
        if let url = consumeLaunchURL() {
            model.open(url)
        } else {
            model.prepareStartup()
        }
        return model
    }

    func canonicalDocument(for url: URL) -> CanonicalDocument {
        let key = canonicalDocumentURL(url)
        if let existing = documents.object(forKey: key as NSURL) { return existing }
        let document = CanonicalDocument(url: key)
        documents.setObject(document, forKey: key as NSURL)
        return document
    }

    var openSessions: [ReaderModel] { sessions.allObjects }
    var openURLs: Set<URL> { Set(openSessions.compactMap { $0.canonicalDocument?.url }) }

    func register(_ session: ReaderModel) { sessions.add(session) }

    func existingSession(for url: URL, excluding owner: ReaderModel? = nil) -> ReaderModel? {
        let key = canonicalDocumentURL(url)
        return openSessions.first {
            $0 !== owner && ($0.pendingURL.map(canonicalDocumentURL) ?? $0.canonicalDocument?.url) == key
        }
    }

    func close(_ session: ReaderModel) {
        guard sessions.contains(session) else { return }
        sessions.remove(session)
        session.finishReading()
        if let url = session.openURL {
            closedTabs.push(url, anchor: session.anchor, heading: session.position.activeHeadingTitle,
                            line: session.sourceLine)
            if openSessions.allSatisfy({ $0.openURL == nil }) {
                defaults.set(true, forKey: "pareo.closedLastDocument")
            }
        }
        session.window = nil
        hostedWindows.removeValue(forKey: session.id)
    }

    func newDocument() {
        guard preferences.allowEditing else { return }
        newWindow().makeUntitled()
    }

    func confirmTermination(_ reply: @escaping (Bool) -> Void) {
        // Recheck before replying: a different window may have changed while
        // a sheet was open. A cancelled quit keeps previously declined drafts.
        func next(_ approved: [UUID: UUID]) {
            guard let model = openSessions.first(where: {
                $0.isComposing || $0.editPrompt != nil || ($0.isDirty && approved[$0.id] != $0.editRevision)
            }) else { reply(true); return }
            let edit = model.editRevision, id = model.id
            model.activate()
            model.confirmChanges { proceed in
                guard proceed else { reply(false); return }
                var decisions = approved
                decisions[id] = edit
                next(decisions)
            }
        }
        next([:])
    }

    @discardableResult func newWindow() -> ReaderModel { createSession(tabOf: nil) }

    @discardableResult func newTab(from reader: ReaderModel?) -> ReaderModel {
        createSession(tabOf: reader)
    }

    private func createSession(tabOf parent: ReaderModel?) -> ReaderModel {
        let model = ReaderModel(coordinator: self)
        model.showEmptyOpen = true
        model.tabParent = parent?.window
        model.requestsSeparateWindow = parent == nil
        if let presentWindow {
            pending[model.id] = model
            presentWindow(model.id)
        } else {
            // An embedded reader (including an NSHostingController host)
            // doesn't have SwiftUI's WindowGroup environment.
            let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1280, height: 840),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable],
                                  backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            hostedWindows[model.id] = window
            window.contentViewController = NSHostingController(rootView: ReaderWindow(model: model)
                .frame(minWidth: 560, minHeight: 420))
            window.setContentSize(NSSize(width: 1280, height: 840))
            window.center()
            window.orderFrontRegardless()
        }
        return model
    }

    func reopenClosedTab(from reader: ReaderModel?) {
        guard let entry = closedTabs.pop() else { return }
        newTab(from: reader).openInPlace(entry.url, restore: entry)
    }

    func open(_ urls: [URL], from source: ReaderModel, preserveCurrent: Bool) {
        var useSource = !preserveCurrent || (source.document == nil && !source.busy)
        for url in urls {
            if preferences.sameFileBehavior == .reuse, let existing = existingSession(for: url) {
                existing.activate()
                if existing === source { useSource = false }
                continue
            }
            if useSource {
                source.openInPlace(url)
                useSource = false
            } else {
                let reader = preferences.multipleFileBehavior == .tabs ? newTab(from: source) : newWindow()
                reader.openInPlace(url)
            }
        }
    }

    func attach(_ window: NSWindow, to session: ReaderModel) {
        guard session.window !== window else { return }
        register(session)
        session.window = window
        session.windowGuard = ReaderWindowDelegate(window: window, model: session)
        window.isDocumentEdited = session.isDirty
        session.windowGuard?.show(session.editPrompt)
        window.tabbingIdentifier = "pareo.reader"
        window.tabbingMode = .automatic
        window.isRestorable = false
        window.representedURL = session.openURL
        let parent = session.tabParent
        session.tabParent = nil
        guard parent != nil || session.requestsSeparateWindow else { return }
        session.requestsSeparateWindow = false
        DispatchQueue.main.async { [weak window, weak parent] in
            guard let window else { return }
            if let parent, parent !== window {
                if parent.tabbedWindows?.contains(window) != true {
                    parent.addTabbedWindow(window, ordered: .above)
                }
                window.tabGroup?.selectedWindow = window
            } else if (window.tabbedWindows?.count ?? 0) > 1 {
                window.moveTabToNewWindow(nil)
            }
        }
    }
}
#endif
