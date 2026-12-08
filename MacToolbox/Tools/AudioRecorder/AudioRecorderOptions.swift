import SwiftUI

/// Оборот панели для «Записи звука»: выбор источника сразу начинает запись.
struct AudioRecorderOptions: View {
    private let model = AudioRecorder.shared
    let done: @MainActor () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                ForEach(AudioSource.allCases) { source in
                    Button(source.title) {
                        model.source = source
                        model.start()
                        done()
                    }
                    .buttonStyle(ChipStyle(
                        tint: Tool.audioRecorder.tint,
                        isActive: model.isActive && model.source == source,
                        isDefault: model.source == source
                    ))
                    .disabled(model.isActive)
                }
            }

            RecordingFooter(
                errorMessage: model.errorMessage,
                lastRecording: model.lastRecording,
                openSettings: {
                    model.source.includesMicrophone
                        ? Permissions.openMicrophoneSettings()
                        : Permissions.openScreenRecordingSettings()
                },
                reveal: model.revealLastRecording
            )
        }
    }
}
