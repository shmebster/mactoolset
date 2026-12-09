import AppKit
import Observation

enum SleepAction: String, CaseIterable, Identifiable {
    case sleep, displayOff, shutdown

    var id: Self { self }

    var title: String {
        switch self {
        case .sleep: String(localized: "Сон")
        case .displayOff: String(localized: "Экран")
        case .shutdown: String(localized: "Выключить")
        }
    }

    var countdownPrefix: String {
        switch self {
        case .sleep: String(localized: "Сон через")
        case .displayOff: String(localized: "Экран погаснет через")
        case .shutdown: String(localized: "Выключение через")
        }
    }

    @MainActor
    func perform() {
        switch self {
        case .sleep:
            Self.pmset("sleepnow")
        case .displayOff:
            Self.pmset("displaysleepnow")
        case .shutdown:
            var error: NSDictionary?
            NSAppleScript(source: #"tell application "System Events" to shut down"#)?
                .executeAndReturnError(&error)
            if let error { NSLog("SleepTimer: shutdown failed: \(error)") }
        }
    }

    private static func pmset(_ command: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        process.arguments = [command]
        do { try process.run() } catch { NSLog("SleepTimer: pmset \(command) failed: \(error)") }
    }
}

@MainActor
@Observable
final class SleepTimer {
    static let shared = SleepTimer()
    static let presets = [5, 10, 15, 30, 45, 60, 90, 120]

    private(set) var isActive = false
    private(set) var activeMinutes: Int?
    private(set) var endDate: Date?
    /// Остаток в минутах — меняется раз в минуту.
    private(set) var remainingMinutes: Int?

    var lastMinutes: Int {
        didSet { UserDefaults.standard.set(lastMinutes, forKey: Keys.lastMinutes) }
    }

    var action: SleepAction {
        didSet { UserDefaults.standard.set(action.rawValue, forKey: Keys.action) }
    }

    /// Вызывается прямо перед выполнением действия.
    @ObservationIgnored var willFire: (@MainActor () -> Void)?
    @ObservationIgnored private let ticker = Ticker()

    private enum Keys {
        static let lastMinutes = "sleepTimer.lastMinutes"
        static let action = "sleepTimer.action"
    }

    init() {
        let defaults = UserDefaults.standard
        lastMinutes = defaults.object(forKey: Keys.lastMinutes) as? Int ?? 30
        action = defaults.string(forKey: Keys.action).flatMap(SleepAction.init(rawValue:)) ?? .sleep
    }

    func toggle() {
        isActive ? stop() : start(minutes: lastMinutes)
    }

    func start(minutes: Int) {
        guard minutes > 0 else { return }
        lastMinutes = minutes
        isActive = true
        activeMinutes = minutes
        endDate = Date().addingTimeInterval(TimeInterval(minutes * 60))
        updateRemaining()
        ticker.start(reason: "Sleep Timer countdown") { [weak self] in self?.tick() }
    }

    func extend(minutes: Int) {
        guard let endDate else { return }
        self.endDate = endDate.addingTimeInterval(TimeInterval(minutes * 60))
        updateRemaining()
    }

    func stop() {
        ticker.stop()
        isActive = false
        activeMinutes = nil
        endDate = nil
        remainingMinutes = nil
    }

    private func updateRemaining() {
        let minutes = endDate.map(DurationFormat.minutesLeft(until:))
        if minutes != remainingMinutes { remainingMinutes = minutes }
    }

    private func tick() {
        guard let endDate, Date() >= endDate else {
            updateRemaining()
            return
        }
        let action = action
        stop()
        willFire?()
        action.perform()
    }
}
