import Foundation

nonisolated enum EchoConfig {
    static let defaultOrigin = "https://chat.sd-machine.online"
    static let defaultServerOrigin = defaultOrigin

    static var serverOrigin: String {
        get {
            let saved = UserDefaults.standard.string(forKey: "echo.serverOrigin")?.trimmingCharacters(in: .whitespacesAndNewlines)
            if let saved, !saved.isEmpty, saved.hasPrefix("http") {
                return saved.hasSuffix("/") ? String(saved.dropLast()) : saved
            }
            return defaultOrigin
        }
        set {
            let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://") {
                let normalized = trimmed.hasSuffix("/") ? String(trimmed.dropLast()) : trimmed
                UserDefaults.standard.set(normalized, forKey: "echo.serverOrigin")
            } else {
                UserDefaults.standard.removeObject(forKey: "echo.serverOrigin")
            }
        }
    }

    static var baseURL: URL {
        URL(string: serverOrigin) ?? URL(string: defaultOrigin)!
    }

    static func resolveURL(_ pathOrURL: String) -> URL? {
        if pathOrURL.hasPrefix("http://") || pathOrURL.hasPrefix("https://") {
            return URL(string: pathOrURL)
        }
        let normalized = pathOrURL.hasPrefix("/") ? pathOrURL : "/\(pathOrURL)"
        return URL(string: serverOrigin + normalized)
    }

    static func webSocketURL(_ path: String) -> URL? {
        let wsOrigin: String
        if serverOrigin.hasPrefix("https://") {
            wsOrigin = "wss://" + serverOrigin.dropFirst("https://".count)
        } else if serverOrigin.hasPrefix("http://") {
            wsOrigin = "ws://" + serverOrigin.dropFirst("http://".count)
        } else {
            wsOrigin = "wss://chat.sd-machine.online"
        }
        let normalized = path.hasPrefix("/") ? path : "/\(path)"
        return URL(string: wsOrigin + normalized)
    }
}
