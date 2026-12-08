import Darwin
import Foundation
import Observation

@MainActor
@Observable
final class WireGuard {
    static let shared = WireGuard()

    enum Phase { case idle, connecting, connected, disconnecting }

    struct Traffic: Equatable {
        var received: UInt64
        var sent: UInt64
        /// Байт в секунду за последнюю секунду.
        var receiveRate: Double = 0
        var sendRate: Double = 0
    }

    private(set) var profiles: [WireGuardProfile] = []
    private(set) var phase = Phase.idle
    private(set) var activeProfile: String?
    private(set) var connectedSince: Date?
    private(set) var interface: String?
    private(set) var traffic: Traffic?
    /// Рукопожатие и реальный адрес сервера — только с помощником (`wg show` требует root).
    private(set) var peerStats: WgQuick.PeerStats?
    private(set) var tools = WgQuick.Availability.noBrew
    private(set) var helper = WgQuick.HelperState.notInstalled
    private(set) var isHelperBusy = false
    private(set) var errorMessage: String?
    private(set) var now = Date()

    var isActive: Bool { phase == .connected || phase == .connecting }
    var isBusy: Bool { phase == .connecting || phase == .disconnecting }
    var elapsed: TimeInterval? { connectedSince.map { now.timeIntervalSince($0) } }

    /// Профиль для переключателя: последний выбранный, если он ещё есть, иначе первый.
    var defaultProfile: String? {
        profiles.contains(where: { $0.name == lastProfile }) ? lastProfile : profiles.first?.name
    }

    var activeProfileInfo: WireGuardProfile? {
        profiles.first { $0.name == activeProfile }
    }

    var lastProfile: String? {
        didSet { UserDefaults.standard.set(lastProfile, forKey: Keys.lastProfile) }
    }

    /// Модуль можно выключить в настройках: карточка и иконка в меню-баре пропадают.
    private(set) var isEnabled: Bool {
        didSet { UserDefaults.standard.set(isEnabled, forKey: Keys.enabled) }
    }

    /// Панель открыта — тогда раз в 5 секунд запрашиваем `wg show` через помощника.
    @ObservationIgnored var isPanelVisible = false {
        didSet { if isPanelVisible { updatePeerStats() } }
    }

    @ObservationIgnored private let ticker = Ticker()
    @ObservationIgnored private var ticks = 0

    private enum Keys {
        static let lastProfile = "wireguard.lastProfile"
        static let enabled = "wireguard.enabled"
        static let session = "wireguard.session"
    }

    /// Поднятый туннель переживает перезапуск приложения: запоминаем его, чтобы потом подхватить.
    private struct Session: Codable {
        let profile: String
        let utun: String
        let since: Date
        let bootTime: Int
        /// Поднят через помощника — опускать тоже через него.
        let viaHelper: Bool
    }

    init() {
        let defaults = UserDefaults.standard
        lastProfile = defaults.string(forKey: Keys.lastProfile)
        isEnabled = defaults.object(forKey: Keys.enabled) as? Bool ?? true
        refresh()
    }

    // MARK: - Actions

    /// Перечитывает профили, наличие wireguard-tools, помощника и состояние туннеля.
    func refresh() {
        profiles = WireGuardStore.list()
        tools = WgQuick.locate()
        Task {
            helper = await WgQuick.helperState()
            updatePeerStats()
        }
        guard !isBusy else { return }
        syncWithSession()
    }

    func toggle() {
        if isActive {
            disconnect()
        } else if let name = defaultProfile {
            connect(name)
        }
    }

    /// Подключает профиль; если поднят другой — сначала опускает его.
    func connect(_ name: String) {
        guard !isBusy, case .ready(let prefix) = tools else { return }
        lastProfile = name
        if phase == .connected, activeProfile == name { return }
        errorMessage = nil

        let previous = phase == .connected ? loadSession() : nil
        let hasScripts = profiles.first(where: { $0.name == name })?.hasScripts ?? true
        let viaHelper = helper == .ready && !hasScripts
        phase = .connecting
        activeProfile = name
        resetStats()
        Task {
            do {
                if let previous {
                    try await WgQuick.down(previous.profile, prefix: prefix, viaHelper: previous.viaHelper)
                    clearSession()
                }
                let utun = try await WgQuick.up(name, prefix: prefix, viaHelper: viaHelper)
                saveSession(Session(
                    profile: name, utun: utun, since: Date(), bootTime: Self.bootTime(), viaHelper: viaHelper
                ))
                phase = .idle
                syncWithSession()
            } catch {
                fail(error)
                phase = .idle
                syncWithSession()
            }
        }
    }

    func disconnect() {
        guard phase == .connected, let session = loadSession(), case .ready(let prefix) = tools else { return }
        errorMessage = nil
        phase = .disconnecting
        Task {
            do {
                try await WgQuick.down(session.profile, prefix: prefix, viaHelper: session.viaHelper)
                markDisconnected()
            } catch {
                fail(error)
                phase = .idle
                syncWithSession()
            }
        }
    }

