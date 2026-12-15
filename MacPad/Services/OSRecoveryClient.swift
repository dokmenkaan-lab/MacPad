import Foundation

struct OSRecoveryImageMetadata: Equatable {
    let productID: String
    let imageURL: URL
    let imageHash: String
    let imageAssetToken: String
    let chunklistURL: URL
    let chunklistHash: String
    let chunklistAssetToken: String
}

enum OSRecoveryError: LocalizedError {
    case missingSessionCookie
    case invalidServerResponse(String)
    case missingMetadataField(String)
    case httpFailure(Int, URL)
    case cancelled

    var errorDescription: String? {
        switch self {
        case .missingSessionCookie:
            return "Apple OS Recovery did not return a session cookie. Check your internet connection and retry."
        case .invalidServerResponse(let detail):
            return "Unexpected response from osrecovery.apple.com: \(detail)"
        case .missingMetadataField(let field):
            return "Missing '\(field)' field in Apple OS Recovery response."
        case .httpFailure(let code, let url):
            return "HTTP \(code) while fetching \(url.lastPathComponent)."
        case .cancelled:
            return "Recovery download was cancelled."
        }
    }
}

final class OSRecoveryClient: NSObject {
    private static let recoveryBaseURL = URL(string: "http://osrecovery.apple.com/")!
    private static let recoveryPayloadURL = URL(string: "http://osrecovery.apple.com/InstallationPayload/RecoveryImage")!
    private static let userAgent = "InternetRecovery/1.0"

    func fetchRecoveryMetadata(for release: MacOSRelease) async throws -> OSRecoveryImageMetadata {
        guard release.isSupportedOnIPad, !release.boardID.isEmpty else {
            throw OSRecoveryError.invalidServerResponse("\(release.shortTitle) does not have an x86_64 Apple Recovery board ID.")
        }

        let sessionCookie = try await acquireSessionCookie()
        var request = URLRequest(url: Self.recoveryPayloadURL)
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue("osrecovery.apple.com", forHTTPHeaderField: "Host")
        request.setValue("close", forHTTPHeaderField: "Connection")
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(sessionCookie, forHTTPHeaderField: "Cookie")
        request.setValue("text/plain", forHTTPHeaderField: "Content-Type")

        let payloadLines = [
            "cid=\(randomHex(length: 16))",
            "sn=\(release.mlb)",
            "bid=\(release.boardID)",
            "k=\(randomHex(length: 64))",
            "fg=\(randomHex(length: 64))",
            "os=\(release.recoveryOSType)"
        ]
        request.httpBody = payloadLines.joined(separator: "\n").data(using: .utf8)

        let config = URLSessionConfiguration.ephemeral
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }

        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw OSRecoveryError.httpFailure(http.statusCode, Self.recoveryPayloadURL)
        }

        guard let text = String(data: data, encoding: .utf8) else {
            throw OSRecoveryError.invalidServerResponse("Non-UTF8 recovery catalog body.")
        }

        var fields: [String: String] = [:]
        for line in text.split(whereSeparator: \.isNewline) {
            if let range = line.range(of: ": ") {
                let key = String(line[..<range.lowerBound])
                let value = String(line[range.upperBound...])
                fields[key] = value
            }
        }

        let required = ["AP", "AU", "AH", "AT", "CU", "CH", "CT"]
        for key in required where fields[key] == nil {
            throw OSRecoveryError.missingMetadataField(key)
        }

        guard let imageURL = URL(string: fields["AU"]!),
              let chunklistURL = URL(string: fields["CU"]!) else {
            throw OSRecoveryError.invalidServerResponse("Malformed AU/CU asset URLs.")
        }

        return OSRecoveryImageMetadata(
            productID: fields["AP"]!,
            imageURL: imageURL,
            imageHash: fields["AH"]!,
            imageAssetToken: fields["AT"]!,
            chunklistURL: chunklistURL,
            chunklistHash: fields["CH"]!,
            chunklistAssetToken: fields["CT"]!
        )
    }

    func downloadRecoveryAssets(
        for release: MacOSRelease,
        into directory: URL,
        progress: @escaping @Sendable (String, Double) -> Void
    ) async throws -> (metadata: OSRecoveryImageMetadata, dmgURL: URL, chunklistURL: URL) {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        progress("Connecting to Apple OS Recovery (osrecovery.apple.com)...", 0.02)
        let metadata = try await fetchRecoveryMetadata(for: release)

        let chunklistFilename = metadata.chunklistURL.lastPathComponent.isEmpty
            ? "BaseSystem.chunklist"
            : metadata.chunklistURL.lastPathComponent
        let dmgFilename = metadata.imageURL.lastPathComponent.isEmpty
            ? "BaseSystem.dmg"
            : metadata.imageURL.lastPathComponent

        let chunklistDest = directory.appendingPathComponent(chunklistFilename)
        let dmgDest = directory.appendingPathComponent(dmgFilename)

        progress("Downloading \(chunklistFilename)...", 0.05)
        try await streamDownload(
            from: metadata.chunklistURL,
            assetToken: metadata.chunklistAssetToken,
            destination: chunklistDest
        ) { fraction in
            progress("Downloading \(chunklistFilename)...", 0.05 + fraction * 0.05)
        }

        progress("Downloading \(dmgFilename) (\(metadata.productID))...", 0.10)
        try await streamDownload(
            from: metadata.imageURL,
            assetToken: metadata.imageAssetToken,
            destination: dmgDest
        ) { fraction in
            let pct = Int((fraction * 100).rounded())
            progress("Downloading \(dmgFilename) (\(pct)%)...", 0.10 + fraction * 0.88)
        }

        progress("Downloaded \(dmgFilename) successfully.", 1.0)
        return (metadata, dmgDest, chunklistDest)
    }

    private func acquireSessionCookie() async throws -> String {
        var request = URLRequest(url: Self.recoveryBaseURL)
        request.httpMethod = "GET"
        request.timeoutInterval = 30
        request.setValue("osrecovery.apple.com", forHTTPHeaderField: "Host")
        request.setValue("close", forHTTPHeaderField: "Connection")
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")

        let config = URLSessionConfiguration.ephemeral
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }

        let (_, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw OSRecoveryError.invalidServerResponse("Missing HTTP response.")
        }

        for (headerKey, headerValue) in http.allHeaderFields {
            if String(describing: headerKey).lowercased() == "set-cookie" {
                let rawCookie = String(describing: headerValue)
                for part in rawCookie.components(separatedBy: ";") {
                    let trimmed = part.trimmingCharacters(in: .whitespacesAndNewlines)
                    if trimmed.hasPrefix("session=") {
                        return trimmed
                    }
                }
            }
        }

        if let url = http.url,
           let cookies = config.httpCookieStorage?.cookies(for: url),
           let match = cookies.first(where: { $0.name == "session" }) {
            return "session=\(match.value)"
        }

        throw OSRecoveryError.missingSessionCookie
    }

    private func streamDownload(
        from url: URL,
        assetToken: String,
        destination: URL,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 60
        if let host = url.host {
            request.setValue(host, forHTTPHeaderField: "Host")
        }
        request.setValue("close", forHTTPHeaderField: "Connection")
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("AssetToken=\(assetToken)", forHTTPHeaderField: "Cookie")

        let delegate = DownloadStreamDelegate(destination: destination, progressHandler: progress)
        let config = URLSessionConfiguration.ephemeral
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }

        try await withTaskCancellationHandler {
            try await delegate.run(request: request, using: session)
        } onCancel: {
            delegate.cancel()
        }
    }

    private func randomHex(length: Int) -> String {
        let chars = Array("0123456789ABCDEF")
        var output = String()
        output.reserveCapacity(length)
        for _ in 0..<length {
            output.append(chars.randomElement()!)
        }
        return output
    }
}

