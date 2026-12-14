import Foundation
import Network
import UIKit
import os

enum SocketConnectionState: Equatable {
    case idle
    case connecting
    case online
    case reconnecting
    case failed(String)
}

final class ChatSocket {
    private let logger = Logger(subsystem: "com.shinoda.chat", category: "ChatSocket")
    private let session: URLSession
    private var task: URLSessionWebSocketTask?
    private var listenTask: Task<Void, Never>?
    private var pingTask: Task<Void, Never>?
    private var pathMonitor: NWPathMonitor?
    nonisolated(unsafe) private var foregroundObserver: NSObjectProtocol?
    private var roomId: String = ""
    private var token: String = ""
    private var stopped = true
    private var attempt = 0
    private var lastPathSatisfied = true

    var onFrame: ((ChatServerFrame) -> Void)?
    var onStateChange: ((SocketConnectionState) -> Void)?

    init() {
        let cfg = URLSessionConfiguration.default
        cfg.waitsForConnectivity = true
        cfg.timeoutIntervalForRequest = 15
        cfg.timeoutIntervalForResource = 300
        self.session = URLSession(configuration: cfg)
    }

    deinit {
        if let foregroundObserver {
            NotificationCenter.default.removeObserver(foregroundObserver)
        }
    }

    func connect(roomId: String, token: String) {
        disconnect()
        self.roomId = roomId
        self.token = token
        self.stopped = false
        self.attempt = 0
        startWatchers()
        open()
    }

    func reconnectNow() {
        guard !stopped, !roomId.isEmpty, !token.isEmpty else { return }
        cancelCurrentConnection()
        attempt = 0
        open()
    }

    func disconnect() {
        stopped = true
        stopWatchers()
        cancelCurrentConnection()
        onStateChange?(.idle)
    }

    @discardableResult
    func sendJSON(_ object: [String: Any]) -> Bool {
        guard let task, !stopped,
              let data = try? JSONSerialization.data(withJSONObject: object),
              let text = String(data: data, encoding: .utf8) else {
            return false
        }
        task.send(.string(text)) { [weak self] error in
            if let error {
                self?.logger.debug("Chat WS send failed: \(error.localizedDescription, privacy: .public)")
                Task { @MainActor [weak self] in
                    self?.handleTransportDrop()
                }
            }
        }
        return true
    }

    private func cancelCurrentConnection() {
        pingTask?.cancel()
        pingTask = nil
        listenTask?.cancel()
        listenTask = nil
        task?.cancel(with: .normalClosure, reason: nil)
        task = nil
    }

    private func startWatchers() {
        stopWatchers()
        foregroundObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.willEnterForegroundNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.reconnectNow()
            }
        }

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
        monitor.start(queue: DispatchQueue(label: "com.shinoda.chat.ws.path"))
        pathMonitor = monitor
    }

    private func stopWatchers() {
        if let foregroundObserver {
            NotificationCenter.default.removeObserver(foregroundObserver)
            self.foregroundObserver = nil
        }
        pathMonitor?.cancel()
        pathMonitor = nil
    }

    private func open() {
        guard !stopped, let url = EchoConfig.webSocketURL("/ws/\(roomId)") else { return }
        cancelCurrentConnection()
        onStateChange?(attempt == 0 ? .connecting : .reconnecting)
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        let ws = session.webSocketTask(with: request)
        self.task = ws
        ws.resume()

        let currentToken = token
        listenTask = Task { [weak self] in
            guard let self else { return }
            do {
                let joinData = try JSONSerialization.data(withJSONObject: ["type": "join", "token": currentToken])
                if let joinText = String(data: joinData, encoding: .utf8) {
                    try await ws.send(.string(joinText))
                }
                self.startPingLoop(for: ws)
                while !Task.isCancelled && !self.stopped && self.task === ws {
                    let message = try await ws.receive()
                    let data: Data? = switch message {
                    case let .string(text): Data(text.utf8)
                    case let .data(raw): raw
                    @unknown default: nil
                    }
                    guard let data, let frame = ChatServerFrame.decode(from: data) else { continue }
                    switch frame {
                    case .authOK, .historyComplete:
                        self.attempt = 0
                        self.onStateChange?(.online)
                    case let .authFail(reason):
                        self.onFrame?(frame)
                        let lower = reason.lowercased()
                        let isPermanent = lower.contains("locked")
                            || lower.contains("锁")
                            || lower.contains("membership required")
                            || lower.contains("membership pending")
                            || lower.contains("room not found")
                            || lower.contains("login required")
                        if isPermanent {
                            self.stopped = true
                            self.stopWatchers()
                            self.cancelCurrentConnection()
                            self.onStateChange?(.failed(reason))
                            return
                        }
                        self.onStateChange?(.reconnecting)
                        await self.scheduleReconnect()
                        return
                    default:
                        break
                    }
                    self.onFrame?(frame)
                }
            } catch {
                if !self.stopped && !Task.isCancelled && self.task === ws {
                    self.logger.debug("Chat WS closed: \(error.localizedDescription, privacy: .public)")
                    self.onStateChange?(.reconnecting)
                    await self.scheduleReconnect()
                }
            }
        }
    }

    private func startPingLoop(for ws: URLSessionWebSocketTask) {
        pingTask?.cancel()
        pingTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(18))
                guard let self, !Task.isCancelled, !self.stopped, self.task === ws else { return }
                let alive = await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
                    ws.sendPing { error in
                        cont.resume(returning: error == nil)
                    }
                }
                if !alive && !self.stopped && self.task === ws {
                    self.handleTransportDrop()
                    return
                }
            }
        }
    }

    private func handleTransportDrop() {
        guard !stopped else { return }
        cancelCurrentConnection()
        onStateChange?(.reconnecting)
        listenTask = Task { [weak self] in
            await self?.scheduleReconnect()
        }
    }

    private func scheduleReconnect() async {
        guard !stopped else { return }
        let delay = min(8.0, 0.8 * pow(1.5, Double(attempt)))
        attempt += 1
        try? await Task.sleep(for: .seconds(delay))
        if !stopped { open() }
    }
}