    func setEnabled(_ enabled: Bool) {
        guard enabled != isEnabled else { return }
        if enabled {
            isEnabled = true
            refresh()
            return
        }
        guard phase == .connected else {
            isEnabled = false
            return
        }
        // Сначала опускаем туннель; если пользователь отменил пароль — модуль остаётся включённым.
        disconnect()
        Task {
            while isBusy { try? await Task.sleep(for: .milliseconds(200)) }
            if phase == .idle { isEnabled = false }
        }
    }

    func importFiles(_ urls: [URL]) {
        errorMessage = nil
        do {
            let names = try WireGuardStore.importFiles(urls)
            if lastProfile == nil || !profiles.contains(where: { $0.name == lastProfile }) {
                lastProfile = names.first
            }
        } catch {
            fail(error)
        }
        profiles = WireGuardStore.list()
    }

    func delete(_ name: String) {
        guard name != activeProfile || phase == .idle else { return }
        do {
            try WireGuardStore.delete(name)
        } catch {
            fail(error)
        }
        if lastProfile == name { lastProfile = nil }
        profiles = WireGuardStore.list()
    }

    /// Устанавливает (или обновляет) помощника: один раз спрашивает пароль.
    func installHelper() {
        guard !isHelperBusy, case .ready(let prefix) = tools else { return }
        errorMessage = nil
        isHelperBusy = true
        Task {
            do {
                try await WgQuick.installHelper(prefix: prefix)
            } catch {
                fail(error)
            }
            helper = await WgQuick.helperState()
            isHelperBusy = false
            updatePeerStats()
        }
    }

    func uninstallHelper() {
        guard !isHelperBusy else { return }
        errorMessage = nil
        isHelperBusy = true
        Task {
            do {
                try await WgQuick.uninstallHelper()
            } catch {
                fail(error)
            }
            helper = await WgQuick.helperState()
            isHelperBusy = false
            peerStats = nil
        }
    }

    // MARK: - Private

    private func fail(_ error: Error) {
        guard !(error is CancellationError) else { return }
        NSLog("WireGuard: \(error)")
        errorMessage = error.localizedDescription
    }

    /// Сверяет состояние с сохранённой сессией: туннель мог подняться, упасть или пережить перезапуск.
    private func syncWithSession() {
        if let session = loadSession(), Self.isAlive(session) {
            let wasConnected = phase == .connected && interface == session.utun
            activeProfile = session.profile
            connectedSince = session.since
            interface = session.utun
            phase = .connected
            if !wasConnected {
                now = Date()
                resetStats()
                updateTraffic()
                updatePeerStats()
                startTicker()
            }
        } else if phase == .connected || loadSession() != nil {
            markDisconnected()
        } else if phase == .idle {
            activeProfile = nil
        }
    }

    private func markDisconnected() {
        ticker.stop()
        clearSession()
        phase = .idle
        activeProfile = nil
        connectedSince = nil
        interface = nil
        resetStats()
    }

    private func resetStats() {
        traffic = nil
        peerStats = nil
    }

    /// Секундный тик: таймер и скорость; раз в 5 секунд — проверка, что utun жив, и `wg show`.
    private func startTicker() {
        ticks = 0
        ticker.start(reason: "WireGuard tunnel timer") { [weak self] in
            guard let self, phase == .connected else { return }
            now = Date()
            updateTraffic()
            ticks += 1
            if ticks % 5 == 0 {
                guard let session = loadSession(), Self.isAlive(session) else {
                    markDisconnected()
                    return
                }
                updatePeerStats()
            }
        }
    }

    private func updateTraffic() {
        guard let interface, let bytes = InterfaceCounters.bytes(of: interface) else { return }
        var next = Traffic(received: bytes.received, sent: bytes.sent)
        if let previous = traffic {
            next.receiveRate = Double(bytes.received &- previous.received)
            next.sendRate = Double(bytes.sent &- previous.sent)
        }
        traffic = next
    }

    private func updatePeerStats() {
        guard isPanelVisible, helper == .ready, phase == .connected, let name = activeProfile else { return }
        Task {
            let stats = await WgQuick.peerStats(name)
            if activeProfile == name, phase == .connected { peerStats = stats }
        }
    }

    private func loadSession() -> Session? {
        UserDefaults.standard.data(forKey: Keys.session).flatMap { try? JSONDecoder().decode(Session.self, from: $0) }
    }

    private func saveSession(_ session: Session) {
        UserDefaults.standard.set(try? JSONEncoder().encode(session), forKey: Keys.session)
    }

    private func clearSession() {
        UserDefaults.standard.removeObject(forKey: Keys.session)
    }

    /// Интерфейс существует и это та же загрузка системы (после перезагрузки номер utun может достаться другому).
    private static func isAlive(_ session: Session) -> Bool {
        session.bootTime == bootTime() && if_nametoindex(session.utun) != 0
    }

    private static func bootTime() -> Int {
        var time = timeval()
        var size = MemoryLayout<timeval>.size
        guard sysctlbyname("kern.boottime", &time, &size, nil, 0) == 0 else { return 0 }
        return time.tv_sec
    }
}
