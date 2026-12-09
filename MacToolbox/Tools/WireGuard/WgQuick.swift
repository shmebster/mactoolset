import AppKit

/// Поиск wireguard-tools из Homebrew и запуск wg-quick от root:
/// либо с паролем администратора (osascript), либо без пароля через установленного помощника.
enum WgQuick {
    enum Availability: Equatable, Sendable {
        /// Префикс Homebrew, где лежат wg-quick, wg, wireguard-go и bash 4+.
        case ready(prefix: String)
        /// Homebrew есть, wireguard-tools — нет.
        case noTools(brew: String)
        case noBrew
    }

    /// Статистика пира из `wg show <utun> dump` (только через помощника — нужен root).
    struct PeerStats: Equatable, Sendable {
        let endpoint: String?
        let latestHandshake: Date?
    }

    private static let prefixes = ["/opt/homebrew", "/usr/local"]

    static func locate() -> Availability {
        let fm = FileManager.default
        for prefix in prefixes {
            let tools = ["wg-quick", "wg", "wireguard-go", "bash"].map { "\(prefix)/bin/\($0)" }
            if tools.allSatisfy(fm.isExecutableFile(atPath:)) { return .ready(prefix: prefix) }
        }
        for prefix in prefixes where fm.isExecutableFile(atPath: "\(prefix)/bin/brew") {
            return .noTools(brew: "\(prefix)/bin/brew")
        }
        return .noBrew
    }

    // MARK: - Туннель

    /// Поднимает туннель и возвращает имя utun-интерфейса.
    static func up(_ name: String, prefix: String, viaHelper: Bool) async throws -> String {
        let output: String
        if viaHelper {
            output = try await runHelper(["up", name])
        } else {
            let config = WireGuardStore.url(for: name)
            output = try await runAsRoot(
                wgQuick("up", config, prefix: prefix) + " && cat " + quote("/var/run/wireguard/\(name).name")
            )
        }
        guard let utun = output.split(whereSeparator: \.isNewline).last.map(String.init),
              utun.hasPrefix("utun")
        else {
            throw WireGuardError.commandFailed(String(localized: "wg-quick не вернул имя интерфейса"))
        }
        return utun
    }

    static func down(_ name: String, prefix: String, viaHelper: Bool) async throws {
        if viaHelper {
            _ = try await runHelper(["down", name])
        } else {
            _ = try await runAsRoot(wgQuick("down", WireGuardStore.url(for: name), prefix: prefix))
        }
    }

    static func peerStats(_ name: String) async -> PeerStats? {
        guard let dump = try? await runHelper(["show", name]) else { return nil }
        // Строки пиров: public-key, preshared-key, endpoint, allowed-ips, latest-handshake, rx, tx, keepalive.
        let peers = dump.split(whereSeparator: \.isNewline).dropFirst().map { $0.split(separator: "\t") }
        guard let peer = peers.first(where: { $0.count >= 8 }) else { return nil }
        let endpoint = peer[2] == "(none)" ? nil : String(peer[2])
        let handshake = Int(peer[4]).flatMap { $0 > 0 ? Date(timeIntervalSince1970: TimeInterval($0)) : nil }
        return PeerStats(endpoint: endpoint, latestHandshake: handshake)
    }

    // MARK: - Установка wireguard-tools

