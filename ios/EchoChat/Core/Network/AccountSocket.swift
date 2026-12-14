import Foundation
import Network
import os

final class AccountSocket {
    private let logger = Logger(subsystem: "com.shinoda.chat", category: "AccountSocket")
    private let session: URLSession
    private var task: URLSessionWebSocketTask?
    private var listenTask: Task<Void, Never>?
    private var pingTask: Task<Void, Never>?
    private var pathMonitor: NWPathMonitor?
    private var token: String = ""
    private var stopped = true
    private var attempt = 0
    private var lastPathSatisfied = true

    var onFrame: ((AccountServerFrame) -> Void)?
    var onReconnected: (() -> Void)?

    init() {
        let cfg = URLSessionConfiguration.default
        cfg.waitsForConnectivity = true
        cfg.timeoutIntervalForRequest = 15
        cfg.timeoutIntervalForResource = 300
        self.session = URLSession(configuration: cfg)
    }

    func start(token: String) {
        stop()
        self.token = token
        self.stopped = false
        self.attempt = 0
        startPathMonitor()
        connect()
    }

    func reconnectNow() {
        guard !stopped, !token.isEmpty else { return }
        cancelCurrentConnection()
        attempt = 0
        connect()
    }

    func stop() {
        stopped = true
        pathMonitor?.cancel()
        pathMonitor = nil
        cancelCurrentConnection()
    }

    private func cancelCurrentConnection() {
        pingTask?.cancel()
        pingTask = nil
        listenTask?.cancel()
        listenTask = nil
        task?.cancel(with: .normalClosure, reason: nil)
        task = nil
    }

    private func startPathMonitor() {
        pathMonitor?.cancel()
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            let satisfied = path.status == .satisfied
            Task { @MainActor [weak self] in
                guard let self, !self.stopped else { return }
                let recovered = satisfied && !self.lastPathSatisfied
                self.lastPathSatisfied = satisfied
                if recovered {
                    self.reconnectNow()
                }
            }
        }
        monitor.start(queue: DispatchQueue(label: "com.shinoda.chat.account.ws.path"))
        pathMonitor = monitor
    }

    private func connect() {
        guard !stopped, let url = EchoConfig.webSocketURL("/ws/account") else { return }
        cancelCurrentConnection()
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        let ws = session.webSocketTask(with: request)
        self.task = ws
        ws.resume()

        let currentToken = token
        let wasReconnect = attempt > 0
        listenTask = Task { [weak self] in
            guard let self else { return }
            do {
                let authPayload = try JSONSerialization.data(withJSONObject: ["token": currentToken])
                if let authText = String(data: authPayload, encoding: .utf8) {
                    try await ws.send(.string(authText))
                }
                self.attempt = 0
                self.startPingLoop(for: ws)
                if wasReconnect { self.onReconnected?() }
                while !Task.isCancelled && !self.stopped && self.task === ws {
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
                if !self.stopped && !Task.isCancelled && self.task === ws {
                    self.logger.debug("Account WS disconnected: \(error.localizedDescription, privacy: .public)")
                    await self.scheduleReconnect()
                }
            }
        }
    }

    private func startPingLoop(for ws: URLSessionWebSocketTask) {
        pingTask?.cancel()
        pingTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(20))
                guard let self, !Task.isCancelled, !self.stopped, self.task === ws else { return }
                let alive = await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
                    ws.sendPing { error in
                        cont.resume(returning: error == nil)
                    }
                }
                if !alive && !self.stopped && self.task === ws {
                    self.reconnectNow()
                    return
                }
            }
        }
    }

    private func scheduleReconnect() async {
        guard !stopped else { return }
        let delay = min(12.0, 1.0 * pow(1.6, Double(attempt)))
        attempt += 1
        try? await Task.sleep(for: .seconds(delay))
        if !stopped { connect() }
    }
}
