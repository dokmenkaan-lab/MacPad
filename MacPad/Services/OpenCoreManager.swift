import Foundation

enum OpenCoreError: LocalizedError {
    case downloadFailed(Int, URL)
    case gzipDecompressionFailed(Int32)
    case emptyOutput

    var errorDescription: String? {
        switch self {
        case .downloadFailed(let status, let url):
            return "Failed downloading OpenCore from \(url.lastPathComponent) (HTTP \(status))."
        case .gzipDecompressionFailed(let code):
            return "Failed to decompress OpenCore gzip archive (zlib error \(code))."
        case .emptyOutput:
            return "Prepared OpenCore image was empty."
        }
    }
}

final class OpenCoreManager {
    private let cacheDirectory: URL

    init(cacheDirectory: URL? = nil) {
        if let cacheDirectory {
            self.cacheDirectory = cacheDirectory
        } else {
            let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            self.cacheDirectory = docs.appendingPathComponent("OpenCoreCache", isDirectory: true)
        }
    }

    func cachedImageURL(for flavor: OpenCoreFlavor) -> URL {
        cacheDirectory.appendingPathComponent(flavor.cachedFilename)
    }

    func ensureOpenCoreImage(
        flavor: OpenCoreFlavor,
        customLocalURL: URL? = nil,
        progress: @escaping @Sendable (String, Double) -> Void
    ) async throws -> URL {
        try FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)

        if let customLocalURL {
            progress("Using custom OpenCore image \(customLocalURL.lastPathComponent)...", 1.0)
            return customLocalURL
        }

        let destination = cachedImageURL(for: flavor)
        if FileManager.default.fileExists(atPath: destination.path),
           let attrs = try? FileManager.default.attributesOfItem(atPath: destination.path),
           let size = attrs[.size] as? UInt64,
           size > 1_048_576 {
            progress("Using cached \(flavor.shortLabel)...", 1.0)
            return destination
        }

        let downloadURL = flavor.downloadURL
        progress("Downloading \(flavor.shortLabel)...", 0.15)
        let config = URLSessionConfiguration.ephemeral
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }

        let (tempURL, response) = try await session.download(from: downloadURL)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw OpenCoreError.downloadFailed(http.statusCode, downloadURL)
        }

        if downloadURL.pathExtension.lowercased() == "gz" {
            progress("Decompressing \(downloadURL.lastPathComponent)...", 0.65)
            try gunzipFile(source: tempURL, destination: destination)
            try? FileManager.default.removeItem(at: tempURL)
        } else {
            if FileManager.default.fileExists(atPath: destination.path) {
                try FileManager.default.removeItem(at: destination)
            }
            try FileManager.default.moveItem(at: tempURL, to: destination)
        }

        guard let attrs = try? FileManager.default.attributesOfItem(atPath: destination.path),
              let size = attrs[.size] as? UInt64,
              size > 0 else {
            throw OpenCoreError.emptyOutput
        }

        progress("OpenCore EFI ready.", 1.0)
        return destination
    }

    private func gunzipFile(source: URL, destination: URL) throws {
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }

        let fm = FileManager.default
        if fm.fileExists(atPath: destination.path) {
            try fm.removeItem(at: destination)
        }
        fm.createFile(atPath: destination.path, contents: nil)
        let output = try FileHandle(forWritingTo: destination)
        defer { try? output.close() }

        var stream = z_stream()
        let status = inflateInit2_(&stream, 16 + MAX_WBITS, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size))
        guard status == Z_OK else {
            throw OpenCoreError.gzipDecompressionFailed(status)
        }
        defer { inflateEnd(&stream) }

        let chunkSize = 128 * 1024
        var outBuffer = [UInt8](repeating: 0, count: chunkSize)
        var finished = false

        while !finished {
            guard let chunk = try input.read(upToCount: chunkSize), !chunk.isEmpty else {
                break
            }
            try chunk.withUnsafeBytes { rawIn in
                guard let baseIn = rawIn.bindMemory(to: Bytef.self).baseAddress else { return }
                stream.next_in = UnsafeMutablePointer<Bytef>(mutating: baseIn)
                stream.avail_in = uInt(chunk.count)

                repeat {
                    let written: Int = try outBuffer.withUnsafeMutableBytes { rawOut in
                        guard let baseOut = rawOut.bindMemory(to: Bytef.self).baseAddress else { return 0 }
                        stream.next_out = baseOut
                        stream.avail_out = uInt(chunkSize)
                        let res = inflate(&stream, Z_NO_FLUSH)
                        if res != Z_OK && res != Z_STREAM_END && res != Z_BUF_ERROR {
                            throw OpenCoreError.gzipDecompressionFailed(res)
                        }
                        if res == Z_STREAM_END {
                            finished = true
                        }
                        return chunkSize - Int(stream.avail_out)
                    }
                    if written > 0 {
                        try output.write(contentsOf: Data(outBuffer[0..<written]))
                    }
                } while stream.avail_out == 0 && !finished
            }
        }
        try output.synchronize()
    }
}