private final class DownloadStreamDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let destination: URL
    private let progressHandler: @Sendable (Double) -> Void
    private var continuation: CheckedContinuation<Void, Error>?
    private var activeTask: URLSessionDownloadTask?
    private let lock = NSLock()

    init(destination: URL, progressHandler: @escaping @Sendable (Double) -> Void) {
        self.destination = destination
        self.progressHandler = progressHandler
    }

    func run(request: URLRequest, using session: URLSession) async throws {
        try await withCheckedThrowingContinuation { cont in
            lock.lock()
            self.continuation = cont
            let task = session.downloadTask(with: request)
            self.activeTask = task
            lock.unlock()
            task.resume()
        }
    }

    func cancel() {
        lock.lock()
        let task = activeTask
        lock.unlock()
        task?.cancel()
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        if totalBytesExpectedToWrite > 0 {
            let fraction = min(1.0, max(0.0, Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)))
            progressHandler(fraction)
        }
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        do {
            if let http = downloadTask.response as? HTTPURLResponse,
               !(200...299).contains(http.statusCode),
               let url = downloadTask.originalRequest?.url {
                throw OSRecoveryError.httpFailure(http.statusCode, url)
            }
            let fm = FileManager.default
            if fm.fileExists(atPath: destination.path) {
                try fm.removeItem(at: destination)
            }
            try fm.moveItem(at: location, to: destination)
            finish(with: .success(()))
        } catch {
            finish(with: .failure(error))
        }
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didCompleteWithError error: Error?
    ) {
        if let error {
            let nsErr = error as NSError
            if nsErr.domain == NSURLErrorDomain && nsErr.code == NSURLErrorCancelled {
                finish(with: .failure(OSRecoveryError.cancelled))
            } else {
                finish(with: .failure(error))
            }
        }
    }

    private func finish(with result: Result<Void, Error>) {
        lock.lock()
        let cont = continuation
        continuation = nil
        activeTask = nil
        lock.unlock()
        cont?.resume(with: result)
    }
}
