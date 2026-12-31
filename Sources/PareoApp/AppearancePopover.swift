#if os(macOS)
import SwiftUI

struct AppearancePopover: View {
    @ObservedObject var model: ReaderModel

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("排版与阅读").font(.headline)
            VStack(alignment: .leading, spacing: 6) {
                Text("字体")
                ReadingSegments(values: ReadingFontFamily.allCases, labels: ["Sans", "Serif", "Mono"],
                                selection: Binding(get: { model.effectiveFontFamily },
                                                   set: { model.fontFamilyOverride = $0 }),
                                label: "字体", identifier: "appearance.fontFamily")
            }
            HStack {
                Text("正文大小")
                Spacer()
                resizeButton("A−", step: -1)
                Text("\(Int(model.effectiveFontSize)) pt")
                    .monospacedDigit().padding(.horizontal, 6)
                resizeButton("A+", step: 1)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("阅读栏宽")
                ReadingSegments(values: ReadingColumnWidth.allCases, labels: ReadingColumnWidth.allCases.map(\.title),
                                selection: Binding(get: { model.effectiveColumnWidth },
                                                   set: { model.columnWidthOverride = $0 }),
                                label: "阅读栏宽", identifier: "appearance.width")
            }
            Divider()
            HStack {
                Button("恢复默认", action: model.resetTypographyOverrides)
                    .buttonStyle(.link).disabled(!model.hasTypographyOverride)
                    .help("恢复当前文档的默认字体、字号和栏宽")
                    .accessibilityIdentifier("appearance.reset")
                Spacer()
                Text("仅当前文档").font(.callout).foregroundStyle(.secondary)
            }
        }
        .padding(16).frame(width: 328)
        .onExitCommand(perform: model.dismissAppearance)
    }

    private func resizeButton(_ title: String, step: Double) -> some View {
        let name = step < 0 ? "缩小正文" : "放大正文"
        return Button(title) { model.changeFont(step) }
            .buttonStyle(.bordered).accessibilityLabel(name).help(name)
            .accessibilityIdentifier(step < 0 ? "font.decrease" : "font.increase")
            .disabled(!PreferencesStore.fontSizes.contains(model.effectiveFontSize + step))
    }
}

// SwiftUI's segmented Picker hugs short labels on macOS.
private struct ReadingSegments<Value: Equatable>: NSViewRepresentable {
    let values: [Value]
    let labels: [String]
    @Binding var selection: Value
    let label: String
    let identifier: String

    @MainActor final class Coordinator: NSObject {
        var picker: ReadingSegments
        init(_ picker: ReadingSegments) { self.picker = picker }
        @objc func choose(_ control: NSSegmentedControl) {
            guard picker.values.indices.contains(control.selectedSegment) else { return }
            picker.selection = picker.values[control.selectedSegment]
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSSegmentedControl {
        let control = NSSegmentedControl(labels: labels, trackingMode: .selectOne,
                                         target: context.coordinator, action: #selector(Coordinator.choose(_:)))
        control.segmentDistribution = .fillEqually
        control.setContentHuggingPriority(.defaultLow, for: .horizontal)
        control.setAccessibilityLabel(label)
        control.setAccessibilityIdentifier(identifier)
        return control
    }

    func updateNSView(_ control: NSSegmentedControl, context: Context) {
        context.coordinator.picker = self
        control.selectedSegment = values.firstIndex(of: selection) ?? 0
    }
}
#endif
