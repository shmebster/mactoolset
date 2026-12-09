import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Оборот панели для WireGuard: статистика, профили, импорт и установка wireguard-tools.
struct WireGuardOptions: View {
    private let model = WireGuard.shared
    let done: @MainActor () -> Void
    @State private var isDropTargeted = false
    @AppStorage("ui.wireguard.passwordlessOfferDismissed") private var offerDismissed = false

    private let tint = Tool.wireGuard.tint

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch model.tools {
            case .ready:
                profileList
            case .noTools(let brew):
                InstallHint(
                    text: String(localized: "Для VPN нужен wireguard-tools из Homebrew."),
                    button: String(localized: "Установить через Homebrew"),
                    tint: tint,
                    action: { WgQuick.installTools(brew: brew) },
                    recheck: model.refresh
                )
            case .noBrew:
                InstallHint(
                    text: String(localized: "Для VPN нужен wireguard-tools, а он ставится через Homebrew. Установите Homebrew, затем вернитесь сюда."),
                    button: String(localized: "Установить Homebrew"),
                    tint: tint,
                    action: WgQuick.openHomebrewSite,
                    recheck: model.refresh
                )
            }

            if let error = model.errorMessage {
                Text(error)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(6)
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(tint, style: StrokeStyle(lineWidth: 1.5, dash: [5, 3]))
                .opacity(isDropTargeted ? 1 : 0)
        )
        .padding(-6)
        .dropDestination(for: URL.self) { urls, _ in
            let files = urls.filter { ["conf", "zip"].contains($0.pathExtension.lowercased()) }
            guard !files.isEmpty else { return false }
            model.importFiles(files)
            return true
        } isTargeted: { isDropTargeted = $0 }
    }

    @ViewBuilder
    private var profileList: some View {
        if model.phase == .connected {
            ConnectionStats(model: model)
            Divider()
        }

        if model.helper == .outdated {
            PasswordlessOffer(
                text: String(localized: "Помощник для подключения без пароля устарел."),
                button: String(localized: "Обновить"),
                tint: tint,
                isBusy: model.isHelperBusy,
                install: { Self.confirmInstallHelper() },
                dismiss: nil
            )
        } else if model.helper == .notInstalled, !offerDismissed, !model.profiles.isEmpty {
            PasswordlessOffer(
                text: String(localized: "Пароль администратора спрашивается при каждом подключении."),
                button: String(localized: "Не спрашивать"),
                tint: tint,
                isBusy: model.isHelperBusy,
                install: { Self.confirmInstallHelper() },
                dismiss: { offerDismissed = true }
            )
        }

        if model.profiles.isEmpty {
            Text("Импортируйте конфиг .conf или архив .zip — кнопкой ниже или перетащив файлы сюда.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            VStack(spacing: 6) {
                ForEach(model.profiles) { profile in
                    ProfileRow(
                        profile: profile,
                        tint: tint,
                        isActive: model.activeProfile == profile.name && model.isActive,
                        isDefault: model.defaultProfile == profile.name,
                        connect: {
                            model.connect(profile.name)
                            done()
                        },
                        delete: { confirmDelete(profile.name) }
                    )
                    .disabled(model.isBusy)
                }
            }
        }

        HStack {
            Button("Импортировать…", action: pickFiles)
            Spacer()
            Button("Папка профилей") {
                NSWorkspace.shared.open(WireGuardStore.folder)
            }
            .disabled(model.profiles.isEmpty)
        }
        .controlSize(.small)
    }

    private func pickFiles() {
        MenuBarPanel.dismiss()
        NSApp.activate()
        let panel = NSOpenPanel()
        panel.title = String(localized: "Импорт профилей WireGuard")
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [UTType(filenameExtension: "conf"), .zip].compactMap { $0 }
        guard panel.runModal() == .OK else { return }
        model.importFiles(panel.urls)
    }

    /// Объясняет, что будет установлено, и ставит помощника (один запрос пароля).
    static func confirmInstallHelper() {
        MenuBarPanel.dismiss()
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = String(localized: "Подключать WireGuard без пароля?")
        alert.informativeText = String(localized: """
        Mac Toolbox один раз попросит пароль и установит:
        • копию wireguard-tools в каталог, принадлежащий root;
        • небольшую обёртку и правило sudoers, разрешающее запускать без пароля только её.

        Без пароля подключаются только профили из Mac Toolbox и только без команд PreUp/PostUp/PreDown/PostDown — для них пароль по-прежнему нужен. Любая программа, запущенная от вашего имени, сможет поднять или опустить такой туннель.

        После обновления wireguard-tools через Homebrew помощник продолжит работать со старой копией; обновить её можно, выключив и снова включив этот режим в настройках.
        """)
        alert.addButton(withTitle: String(localized: "Установить"))
        alert.addButton(withTitle: String(localized: "Отмена"))
        if alert.runModal() == .alertFirstButtonReturn {
            WireGuard.shared.installHelper()
        }
    }

    private func confirmDelete(_ name: String) {
        MenuBarPanel.dismiss()
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = String(localized: "Удалить профиль «\(name)»?")
        alert.informativeText = String(localized: "Файл конфигурации будет удалён без возможности восстановления.")
        alert.alertStyle = .warning
        alert.addButton(withTitle: String(localized: "Удалить")).hasDestructiveAction = true
        alert.addButton(withTitle: String(localized: "Отмена"))
        if alert.runModal() == .alertFirstButtonReturn {
            model.delete(name)
        }
    }
}

