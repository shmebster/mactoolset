import AppKit
import IOKit.pwr_mgt
import Observation

@MainActor
@Observable
final class PreventSleep {
    static let shared = PreventSleep()
    static let presets = [15, 30, 60, 120, 180, 300, 480, 0]
    /// Порог заряда для «Выключить при низком заряде».
    static let lowBatteryPercent = 20

    /// До какого момента Mac не засыпает.
    enum Mode: String, CaseIterable, Identifiable {
        /// На время (или бессрочно).
        case time
        /// Пока открыто выбранное приложение.
        case app
        /// Пока подключена зарядка.
        case power

        var id: Self { self }
    }

    /// Приложение, пока открыто которое Mac не засыпает.
    struct WatchedApp: Equatable {
        let bundleID: String
        let name: String
    }

    private(set) var isActive = false
    /// Режим текущей сессии.
    private(set) var activeMode: Mode?
    /// Длительность текущей сессии (0 — бессрочно); только для режима «на время».
    private(set) var activeMinutes: Int?
    private(set) var endDate: Date?
    /// Остаток в минутах. Меняется раз в минуту, поэтому UI и меню-бар не перерисовываются каждую секунду.
    private(set) var remainingMinutes: Int?
    /// Почему сессия закончилась сама (закрыли приложение, отключили зарядку). Сбрасывается при следующем запуске.
    private(set) var lastStopReason: String?
    private(set) var power = PowerState.current()

    /// Режим по клику на плитку.
    var mode: Mode {
        didSet { UserDefaults.standard.set(mode.rawValue, forKey: Keys.mode) }
    }

    /// Последняя выбранная длительность — используется по клику в режиме «на время».
    var lastMinutes: Int {
        didSet { UserDefaults.standard.set(lastMinutes, forKey: Keys.lastMinutes) }
    }

    /// Последнее выбранное приложение для режима «пока открыто приложение».
    private(set) var watchedApp: WatchedApp? {
        didSet {
            UserDefaults.standard.set(watchedApp?.bundleID, forKey: Keys.appBundleID)
            UserDefaults.standard.set(watchedApp?.name, forKey: Keys.appName)
        }
    }

    var keepDisplayOn: Bool {
        didSet {
            UserDefaults.standard.set(keepDisplayOn, forKey: Keys.keepDisplayOn)
            if isActive { createAssertion() }
        }
    }

    /// Выключать, когда Mac работает от батареи и заряд опустился ниже `lowBatteryPercent`.
    var stopOnLowBattery: Bool {
        didSet {
            UserDefaults.standard.set(stopOnLowBattery, forKey: Keys.stopOnLowBattery)
            checkPower()
        }
    }

    @ObservationIgnored private var assertionID: IOPMAssertionID = 0
    @ObservationIgnored private let ticker = Ticker()
    @ObservationIgnored private let powerMonitor = PowerMonitor()
    @ObservationIgnored private var terminationObserver: NSObjectProtocol?

    private enum Keys {
        static let mode = "preventSleep.mode"
        static let lastMinutes = "preventSleep.lastMinutes"
        static let appBundleID = "preventSleep.appBundleID"
        static let appName = "preventSleep.appName"
        static let keepDisplayOn = "preventSleep.keepDisplayOn"
        static let stopOnLowBattery = "preventSleep.stopOnLowBattery"
    }

    init() {
        let defaults = UserDefaults.standard
        mode = defaults.string(forKey: Keys.mode).flatMap(Mode.init) ?? .time
        lastMinutes = defaults.object(forKey: Keys.lastMinutes) as? Int ?? 60
        keepDisplayOn = defaults.object(forKey: Keys.keepDisplayOn) as? Bool ?? true
        stopOnLowBattery = defaults.object(forKey: Keys.stopOnLowBattery) as? Bool ?? true
        if let bundleID = defaults.string(forKey: Keys.appBundleID) {
            watchedApp = WatchedApp(bundleID: bundleID, name: defaults.string(forKey: Keys.appName) ?? bundleID)
        }
        if mode == .power && !power.hasBattery { mode = .time }
        if mode == .app && watchedApp == nil { mode = .time }
        // Питание отслеживаем всегда: панель показывает его, а сессия может зависеть от зарядки.
        powerMonitor.start { [weak self] in self?.checkPower() }
    }

    // MARK: - Запуск

    /// Почему последний режим запустить нельзя.
    var startBlocker: String? {
        switch mode {
        case .time: return nil
        case .app:
            guard let watchedApp else { return String(localized: "приложение не выбрано") }
            return Self.isRunning(watchedApp.bundleID) ? nil : String(localized: "\(watchedApp.name) не запущен")
        case .power: return power.isOnAC ? nil : String(localized: "зарядка не подключена")
        }
    }

    /// Режимы, кроме «на время», которые можно выбрать без оборота панели (колесом над плиткой).
    var quickModes: [Mode] {
        var modes: [Mode] = []
        if power.hasBattery { modes.append(.power) }
        if watchedApp != nil { modes.append(.app) }
        return modes
    }

