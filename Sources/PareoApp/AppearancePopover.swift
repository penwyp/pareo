#if os(macOS)
import SwiftUI

struct AppearancePopover: View {
    @ObservedObject var model: ReaderModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("阅读外观").font(.system(size: 17, weight: .semibold))
            Spacer()
            HStack(spacing: 8) {
                ForEach(Paper.allCases, id: \.self) { swatch($0) }
            }
            Spacer()
            Divider()
            Spacer()
            Text("正文大小").font(.system(size: 12, weight: .semibold))
            HStack {
                resizeButton("A−", step: -1)
                Spacer()
                Text("\(Int(model.effectiveFontSize)) pt")
                    .font(.system(size: 16, weight: .semibold)).monospacedDigit()
                Spacer()
                resizeButton("A+", step: 1)
            }.padding(.top, 8)
            Spacer()
            Text("阅读栏宽").font(.system(size: 12, weight: .semibold))
            WidthPicker(model: model).frame(width: 289, height: 30).padding(.top, 6)
            Spacer()
            HStack {
                Button("恢复默认", action: model.resetDocumentAppearance)
                    .buttonStyle(.link).disabled(!model.hasAppearanceOverride)
                    .help("清除当前文档的阅读外观覆盖")
                    .accessibilityIdentifier("appearance.reset")
                Spacer()
                Text("仅当前文档").foregroundStyle(.secondary)
            }.font(.system(size: 11))
        }
        .padding(.horizontal, 17).padding(.vertical, 14)
        .frame(width: 326, height: 300)
        .background(.regularMaterial)
        .onExitCommand(perform: model.dismissAppearance)
    }

    private func swatch(_ paper: Paper) -> some View {
        let selected = model.effectivePaper == paper
        let name = paper == .system ? "自动" : paper.rawValue
        let shape = RoundedRectangle(cornerRadius: 5)
        return Button { model.paperOverride = paper } label: {
            VStack(spacing: 5) {
                Text("Aa").font(.system(size: 21, weight: .semibold))
                    .foregroundStyle(paper.ink).frame(width: 67, height: 53)
                    .background(paper.background, in: shape)
                    .overlay {
                        shape.strokeBorder(selected ? Color.accentColor : Color(nsColor: .separatorColor),
                                           lineWidth: selected ? 2 : 1)
                    }
                Text(name).font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }
        .buttonStyle(.plain).accessibilityLabel(name)
        .accessibilityIdentifier("paper.\(paper.rawValue)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func resizeButton(_ title: String, step: Double) -> some View {
        let name = step < 0 ? "缩小正文" : "放大正文"
        return Button { model.changeFont(step) } label: {
            Text(title).frame(width: 64, height: 30)
                .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel(name).help(name)
        .accessibilityIdentifier(step < 0 ? "font.decrease" : "font.increase")
        .disabled(!PreferencesStore.fontSizes.contains(model.effectiveFontSize + step))
    }
}

// SwiftUI's segmented Picker hugs the three short labels on macOS.
private struct WidthPicker: NSViewRepresentable {
    @ObservedObject var model: ReaderModel

    @MainActor final class Coordinator: NSObject {
        let model: ReaderModel
        init(_ model: ReaderModel) { self.model = model }
        @objc func choose(_ control: NSSegmentedControl) {
            let widths = ReadingColumnWidth.allCases
            guard widths.indices.contains(control.selectedSegment) else { return }
            model.columnWidthOverride = widths[control.selectedSegment]
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(model) }
    func makeNSView(context: Context) -> NSSegmentedControl {
        let control = NSSegmentedControl(labels: ReadingColumnWidth.allCases.map(\.title), trackingMode: .selectOne,
                                         target: context.coordinator, action: #selector(Coordinator.choose(_:)))
        control.controlSize = .large
        control.segmentDistribution = .fillEqually
        control.setContentHuggingPriority(.defaultLow, for: .horizontal)
        control.setAccessibilityLabel("阅读栏宽")
        control.setAccessibilityIdentifier("appearance.width")
        return control
    }

    func updateNSView(_ control: NSSegmentedControl, context: Context) {
        control.selectedSegment = ReadingColumnWidth.allCases.firstIndex(of: model.effectiveColumnWidth) ?? 0
    }
}
#endif