    /// Открывает Терминал с `brew install wireguard-tools` через временный `.command`-файл,
    /// так что не нужно разрешение на управление Терминалом.
    @MainActor
    static func installTools(brew: String) {
        let script = FileManager.default.temporaryDirectory.appending(path: "install-wireguard-tools.command")
        let body = """
        #!/bin/sh
        \(quote(brew)) install wireguard-tools
        echo
        echo \(quote(String(localized: "Готово. Вернитесь в Mac Toolbox и нажмите «Проверить снова».")))

        """
        do {
            try body.write(to: script, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
            NSWorkspace.shared.open(script)
        } catch {
            NSLog("WireGuard: cannot write install script: \(error)")
        }
    }

    @MainActor
    static func openHomebrewSite() {
        NSWorkspace.shared.open(URL(string: "https://brew.sh")!)
    }

    // MARK: - Помощник (без пароля)

    enum HelperState: Equatable, Sendable {
        case notInstalled
        case ready
        /// Установлена старая версия обёртки — нужно переустановить.
        case outdated
    }

    static func helperState() async -> HelperState {
        guard FileManager.default.fileExists(atPath: WireGuardHelper.wrapperPath) else { return .notInstalled }
        guard let output = try? await runHelper(["version"]) else { return .notInstalled }
        return output.trimmingCharacters(in: .whitespacesAndNewlines) == WireGuardHelper.version ? .ready : .outdated
    }

    static func installHelper(prefix: String) async throws {
        let user = NSUserName()
        guard user.range(of: #"^[A-Za-z0-9._-]+$"#, options: .regularExpression) != nil else {
            throw WireGuardError.commandFailed(String(localized: "Недопустимое имя пользователя: \(user)"))
        }
        _ = try await runAsRoot(WireGuardHelper.installScript(prefix: prefix, user: user))
    }

    static func uninstallHelper() async throws {
        _ = try await runAsRoot(WireGuardHelper.uninstallScript)
    }

    // MARK: - Private

    /// wg-quick написан под bash 4+, а `/bin/bash` — 3.2, поэтому bash и PATH берём из Homebrew.
    private static func wgQuick(_ command: String, _ config: URL, prefix: String) -> String {
        "export PATH=\(quote("\(prefix)/bin:/usr/bin:/bin:/usr/sbin:/sbin")); "
            + "\(quote("\(prefix)/bin/bash")) \(quote("\(prefix)/bin/wg-quick")) \(command) \(quote(config.path))"
            + " </dev/null 2>&1"
    }

    /// `sudo -n` — без пароля: если правило sudoers не установлено, сразу ошибка, а не запрос.
    private static func runHelper(_ arguments: [String]) async throws -> String {
        let (status, stdout, stderr) = try await run("/usr/bin/sudo", ["-n", WireGuardHelper.wrapperPath] + arguments)
        guard status == 0 else {
            throw WireGuardError.commandFailed(lastLine(of: stdout + "\n" + stderr))
        }
        return stdout
    }

    /// `do shell script … with administrator privileges` в отдельном osascript: системный
    /// диалог пароля не блокирует главный поток. Команда передаётся через argv, без экранирования для AppleScript.
    private static func runAsRoot(_ command: String) async throws -> String {
        let (status, stdout, stderr) = try await run("/usr/bin/osascript", [
            "-e", "on run argv",
            "-e", "do shell script (item 1 of argv) with administrator privileges",
            "-e", "end run",
            command,
        ])
        guard status == 0 else {
            if stderr.contains("(-128)") { throw CancellationError() }
            throw WireGuardError.commandFailed(osascriptError(stderr))
        }
        return stdout
    }

    private static func run(_ executable: String, _ arguments: [String]) async throws -> (Int32, String, String) {
        try await Task.detached {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = arguments
            let out = Pipe(), err = Pipe()
            process.standardOutput = out
            process.standardError = err
            process.standardInput = FileHandle.nullDevice
            try process.run()
            let outData = out.fileHandleForReading.readDataToEndOfFile()
            let errData = err.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return (
                process.terminationStatus,
                String(decoding: outData, as: UTF8.self),
                String(decoding: errData, as: UTF8.self)
            )
        }.value
    }

    /// osascript пишет «…: execution error: <вывод команды> (1)». Оставляем последнюю строку вывода.
    private static func osascriptError(_ stderr: String) -> String {
        var text = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        if let range = text.range(of: "execution error: ") { text = String(text[range.upperBound...]) }
        if let range = text.range(of: #" \(-?\d+\)$"#, options: .regularExpression) { text.removeSubrange(range) }
        return lastLine(of: text)
    }

    private static func lastLine(of text: String) -> String {
        let lines = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        let line = lines.last(where: { !$0.isEmpty }) ?? ""
        return line.isEmpty || line.hasPrefix("[#]") ? String(localized: "wg-quick завершился с ошибкой") : line
    }

    static func quote(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: #"'\''"#) + "'"
    }
}
