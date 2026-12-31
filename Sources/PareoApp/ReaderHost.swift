#if os(macOS)
import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// Bind lifetime to NSWindow, not SwiftUI onDisappear (which also fires for inactive tabs).
struct ReaderHost: NSViewRepresentable {
    let model: ReaderModel

    final class Host: NSView {
        weak var model: ReaderModel?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            let center = NotificationCenter.default
            center.removeObserver(self)
            guard let window, let model else { return }
            model.coordinator.attach(window, to: model)
            center.addObserver(self, selector: #selector(close), name: NSWindow.willCloseNotification, object: window)
            center.addObserver(self, selector: #selector(exitFullScreen), name: NSWindow.didExitFullScreenNotification, object: window)
            center.addObserver(self, selector: #selector(save), name: NSApplication.willTerminateNotification, object: nil)
        }
        @objc private func close() {
            guard let model, model.window === window else { return }
            model.coordinator.close(model)
        }
        @objc private func save() { model?.savePosition() }
        @objc private func exitFullScreen() {
            if model?.isFocusMode == true { model?.toggleFocusMode() }
        }
    }

    func makeNSView(context: Context) -> Host {
        let host = Host()
        host.model = model
        return host
    }
    func updateNSView(_ view: Host, context: Context) {
        if view.window?.isDocumentEdited != model.isDirty { view.window?.isDocumentEdited = model.isDirty }
        if view.window?.representedURL != model.openURL { view.window?.representedURL = model.openURL }
    }
}

extension NSScrollView {
    func applyDocumentAppearance(_ paper: Paper) {
        let dark = paper.isDarkTheme
        let name: NSAppearance.Name = dark ? .darkAqua : .aqua
        if appearance?.name != name { appearance = NSAppearance(named: name) }
        let knob: NSScroller.KnobStyle = dark ? .light : .dark
        if scrollerKnobStyle != knob { scrollerKnobStyle = knob }
    }
}

struct ScrollHost: NSViewRepresentable {
    let model: ReaderModel
    let paper: Paper
    final class Probe: NSView {
        weak var model: ReaderModel?
        var paper = Paper.system
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil, let model, let scroll = enclosingScrollView {
                scroll.applyDocumentAppearance(paper)
                model.scrollView = scroll
                model.viewport.attach(scroll, position: model.position)
            }
        }
    }
    func makeNSView(context: Context) -> Probe {
        let view = Probe()
        view.model = model
        view.paper = paper
        return view
    }
    func updateNSView(_ view: Probe, context: Context) {
        view.paper = paper
        view.enclosingScrollView?.applyDocumentAppearance(paper)
    }
}

struct LineTarget: NSViewRepresentable {
    final class Marker: NSView {
        var autoScroll = true
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard autoScroll, window != nil else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, window != nil else { return }
                scrollToVisible(bounds.insetBy(dx: 0, dy: -24))
            }
        }
    }
    func makeNSView(context: Context) -> Marker { Marker() }
    func updateNSView(_ view: Marker, context: Context) {}
}

struct ReaderDropDelegate: DropDelegate {
    let model: ReaderModel
    @Binding var count: Int

    func dropEntered(info: DropInfo) { count = info.itemProviders(for: [.fileURL]).count }
    func dropExited(info: DropInfo) { count = 0 }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .copy) }

    func performDrop(info: DropInfo) -> Bool {
        count = 0
        let providers = info.itemProviders(for: [.fileURL])
        guard !providers.isEmpty else { return false }
        Task { @MainActor in
            // Item providers finish out of order. Keep Finder's order for new tabs.
            var urls: [URL] = []
            for provider in providers {
                let url: URL? = await withCheckedContinuation { continuation in
                    provider.loadDataRepresentation(forTypeIdentifier: UTType.fileURL.identifier) { data, _ in
                        continuation.resume(returning: data.flatMap { URL(dataRepresentation: $0, relativeTo: nil) })
                    }
                }
                if let url { urls.append(url) }
            }
            if urls.count < providers.count { model.showToast("部分文件路径无法读取") }
            model.handleDroppedURLs(urls)
        }
        return true
    }
}
#endif
