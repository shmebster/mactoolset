import AppKit
import Observation

/// Пипетка: берёт цвет пикселя с экрана системной лупой и копирует его в буфер в выбранном формате.
/// Разрешение на запись экрана не нужно — `NSColorSampler` показывает системную лупу.
@MainActor
@Observable
final class Eyedropper {
    static let shared = Eyedropper()
    static let historyLimit = 12

    enum Format: String, CaseIterable, Identifiable {
        case hex, rgb, hsl, swiftUI

        var id: Self { self }

        var title: String {
            switch self {
            case .hex: "HEX"
            case .rgb: "RGB"
            case .hsl: "HSL"
            case .swiftUI: "SwiftUI"
            }
        }
    }

    /// Цвет в sRGB, компоненты 0…1.
    struct Sample: Hashable, Sendable {
        let red: Double
        let green: Double
        let blue: Double

        init(red: Double, green: Double, blue: Double) {
            self.red = red
            self.green = green
            self.blue = blue
        }

        init?(_ color: NSColor) {
            guard let srgb = color.usingColorSpace(.sRGB) else { return nil }
            self.init(red: srgb.redComponent, green: srgb.greenComponent, blue: srgb.blueComponent)
        }

        init?(hex: String) {
            guard hex.count == 7, hex.hasPrefix("#"), let value = Int(hex.dropFirst(), radix: 16) else { return nil }
            self.init(
                red: Double((value >> 16) & 0xFF) / 255,
                green: Double((value >> 8) & 0xFF) / 255,
                blue: Double(value & 0xFF) / 255
            )
        }

        var nsColor: NSColor {
            NSColor(srgbRed: red, green: green, blue: blue, alpha: 1)
        }

        private var bytes: (Int, Int, Int) {
            let byte = { (value: Double) in Int((min(max(value, 0), 1) * 255).rounded()) }
            return (byte(red), byte(green), byte(blue))
        }

        var hex: String {
            let (r, g, b) = bytes
            return String(format: "#%02X%02X%02X", r, g, b)
        }

        func formatted(_ format: Format) -> String {
            let (r, g, b) = bytes
            switch format {
            case .hex:
                return hex
            case .rgb:
                return "rgb(\(r), \(g), \(b))"
            case .hsl:
                let (h, s, l) = hsl
                return "hsl(\(h), \(s)%, \(l)%)"
            case .swiftUI:
                let component = { (value: Double) in String(format: "%.3f", value) }
                return "Color(red: \(component(red)), green: \(component(green)), blue: \(component(blue)))"
            }
        }

        /// Тон в градусах, насыщенность и светлота в процентах.
        private var hsl: (Int, Int, Int) {
            let maxValue = max(red, green, blue)
            let minValue = min(red, green, blue)
            let lightness = (maxValue + minValue) / 2
            let delta = maxValue - minValue
            guard delta > 0 else { return (0, 0, Int((lightness * 100).rounded())) }

            let saturation = delta / (1 - abs(2 * lightness - 1))
            var hue: Double
            switch maxValue {
            case red: hue = (green - blue) / delta
            case green: hue = (blue - red) / delta + 2
            default: hue = (red - green) / delta + 4
            }
            hue = (hue * 60).truncatingRemainder(dividingBy: 360)
            if hue < 0 { hue += 360 }
            return (Int(hue.rounded()) % 360, Int((saturation * 100).rounded()), Int((lightness * 100).rounded()))
        }
    }

    var format: Format {
        didSet { UserDefaults.standard.set(format.rawValue, forKey: Keys.format) }
    }

    /// Последние взятые цвета, новые первыми, без повторов.
    private(set) var history: [Sample] {
        didSet { UserDefaults.standard.set(history.map(\.hex), forKey: Keys.history) }
    }

    /// Идёт выбор цвета: лупа на экране.
    private(set) var isSampling = false
    /// Только что скопированное значение — пару секунд показывается в меню-баре.
    private(set) var justCopied: Sample?

    @ObservationIgnored private let sampler = NSColorSampler()
    @ObservationIgnored private var clearTask: Task<Void, Never>?

    private enum Keys {
        static let format = "eyedropper.format"
        static let history = "eyedropper.history"
    }

    init() {
        let defaults = UserDefaults.standard
        format = defaults.string(forKey: Keys.format).flatMap(Format.init) ?? .hex
        history = (defaults.stringArray(forKey: Keys.history) ?? []).compactMap(Sample.init(hex:))
    }

    /// Закрывает панель и показывает системную лупу; по клику копирует цвет, Esc — отмена.
    func pick() {
        guard !isSampling else { return }
        MenuBarPanel.dismiss()
        isSampling = true
        sampler.show { [weak self] color in
            // NSColor не Sendable: на главный актор передаём уже готовые компоненты.
            let sample = color.flatMap(Sample.init)
            Task { @MainActor in self?.finishSampling(sample) }
        }
    }

    private func finishSampling(_ sample: Sample?) {
        isSampling = false
        if let sample { copy(sample) }
    }

    /// Копирует цвет в буфер в текущем формате и поднимает его в начало истории.
    func copy(_ sample: Sample) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(sample.formatted(format), forType: .string)

        history.removeAll { $0 == sample }
        history.insert(sample, at: 0)
        if history.count > Self.historyLimit { history.removeLast(history.count - Self.historyLimit) }

        justCopied = sample
        clearTask?.cancel()
        clearTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            self?.justCopied = nil
        }
    }

    func clearHistory() {
        history = []
    }
}
