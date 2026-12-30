#if os(macOS)
import SwiftUI
import PareoCore

struct ReaderSidebar: View {
    @ObservedObject var model: ReaderModel
    @ObservedObject var position: ReadingPosition
    let paper: Paper
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 2) {
                ForEach(SidebarTab.allCases, id: \.self) { tab in
                    let selected = tab == model.sidebarTab
                    Button { model.sidebarTab = tab } label: {
                        Text(tab.rawValue).font(.callout.weight(selected ? .semibold : .regular))
                            .foregroundStyle(selected ? paper.ink : paper.secondaryInk)
                            .frame(maxWidth: .infinity).frame(height: 24)
                            .background(selected ? paper.elevatedSurface : .clear, in: RoundedRectangle(cornerRadius: 6))
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
                        .accessibilityIdentifier(tab == .files ? "sidebar.files" : "sidebar.outline")
                        .help(tab == .files ? "文件 ⌘2" : "大纲 ⌘1")
                }
            }.padding(3).background(paper.ink.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
            if model.sidebarTab == .outline {
                outline(model.document?.headings ?? [])
            } else {
                files
            }
        }.padding(14).frame(width: 248).frame(maxHeight: .infinity, alignment: .top)
            .background(paper.sidebarBackground)
            .overlay(alignment: .trailing) { Rectangle().fill(paper.border).frame(width: 0.7) }
    }

    private func filter(_ title: String, text: Binding<String>) -> some View {
        HStack {
            Image(systemName: "magnifyingglass").foregroundStyle(paper.secondaryInk)
            TextField(title, text: text).textFieldStyle(.plain)
            if !text.wrappedValue.isEmpty {
                Button { text.wrappedValue = "" } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).foregroundStyle(paper.secondaryInk)
            }
        }.font(.callout).padding(7)
            .background(paper.elevatedSurface.opacity(0.7), in: RoundedRectangle(cornerRadius: 7))
    }

    @ViewBuilder private func outline(_ headings: [Block]) -> some View {
        if headings.count > 6 { filter("过滤标题", text: $model.outlineFilter) }
        let shown = headings.count <= 6 || model.outlineFilter.isEmpty ? headings :
            headings.filter { $0.text.localizedStandardContains(model.outlineFilter) }
        ScrollViewReader { reader in
            ScrollView {
                if shown.isEmpty {
                    Text(headings.isEmpty ? "此文档暂无标题" : "没有匹配的标题")
                        .foregroundStyle(paper.secondaryInk).padding(.vertical, 22)
                        .accessibilityIdentifier("outline.empty")
                }
                LazyVStack(alignment: .leading, spacing: 3) {
                    ForEach(shown) { block in
                        let level = min(5, max(0, block.level - 1))
                        row(active: position.active == block.id) {
                            model.navigate(block.id)
                            close()
                        } label: {
                            Text(block.text).lineLimit(2)
                                .font(.system(size: 13, weight: level < 2 ? .semibold : .regular))
                                .padding(.leading, CGFloat(level) * 13)
                                .overlay(alignment: .leading) {
                                    if level > 0 {
                                        Rectangle().fill(paper.border).frame(width: 0.8)
                                            .offset(x: CGFloat(level) * 13 - 9)
                                    }
                                }
                        }.id(block.id).accessibilityIdentifier("outline.\(block.id)")
                    }
                }
            }.onChange(of: position.active, initial: true) { old, id in
                if let id, old != id || id != headings.first?.id {
                    reader.scrollTo(id)
                }
            }
        }
        if !model.diagrams.isEmpty {
            Divider()
            Text("文档图形 (\(model.diagrams.count))").font(.caption.weight(.semibold)).foregroundStyle(paper.secondaryInk)
            ScrollView {
                LazyVStack(spacing: 3) {
                    ForEach(Array(model.diagrams.enumerated()), id: \.element.id) { offset, block in
                        row(active: position.anchor == block.id) {
                            model.navigate(block.id)
                            close()
                        } label: {
                            Label(block.diagramTitle(offset + 1), systemImage: "point.3.connected.trianglepath.dotted")
                                .lineLimit(1).font(.callout)
                        }.accessibilityIdentifier("diagram.jump.\(block.id)")
                    }
                }
            }.frame(height: min(144, CGFloat(model.diagrams.count) * 34))
        }
    }

    private var files: some View {
        let shown = model.fileFilter.isEmpty ? model.siblingFiles :
            model.siblingFiles.filter { $0.relativePath.localizedStandardContains(model.fileFilter) }
        return VStack(alignment: .leading, spacing: 10) {
            Label(model.openURL?.deletingLastPathComponent().lastPathComponent ?? "", systemImage: "folder")
                .font(.callout.weight(.medium)).foregroundStyle(paper.secondaryInk).lineLimit(1)
            filter("过滤文件", text: $model.fileFilter)
            ScrollView {
                LazyVStack(spacing: 3) {
                    ForEach(shown) { file in
                        let active = file.url.standardizedFileURL == model.openURL?.standardizedFileURL
                        row(active: active) {
                            if !active { model.open(file.url) }
                            close()
                        } label: {
                            Label(file.relativePath, systemImage: file.icon).lineLimit(1).truncationMode(.middle)
                        }.help(file.url.path).accessibilityIdentifier("file.\(file.relativePath)")
                    }
                }
            }
        }
    }

    private func row<Label: View>(active: Bool, action: @escaping () -> Void, @ViewBuilder label: () -> Label) -> some View {
        Button(action: action) {
            label().frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 7).padding(.horizontal, 9)
                .foregroundStyle(active ? paper.accent : paper.ink)
                .background(paper.accent.opacity(active ? 0.11 : 0), in: RoundedRectangle(cornerRadius: 7))
                .overlay(alignment: .leading) {
                    if active { Capsule().fill(paper.accent).frame(width: 3).padding(.vertical, 5) }
                }.contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : [])
    }
}
#endif