private struct ProfileRow: View {
    let profile: WireGuardProfile
    let tint: Color
    let isActive: Bool
    let isDefault: Bool
    let connect: () -> Void
    let delete: () -> Void

    var body: some View {
        Button(action: connect) {
            HStack(spacing: 6) {
                Text(profile.name)
                Spacer(minLength: 6)
                if let endpoint = profile.endpoint {
                    Text(endpoint)
                        .font(.system(size: 10))
                        .opacity(0.65)
                        .truncationMode(.middle)
                }
                if profile.hasScripts {
                    Text("⚠︎")
                        .help("Конфиг содержит команды PreUp/PostUp/PreDown/PostDown — они выполняются от root")
                }
            }
            .padding(.horizontal, 10)
        }
        .buttonStyle(ChipStyle(tint: tint, isActive: isActive, isDefault: isDefault))
        .contextMenu {
            Button("Показать в Finder") { WireGuardStore.reveal(profile.name) }
            Button("Удалить…", action: delete)
                .disabled(isActive)
        }
    }
}

private struct ConnectionStats: View {
    let model: WireGuard

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 4) {
            if let traffic = model.traffic {
                row(String(localized: "↓ Получено"), "\(ByteFormat.bytes(traffic.received)) · \(ByteFormat.rate(traffic.receiveRate))")
                row(String(localized: "↑ Отправлено"), "\(ByteFormat.bytes(traffic.sent)) · \(ByteFormat.rate(traffic.sendRate))")
            }
            if let stats = model.peerStats {
                row(String(localized: "Рукопожатие"), stats.latestHandshake.map { Self.ago($0, now: model.now) } ?? String(localized: "ещё не было"))
            }
            if let server = model.peerStats?.endpoint ?? model.activeProfileInfo?.endpoint {
                row(String(localized: "Сервер"), server)
            }
            let address = (model.activeProfileInfo?.addresses ?? []).joined(separator: ", ")
            row(String(localized: "Интерфейс"), [model.interface, address.isEmpty ? nil : address].compactMap { $0 }.joined(separator: " · "))
        }
        .monospacedDigit()
    }

    private func row(_ title: String, _ value: String) -> some View {
        GridRow {
            Text(title).foregroundStyle(.secondary)
            Text(value)
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
        }
    }

    private static func ago(_ date: Date, now: Date) -> String {
        let seconds = max(0, Int(now.timeIntervalSince(date)))
        switch seconds {
        case ..<60: return String(localized: "\(seconds) с назад")
        case ..<3600: return String(localized: "\(seconds / 60) мин назад")
        default: return String(localized: "\(seconds / 3600) ч назад")
        }
    }
}

private struct PasswordlessOffer: View {
    let text: String
    let button: String
    let tint: Color
    let isBusy: Bool
    let install: () -> Void
    let dismiss: (() -> Void)?

    var body: some View {
        HStack(spacing: 8) {
            Text(text)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            if isBusy {
                ProgressView().controlSize(.small)
            } else {
                Button(button, action: install)
                    .buttonStyle(ChipStyle(tint: tint, isActive: false, isDefault: true))
                    .frame(width: 110)
                if let dismiss {
                    Button(action: dismiss) { Text("✕").foregroundStyle(.secondary) }
                        .buttonStyle(.plain)
                        .help("Не предлагать")
                }
            }
        }
    }
}

private struct InstallHint: View {
    let text: String
    let button: String
    let tint: Color
    let action: @MainActor () -> Void
    let recheck: @MainActor () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(text)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                Button(button) { action() }
                    .buttonStyle(ChipStyle(tint: tint, isActive: true, isDefault: false))
                Button("Проверить снова") { recheck() }
                    .buttonStyle(ChipStyle(tint: tint, isActive: false, isDefault: false))
            }
        }
    }
}
