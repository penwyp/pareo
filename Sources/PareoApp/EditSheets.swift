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
                    .foregroundStyle(prompt == .unsaved ? Color.secondary :
                                        Color(red: 145 / 255, green: 98 / 255, blue: 30 / 255))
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
                    action("放弃并重新读取", "conflict.reload", 145) { model.respondToConflict(.reload) }
                    action("另存副本…", "conflict.copy", 114) { model.respondToConflict(.copy) }
                    action("继续编辑", "conflict.keep", 169, primary: true) { model.respondToConflict(.keep) }
                case .unsaved:
                    action("不保存", "unsaved.discard", 122) { model.respondToChanges(.discard) }
                    Spacer()
                    action("取消", "unsaved.cancel", 105) { model.respondToChanges(.cancel) }
                        .keyboardShortcut(.cancelAction)
                    action("保存", "unsaved.save", 114, primary: true) { model.respondToChanges(.save) }
                case .confirmReload:
                    Spacer()
                    action("取消", "reload.cancel", 105, primary: true) { model.confirmReload(false) }
                    action("放弃并重新读取", "reload.confirm", 145) { model.confirmReload(true) }
                }
            }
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

    private func action(_ title: String, _ id: String, _ width: CGFloat, primary: Bool = false,
                        perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Text(title).frame(width: width, height: 30).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(primary ? Color.accentColor : Color(nsColor: .controlBackgroundColor),
                    in: RoundedRectangle(cornerRadius: 6))
        .foregroundStyle(primary ? Color.white : Color.primary)
        .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(Color(nsColor: .separatorColor)) }
        .keyboardShortcut(primary ? .defaultAction : nil)
        .accessibilityIdentifier(id)
    }
}
#endif
