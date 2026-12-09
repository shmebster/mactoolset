import AppKit
import SwiftUI

/// Длительности анимаций панели.
enum Motion {
    /// Сколько держать плитку, чтобы панель перевернулась.
    static let hold = 0.3
    /// Половина переворота: до ребра и от ребра.
    static let flipHalf = 0.11
    static let release = 0.1
}

/// Клик и удержание на одном элементе. Удержание срабатывает само через `Motion.hold`,
/// не дожидаясь отпускания; после него клик уже не засчитывается.
struct TapOrHold: ViewModifier {
    @Binding var isPressing: Bool
    let onTap: @MainActor () -> Void
    let onHold: @MainActor () -> Void

    @State private var holdTask: Task<Void, Never>?
    @State private var didHold = false

    func body(content: Content) -> some View {
        content.gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    guard !didHold else { return }
                    if abs(value.translation.width) > 12 || abs(value.translation.height) > 12 {
                        cancel()
                    } else if holdTask == nil {
                        begin()
                    }
                }
                .onEnded { value in
                    let wasHold = didHold
                    let moved = abs(value.translation.width) > 12 || abs(value.translation.height) > 12
                    let wasPressing = holdTask != nil
                    cancel()
                    didHold = false
                    if !wasHold, !moved, wasPressing { onTap() }
                }
        )
    }

    private func begin() {
        isPressing = true
        holdTask = Task {
            try? await Task.sleep(for: .seconds(Motion.hold))
            guard !Task.isCancelled else { return }
            didHold = true
            holdTask = nil
            isPressing = false
            onHold()
        }
    }

    private func cancel() {
        holdTask?.cancel()
        holdTask = nil
        isPressing = false
    }
}

/// Колесо мыши или прокрутка трекпада над элементом: `+1` — жест вверх, `-1` — вниз.
/// Пока курсор над элементом, событие прокрутки до остальной панели не доходит.
struct ScrollStep: ViewModifier {
    let isEnabled: Bool
    let action: @MainActor (Int) -> Void

    @State private var tracker = Tracker()

    func body(content: Content) -> some View {
        content
            .onHover { hovering in
                hovering && isEnabled ? tracker.start(action) : tracker.stop()
            }
            .onDisappear { tracker.stop() }
    }

    @MainActor
    final class Tracker {
        private var monitor: Any?
        private var accumulated: CGFloat = 0
        /// Прокрутка трекпада на одно переключение, в точках.
        private let pointsPerStep: CGFloat = 16

        func start(_ action: @escaping @MainActor (Int) -> Void) {
            stop()
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                MainActor.assumeIsolated {
                    self?.handle(event, action)
                }
                return nil
            }
        }

        func stop() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            accumulated = 0
        }

        private func handle(_ event: NSEvent, _ action: @MainActor (Int) -> Void) {
            // Инерция трекпада не должна прокручивать варианты дальше.
            guard event.momentumPhase.isEmpty else { return }
            var delta = event.scrollingDeltaY
            if event.isDirectionInvertedFromDevice { delta = -delta }
            guard delta != 0 else { return }

            guard event.hasPreciseScrollingDeltas else {
                action(delta > 0 ? 1 : -1)  // одно деление колеса — один шаг
                return
            }
            if event.phase.contains(.began) { accumulated = 0 }
            accumulated += delta
            while abs(accumulated) >= pointsPerStep {
                action(accumulated > 0 ? 1 : -1)
                accumulated -= accumulated > 0 ? pointsPerStep : -pointsPerStep
            }
        }
    }
}

/// Круглый значок инструмента в его цвете.
struct ToolBadge: View {
    let tool: Tool
    var size: CGFloat = 30

    var body: some View {
        Circle()
            .fill(tool.tint.gradient)
            .frame(width: size, height: size)
            .overlay(SVGImage(tool.icon, size: size * 0.55).foregroundStyle(.white))
    }
}

struct SectionCaption: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 10.5, weight: .medium))
            .kerning(0.6)
            .foregroundStyle(.secondary)
    }
}

/// Три точки: открыть варианты инструмента.
struct MoreButton: View {
    var filled = false
    let help: String
    let action: @MainActor () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 2.5) {
                ForEach(0..<3, id: \.self) { _ in
                    Circle().frame(width: 3, height: 3)
                }
            }
            .foregroundStyle(.secondary)
            .frame(width: filled ? 26 : 22, height: filled ? 26 : 20)
            .background(
                RoundedRectangle(cornerRadius: filled ? 8 : 6, style: .continuous)
                    .fill(Color.primary.opacity(filled ? 0.1 : 0))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
    }
}

/// Плитка запуска: клик — последний вариант, удержание или ⋯ — оборот с вариантами.
struct LaunchTile: View {
    let tool: Tool
    let showOptions: @MainActor () -> Void

    @State private var isPressing = false
    @State private var isHovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        let blocked = tool.availability == .blocked