    /// Подпись варианта по клику: «1 ч», «на зарядке», «пока Xcode».
    var lastCaption: String {
        switch mode {
        case .time: DurationFormat.short(lastMinutes)
        case .app: String(localized: "пока \(watchedApp?.name ?? String(localized: "приложение"))")
        case .power: String(localized: "на зарядке")
        }
    }

    func startLast() {
        switch mode {
        case .time: start(minutes: lastMinutes)
        case .app: if let watchedApp { start(until: watchedApp) }
        case .power: startWhilePowered()
        }
    }

    func start(minutes: Int) {
        mode = .time
        lastMinutes = minutes
        begin(.time)
        activeMinutes = minutes
        endDate = minutes > 0 ? Date().addingTimeInterval(TimeInterval(minutes * 60)) : nil
        updateRemaining()

        if endDate != nil {
            ticker.start(reason: "Prevent Sleep countdown") { [weak self] in self?.tick() }
        }
    }

    /// Не засыпать, пока открыто приложение.
    func start(until app: NSRunningApplication) {
        guard let bundleID = app.bundleIdentifier else { return }
        start(until: WatchedApp(bundleID: bundleID, name: app.localizedName ?? bundleID))
    }

    private func start(until app: WatchedApp) {
        watchedApp = app
        mode = .app
        guard Self.isRunning(app.bundleID) else { return }
        begin(.app)
        terminationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkApp() }
        }
    }

    /// Не засыпать, пока подключена зарядка.
    func startWhilePowered() {
        guard power.hasBattery else { return }
        mode = .power
        refreshPower()
        guard power.isOnAC else { return }
        begin(.power)
    }

    /// Продлевает идущую сессию; у бессрочной продлевать нечего.
    func extend(minutes: Int) {
        guard let endDate else { return }
        self.endDate = endDate.addingTimeInterval(TimeInterval(minutes * 60))
        updateRemaining()
    }

    func stop() {
        guard isActive else { return }
        ticker.stop()
        if let terminationObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(terminationObserver)
        }
        terminationObserver = nil
        releaseAssertion()
        isActive = false
        activeMode = nil
        activeMinutes = nil
        endDate = nil
        remainingMinutes = nil
    }

    /// Запущенные обычные приложения (с окнами и Dock), кроме самого Mac Toolbox — для выбора.
    static func runningApps() -> [NSRunningApplication] {
        let own = Bundle.main.bundleIdentifier
        var seen = Set<String>()
        return NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.bundleIdentifier != nil && $0.bundleIdentifier != own }
            .filter { seen.insert($0.bundleIdentifier!).inserted }
            .sorted { ($0.localizedName ?? "").localizedStandardCompare($1.localizedName ?? "") == .orderedAscending }
    }

    // MARK: - Внутреннее

    private func begin(_ mode: Mode) {
        stop()
        lastStopReason = nil
        createAssertion()
        isActive = true
        activeMode = mode
        checkPower()
    }

    private func finish(reason: String) {
        stop()
        lastStopReason = reason
    }

    /// Проверка каждую секунду (точность срабатывания), но публикуем только смену минуты.
    private func tick() {
        if let endDate, Date() >= endDate {
            stop()
        } else {
            updateRemaining()
        }
    }

    private func checkApp() {
        guard isActive, activeMode == .app, let watchedApp else { return }
        if !Self.isRunning(watchedApp.bundleID) {
            finish(reason: String(localized: "\(watchedApp.name) закрыт"))
        }
    }

    private func refreshPower() {
        let state = PowerState.current()
        if state != power { power = state }
    }

    private func checkPower() {
        refreshPower()
        guard isActive else { return }
        if activeMode == .power && !power.isOnAC {
            finish(reason: String(localized: "зарядку отключили"))
        } else if stopOnLowBattery, !power.isOnAC, let percent = power.batteryPercent,
                  percent < Self.lowBatteryPercent {
            finish(reason: String(localized: "заряд \(percent)%"))
        }
    }

    private static func isRunning(_ bundleID: String) -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
    }

    private func updateRemaining() {
        let minutes = endDate.map(DurationFormat.minutesLeft(until:))
        if minutes != remainingMinutes { remainingMinutes = minutes }
    }

    private func createAssertion() {
        releaseAssertion()
        let type = keepDisplayOn
            ? kIOPMAssertionTypePreventUserIdleDisplaySleep
            : kIOPMAssertionTypePreventUserIdleSystemSleep
        var id: IOPMAssertionID = 0
        let result = IOPMAssertionCreateWithName(
            type as CFString,
            IOPMAssertionLevel(kIOPMAssertionLevelOn),
            String(localized: "Mac Toolbox: Не засыпать") as CFString,
            &id
        )
        if result == kIOReturnSuccess {
            assertionID = id
        } else {
            NSLog("PreventSleep: IOPMAssertionCreateWithName failed: \(result)")
        }
    }

    private func releaseAssertion() {
        guard assertionID != 0 else { return }
        IOPMAssertionRelease(assertionID)
        assertionID = 0
    }
}
