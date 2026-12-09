import AppKit
import NetFS
import Observation

/// Сетевая папка, которую нужно держать подключённой.
struct NetworkShare: Codable, Identifiable, Hashable {
    var id = UUID()
    /// `smb://server/share`, `afp://…`, `nfs://…`; пользователь может быть в адресе (`smb://me@server/share`).
    var url: String
    /// Профиль WireGuard, который поднимается, если сервер не отвечает на ping.
    var wireGuardProfile: String?

    var host: String? { URL(string: url)?.host() }

    /// Короткое имя для списка: последняя часть пути или сервер.
    var displayName: String {
        guard let parsed = URL(string: url) else { return url }
        let name = parsed.lastPathComponent
        return name.isEmpty || name == "/" ? (parsed.host() ?? url) : name
    }

    /// Приводит ввод пользователя к URL: `server/share` → `smb://server/share`, `\\server\share` → `smb://server/share`.
    static func normalize(_ input: String) -> String? {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("\\\\") {
            text = "smb://" + text.dropFirst(2).replacingOccurrences(of: "\\", with: "/")
        } else if !text.contains("://") {
            text = "smb://" + text
        }
        guard let url = URL(string: text),
              let scheme = url.scheme?.lowercased(), ["smb", "afp", "nfs", "cifs"].contains(scheme),
              let host = url.host(), !host.isEmpty
        else { return nil }
        return text
    }
}

/// «Сетевые папки»: пока включено, подключает недостающие папки раз в минуту и после пробуждения.
/// Если сервер не отвечает на ping, может поднять заданный профиль WireGuard.
@MainActor
@Observable
final class NetworkShares {
    static let shared = NetworkShares()
    static let checkInterval: Duration = .seconds(60)
    /// После неудачной попытки поднять WireGuard (например, отменили пароль) не пробуем снова так долго.
    static let vpnRetryDelay: TimeInterval = 10 * 60

    enum State: Equatable {
        case unknown
        case checking
        case connectingVPN(String)
        case mounting
        case mounted(URL)
        case unreachable
        case failed(String)

        var isMounted: Bool { if case .mounted = self { true } else { false } }
        var isProblem: Bool {
            switch self {
            case .unreachable, .failed: true
            default: false
            }
        }
    }

    private(set) var shares: [NetworkShare] {
        didSet { save() }
    }
    private(set) var states: [UUID: State] = [:]
    private(set) var isChecking = false
    private(set) var lastCheck: Date?

    /// Переключатель: держать папки подключёнными.
    private(set) var isEnabled: Bool {
        didSet { UserDefaults.standard.set(isEnabled, forKey: Keys.enabled) }
    }

    var mountedCount: Int { shares.filter { state(of: $0).isMounted }.count }
    var hasProblems: Bool { shares.contains { state(of: $0).isProblem } }

    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var wakeObserver: NSObjectProtocol?
    @ObservationIgnored private var vpnFailedAt: [String: Date] = [:]

    private enum Keys {
        static let enabled = "shares.enabled"
        static let list = "shares.list"
    }

    init() {
        let defaults = UserDefaults.standard
        shares = defaults.data(forKey: Keys.list)
            .flatMap { try? JSONDecoder().decode([NetworkShare].self, from: $0) } ?? []
        isEnabled = defaults.bool(forKey: Keys.enabled)
    }

    /// Вызывается при запуске приложения: продолжает работу, если переключатель был включён.
    func resume() {
        if isEnabled && !shares.isEmpty { startLoop() }
    }

    func state(of share: NetworkShare) -> State {
        states[share.id] ?? .unknown
    }

    // MARK: - Переключатель

    func setEnabled(_ enabled: Bool) {
        isEnabled = enabled
        if enabled {
            startLoop()
        } else {
            stopLoop()
        }
    }

