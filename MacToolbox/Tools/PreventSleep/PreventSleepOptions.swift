import SwiftUI

/// Оборот панели для «Не засыпать»: выбор длительности сразу запускает.
struct PreventSleepOptions: View {
    @Bindable private var model = PreventSleep.shared
    let done: @MainActor () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            DurationPicker(
                presets: PreventSleep.presets,
                tint: Tool.preventSleep.tint,
                activeMinutes: model.activeMinutes,
                defaultMinutes: model.lastMinutes,
                onPick: {
                    model.start(minutes: $0)
                    done()
                }
            )
            Toggle("Не гасить экран", isOn: $model.keepDisplayOn)
                .toggleStyle(.checkbox)
        }
    }
}
