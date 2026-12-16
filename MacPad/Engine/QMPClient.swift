import Foundation
import Network

enum QMPError: LocalizedError {
    case notConnected
    case invalidResponse(String)
    case commandFailed(String)

    var errorDescription: String? {
        switch self {
        case .notConnected:
            return "QMP monitor is not connected."
        case .invalidResponse(let detail):
            return "Unexpected QMP response: \(detail)"
        case .commandFailed(let detail):
            return "QMP command failed: \(detail)"
        }
    }
}

final class QMPClient {
    private var connection: NWConnection?
    private let queue = DispatchQueue(label: "com.macpad.qmp")
    private var readBuffer = Data()
    private var isConnected = false

    static func commandData(execute command: String, arguments: [String: Any]? = nil) throws -> Data {
        var payload: [String: Any] = ["execute": command]
        if let arguments, !arguments.isEmpty {
            payload["arguments"] = arguments
        }
        var data = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
        data.append(contentsOf: "\r\n".utf8)
        return data
    }

    func connect(port: UInt16, timeoutSeconds: Double = 8.0) async throws {
        disconnect()

        let endpoint = NWEndpoint.hostPort(
            host: NWEndpoint.Host("127.0.0.1"),
            port: NWEndpoint.Port(rawValue: port)!
        )
        let conn = NWConnection(to: endpoint, using: .tcp)
        self.connection = conn

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            var settled = false
            let lock = NSLock()
            let finish: (Result<Void, Error>) -> Void = { result in
                lock.lock()
                defer { lock.unlock() }
                guard !settled else { return }
                settled = true
                continuation.resume(with: result)
            }

            conn.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    finish(.success(()))
                case .failed(let err):
                    finish(.failure(err))
                case .cancelled:
                    finish(.failure(QMPError.notConnected))
                default:
                    break
                }
            }
            conn.start(queue: self.queue)

            self.queue.asyncAfter(deadline: .now() + timeoutSeconds) {
                finish(.failure(QMPError.invalidResponse("Timed out waiting for QMP port \(port).")))
            }
        }

        // Consume QMP greeting {"QMP": ...}
        let greeting = try await readLine()
        guard greeting.contains("QMP") else {
            throw QMPError.invalidResponse("Missing QMP greeting.")
        }

        isConnected = true
        _ = try await execute("qmp_capabilities")
    }

    func powerdown() async throws {
        _ = try await execute("system_powerdown")
    }

    func reset() async throws {
        _ = try await execute("system_reset")
    }

    func pause() async throws {
        _ = try await execute("stop")
    }

    func resume() async throws {
        _ = try await execute("cont")
    }

    func quit() async throws {
        _ = try await execute("quit")
    }

    func disconnect() {
        isConnected = false
        connection?.cancel()
        connection = nil
        readBuffer.removeAll(keepingCapacity: false)
    }

    @discardableResult
    private func execute(_ command: String, arguments: [String: Any]? = nil) async throws -> [String: Any] {
        guard isConnected, let connection else {
            throw QMPError.notConnected
        }
        let data = try Self.commandData(execute: command, arguments: arguments)
        try await send(data, on: connection)

        // Skip asynchronous QMP event lines until command return/error object arrives
        for _ in 0..<16 {
            let line = try await readLine()
            guard let jsonData = line.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any] else {
                continue
            }
            if obj["event"] != nil {
                continue
            }
            if let errorObj = obj["error"] as? [String: Any] {
                let desc = errorObj["desc"] as? String ?? "Unknown QMP error"
                throw QMPError.commandFailed(desc)
            }
            return obj
        }
        throw QMPError.invalidResponse("No command reply received from QMP.")
    }

    private func send(_ data: Data, on connection: NWConnection) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection.send(content: data, completion: .contentProcessed { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
            })
        }
    }

    private func readLine() async throws -> String {
        while true {
            if let newlineIdx = readBuffer.firstIndex(of: 0x0A) {
                let lineData = readBuffer.subdata(in: 0..<newlineIdx)
                readBuffer.removeSubrange(0...newlineIdx)
                let str = String(data: lineData, encoding: .utf8) ?? ""
                return str.trimmingCharacters(in: .whitespacesAndNewlines)
            }

            guard let connection else {
                throw QMPError.notConnected
            }
            let chunk: Data = try await withCheckedThrowingContinuation { continuation in
                connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { data, _, isComplete, error in
                    if let error {
                        continuation.resume(throwing: error)
                    } else if let data, !data.isEmpty {
                        continuation.resume(returning: data)
                    } else if isComplete {
                        continuation.resume(throwing: QMPError.notConnected)
                    } else {
                        continuation.resume(returning: Data())
                    }
                }
            }
            if chunk.isEmpty {
                throw QMPError.notConnected
            }
            readBuffer.append(chunk)
        }
    }
}
