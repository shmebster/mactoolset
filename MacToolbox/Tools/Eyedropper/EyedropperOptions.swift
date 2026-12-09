import SwiftUI

/// Оборот панели для пипетки: формат копирования и последние цвета (клик — скопировать снова).
struct EyedropperOptions: View {
    @Bindable private var model = Eyedropper.shared

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 6)

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ChipPicker(options: Eyedropper.Format.allCases, title: \.title, selection: $model.format, tint: Tool.eyedropper.tint)

            if model.history.isEmpty {
                Text("Клик — лупа на экране, ещё клик — цвет в буфере. Esc — отмена.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                HStack {
                    SectionCaption(String(localized: "Последние цвета"))
                    Spacer()
                    Button("Очистить") { model.clearHistory() }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                        .font(.system(size: 11))
                }
                LazyVGrid(columns: columns, spacing: 6) {
                    ForEach(model.history, id: \.self) { sample in
                        Swatch(sample: sample, format: model.format, isCopied: model.justCopied == sample) {
                            model.copy(sample)
                        }
                    }
                }
                if let latest = model.justCopied ?? model.history.first {
                    Text(latest.formatted(model.format))
                        .font(.system(size: 12, design: .monospaced))
                        .textSelection(.enabled)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
        }
    }
}

private struct Swatch: View {
    let sample: Eyedropper.Sample
    let format: Eyedropper.Format
    let isCopied: Bool
    let copy: @MainActor () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        Button(action: copy) {
            shape
                .fill(Color(nsColor: sample.nsColor))
                .frame(height: 30)
                .overlay(shape.strokeBorder(Color.primary.opacity(isCopied ? 0.9 : 0.15), lineWidth: isCopied ? 2 : 1))
                .overlay {
                    if isCopied {
                        Text("✓")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(sample.isLight ? .black : .white)
                    }
                }
        }
        .buttonStyle(.plain)
        .help(String(localized: "Скопировать \(sample.formatted(format))"))
        .accessibilityLabel(sample.hex)
    }
}

extension Eyedropper.Sample {
    /// Светлый ли цвет — для контрастной галочки поверх.
    var isLight: Bool {
        0.2126 * red + 0.7152 * green + 0.0722 * blue > 0.6
    }
}
