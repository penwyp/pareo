#if os(macOS)
import SwiftUI

struct FloatingSearchBar: View {
    @ObservedObject var model: ReaderModel

    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: 5) {
                Menu {
                    Toggle("区分大小写", isOn: $model.searchOptions.caseSensitive)
                        .accessibilityIdentifier("search.caseSensitive")
                    Toggle("全词匹配", isOn: $model.searchOptions.wholeWord)
                        .accessibilityIdentifier("search.wholeWord")
                } label: {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(model.searchOptions == SearchOptions() ? Color.secondary : Color.accentColor)
                }
                .menuStyle(.borderlessButton).fixedSize()
                .accessibilityLabel("查找选项").accessibilityIdentifier("search.options").help("查找选项")
                ReaderInput(id: "search.input", prompt: "查找文档", text: $model.query, request: model.focusRequest,
                            submit: { model.moveMatch($0 ? -1 : 1) }, escape: model.handleEscape)
                    .frame(minWidth: 28, maxWidth: .infinity, minHeight: 22, maxHeight: 22)
                if !model.query.isEmpty {
                    Button("清空", systemImage: "xmark.circle.fill") { model.query = ""; model.beginSearch() }
                        .labelStyle(.iconOnly).foregroundStyle(.secondary).help("清空").accessibilityIdentifier("search.clear")
                }
                Text(model.searchStatus)
                    .monospacedDigit().lineLimit(1).font(.system(size: 12)).foregroundStyle(.secondary)
                    .layoutPriority(1).accessibilityIdentifier("search.count")
            }.padding(.horizontal, 8).frame(maxWidth: 356).frame(height: 32)
                .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 7))
                .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(Color.accentColor) }
                .padding(.trailing, 10)
            ForEach([-1, 1], id: \.self) { step in
                Button { model.moveMatch(step) } label: {
                    Image(systemName: step < 0 ? "arrow.up" : "arrow.down").searchControl(width: 34)
                }
                .disabled(model.hitCount == 0)
                .accessibilityIdentifier(step < 0 ? "search.previous" : "search.next")
                .accessibilityLabel(step < 0 ? "上一个" : "下一个")
                .help(step < 0 ? "上一个 ⇧↩" : "下一个 ↩")
                .padding(.trailing, step < 0 ? 4 : 6)
            }
            Button(action: model.endSearch) { Text("完成").searchControl(width: 66) }
                .accessibilityIdentifier("search.done")
            Spacer(minLength: 6)
            Button(action: model.endSearch) {
                Image(systemName: "xmark").frame(width: 30, height: 30).contentShape(Rectangle())
            }.accessibilityLabel("关闭查找").help("关闭查找 Esc").accessibilityIdentifier("search.close")
        }.buttonStyle(.plain).padding(.horizontal, 12).frame(maxWidth: 585).frame(height: 47)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
            .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(Color(nsColor: .separatorColor)) }
            .shadow(color: .black.opacity(0.12), radius: 9, y: 4)
    }
}

private extension View {
    func searchControl(width: CGFloat) -> some View {
        frame(width: width, height: 30)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
            .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(Color(nsColor: .separatorColor)) }
            .contentShape(Rectangle())
    }
}

struct ZoomHUD: View {
    let size: Double
    let noticeID: UUID?
    let revision: UUID
    let resetKey: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var notice: UUID?

    var body: some View {
        ZStack {
            if let notice {
                Text("正文  \(Int(size)) pt" + (resetKey == "—" ? "" : "  ·  " + resetKey))
                    .font(.system(size: 13, weight: .semibold)).monospacedDigit()
                    .frame(width: 176, height: 42)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 9))
                    .shadow(color: .black.opacity(0.15), radius: 9, y: 3)
                    .accessibilityIdentifier("reader.zoomHUD")
                    .task(id: notice) {
                        do { try await Task.sleep(for: .milliseconds(1600)) } catch { return }
                        if self.notice == notice { self.notice = nil }
                    }
                    .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: notice != nil)
        .onChange(of: noticeID) { _, id in notice = id }
        .onChange(of: revision) { notice = nil }
        .allowsHitTesting(false)
        .padding(.bottom, 56)
    }
}
#endif
