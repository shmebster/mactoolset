import AppKit
import SwiftUI

/// Оборот панели для «Не засыпать»: на время, пока открыто приложение или пока подключена зарядка.
/// Выбор варианта сразу запускает.
struct PreventSleepOptions: View {
    @Bindable private var model = PreventSleep.shared
    let done: @MainActor () -> Void

    @State private var tab: PreventSleep.Mode = PreventSleep.shared.activeMode ?? PreventSleep.shared.mode

    private var tint: Color { Tool.preventSleep.tint }

    private var modes: [PreventSleep.Mode] {
        PreventSleep.Mode.allCases.filter { $0 != .power || model.power.hasBattery }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ChipPicker(options: modes, title: \.title, selection: $tab, tint: tint)

            switch tab {
            case .time:
                DurationPicker(
                    presets: PreventSleep.presets,
                    tint: tint,
                    activeMinutes: model.activeMode == .time ? model.activeMinutes : nil,
                    defaultMinutes: model.mode == .time ? model.lastMinutes : -1,
                    onPick: {
                        model.start(minutes: $0)
                        done()
                    }
                )
            case .app:
                AppPicker(model: model, tint: tint) {
                    model.start(until: $0)
                    done()
                }
            case .power:
                PowerPane(model: model, tint: tint) {
                    model.startWhilePowered()
                    done()
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                Toggle("Не гасить экран", isOn: $model.keepDisplayOn)
                if model.power.hasBattery {
                    Toggle("Выключить при заряде ниже \(PreventSleep.lowBatteryPercent)%", isOn: $model.stopOnLowBattery)
                        .help("Срабатывает только от батареи")
                }
            }
            .toggleStyle(.checkbox)

            if !model.isActive, let reason = model.lastStopReason {
                Text("Выключилось само: \(reason)")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
        }
    }
}

extension PreventSleep.Mode {
    var title: String {
        switch self {
        case .time: String(localized: "Время")
        case .app: String(localized: "Приложение")
        case .power: String(localized: "Зарядка")
        }
    }
}

/// Запущенные приложения двумя колонками; клик — не засыпать, пока приложение открыто.
private struct AppPicker: View {
    let model: PreventSleep
    let tint: Color
    let pick: @MainActor (NSRunningApplication) -> Void

    @State private var apps: [NSRunningApplication] = []

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 2)

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Mac не уснёт, пока приложение открыто.")
                .foregroundStyle(.secondary)
            ScrollView {
                LazyVGrid(columns: columns, spacing: 6) {
                    ForEach(apps, id: \.processIdentifier) { app in
                        let isWatched = app.bundleIdentifier == model.watchedApp?.bundleID
                        Button { pick(app) } label: {
                            HStack(spacing: 6) {
                                if let icon = app.icon {
                                    Image(nsImage: icon)
                                        .resizable()
                                        .frame(width: 16, height: 16)
                                }
                                Text(app.localizedName ?? app.bundleIdentifier ?? "")
                                    .truncationMode(.tail)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 8)
                        }
                        .buttonStyle(ChipStyle(
                            tint: tint,
                            isActive: model.activeMode == .app && isWatched,
                            isDefault: model.mode == .app && isWatched
                        ))
                    }
                }
            }
            .scrollIndicators(.automatic)
            .frame(maxHeight: 160)
            .fixedSize(horizontal: false, vertical: true)
        }
        .onAppear { apps = PreventSleep.runningApps() }
    }
}

/// Не засыпать, пока Mac на зарядке.
private struct PowerPane: View {
    let model: PreventSleep
    let tint: Color
    let start: @MainActor () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Mac не уснёт, пока подключена зарядка. Отключите — и он снова сможет засыпать.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Text(status)
                    .monospacedDigit()
                Spacer()
                Button("Пока на зарядке", action: start)
                    .buttonStyle(ChipStyle(
                        tint: tint,
                        isActive: model.activeMode == .power,
                        isDefault: model.mode == .power
                    ))
                    .frame(width: 130)
                    .disabled(!model.power.isOnAC)
            }
        }
    }

    private var status: String {
        let percent = model.power.batteryPercent.map { " · \($0)%" } ?? ""
        return (model.power.isOnAC ? String(localized: "От сети") : String(localized: "От батареи")) + percent
    }
}