        VStack(spacing: 3) {
            SVGImage(tool.icon, size: 20)
            Text(tool.shortTitle)
                .font(.system(size: 11, weight: .semibold))
            Text(tool.hasError ? String(localized: "ошибка") : tool.lastCaption)
                .font(.system(size: 10.5))
                .foregroundStyle(tool.hasError ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .padding(.horizontal, 4)
                .contentTransition(.numericText())
                .animation(.snappy(duration: 0.15), value: tool.lastCaption)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 76)
        .background(shape.fill(
            isPressing ? AnyShapeStyle(tool.tint.opacity(0.2)) : AnyShapeStyle(Color.primary.opacity(isHovering ? 0.1 : 0.06))
        ))
        .overlay(shape.strokeBorder(tool.tint.opacity(isPressing ? 0.9 : 0), lineWidth: 1.5))
        .scaleEffect(isPressing ? 0.93 : 1)
        .animation(.easeOut(duration: isPressing ? Motion.hold : Motion.release), value: isPressing)
        .opacity(blocked ? 0.45 : 1)
        .contentShape(shape)
        .modifier(TapOrHold(isPressing: $isPressing, onTap: tap, onHold: showOptions))
        .overlay(alignment: .topTrailing) {
            MoreButton(help: String(localized: "Варианты: \(tool.title)"), action: showOptions)
                .padding(3)
        }
        .onHover { isHovering = $0 }
        .modifier(ScrollStep(isEnabled: tool.canCycle) { tool.cycleOption($0) })
        .help(blocked ? String(localized: "Идёт другая запись") : "\(tool.startLabel): \(tool.lastCaption)")
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel("\(tool.title), \(tool.lastCaption)")
        .accessibilityAction { tap() }
    }

    private func tap() {
        switch tool.availability {
        case .ready: tool.start()
        case .needsSetup: showOptions()
        case .blocked: break
        }
    }
}

/// Карточка работающего инструмента: значение, ⋯, «стоп» и быстрые действия
/// (продлить таймер, статистика туннеля).
struct RunningRow: View {
    let tool: Tool
    let showOptions: @MainActor () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                ToolBadge(tool: tool)

                VStack(alignment: .leading, spacing: 1) {
                    Text(tool.title)
                        .font(.system(size: 12.5, weight: .semibold))
                    Text(tool.runningSubtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(tool.tint)
                }
                .lineLimit(1)

                Spacer(minLength: 4)

                Text(tool.runningValue)
                    .font(.system(size: 17, weight: .semibold))
                    .monospacedDigit()
                    .contentTransition(.numericText())

                MoreButton(filled: true, help: String(localized: "Варианты: \(tool.title)"), action: showOptions)

                Button(action: { tool.stop() }) {
                    RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                        .fill(.white)
                        .frame(width: 9, height: 9)
                        .frame(width: 26, height: 26)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(tool.tint))
                }
                .buttonStyle(.plain)
                .disabled(!tool.canStop)
                .opacity(tool.canStop ? 1 : 0.4)
                .help(tool.stopLabel)
                .accessibilityLabel("\(tool.stopLabel): \(tool.title)")
            }

            actions
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(tool.tint.opacity(0.14))
        )
    }

    @ViewBuilder
    private var actions: some View {
        switch tool {
        case .preventSleep:
            // У бессрочной сессии продлевать нечего.
            if PreventSleep.shared.endDate != nil {
                ExtendChips(minutes: [15, 30, 60], tint: tool.tint) { PreventSleep.shared.extend(minutes: $0) }
            }
        case .sleepTimer:
            ExtendChips(minutes: [5, 15, 30], tint: tool.tint) { SleepTimer.shared.extend(minutes: $0) }
        case .wireGuard:
            if WireGuard.shared.phase == .connected, let traffic = WireGuard.shared.traffic {
                HStack(spacing: 14) {
                    TrafficStat(arrow: "↓", rate: traffic.receiveRate, total: traffic.received)
                    TrafficStat(arrow: "↑", rate: traffic.sendRate, total: traffic.sent)
                    Spacer(minLength: 0)
                }
            }
        case .networkShares:
            let model = NetworkShares.shared
            HStack(spacing: 6) {
                Button(model.isChecking ? String(localized: "Проверка…") : String(localized: "Проверить сейчас")) {
                    model.checkNow()
                }
                .buttonStyle(ChipStyle(tint: tool.tint, isActive: false, isDefault: false))
                .disabled(model.isChecking)
            }
        case .screenRecorder, .windowRecorder, .audioRecorder, .eyedropper:
            EmptyView()
        }
    }
}

/// «+15 мин», «+30 мин», «+1 ч» — продлить идущий таймер.
private struct ExtendChips: View {
    let minutes: [Int]
    let tint: Color
    let extend: @MainActor (Int) -> Void

    var body: some View {
        HStack(spacing: 6) {
            ForEach(minutes, id: \.self) { value in
                Button("+\(DurationFormat.short(value))") { extend(value) }
                    .buttonStyle(ChipStyle(tint: tint, isActive: false, isDefault: false))
            }
        }
    }
}

/// Скорость и объём в одну сторону: «↓ 3,1 МБ/с · 1,2 ГБ».
private struct TrafficStat: View {
    let arrow: String
    let rate: Double
    let total: UInt64

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text("\(arrow) \(ByteFormat.rate(rate))")
                .font(.system(size: 12, weight: .semibold))
            Text(ByteFormat.bytes(total))
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
        .monospacedDigit()
        .lineLimit(1)
    }
}

/// Главная кнопка оборота: запустить с последним вариантом или остановить.
struct PrimaryButtonStyle: ButtonStyle {
    let tint: Color
    let isProminent: Bool
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        configuration.label
            .font(.system(size: 12.5, weight: .semibold))
            .lineLimit(1)
            .frame(maxWidth: .infinity)
            .frame(height: 32)
            .foregroundStyle(isProminent ? Color.white : Color.primary)
            .background(shape.fill(isProminent ? AnyShapeStyle(tint) : AnyShapeStyle(Color.primary.opacity(0.12))))
            .opacity(isEnabled ? (configuration.isPressed ? 0.8 : 1) : 0.45)
            .contentShape(shape)
    }
}