    private func startLoop() {
        stopLoop()
        loop = Task { [weak self] in
            while !Task.isCancelled {
                await self?.checkAll(interactive: false)
                try? await Task.sleep(for: Self.checkInterval)
            }
        }
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            // Сеть после сна поднимается не сразу.
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(5))
                await self?.checkAll(interactive: false)
            }
        }
    }

    private func stopLoop() {
        loop?.cancel()
        loop = nil
        if let wakeObserver { NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver) }
        wakeObserver = nil
    }

    // MARK: - Список

    @discardableResult
    func add(_ input: String, wireGuardProfile: String?) -> Bool {
        guard let url = NetworkShare.normalize(input) else { return false }
        let share = NetworkShare(url: url, wireGuardProfile: wireGuardProfile)
        shares.append(share)
        if isEnabled {
            if loop == nil { startLoop() } else { Task { await check(share, interactive: false) } }
        }
        return true
    }

    func remove(_ share: NetworkShare) {
        shares.removeAll { $0.id == share.id }
        states[share.id] = nil
    }

    func setWireGuardProfile(_ profile: String?, for share: NetworkShare) {
        guard let index = shares.firstIndex(where: { $0.id == share.id }) else { return }
        shares[index].wireGuardProfile = profile
    }

    // MARK: - Действия

    /// Проверить все папки сейчас; ручная проверка может показать системный запрос пароля.
    func checkNow() {
        Task { await checkAll(interactive: true) }
    }

    /// Клик по папке: подключённую — открыть в Finder, иначе подключить (с запросом пароля, если нужен).
    func open(_ share: NetworkShare) {
        if case .mounted(let path) = state(of: share) {
            NSWorkspace.shared.open(path)
        } else {
            Task {
                await check(share, interactive: true)
                if case .mounted(let path) = state(of: share) { NSWorkspace.shared.open(path) }
            }
        }
    }

    func unmount(_ share: NetworkShare) {
        guard case .mounted(let path) = state(of: share) else { return }
        do {
            try NSWorkspace.shared.unmountAndEjectDevice(at: path)
            states[share.id] = .unknown
        } catch {
            states[share.id] = .failed(error.localizedDescription)
        }
    }

    // MARK: - Проверка

    private func checkAll(interactive: Bool) async {
        guard !isChecking else { return }
        isChecking = true
        defer {
            isChecking = false
            lastCheck = Date()
        }
        for share in shares {
            if Task.isCancelled { return }
            await check(share, interactive: interactive)
        }
    }

    private func check(_ share: NetworkShare, interactive: Bool) async {
        if let path = Self.mountPoint(of: share) {
            states[share.id] = .mounted(path)
            return
        }
        guard let host = share.host else {
            states[share.id] = .failed(String(localized: "неверный адрес"))
            return
        }
        if states[share.id] == nil || states[share.id] == .unknown { states[share.id] = .checking }

        if !(await Ping.isReachable(host)) {
            guard await bringUpVPN(for: share, interactive: interactive), await Ping.isReachable(host) else {
                // Сообщение о неудаче WireGuard уже записано в состояние.
                if case .failed = states[share.id] { return }
                states[share.id] = .unreachable
                return
            }
        }

        states[share.id] = .mounting
        let code = await Self.mount(share.url, allowUI: interactive)
        if let path = Self.mountPoint(of: share) {
            states[share.id] = .mounted(path)
        } else if code == 0 || code == Int32(EEXIST) {
            states[share.id] = .unknown
        } else if code == Int32(ECANCELED) || code == -128 {
            states[share.id] = .unknown
        } else {
            states[share.id] = .failed(Self.describe(code))
        }
    }

    /// Поднимает профиль WireGuard папки. `true`, если туннель с этим профилем поднят.
    private func bringUpVPN(for share: NetworkShare, interactive: Bool) async -> Bool {
        let vpn = WireGuard.shared
        guard let profile = share.wireGuardProfile, vpn.isEnabled,
              vpn.profiles.contains(where: { $0.name == profile })
        else { return false }
        if vpn.phase == .connected && vpn.activeProfile == profile { return true }
        // Чужой туннель не трогаем: пользователь мог поднять его намеренно.
        if vpn.phase != .idle {
            states[share.id] = .failed(String(localized: "WireGuard занят профилем \(vpn.activeProfile ?? "")"))
            return false
        }
        if !interactive, let failed = vpnFailedAt[profile], Date().timeIntervalSince(failed) < Self.vpnRetryDelay {
            return false
        }

        states[share.id] = .connectingVPN(profile)
        vpn.connect(profile)
        // connect() асинхронный: ждём, пока фаза не вернётся к idle/connected (до двух минут — ввод пароля).
        for _ in 0..<240 {
            try? await Task.sleep(for: .milliseconds(500))
            if vpn.phase != .connecting { break }
        }
        let connected = vpn.phase == .connected && vpn.activeProfile == profile
        if connected {
            vpnFailedAt[profile] = nil
            // Маршрутам нужно мгновение после поднятия интерфейса.
            try? await Task.sleep(for: .seconds(1))
        } else {
            vpnFailedAt[profile] = Date()
        }
        return connected
    }

    // MARK: - Система

    /// Точка монтирования, если папка уже подключена (сравниваем сервер и путь, без пользователя).
    static func mountPoint(of share: NetworkShare) -> URL? {
        guard let wanted = URL(string: share.url), let wantedHost = wanted.host()?.lowercased() else { return nil }
        let wantedPath = normalizedPath(wanted)
        let volumes = FileManager.default.mountedVolumeURLs(
            includingResourceValuesForKeys: [.volumeURLForRemountingKey], options: [.skipHiddenVolumes]
        ) ?? []
        for volume in volumes {
            guard let remote = try? volume.resourceValues(forKeys: [.volumeURLForRemountingKey]).volumeURLForRemounting,
                  remote.host()?.lowercased() == wantedHost,
                  normalizedPath(remote) == wantedPath
            else { continue }
            return volume
        }
        return nil
    }

    /// Смонтированные сейчас сетевые папки, которых ещё нет в списке, — чтобы добавить их в один клик.
    /// Пароль в адрес не попадает; пользователь остаётся, по нему связка ключей находит пароль.
    func mountedSuggestions() -> [NetworkShare] {
        let volumes = FileManager.default.mountedVolumeURLs(
            includingResourceValuesForKeys: [.volumeURLForRemountingKey], options: [.skipHiddenVolumes]
        ) ?? []
        var seen = Set<String>()
        return volumes.compactMap { volume -> NetworkShare? in
            guard let remote = try? volume.resourceValues(forKeys: [.volumeURLForRemountingKey]).volumeURLForRemounting,
                  let scheme = remote.scheme?.lowercased(), ["smb", "afp", "nfs", "cifs"].contains(scheme),
                  var components = URLComponents(url: remote, resolvingAgainstBaseURL: false)
            else { return nil }
            components.password = nil
            guard let url = components.string else { return nil }
            let candidate = NetworkShare(url: url)
            guard Self.mountPoint(of: candidate) != nil,
                  !shares.contains(where: { Self.sameShare($0, candidate) }),
                  seen.insert(url.lowercased()).inserted
            else { return nil }
            return candidate
        }
        .sorted { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
    }

    /// Быстро, без сети: отмечает уже смонтированные папки (и сбрасывает отключённые) — для оборота панели.
    func refreshMountStates() {
        for share in shares {
            if let path = Self.mountPoint(of: share) {
                states[share.id] = .mounted(path)
            } else if state(of: share).isMounted {
                states[share.id] = .unknown
            }
        }
    }

    func add(_ share: NetworkShare) {
        var share = share
        share.id = UUID()
        shares.append(share)
        if let path = Self.mountPoint(of: share) { states[share.id] = .mounted(path) }
        if isEnabled && loop == nil { startLoop() }
    }

    private static func sameShare(_ a: NetworkShare, _ b: NetworkShare) -> Bool {
        guard let left = URL(string: a.url), let right = URL(string: b.url) else { return false }
        return left.host()?.lowercased() == right.host()?.lowercased() && normalizedPath(left) == normalizedPath(right)
    }

    private static func normalizedPath(_ url: URL) -> String {
        let path = url.path(percentEncoded: false).lowercased()
        return path.hasSuffix("/") ? String(path.dropLast()) : path
    }

    /// Монтирует в /Volumes через NetFS. Пароль берётся из связки ключей; без `allowUI` окон не показывает.
    private static func mount(_ url: String, allowUI: Bool) async -> Int32 {
        await Task.detached {
            guard let target = URL(string: url) else { return Int32(EINVAL) }
            let openOptions = NSMutableDictionary()
            openOptions[kNAUIOptionKey] = allowUI ? kNAUIOptionAllowUI : kNAUIOptionNoUI
            var mountpoints: Unmanaged<CFArray>?
            let code = NetFSMountURLSync(target as CFURL, nil, nil, nil, openOptions, nil, &mountpoints)
            mountpoints?.release()
            return code
        }.value
    }

    private static func describe(_ code: Int32) -> String {
        switch code {
        case Int32(EAUTH), Int32(EACCES), Int32(EPERM):
            String(localized: "нужен пароль — кликните, чтобы ввести")
        case Int32(ENOENT):
            String(localized: "папка не найдена на сервере")
        case Int32(ETIMEDOUT), Int32(EHOSTUNREACH), Int32(ENETUNREACH):
            String(localized: "сервер не отвечает")
        default:
            String(localized: "ошибка подключения (\(code))")
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(shares) {
            UserDefaults.standard.set(data, forKey: Keys.list)
        }
    }
}

/// Доступность хоста по ICMP через системный `ping` (работает без root).
enum Ping {
    static func isReachable(_ host: String, timeout: Int = 2) async -> Bool {
        await withCheckedContinuation { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/sbin/ping")
            // -c 1 — один запрос, -t — общий таймаут в секундах, -q — без вывода.
            process.arguments = ["-c", "1", "-t", String(timeout), "-q", host]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            process.terminationHandler = { continuation.resume(returning: $0.terminationStatus == 0) }
            do {
                try process.run()
            } catch {
                continuation.resume(returning: false)
            }
        }
    }
}
