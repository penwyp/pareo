#if os(macOS)
import SwiftUI

struct ThemePopover: View {
    @ObservedObject var model: ReaderModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("主题").font(.headline)
                Spacer()
                Text(model.effectivePaper.rawValue).foregroundStyle(.secondary)
            }
            card(.system)
            section("浅色", themes: Paper.lightThemes, columns: 3)
            section("深色", themes: Paper.darkThemes, columns: 2)
            Divider()
            HStack {
                Text("仅当前文档").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("设为默认", action: model.applyCurrentThemeAsDefault)
                    .buttonStyle(.bordered)
                    .disabled(model.effectivePaper == model.preferences.defaultPaper)
                    .accessibilityIdentifier("theme.setDefault")
                Button("恢复默认") { model.paperOverride = nil }
                    .buttonStyle(.link)
                    .disabled(model.paperOverride == nil)
                    .accessibilityIdentifier("theme.reset")
            }
        }
        .padding(16).frame(width: 328)
        .onExitCommand(perform: model.dismissAppearance)
    }

    private func section(_ title: String, themes: [Paper], columns: Int) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: columns), spacing: 8) {
                ForEach(themes, id: \.self) { card($0) }
            }
        }
    }

    private func card(_ paper: Paper) -> some View {
        ThemeCard(paper: paper, selected: model.effectivePaper == paper) {
            model.paperOverride = paper == model.preferences.defaultPaper ? nil : paper
        }
    }
}

private struct ThemeCard: View {
    let paper: Paper
    let selected: Bool
    let choose: () -> Void
    @State private var hovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        Button(action: choose) {
            Group {
                if paper == .system {
                    HStack(spacing: 10) {
                        HStack(spacing: 0) {
                            preview(.githubLight)
                            preview(.githubDark)
                        }
                        .frame(width: 92).clipShape(RoundedRectangle(cornerRadius: 4))
                        .overlay {
                            RoundedRectangle(cornerRadius: 4)
                                .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 0.5)
                        }
                        Text(paper.rawValue)
                        Spacer()
                        if selected {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.accentColor)
                        }
                    }.padding(8)
                } else {
                    VStack(spacing: 5) {
                        preview(paper)
                        Text(paper.rawValue).font(.caption).lineLimit(1)
                            .padding(.horizontal, 4).padding(.bottom, 6)
                    }
                }
            }
            .background(Color.accentColor.opacity(hovered ? 0.10 : 0))
            .clipShape(shape)
            .overlay {
                shape.strokeBorder(selected ? Color.accentColor :
                                    hovered ? Color.accentColor.opacity(0.6) : Color(nsColor: .separatorColor),
                                   lineWidth: selected ? 2 : 1)
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .accessibilityLabel(paper.rawValue)
        .accessibilityIdentifier("theme.\(paper.rawValue)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func preview(_ theme: Paper) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 2) {
                ForEach(0..<3) { _ in Circle().fill(theme.muted.opacity(0.55)).frame(width: 3, height: 3) }
            }
            .padding(.leading, 6).frame(maxWidth: .infinity, minHeight: 10, alignment: .leading)
            .background(theme.elevatedSurface)
            GeometryReader { proxy in
                let width = proxy.size.width
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 3) {
                        Capsule().fill(theme.syntaxKeyword).frame(width: width * 0.24)
                        Capsule().fill(theme.syntaxFunction).frame(width: width * 0.38)
                    }
                    Capsule().fill(theme.syntaxString).frame(width: width * 0.59).padding(.leading, width * 0.16)
                    Capsule().fill(theme.syntaxComment).frame(width: width * 0.44)
                }
            }.padding(7)
        }
        .frame(height: 44).background(theme.background).accessibilityHidden(true)
    }
}
#endif
