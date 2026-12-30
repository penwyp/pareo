#if os(macOS)
import AppKit
import SwiftUI
import PareoCore

enum EditPrompt: String, Identifiable {
    case unsaved, conflict, confirmReload
    var id: String { rawValue }
}

enum UnsavedChoice { case save, discard, cancel }
enum ConflictChoice { case reload, copy, keep }

@MainActor extension ReaderModel {
    func confirmChanges(_ completion: @escaping (Bool) -> Void) {
        guard !isComposing, editPrompt == nil else {
            if isComposing { showToast("请先完成输入法选字", icon: "keyboard") }
            else { showToast("请先处理当前弹窗", icon: "exclamationmark.circle") }
            completion(false)
            return
        }
        guard isDirty else { completion(true); return }
        pendingDecision = completion
        editPrompt = .unsaved
    }

    func respondToChanges(_ choice: UnsavedChoice) {
        guard editPrompt == .unsaved else { return }
        let complete = pendingDecision
        pendingDecision = nil
        editPrompt = nil
        switch choice {
        case .cancel: complete?(false); presentPendingConflict()
        case .discard: complete?(true)
        case .save: complete?(save())
        }
    }

    func markConflict() {
        externalConflict = true
        pendingConflictPresentation = true
        presentPendingConflict()
    }

    func presentPendingConflict() {
        // A successful document replacement clears the old conflict. If the
        // load fails, show it on the retained draft when the load finishes.
        guard pendingConflictPresentation, !busy, editPrompt == nil, !isComposing else { return }
        pendingConflictPresentation = false
        editPrompt = .conflict
    }

    func respondToConflict(_ choice: ConflictChoice) {
        guard editPrompt == .conflict else { return }
        switch choice {
        case .reload: editPrompt = .confirmReload
        case .copy: editPrompt = nil; saveAs()
        case .keep: editPrompt = nil
        }
    }

    func confirmReload(_ discard: Bool) {
        guard editPrompt == .confirmReload else { return }
        editPrompt = nil
        if discard { reloadDiscardingChanges(returnTo: .source) }
    }

    func canWrite(_ url: URL) -> Bool {
        let target = canonicalDocumentURL(url)
        let manager = FileManager.default
        guard let attributes = try? manager.attributesOfItem(atPath: target.path),
              let permissions = attributes[.posixPermissions] as? Int else { return false }
        return permissions & 0o222 != 0 && manager.isWritableFile(atPath: target.path)
            && manager.isWritableFile(atPath: target.deletingLastPathComponent().path)
    }

    @discardableResult func save() -> Bool { persist(asCopy: false) }
    @discardableResult func saveAs() -> Bool { persist(asCopy: true) }

    private func chooseDestination(reason: String) -> URL? {
        if let selectDestination { return selectDestination(reason) }
        let panel = NSSavePanel()
        panel.title = externalConflict ? "另存副本" : "另存为"
        panel.message = reason
        panel.directoryURL = openURL?.deletingLastPathComponent()
        let name = openURL?.deletingPathExtension().lastPathComponent ?? "未命名"
        let suffix = openURL?.pathExtension ?? "md"
        panel.nameFieldStringValue = name + (openURL == nil ? "" : " 副本") + (suffix.isEmpty ? "" : "." + suffix)
        return panel.runModal() == .OK ? panel.url : nil
    }

    private enum SaveError: Error { case changed }

    private func persist(asCopy: Bool) -> Bool {
        guard isEditing, !isComposing, editPrompt == nil, !busy else { return false }
        if !asCopy, let openURL, FileStamp(openURL) != loadedStamp || externalConflict
            || canonicalDocumentURL(openURL) != canonicalDocument?.url {
            markConflict()
            return false
        }
        let revision = editRevision
        let original = openURL
        let encoded = Reader.encodeLossless(sourceText, metadata: sourceMetadata)
        let reason: String?
        if encoded == nil {
            reason = sourceMetadata.isLossy
                ? "原文包含无法解码的字节。请将当前草稿另存为 UTF-8，原文件会保留。"
                : "无法保留原编码或混合换行。请将草稿另存为 UTF-8（LF）。"
        } else if original == nil {
            reason = "请选择未命名文档的保存位置。"
        } else if asCopy || externalConflict {
            reason = "请选择其他文件名或位置，原文件会保留。"
        } else if let original, !canWrite(original) {
            reason = "原文件只读或所在文件夹不可写，请另存到可写位置。"
        } else {
            reason = nil
        }
        let url: URL
        if let reason {
            guard let chosen = chooseDestination(reason: reason), revision == editRevision,
                  isEditing, !isComposing else { return false }
            url = chosen.standardizedFileURL
            if let original, canonicalDocumentURL(original) == canonicalDocumentURL(url)
                || canonicalDocument?.url == canonicalDocumentURL(url) {
                showToast("不能覆盖原文件，请另选保存位置", icon: "exclamationmark.triangle")
                return false
            }
        } else if let original { url = original }
        else { return false }

        let canonical = coordinator.canonicalDocument(for: url)
        if let owner = canonical.buffer as? ReaderModel, owner !== self {
            showToast("目标文档正在另一个窗口编辑，请另选位置", icon: "exclamationmark.triangle")
            owner.activate()
            return false
        }
        let replacing = reason == nil
        let expected = replacing ? loadedStamp : FileStamp(url)
        var metadata = encoded == nil ? SourceDocument(text: sourceText) : sourceMetadata
        metadata.text = encoded == nil ? metadata.normalizedText : metadata.restoringLineEndings(sourceText) ?? sourceText
        let data = encoded ?? Data(metadata.text.utf8)
        do {
            let attributes = try? FileManager.default.attributesOfItem(atPath: canonical.url.path)
            let permissions = attributes?[.posixPermissions] as? Int
            try Reader.writeAtomically(data, to: canonical.url, posixPermissions: permissions) {
                guard canonicalDocumentURL(url) == canonical.url, FileStamp(url) == expected else {
                    throw SaveError.changed
                }
            }
        } catch {
            if error is SaveError && replacing { markConflict() }
            else {
                let message = error is SaveError ? "目标已被修改，请重新选择" : error.localizedDescription
                showToast("保存失败，草稿已保留。\(message)", icon: "exclamationmark.triangle")
            }
            return false
        }
        if canonicalDocument?.buffer === self { canonicalDocument?.buffer = nil }
        canonicalDocument = canonical
        canonical.buffer = self
        loadedStamp = FileStamp(url)
        sourceMetadata = metadata
        sourceMetadata.byteCount = data.count
        if let attrs = try? FileManager.default.attributesOfItem(atPath: canonical.url.path) {
            sourceMetadata.posixPermissions = attrs[.posixPermissions] as? Int
        }
        savedText = encoded == nil ? metadata.text : sourceText
        isDirty = false
        externalConflict = false
        pendingConflictPresentation = false
        if original != url {
            openURL = url
            window?.representedURL = url
            recents.add(url, anchor: anchor, line: sourceLine)
            defaults.removeObject(forKey: "pareo.closedLastDocument")
            if sourceText != savedText { sourceChanged(savedText) }
            else { schedulePreview() }
        }
        showToast("已保存")
        return true
    }
}

