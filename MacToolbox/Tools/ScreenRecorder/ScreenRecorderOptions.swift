import SwiftUI

/// Оборот панели для «Записи экрана»: выбор режима сразу начинает запись (панель при этом закрывается).
struct ScreenRecorderOptions: View {
    private let model = ScreenRecorder.screen

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                ForEach(CaptureMode.screenModes) { mode in
                    Button(mode.title) { model.start(mode: mode) }
                        .buttonStyle(ChipStyle(
                            tint: Tool.screenRecorder.tint,
                            isActive: model.isActive && model.mode == mode,
                            isDefault: model.mode == mode
                        ))
                        .disabled(model.isActive || model.isBlocked)
                }
            }
            RecorderOptions(model: model)
        }
    }
}

/// Оборот панели для «Записи окна»: окно выбирается системным пикером при запуске.
struct WindowRecorderOptions: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            RecorderOptions(model: .window)
        }
    }
}

/// Общие настройки записи: звук, курсор, клики + ошибка и последняя запись.
private struct RecorderOptions: View {
    @Bindable var model: ScreenRecorder

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
            GridRow {
                Toggle("Системный звук", isOn: $model.systemAudio)
                Toggle("Микрофон", isOn: $model.microphone)
            }
            GridRow {
                Toggle("Курсор", isOn: $model.showCursor)
                Toggle("Подсветка кликов", isOn: $model.showClicks)
            }
        }
        .toggleStyle(.checkbox)
        .disabled(model.isActive)

        RecordingFooter(
            errorMessage: model.errorMessage,
            lastRecording: model.lastRecording,
            openSettings: Permissions.openScreenRecordingSettings,
            reveal: model.revealLastRecording
        )
    }
}

/// Ошибка с кнопкой «Настройки» и ссылка на последнюю запись.
struct RecordingFooter: View {
    let errorMessage: String?
    let lastRecording: URL?
    let openSettings: @MainActor () -> Void
    let reveal: @MainActor () -> Void

    var body: some View {
        if let errorMessage {
            HStack(alignment: .firstTextBaseline) {
                Text(errorMessage)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("Настройки…") { openSettings() }
                    .controlSize(.small)
            }
        }
        if let lastRecording {
            Button {
                reveal()
            } label: {
                Text("Последняя: \(lastRecording.lastPathComponent)")
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .buttonStyle(.link)
        }
    }
}
