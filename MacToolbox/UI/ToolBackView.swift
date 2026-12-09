import SwiftUI

/// Оборот панели: варианты одного инструмента. Выбор варианта запускает его и возвращает лицевую сторону.
struct ToolBackView: View {
    let tool: Tool
    let close: @MainActor () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Button(action: close) {
                    SVGImage("chevron", size: 12)
                        .rotationEffect(.degrees(180))
                        .frame(width: 26, height: 26)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(Color.primary.opacity(0.1))
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
                .help("Назад")
                .accessibilityLabel("Назад")

                VStack(alignment: .leading, spacing: 1) {
                    Text(tool.title)
                        .font(.system(size: 13, weight: .semibold))
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(tool.hasError ? AnyShapeStyle(.red) : AnyShapeStyle(tool.tint))
                        .monospacedDigit()
                }
                .lineLimit(1)

                Spacer(minLength: 4)
                ToolBadge(tool: tool)
            }

            options
                .font(.system(size: 12))

            if tool.isRunning {
                Button(tool.stopLabel) {
                    tool.stop()
                    close()
                }
                .buttonStyle(PrimaryButtonStyle(tint: tool.tint, isProminent: false))
                .disabled(!tool.canStop)
            } else if tool.availability != .needsSetup {
                Button("\(tool.startLabel) · \(tool.lastCaption)") {
                    tool.start()
                    close()
                }
                .buttonStyle(PrimaryButtonStyle(tint: tool.tint, isProminent: true))
                .disabled(tool.availability != .ready)
            }
        }
        .padding(12)
    }

    private var subtitle: String {
        if tool.isRunning { return String(localized: "работает · \(tool.runningSubtitle)") }
        if tool.hasError { return String(localized: "ошибка — подробности ниже") }
        switch tool.availability {
        case .needsSetup: return tool.setupHint
        case .blocked: return String(localized: "идёт другая запись")
        case .ready: return String(localized: "по клику: \(tool.lastCaption)")
        }
    }

    @ViewBuilder
    private var options: some View {
        switch tool {
        case .preventSleep: PreventSleepOptions(done: close)
        case .sleepTimer: SleepTimerOptions(done: close)
        case .screenRecorder: ScreenRecorderOptions()
        case .windowRecorder: WindowRecorderOptions()
        case .audioRecorder: AudioRecorderOptions(done: close)
        case .eyedropper: EyedropperOptions()
        case .networkShares: NetworkSharesOptions()
        case .wireGuard: WireGuardOptions(done: close)
        }
    }
}
