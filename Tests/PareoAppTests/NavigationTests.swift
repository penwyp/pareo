#if os(macOS)
import Foundation
import Testing
@testable import PareoApp

@MainActor struct NavigationTests {
    @Test func migrateURLOnlyRecentsAndRelocateWithoutDeletingFiles() async throws {
        let suite = "pareo.recents." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(suite, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        let missing = root.appendingPathComponent("old.md")
        let replacement = root.appendingPathComponent("new.md")
        try "正文".write(to: replacement, atomically: true, encoding: .utf8)
        let old = try JSONEncoder().encode([["url": missing], ["url": replacement]])
        defaults.set(old, forKey: "pareo.recents")
        let store = RecentDocumentsStore(defaults: defaults)
        #expect(store.documents.map(\.url) == [missing, replacement])
        let first = try #require(store.documents.first)
        await store.refreshMissing()
        #expect(store.missingURLs.contains(first.url) && first.group == .earlier)
        store.updatePosition(missing, anchor: "A", heading: "第一章", line: 42)
        store.relocate(first, to: replacement)
        #expect(store.documents.count == 1)
        store.add(replacement)
        let restored = RecentDocumentsStore(defaults: defaults)
        await restored.refreshMissing()
        let current = try #require(restored.entry(for: replacement))
        #expect(!restored.missingURLs.contains(current.url) && current.group == .today)
        #expect(current.lastAnchorID == "A" && current.lastHeadingTitle == "第一章" && current.lastSourceLine == 42)
        store.clear()
        #expect(RecentDocumentsStore(defaults: defaults).documents.isEmpty)
        #expect(try String(contentsOf: replacement, encoding: .utf8) == "正文")
    }

    @Test func workspaceScopesTreeQuickOpenAndFolderSearch() async throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let root = base.appendingPathComponent("allowed", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let fm = FileManager.default
        for path in ["allowed/docs/v1", "allowed/.git", "allowed/node_modules", "elsewhere"] {
            try fm.createDirectory(at: base.appendingPathComponent(path), withIntermediateDirectories: true)
        }
        for name in ["allowed/docs/v1/guide.md", "allowed/guide.md", "allowed/.git/secret.md",
                     "allowed/node_modules/package.md", "allowed/file.bin", "elsewhere/private.md"] {
            try "# 导航\r\n\r\nPareo pareo".write(to: base.appendingPathComponent(name), atomically: true, encoding: .utf8)
        }
        try fm.createSymbolicLink(at: root.appendingPathComponent("escape"), withDestinationURL: base.appendingPathComponent("elsewhere"))
        let store = WorkspaceFolderStore()
        #expect(!store.add(URL(fileURLWithPath: "/")))
        #expect(store.add(root))
        #expect(store.add(root))
        #expect(store.roots == [root])
        let children = await WorkspaceScanner.children(of: root, in: root)
        #expect(Set(children.map(\.relativePath)) == ["docs", "guide.md"])
        let files = await WorkspaceScanner.scan(root)
        #expect(Set(files.map(\.relativePath)) == ["docs/v1/guide.md", "guide.md"])
        let escaped = await WorkspaceScanner.children(of: root.appendingPathComponent("escape"), in: root)
        #expect(escaped.isEmpty)
        let guide = root.appendingPathComponent("guide.md")
        let recent = [RecentDocument(url: guide)]
        let empty = await QuickOpenIndex.matches("", files: files, recent: recent)
        #expect(empty.map(\.url) == [guide])
        let both = await QuickOpenIndex.matches("gui", files: files, recent: recent,
                                               opened: [canonicalDocumentURL(guide)])
        #expect(both.count == 2 && both.first?.isOpen == true)
        let nested = await QuickOpenIndex.matches("d/v1/gd", files: files, recent: [])
        #expect(nested.map(\.url) == [root.appendingPathComponent("docs/v1/guide.md")])
        let all = await FolderSearchEngine.search("pareo", roots: store.roots, caseSensitive: false)
        #expect(all.count == 2)
        #expect(all.allSatisfy { $0.heading == "导航" && $0.line == 3 && $0.count == 2 })
        let exact = await FolderSearchEngine.search("Pareo", roots: store.roots, caseSensitive: true)
        #expect(exact.count == 2 && exact.allSatisfy { $0.count == 1 })
        store.remove(root)
        let none = await FolderSearchEngine.search("Pareo", roots: store.roots, caseSensitive: true)
        #expect(none.isEmpty)
    }
}
#endif
