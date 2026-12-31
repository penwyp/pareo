#if os(macOS)
import AppKit
import SwiftUI

struct EditSheet: View {
    let model: ReaderModel
    let prompt: EditPrompt

    private var conflict: Bool { prompt == .conflict }
    private var title: String {
        switch prompt {
        case .conflict: "磁盘上的文档已被其他程序修改"
        case .unsaved: "保存对文档的更改？"
        case .confirmReload: "放弃未保存的修改并重新读取？"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: prompt == .unsaved ? "doc" : "exclamationmark.triangle.fill")
                    .foregroundStyle(prompt == .unsaved ? Color.secondary : Color.orange)
                Text(title).fontWeight(.semibold)
            }.font(.system(size: conflict ? 17 : 18)).frame(height: 25)
            VStack(alignment: .leading, spacing: 4) {
                switch prompt {
                case .conflict:
                    Text("你的未保存修改仍保留。重新读取会放弃当前编辑，")
                    Text("另存副本不会覆盖原文件。")
                case .unsaved:
                    Text("\(model.documentTitle) 有未保存的修改。").lineLimit(1).truncationMode(.middle)
                    Text("关闭前请选择如何处理。")
                case .confirmReload:
                    Text("当前草稿会被磁盘上的版本替换。此操作无法撤销。")
                }
            }.font(.system(size: 13)).frame(height: 44).padding(.top, 18)
            Spacer().frame(height: 28)
            HStack(spacing: 9) {
                switch prompt {
                case .conflict:
                    Button("放弃并重新读取") { model.respondToConflict(.reload) }
                        .accessibilityIdentifier("conflict.reload")
                    Spacer()
                    Button("另存副本…") { model.respondToConflict(.copy) }
                        .accessibilityIdentifier("conflict.copy")
                    Button("继续编辑") { model.respondToConflict(.keep) }
                        .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                        .accessibilityIdentifier("conflict.keep")
                case .unsaved:
                    Button("不保存") { model.respondToChanges(.discard) }
                        .accessibilityIdentifier("unsaved.discard")
                    Spacer()
                    Button("取消") { model.respondToChanges(.cancel) }
                        .keyboardShortcut(.cancelAction).accessibilityIdentifier("unsaved.cancel")
                    Button("保存") { model.respondToChanges(.save) }
                        .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                        .accessibilityIdentifier("unsaved.save")
                case .confirmReload:
                    Spacer()
                    Button("取消") { model.confirmReload(false) }
                        .buttonStyle(.borderedProminent).keyboardShortcut(.cancelAction)
                        .accessibilityIdentifier("reload.cancel")
                    Button("放弃并重新读取") { model.confirmReload(true) }
                        .accessibilityIdentifier("reload.confirm")
                }
            }
            .buttonStyle(.bordered).controlSize(.large)
            if conflict {
                Text("在明确选择前不写入。").font(.system(size: 11)).foregroundStyle(.secondary).padding(.top, 22)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 26).padding(.top, 26)
        .frame(width: conflict ? 500 : 486, height: conflict ? 247 : 221, alignment: .topLeading)
        .background(Color(nsColor: .windowBackgroundColor))
        .onExitCommand {
            switch prompt {
            case .unsaved: model.respondToChanges(.cancel)
            case .conflict: model.respondToConflict(.keep)
            case .confirmReload: model.confirmReload(false)
            }
        }
    }
}
#endif
