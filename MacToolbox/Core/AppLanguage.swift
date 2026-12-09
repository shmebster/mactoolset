import AppKit

/// Язык интерфейса независимо от системного. Меняется через `AppleLanguages` в настройках
/// самого приложения и применяется после перезапуска.
enum AppLanguage: String, CaseIterable, Identifiable {
    case system, ru, en

    var id: Self { self }

    /// Названия языков на самих языках — их не переводим.
    var title: String {
        switch self {
        case .system: String(localized: "Как в системе")
        case .ru: "Русский"
        case .en: "English"
        }
    }

    private static let key = "ui.language"

    static var current: AppLanguage {
        UserDefaults.standard.string(forKey: key).flatMap(AppLanguage.init) ?? .system
    }

    /// Сохраняет выбор и перезапускает приложение.
    @MainActor
    static func apply(_ language: AppLanguage) {
        guard language != current else { return }
        let defaults = UserDefaults.standard
        defaults.set(language.rawValue, forKey: key)
        if language == .system {
            defaults.removeObject(forKey: "AppleLanguages")
        } else {
            defaults.set([language.rawValue], forKey: "AppleLanguages")
        }
        relaunch()
    }

    @MainActor
    private static func relaunch() {
        // Новый экземпляр запускаем, когда этот уже завершится, иначе `open` просто активирует текущий.
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = ["-c", "sleep 0.5; /usr/bin/open \"$0\"", Bundle.main.bundlePath]
        do {
            try task.run()
            NSApp.terminate(nil)
        } catch {
            NSLog("AppLanguage: relaunch failed: \(error)")
        }
    }
}
