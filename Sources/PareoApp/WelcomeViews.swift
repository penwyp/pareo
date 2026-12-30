#if os(macOS)
import SwiftUI

struct WelcomeView: View {
    @ObservedObject var model: ReaderModel

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                if let item = model.recentDocuments.first, !model.showEmptyOpen {
                    resume(item).frame(maxWidth: 576).padding(.horizontal, 24)
                        .padding(.top, max(18, min(48, geometry.size.height * 0.06)))
                        .padding(.bottom, 20)
                        .frame(maxWidth: .infinity)
                } else {
                    firstOpen.padding(.horizontal, 20)
                        .padding(.bottom, geometry.size.height > 500 ? 104 : 0)
                        .frame(maxWidth: .infinity, minHeight: geometry.size.height)
                }
            }
        }.background(Color(nsColor: .textBackgroundColor))
        .task(id: model.recentDocuments.map(\.url)) { await model.recents.refreshMissing() }
    }

    private var firstOpen: some View {
        VStack(spacing: 0) {
            Text("打开一份文档").font(.system(size: 26, weight: .semibold))
            Text("Markdown、文本、日志与 Mermaid。文件保持在原处。")
                .font(.system(size: 15)).foregroundStyle(.secondary).multilineTextAlignment(.center).padding(.top, 14)
            Button { model.choose() } label: {
                Label("打开文档…  \(model.coordinator.commands.label(for: .open))", systemImage: "folder")
                    .frame(width: 214, height: 30)
            }.buttonStyle(WelcomeButton()).accessibilityIdentifier("welcome.open")
                .keyboardShortcut(.defaultAction).padding(.top, 28)
            Button("打开文件夹…", action: model.chooseFolder)
                .buttonStyle(.link).padding(.top, 16).accessibilityIdentifier("welcome.folder")
            Text("或直接拖入文件").font(.system(size: 12)).foregroundStyle(.secondary).padding(.top, 22)
        }
    }

    private func resume(_ item: RecentDocument) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("继续阅读").font(.system(size: 30, weight: .semibold))
            Text("上次打开的文档").foregroundStyle(.secondary).padding(.top, 10)
            HStack(spacing: 14) {
                Image(systemName: "doc.text").font(.title2).foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 8) {
                    Text(item.url.lastPathComponent).font(.system(size: 17, weight: .semibold))
                    let heading = item.lastHeadingTitle ?? ""
                    Text(model.recents.missingURLs.contains(item.url) ? "文件已移动" : item.parentDisplayPath + (heading.isEmpty ? "" : " · " + heading))
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                }.lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                Button { model.openRecent(item) } label: {
                    Text("继续").frame(width: 108, height: 30)
                }.buttonStyle(WelcomeButton()).keyboardShortcut(.defaultAction)
                    .disabled(model.recents.missingURLs.contains(item.url)).accessibilityIdentifier("welcome.resume")
            }
            .padding(.horizontal, 20).frame(height: 94)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 9))
            .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(Color(nsColor: .separatorColor)) }
            .shadow(color: .black.opacity(0.08), radius: 10, y: 4)
            .opacity(model.recents.missingURLs.contains(item.url) ? 0.6 : 1).padding(.top, 14)
            if model.recentDocuments.count > 1 {
                Text("最近打开").fontWeight(.semibold).padding(.top, 34).padding(.bottom, 10)
                ForEach(model.recentDocuments.dropFirst().prefix(3)) { recent in
                    Button { model.openRecent(recent) } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "doc").foregroundStyle(.secondary)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(recent.url.lastPathComponent)
                                Text(recent.parentDisplayPath).font(.system(size: 11)).foregroundStyle(.secondary)
                            }.lineLimit(1).truncationMode(.middle)
                            Spacer()
                            Text(model.recents.missingURLs.contains(recent.url) ? "文件已移动" : recent.relativeTime)
                                .font(.system(size: 11)).foregroundStyle(.secondary)
                        }.padding(.horizontal, 10).frame(height: 53).contentShape(Rectangle())
                    }.buttonStyle(.plain).disabled(model.recents.missingURLs.contains(recent.url))
                        .accessibilityIdentifier("recent.\(recent.url.lastPathComponent)").padding(.bottom, 6)
                }
            }
            Divider().padding(.vertical, 14)
            HStack {
                Button("打开其他文档…  \(model.coordinator.commands.label(for: .open))") { model.choose() }
                    .accessibilityIdentifier("welcome.other")
                Spacer()
                Button("所有历史…") { model.selectSidebar(.history) }.accessibilityIdentifier("welcome.history")
            }.buttonStyle(.link)
        }
    }
}

private struct WelcomeButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 13, weight: .medium)).foregroundStyle(.white)
            .background(Color.accentColor.opacity(configuration.isPressed ? 0.8 : 1),
                        in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
    }
}
#endif
