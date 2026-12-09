import Foundation

/// Разобранный конфиг wg-quick: только то, что нужно для проверки и отображения.
struct WireGuardConfig: Sendable {
    struct Peer: Sendable {
        var publicKey: String?
        var endpoint: String?
        var allowedIPs: [String] = []
    }

    var privateKey: String?
    var addresses: [String] = []
    var dns: [String] = []
    var peers: [Peer] = []
    /// PreUp/PostUp/PreDown/PostDown — команды, которые wg-quick выполнит от root.
    var hasScripts = false

    var endpoint: String? { peers.first?.endpoint }

    static let scriptKeys: Set<String> = ["preup", "postup", "predown", "postdown"]

    /// Разбирает и проверяет конфиг. `file` — имя для текста ошибки.
    static func parse(_ text: String, file: String) throws -> WireGuardConfig {
        enum Section { case none, interface, peer, other }

        var config = WireGuardConfig()
        var section = Section.none
        var hasInterface = false

        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)
                .first.map(String.init)?
                .trimmingCharacters(in: .whitespaces) ?? ""
            guard !line.isEmpty else { continue }

            if line.hasPrefix("[") && line.hasSuffix("]") {
                switch line.dropFirst().dropLast().lowercased() {
                case "interface":
                    section = .interface
                    hasInterface = true
                case "peer":
                    section = .peer
                    config.peers.append(Peer())
                default:
                    section = .other
                }
                continue
            }

            guard let eq = line.firstIndex(of: "=") else { continue }
            let key = line[..<eq].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: eq)...].trimmingCharacters(in: .whitespaces)
            let list = value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }

            switch section {
            case .interface:
                switch key {
                case "privatekey": config.privateKey = value
                case "address": config.addresses += list
                case "dns": config.dns += list
                case _ where scriptKeys.contains(key): config.hasScripts = true
                default: break
                }
            case .peer:
                let i = config.peers.count - 1
                switch key {
                case "publickey": config.peers[i].publicKey = value
                case "endpoint": config.peers[i].endpoint = value
                case "allowedips": config.peers[i].allowedIPs += list
                default: break
                }
            case .none, .other:
                break
            }
        }

        guard hasInterface, config.privateKey?.isEmpty == false,
              !config.peers.isEmpty, config.peers.allSatisfy({ $0.publicKey?.isEmpty == false })
        else {
            throw WireGuardError.invalidConfig(file)
        }
        return config
    }
}

enum WireGuardError: LocalizedError {
    case invalidConfig(String)
    case nothingToImport
    case commandFailed(String)

    var errorDescription: String? {
        switch self {
        case .invalidConfig(let file): String(localized: "«\(file)» — не конфиг WireGuard")
        case .nothingToImport: String(localized: "В архиве нет файлов .conf")
        case .commandFailed(let message): message
        }
    }
}
