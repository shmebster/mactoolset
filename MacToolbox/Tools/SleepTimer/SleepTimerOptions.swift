import SwiftUI

/// Оборот панели для «Таймера сна»: действие, длительность и продление идущего таймера.
struct SleepTimerOptions: View {
    @Bindable private var model = SleepTimer.shared
    let done: @MainActor () -> Void

    private let tint = Tool.sleepTimer.tint

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ChipPicker(options: SleepAction.allCases, title: \.title, selection: $model.action, tint: tint)

            DurationPicker(
                presets: SleepTimer.presets,
                tint: tint,
                activeMinutes: model.activeMinutes,
                defaultMinutes: model.lastMinutes,
                onPick: {
                    model.start(minutes: $0)
                    done()
                }
            )

            if model.isActive {
                HStack(spacing: 6) {
                    ForEach([5, 15, 30], id: \.self) { minutes in
                        Button("+\(minutes) мин") { model.extend(minutes: minutes) }
                            .buttonStyle(ChipStyle(tint: tint, isActive: false, isDefault: false))
                    }
                }
            }
        }
    }
}
