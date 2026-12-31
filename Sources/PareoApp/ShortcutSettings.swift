#if os(macOS)
import SwiftUI

struct ShortcutSettings: View {
    @ObservedObject var registry: CommandRegistry
    @ObservedObject var recorder: ShortcutRecorder
    @State private var filter = ""
    @State private var confirmingReset = false

    var body: some View {
        VStack(spacing: 14) {
            TextField("搜索动作 / 键位", text: $filter)
                .textFieldStyle(.roundedBorder).controlSize(.large)
                .accessibilityIdentifier("settings.shortcuts.search")
                .onChange(of: filter) { _, _ in recorder.cancel() }
            actionList
            Group {
                if let warning = recorder.warning { banner(warning) }
                else if let action = recorder.recording {
                    Label("正在录制「\(action.settingsTitle)」。请按组合键，Esc 取消。", systemImage: "keyboard")
                        .foregroundStyle(.secondary)
                } else { Color.clear }
            }
            .frame(minHeight: 58)
            HStack {
                Button("恢复全部默认") {
                    recorder.cancel()
                    confirmingReset = true
                }
                .controlSize(.large).accessibilityIdentifier("settings.shortcuts.resetAll")
                Spacer()
                Text("系统保留键不可覆盖").font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }
        .background {
            if recorder.recording != nil {
                ShortcutCapture(recorder: recorder).frame(width: 0, height: 0).accessibilityHidden(true)
            }
        }
        .onDisappear { recorder.cancel() }
        .alert("恢复全部默认快捷键？", isPresented: $confirmingReset) {
            Button("取消", role: .cancel) {}
            Button("恢复默认") { registry.resetAll() }
        } message: {
            Text("仅恢复快捷键为默认，不会更改主题、设置或最近历史。")
        }
    }

    private var actionList: some View {
        let shape = RoundedRectangle(cornerRadius: 7)
        return VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("动作")
                Spacer()
                Text("当前快捷键").frame(width: 128)
                Color.clear.frame(width: 164)
            }
            .font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
            .padding(.horizontal, 14).frame(height: 34)
            Divider()
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(CommandCategory.allCases) { category in
                        let actions = matches(in: category)
                        if !actions.isEmpty {
                            HStack {
                                Text(category.title).fontWeight(.semibold)
                                Spacer()
                                if registry.actions(in: category).contains(where: registry.isModified) {
                                    Button("恢复该分类默认") { recorder.reset(category) }
                                        .buttonStyle(.link)
                                        .accessibilityIdentifier("settings.shortcuts.reset.\(category.rawValue)")
                                }
                            }
                            .padding(.horizontal, 14).frame(height: 30)
                            .background(.quaternary.opacity(0.5))
                            ForEach(actions) { id in row(id) }
                        }
                    }
                }
            }
        }
        .frame(height: 326)
        .background(Color(nsColor: .controlBackgroundColor), in: shape)
        .clipShape(shape)
        .overlay { shape.strokeBorder(Color(nsColor: .separatorColor)).allowsHitTesting(false) }
    }

    private func row(_ action: ActionID) -> some View {
        let active = recorder.recording == action
        let selected = active || recorder.warning?.replacement?.target == action
        let badge = RoundedRectangle(cornerRadius: 5)
        return HStack(spacing: 8) {
            Text(action.settingsTitle).fontWeight(selected ? .medium : .regular)
            Spacer()
            Text(registry.label(for: action))
                .font(.system(size: 12, weight: .semibold))
                .frame(width: 128, height: 25)
                .background(.quaternary, in: badge)
                .overlay { badge.strokeBorder(Color(nsColor: .separatorColor)) }
            HStack(spacing: 8) {
                Button(active ? "取消录制" : "录制…") {
                    if active { recorder.cancel() } else { recorder.start(action) }
                }
                .frame(width: 76)
                .accessibilityLabel(active ? "取消录制" : "录制\(action.settingsTitle)快捷键")
                .accessibilityIdentifier("settings.shortcuts.record.\(action.rawValue)")
                Group {
                    if registry.isModified(action) {
                        Button("恢复默认") { recorder.reset(action) }
                            .accessibilityIdentifier("settings.shortcuts.restore.\(action.rawValue)")
                    } else { Color.clear }
                }.frame(width: 80)
            }.buttonStyle(.link)
        }
        .padding(.horizontal, 14).frame(height: 38)
        .background(selected ? Color.accentColor.opacity(0.15) : .clear)
    }

    private func banner(_ warning: ShortcutRecorder.Warning) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle").font(.system(size: 18)).foregroundStyle(.orange)
            Text(warning.message).font(.system(size: 12, weight: .medium))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("settings.shortcuts.warning")
            Spacer(minLength: 4)
            Button("取消录制", action: recorder.cancel)
                .keyboardShortcut(.cancelAction)
                .accessibilityIdentifier("settings.shortcuts.cancel")
            if warning.replacement != nil {
                Button("替换该绑定", action: recorder.replace)
                    .accessibilityIdentifier("settings.shortcuts.replace")
            }
        }
        .buttonStyle(.bordered)
        .padding(.horizontal, 14).padding(.vertical, 8).frame(minHeight: 58)
        .background(Color.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 6))
        .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(Color.orange.opacity(0.45)) }
    }

    private func matches(in category: CommandCategory) -> [ActionID] {
        registry.actions(in: category).filter {
            filter.isEmpty || $0.settingsTitle.localizedCaseInsensitiveContains(filter)
                || $0.title.localizedCaseInsensitiveContains(filter)
                || registry.label(for: $0).localizedCaseInsensitiveContains(filter)
        }
    }
}
#endif