/// Forward SwiftUI's window delegate, including tab and toolbar handling.
@MainActor final class ReaderWindowDelegate: NSObject, NSWindowDelegate {
    weak var model: ReaderModel?
    nonisolated(unsafe) private weak var original: (any NSWindowDelegate)?
    private var approved = false

    init(window: NSWindow, model: ReaderModel) {
        original = window.delegate
        self.model = model
        super.init()
        window.delegate = self
    }

    override nonisolated func responds(to selector: Selector!) -> Bool {
        if super.responds(to: selector) { return true }
        return original?.responds(to: selector) == true
    }

    override nonisolated func forwardingTarget(for selector: Selector!) -> Any? {
        original
    }

    private(set) var presentedSheet: NSWindow?

    func show(_ prompt: EditPrompt?) {
        guard let model, let window = model.window else { return }
        if let sheet = presentedSheet {
            if sheet.sheetParent === window || window.sheets.contains(sheet) { window.endSheet(sheet) }
            sheet.orderOut(nil)
            presentedSheet = nil
        }
        guard let prompt else { return }
        let host = NSHostingController(rootView: EditSheet(model: model, prompt: prompt)
            .environment(\.accessibilityEnabled, true))
        let sheet = NSPanel(contentViewController: host)
        sheet.styleMask = [.titled]
        sheet.isReleasedWhenClosed = false
        sheet.setContentSize(host.view.fittingSize)
        presentedSheet = sheet
        window.beginSheet(sheet)
        if CGMainDisplayID() == 0 && CGSessionCopyCurrentDictionary() == nil && !sheet.isVisible {
            // AppKit lacks a system compositor for command-line window tests.
            sheet.orderFrontRegardless()
        }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if approved || model == nil || (model?.isDirty == false && model?.isComposing == false && model?.editPrompt == nil) {
            return original?.windowShouldClose?(sender) ?? true
        }
        model?.confirmChanges { [weak self, weak sender] proceed in
            guard proceed, let self, let sender else { return }
            self.approved = true
            sender.performClose(nil)
            self.approved = false
        }
        return false
    }
}

@MainActor final class PareoApplicationDelegate: NSObject, NSApplicationDelegate {
    weak var coordinator: SessionCoordinator?
    private var launchFiles: [URL] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Finder's files and SwiftUI's initial window can arrive in either order.
        // Use that window if present, before attempting to restore the last file.
        guard let coordinator else { return }
        coordinator.waitingForLaunchFiles = false
        openFiles(launchFiles, in: coordinator)
        launchFiles.removeAll()
        for reader in coordinator.openSessions { reader.finishStartup() }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard let coordinator else { return }
        let files = urls.filter(\.isFileURL)
        if coordinator.waitingForLaunchFiles {
            launchFiles.append(contentsOf: files)
        } else {
            openFiles(files, in: coordinator)
        }
    }

    private func openFiles(_ files: [URL], in coordinator: SessionCoordinator) {
        guard let first = files.first else { return }
        let sessions = coordinator.openSessions
        let reader = sessions.first { $0.window?.isKeyWindow == true }
            ?? sessions.first { $0.window?.isMainWindow == true }
            ?? sessions.first { $0.window?.isVisible == true }
            ?? sessions.first ?? coordinator.newWindow()
        reader.activate()
        if files.count == 1 && (!reader.busy || reader.pendingURL == first) {
            reader.open(first)
        } else {
            coordinator.open(files, from: reader, preserveCurrent: true)
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let coordinator, coordinator.openSessions.contains(where: { $0.isDirty || $0.isComposing || $0.editPrompt != nil }) else {
            return .terminateNow
        }
        Task { @MainActor in
            coordinator.confirmTermination { sender.reply(toApplicationShouldTerminate: $0) }
        }
        return .terminateLater
    }
}
#endif
