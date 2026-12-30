#if os(macOS)
import SwiftUI
import PareoCore

struct SourceWorkspace<Preview: View>: View {
    @ObservedObject var model: ReaderModel
    let paper: Paper
    let available: CGFloat
    @ViewBuilder var preview: () -> Preview
    @State private var splitWidth: CGFloat?
    @State private var splitHeight: CGFloat?

    var body: some View {
        VStack(spacing: 0) {
            if model.viewMode != .reading && !model.isEditing { readOnlyBar }
            ZStack(alignment: .bottomTrailing) {
                // Let the native divider own sizing. Keep one reader subtree
                // across both axes and all modes so Text selection survives.
                if model.viewMode == .split {
                    if available < 760 {
                        VSplitView {
                            source.frame(minHeight: 144)
                            Color.clear.frame(minHeight: 148)
                                .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { splitHeight = $0 }
                        }
                    } else {
                        HSplitView {
                            source.frame(minWidth: 330, idealWidth: 620)
                            Color.clear.frame(minWidth: 352, idealWidth: 659)
                                .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { splitWidth = $0 }
                        }
                    }
                }
                reader
                    .frame(width: model.viewMode == .split && available >= 760 ? splitWidth ?? available / 2 : nil,
                           height: model.viewMode == .split && available < 760 ? splitHeight ?? 148 : nil)
                    .opacity(model.viewMode == .source ? 0 : 1)
                    .accessibilityHidden(model.viewMode == .source)
                    .allowsHitTesting(model.viewMode != .source)
                if model.viewMode == .source { source }
            }
            .overlay(alignment: .topTrailing) {
                if model.search {
                    FloatingSearchBar(model: model).padding(.top, model.isEditing ? 50 : 12)
                        .padding(.horizontal, available > 700 ? 30 : 10)
                }
            }
            .overlay(alignment: .topLeading) {
                if model.showGoToLine && model.viewMode != .reading {
                    GoToLine(model: model, count: model.sourceLines.count)
                        .padding(.leading, 12).padding(.top, (model.isEditing ? 43 : 0) + (model.search ? 66 : 10))
                }
            }
            if model.isEditing { status }
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var source: some View {
        VStack(spacing: 0) {
            if model.isEditing { editingBar }
            SourceEditorView(model: model, paper: paper).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var reader: some View {
        VStack(spacing: 0) {
            if model.isEditing && model.viewMode == .split { previewBar }
            preview()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(alignment: .bottom) {
                    ZoomHUD(size: model.effectiveFontSize, noticeID: model.zoomNoticeID, revision: model.revision,
                            resetKey: model.coordinator.commands.label(for: .actualSize))
                }
        }
    }

    private var readOnlyBar: some View {
        HStack(spacing: 8) {
            Text("源文").fontWeight(.semibold).padding(.trailing, 12)
            Label("只读", systemImage: "lock").font(.system(size: 12)).foregroundStyle(.secondary)
            Spacer(minLength: 0)
            Button(action: model.beginEditing) {
                Label("开始编辑", systemImage: "square.and.pencil").barButton(width: 92)
            }
            .disabled(!model.preferences.allowExplicitEditing || model.busy)
            .accessibilityIdentifier("source.begin")
            .help(model.preferences.allowExplicitEditing ? model.coordinator.commands.help(.beginEdit) : "请在设置的编辑页允许显式编辑")
            Button { model.setViewMode(.reading) } label: { Text("返回阅读").barButton(width: 82) }
                .accessibilityIdentifier("source.read").help(model.coordinator.commands.help(.reading))
        }
        .buttonStyle(.plain).contextBar(height: 38)
    }

    private var editingBar: some View {
        HStack(spacing: 10) {
            Text("源文 · 编辑").fontWeight(.semibold)
            if model.isDirty {
                Text(model.externalConflict ? "磁盘已修改" : "未保存").font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color(red: 116 / 255, green: 81 / 255, blue: 19 / 255))
                    .frame(width: 86, height: 22)
                    .background(Color(red: 252 / 255, green: 232 / 255, blue: 192 / 255), in: Capsule())
                    .accessibilityIdentifier("edit.dirty")
            }
            Spacer(minLength: 0)
            Button { model.save() } label: {
                Text(model.coordinator.commands.help(.save)).lineLimit(1).barButton(width: 104, primary: true)
            }
            .buttonStyle(.plain).disabled(!model.isDirty || model.busy).opacity(model.isDirty ? 1 : 0.5)
            .accessibilityIdentifier("edit.save")
        }.contextBar(height: 43)
    }

    private var previewBar: some View {
        HStack(spacing: 8) {
            Text("实时原生预览").fontWeight(.semibold)
            Spacer(minLength: 0)
            Picker("滚动方式", selection: Binding(get: { model.syncScroll }, set: { model.syncOverride = $0 })) {
                Text("同步").tag(true)
                Text("独立滚动").tag(false)
            }.pickerStyle(.segmented).labelsHidden().frame(width: 193)
                .accessibilityIdentifier("edit.sync")
        }.contextBar(height: 43)
    }

    private var status: some View {
        HStack(spacing: 6) {
            Text("行 \(model.caretLine) · 列 \(model.caretColumn) · \(model.sourceMetadata.encoding.rawValue) · \(model.sourceMetadata.eol.rawValue)")
                .monospacedDigit()
            Spacer()
            Text(model.previewPending ? "正在更新预览…" : model.toast?.message == "已保存" ? "已保存" : "预览当前编辑版本")
        }.font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
            .padding(.horizontal, 14).frame(height: 26)
            .overlay(alignment: .top) { Color(nsColor: .separatorColor).frame(height: 1) }
            .accessibilityIdentifier("edit.status")
    }
}

private extension View {
    func contextBar(height: CGFloat) -> some View {
        font(.system(size: 13)).lineLimit(1).padding(.horizontal, 18).frame(height: height)
            .background(Color(nsColor: .windowBackgroundColor))
            .overlay(alignment: .bottom) { Color(nsColor: .separatorColor).frame(height: 1) }
    }
    func barButton(width: CGFloat, primary: Bool = false) -> some View {
        frame(width: width, height: 30).contentShape(Rectangle())
            .background(primary ? Color.accentColor : Color(nsColor: .controlBackgroundColor),
                        in: RoundedRectangle(cornerRadius: 6))
            .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(Color(nsColor: .separatorColor)) }
            .foregroundStyle(primary ? Color.white : Color.primary)
    }
}
#endif
