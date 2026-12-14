import Foundation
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
    private var task: URLSessionWebSocketTask?
    private var listenTask: Task<Void, Never>?
    private var roomId: String = ""
    private var token: String = ""
    private var stopped = true
    private var attempt = 0

    var onFrame: ((ChatServerFrame) -> Void)?
    var onStateChange: ((SocketConnectionState) -> Void)?

    func connect(roomId: String, token: String) {
        disconnect()
        self.roomId = roomId
        self.token = token
        self.stopped = false
        self.attempt = 0
        open()
    }

    func disconnect() {
        stopped = true
        listenTask?.cancel()
        listenTask = nil
        task?.cancel(with: .normalClosure, reason: nil)
        task = nil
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
            }
        }
        return true
    }

    private func open() {
        guard !stopped, let url = EchoConfig.webSocketURL("/ws/\(roomId)") else { return }
        onStateChange?(attempt == 0 ? .connecting : .reconnecting)
        let ws = URLSession.shared.webSocketTask(with: url)
        self.task = ws
        ws.resume()

        let currentToken = token
        listenTask?.cancel()
        listenTask = Task { [weak self] in
            guard let self else { return }
            do {
                let joinData = try JSONSerialization.data(withJSONObject: ["type": "join", "token": currentToken])
                if let joinText = String(data: joinData, encoding: .utf8) {
                    try await ws.send(.string(joinText))
                }
                while !Task.isCancelled && !self.stopped {
                    let message = try await ws.receive()
                    let data: Data? = switch message {
                    case let .string(text): Data(text.utf8)
                    case let .data(raw): raw
                    @unknown default: nil
                    }
                    guard let data, let frame = ChatServerFrame.decode(from: data) else { continue }
                    if case .authOK = frame {
                        self.attempt = 0
                        self.onStateChange?(.online)
                    } else if case let .authFail(reason) = frame {
                        self.stopped = true
                        self.onStateChange?(.failed(reason))
                        self.onFrame?(frame)
                        return
                    }
                    self.onFrame?(frame)
                }
            } catch {
                if !self.stopped && !Task.isCancelled {
                    self.logger.debug("Chat WS closed: \(error.localizedDescription, privacy: .public)")
                    self.onStateChange?(.reconnecting)
                    await self.scheduleReconnect()
                }
            }
        }
    }

    private func scheduleReconnect() async {
        guard !stopped else { return }
        let delay = min(10.0, pow(1.6, Double(attempt)))
        attempt += 1
        try? await Task.sleep(for: .seconds(delay))
        if !stopped { open() }
    }
}
