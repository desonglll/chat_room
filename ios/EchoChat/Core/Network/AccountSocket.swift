import Foundation
import os

final class AccountSocket {
    private let logger = Logger(subsystem: "com.shinoda.chat", category: "AccountSocket")
    private var task: URLSessionWebSocketTask?
    private var listenTask: Task<Void, Never>?
    private var token: String = ""
    private var stopped = true
    private var attempt = 0

    var onFrame: ((AccountServerFrame) -> Void)?
    var onReconnected: (() -> Void)?

    func start(token: String) {
        stop()
        self.token = token
        self.stopped = false
        self.attempt = 0
        connect()
    }

    func reconnectNow() {
        guard !stopped, !token.isEmpty else { return }
        task?.cancel(with: .normalClosure, reason: nil)
        task = nil
        listenTask?.cancel()
        attempt = 0
        connect()
    }

    func stop() {
        stopped = true
        listenTask?.cancel()
        listenTask = nil
        task?.cancel(with: .normalClosure, reason: nil)
        task = nil
    }

    private func connect() {
        guard !stopped, let url = EchoConfig.webSocketURL("/ws/account") else { return }
        let ws = URLSession.shared.webSocketTask(with: url)
        self.task = ws
        ws.resume()

        let currentToken = token
        let wasReconnect = attempt > 0
        listenTask?.cancel()
        listenTask = Task { [weak self] in
            guard let self else { return }
            do {
                let authPayload = try JSONSerialization.data(withJSONObject: ["token": currentToken])
                if let authText = String(data: authPayload, encoding: .utf8) {
                    try await ws.send(.string(authText))
                }
                self.attempt = 0
                if wasReconnect { self.onReconnected?() }
                while !Task.isCancelled && !self.stopped {
                    let message = try await ws.receive()
                    let data: Data? = switch message {
                    case let .string(text): Data(text.utf8)
                    case let .data(raw): raw
                    @unknown default: nil
                    }
                    if let data, let frame = AccountServerFrame.decode(from: data) {
                        self.onFrame?(frame)
                    }
                }
            } catch {
                if !self.stopped && !Task.isCancelled {
                    self.logger.debug("Account WS disconnected: \(error.localizedDescription, privacy: .public)")
                    await self.scheduleReconnect()
                }
            }
        }
    }

    private func scheduleReconnect() async {
        guard !stopped else { return }
        let delay = min(15.0, pow(1.8, Double(attempt)))
        attempt += 1
        try? await Task.sleep(for: .seconds(delay))
        if !stopped { connect() }
    }
}
