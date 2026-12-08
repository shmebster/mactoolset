import AppKit

/// Профиль WireGuard из папки приложения.
struct WireGuardProfile: Identifiable, Equatable, Sendable {
    let name: String
    let endpoint: String?
    let addresses: [String]
    let hasScripts: Bool
    var id: String { name }
}

/// Хранилище профилей: `~/Library/Application Support/Mac Toolbox/WireGuard/<name>.conf`.
/// Имя файла — имя интерфейса для wg-quick, поэтому оно подчиняется его правилам.
enum WireGuardStore {
    static let folder: URL = URL.applicationSupportDirectory
        .appending(path: "Mac Toolbox/WireGuard", directoryHint: .isDirectory)

    static func url(for name: String) -> URL {
        folder.appending(path: "\(name).conf")
    }

    static func list() -> [WireGuardProfile] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files
            .filter { $0.pathExtension == "conf" }
            .map { url in
                let name = url.deletingPathExtension().lastPathComponent
                let config = (try? String(contentsOf: url, encoding: .utf8))
                    .flatMap { try? WireGuardConfig.parse($0, file: name) }
                return WireGuardProfile(
                    name: name,
                    endpoint: config?.endpoint,
                    addresses: config?.addresses ?? [],
                    hasScripts: config?.hasScripts ?? false
                )
            }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Импортирует `.conf` и `.zip` (все `.conf` внутри). Возвращает имена новых профилей.
    /// Битый файл прерывает импорт с ошибкой, уже скопированные профили остаются.
    @discardableResult
    static func importFiles(_ urls: [URL]) throws -> [String] {
        try ensureFolder()
        var imported: [String] = []
        for url in urls {
            switch url.pathExtension.lowercased() {
            case "zip":
                imported += try importZip(url)
            default:
                imported.append(try importConf(url))
            }
        }
        return imported
    }

    static func delete(_ name: String) throws {
        try FileManager.default.removeItem(at: url(for: name))
    }

    @MainActor
    static func reveal(_ name: String) {
        NSWorkspace.shared.activateFileViewerSelecting([url(for: name)])
    }

    // MARK: - Private

    private static func ensureFolder() throws {
        try FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]
        )
    }

    private static func importConf(_ source: URL) throws -> String {
        let accessing = source.startAccessingSecurityScopedResource()
        defer { if accessing { source.stopAccessingSecurityScopedResource() } }

        let fileName = source.lastPathComponent
        guard let text = try? String(contentsOf: source, encoding: .utf8) else {
            throw WireGuardError.invalidConfig(fileName)
        }
        _ = try WireGuardConfig.parse(text, file: fileName)

        let name = uniqueName(sanitize(source.deletingPathExtension().lastPathComponent))
        let destination = url(for: name)
        // wg-quick ругается на конфиги, доступные на чтение не только владельцу.
        guard FileManager.default.createFile(
            atPath: destination.path, contents: Data(text.utf8), attributes: [.posixPermissions: 0o600]
        ) else {
            throw CocoaError(.fileWriteUnknown)
        }
        return name
    }

    private static func importZip(_ source: URL) throws -> [String] {
        let temp = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: temp) }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = ["-x", "-k", source.path, temp.path]
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw WireGuardError.invalidConfig(source.lastPathComponent)
        }

        let enumerator = FileManager.default.enumerator(at: temp, includingPropertiesForKeys: nil)
        let confs = (enumerator?.allObjects as? [URL] ?? [])
            .filter { $0.pathExtension.lowercased() == "conf" && !$0.path.contains("/__MACOSX/") }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        guard !confs.isEmpty else { throw WireGuardError.nothingToImport }
        return try confs.map(importConf)
    }

    /// Правило wg-quick для имени интерфейса: `[a-zA-Z0-9_=+.-]{1,15}`.
    static func sanitize(_ raw: String) -> String {
        let allowed = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_=+.-")
        let cleaned = String(raw.map { allowed.contains($0) ? $0 : "-" }.prefix(15))
        return cleaned.allSatisfy({ $0 == "-" }) ? "wg" : cleaned
    }

    private static func uniqueName(_ base: String) -> String {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url(for: base).path) else { return base }
        for n in 2... {
            let suffix = "-\(n)"
            let candidate = String(base.prefix(15 - suffix.count)) + suffix
            if !fm.fileExists(atPath: url(for: candidate).path) { return candidate }
        }
        return base
    }
}
