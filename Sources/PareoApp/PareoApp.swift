#if os(macOS)
import SwiftUI
import AppKit

@main struct PareoApp: App {
    @NSApplicationDelegateAdaptor(PareoApplicationDelegate.self) private var delegate
    private let defaults: UserDefaults
    private let cache: DiagramCache
    private let coordinator: SessionCoordinator

    init() {
        NSWindow.allowsAutomaticWindowTabbing = true
        let initialURL = Self.launchURL(Array(CommandLine.arguments.dropFirst()))
        let environment = ProcessInfo.processInfo.environment
        defaults = environment["PAREO_E2E_DEFAULTS_SUITE"].flatMap(UserDefaults.init(suiteName:)) ?? .standard
        cache = environment["PAREO_E2E_CACHE_DIR"].map {
            DiagramCache(directory: URL(fileURLWithPath: $0, isDirectory: true),
                         beforeRender: { await E2ERunner.renderGate.wait() })
        } ?? .shared
        coordinator = SessionCoordinator(defaults: defaults, cache: cache, initialURL: initialURL)
        coordinator.waitingForLaunchFiles = true
        delegate.coordinator = coordinator
        if environment["PAREO_E2E_SCENARIO"] != nil {
            E2ERunner.start(coordinator: coordinator)
        }
    }

    static func launchURL(_ arguments: [String]) -> URL? {
        var args = arguments.makeIterator()
        while let value = args.next() {
            switch value {
            case "-ApplePersistenceIgnoreState", "-AppleLanguages", "-AppleLocale", "-NSDocumentRevisionsDebugMode":
                _ = args.next()
            case "--": return args.next().map { URL(fileURLWithPath: $0) }
            default:
                if value.hasPrefix("-") || value.isEmpty { continue }
                return URL(fileURLWithPath: value)
            }
        }
        return nil
    }

    var body: some Scene {
        WindowGroup(id: "reader", for: UUID.self) { $id in
            ReaderScene(coordinator: coordinator, id: id)
                .frame(minWidth: 560, minHeight: 420)
        }
        // ReaderWindowDelegate replaces SwiftUI's window delegate. Route Finder
        // events through the app delegate without spawning empty reader scenes.
        .handlesExternalEvents(matching: [])
        .defaultSize(width: 1280, height: 840)
        .windowToolbarStyle(.unified)
        .commands { ReaderCommands(coordinator: coordinator) }

        Settings { ReaderSettings(coordinator: coordinator) }
    }
}
private struct ReaderScene: View {
    let coordinator: SessionCoordinator
    let id: UUID?
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        ReaderWindow(coordinator: coordinator, id: id)
            .onAppear {
                coordinator.presentWindow = { [openWindow] in openWindow(id: "reader", value: $0) }
            }
    }
}
#else
import Foundation
@main struct UnsupportedApp { static func main() { print("Pareo App requires macOS.") } }
#endif
