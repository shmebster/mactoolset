import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct WireGuardView: View {
    private let model = WireGuard.shared
    @AppStorage("ui.expanded.wireguard") private var isExpanded = false
    @State private var isDropTargeted = false
    @AppStorage("ui.wireguard.passwordlessOfferDismissed") private var offerDismissed = false

    private let tint = Color.teal

    var body: some View {
        ToolCard(
            icon: "wireguard",
            tint: tint,
            title: "WireGuard",
            status: status,
            isActive: model.isActive,
            isToggleEnabled: isToggleEnabled,
            onToggle: { model.toggle() },
            isExpanded: $isExpanded
        ) {
            VStack(alignment: .leading, spacing: 10) {
                switch model.tools {
                case .ready:
                    profileList
                case .noTools(let brew):
                    InstallHint(
                        text: "Для VPN нужен wireguard-tools из Homebrew.",
                        button: "Установить через Homebrew",
                        tint: tint,
                        action: { WgQuick.installTools(brew: brew) },
                        recheck: model.refresh
                    )
                case .noBrew:
                    InstallHint(
                        text: "Для VPN нужен wireguard-tools, а он ставится через Homebrew. Установите Homebrew, затем вернитесь сюда.",
                        button: "Установить Homebrew",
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
            .font(.system(size: 12))
        }
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(tint, style: StrokeStyle(lineWidth: 1.5, dash: [5, 3]))
                .opacity(isDropTargeted ? 1 : 0)
        )
        .dropDestination(for: URL.self) { urls, _ in
            let files = urls.filter { ["conf", "zip"].contains($0.pathExtension.lowercased()) }
            guard !files.isEmpty else { return false }
            model.importFiles(files)
            isExpanded = true
            return true
        } isTargeted: { isDropTargeted = $0 }
        .onAppear {
            model.refresh()
            model.isPanelVisible = true
        }
        .onDisappear { model.isPanelVisible = false }
    }

    @ViewBuilder
    private var profileList: some View {
        if model.phase == .connected {
            ConnectionStats(model: model)
            Divider()
        }

        if model.helper == .outdated {
            PasswordlessOffer(
                text: "Помощник для подключения без пароля устарел.",
                button: "Обновить",
                tint: tint,
                isBusy: model.isHelperBusy,
                install: { Self.confirmInstallHelper() },
                dismiss: nil
            )
        } else if model.helper == .notInstalled, !offerDismissed, !model.profiles.isEmpty {
            PasswordlessOffer(
                text: "Пароль администратора спрашивается при каждом подключении.",
                button: "Не спрашивать",
                tint: tint,
                isBusy: model.isHelperBusy,
                install: { Self.confirmInstallHelper() },
                dismiss: { offerDismissed = true }
            )
        }

        if model.profiles.isEmpty {
            Text("Импортируйте конфиг .conf или архив .zip — кнопкой ниже или перетащив файлы на карточку.")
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
                        connect: { model.connect(profile.name) },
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

    private var isToggleEnabled: Bool {
        guard case .ready = model.tools, !model.isBusy else { return false }
        return model.isActive || model.defaultProfile != nil
    }

    private var status: String {
        switch model.phase {
        case .connecting:
            return "Подключение…"
        case .disconnecting:
            return "Отключение…"
        case .connected:
            let elapsed = DurationFormat.countdown(model.elapsed ?? 0)
            return "Подключено · \(model.activeProfile ?? "") · \(elapsed)"
        case .idle:
            guard case .ready = model.tools else { return "Нужен wireguard-tools" }
            if model.errorMessage != nil { return "Ошибка — подробности ниже" }
            guard let name = model.defaultProfile else { return "Нет профилей" }
            return "По умолчанию: \(name)"
        }
    }

    private func pickFiles() {
        MenuBarPanel.dismiss()
        NSApp.activate()
        let panel = NSOpenPanel()
        panel.title = "Импорт профилей WireGuard"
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
        alert.messageText = "Подключать WireGuard без пароля?"
        alert.informativeText = """
        Mac Toolbox один раз попросит пароль и установит:
        • копию wireguard-tools в каталог, принадлежащий root;
        • небольшую обёртку и правило sudoers, разрешающее запускать без пароля только её.

        Без пароля подключаются только профили из Mac Toolbox и только без команд PreUp/PostUp/PreDown/PostDown — для них пароль по-прежнему нужен. Любая программа, запущенная от вашего имени, сможет поднять или опустить такой туннель.

        После обновления wireguard-tools через Homebrew помощник продолжит работать со старой копией; обновить её можно, выключив и снова включив этот режим в настройках.
        """
        alert.addButton(withTitle: "Установить")
        alert.addButton(withTitle: "Отмена")
        if alert.runModal() == .alertFirstButtonReturn {
            WireGuard.shared.installHelper()
        }
    }

    private func confirmDelete(_ name: String) {
        MenuBarPanel.dismiss()
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = "Удалить профиль «\(name)»?"
        alert.informativeText = "Файл конфигурации будет удалён без возможности восстановления."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Удалить").hasDestructiveAction = true
        alert.addButton(withTitle: "Отмена")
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
                row("↓ Получено", "\(Self.bytes(traffic.received)) · \(Self.rate(traffic.receiveRate))")
                row("↑ Отправлено", "\(Self.bytes(traffic.sent)) · \(Self.rate(traffic.sendRate))")
            }
            if let stats = model.peerStats {
                row("Рукопожатие", stats.latestHandshake.map { Self.ago($0, now: model.now) } ?? "ещё не было")
            }
            if let server = model.peerStats?.endpoint ?? model.activeProfileInfo?.endpoint {
                row("Сервер", server)
            }
            let address = (model.activeProfileInfo?.addresses ?? []).joined(separator: ", ")
            row("Интерфейс", [model.interface, address.isEmpty ? nil : address].compactMap { $0 }.joined(separator: " · "))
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

    private static func bytes(_ value: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(clamping: value), countStyle: .file)
    }

    private static func rate(_ value: Double) -> String {
        "\(ByteCountFormatter.string(fromByteCount: Int64(value), countStyle: .file))/с"
    }

    private static func ago(_ date: Date, now: Date) -> String {
        let seconds = max(0, Int(now.timeIntervalSince(date)))
        switch seconds {
        case ..<60: return "\(seconds) с назад"
        case ..<3600: return "\(seconds / 60) мин назад"
        default: return "\(seconds / 3600) ч назад"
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
