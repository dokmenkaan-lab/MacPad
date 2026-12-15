import Foundation
import CryptoKit

enum ChunklistVerificationError: LocalizedError {
    case invalidHeader(String)
    case chunkSizeMismatch(index: Int, expected: Int, actual: Int)
    case chunkHashMismatch(index: Int)
    case trailingDataInImage

    var errorDescription: String? {
        switch self {
        case .invalidHeader(let detail):
            return "Invalid Apple chunklist header: \(detail)"
        case .chunkSizeMismatch(let index, let expected, let actual):
            return "Chunk \(index) size mismatch (expected \(expected) bytes, got \(actual))."
        case .chunkHashMismatch(let index):
            return "Chunk \(index) failed SHA-256 verification against Apple chunklist."
        case .trailingDataInImage:
            return "DMG image is larger than declared by its chunklist."
        }
    }
}

struct ChunklistEntry: Equatable {
    let size: UInt32
    let sha256: Data
}

struct ChunklistHeader: Equatable {
    static let headerSize = 0x24
    static let entrySize = 0x24
    static let magicBytes = Data("CNKL".utf8)

    let chunkCount: UInt64
    let chunkOffset: UInt64
    let signatureOffset: UInt64
    let signatureMethod: UInt8

    static func parse(from data: Data) throws -> ChunklistHeader {
        guard data.count >= headerSize else {
            throw ChunklistVerificationError.invalidHeader("File shorter than 36 bytes.")
        }
        guard data.subdata(in: 0..<4) == magicBytes else {
            throw ChunklistVerificationError.invalidHeader("Missing CNKL magic.")
        }
        let parsedHeaderSize = readLE32(data, at: 4)
        let fileVersion = data[8]
        let chunkMethod = data[9]
        let sigMethod = data[10]
        let count = readLE64(data, at: 12)
        let cOffset = readLE64(data, at: 20)
        let sOffset = readLE64(data, at: 28)

        guard parsedHeaderSize == UInt32(headerSize) else {
            throw ChunklistVerificationError.invalidHeader("Unexpected headerSize \(parsedHeaderSize).")
        }
        guard fileVersion == 1, chunkMethod == 1, sigMethod == 1 || sigMethod == 2 else {
            throw ChunklistVerificationError.invalidHeader("Unsupported chunklist format v\(fileVersion)/m\(chunkMethod)/s\(sigMethod).")
        }
        guard count > 0, cOffset == UInt64(headerSize) else {
            throw ChunklistVerificationError.invalidHeader("Invalid chunk count or offset.")
        }
        guard sOffset == cOffset + UInt64(entrySize) * count else {
            throw ChunklistVerificationError.invalidHeader("Signature offset mismatch.")
        }
        return ChunklistHeader(
            chunkCount: count,
            chunkOffset: cOffset,
            signatureOffset: sOffset,
            signatureMethod: sigMethod
        )
    }

    private static func readLE32(_ data: Data, at offset: Int) -> UInt32 {
        var val: UInt32 = 0
        for i in 0..<4 {
            val |= UInt32(data[offset + i]) << (8 * i)
        }
        return val
    }

    private static func readLE64(_ data: Data, at offset: Int) -> UInt64 {
        var val: UInt64 = 0
        for i in 0..<8 {
            val |= UInt64(data[offset + i]) << (8 * i)
        }
        return val
    }
}

struct ChunklistVerifier {
    static func parseEntries(chunklistURL: URL) throws -> [ChunklistEntry] {
        let data = try Data(contentsOf: chunklistURL)
        let header = try ChunklistHeader.parse(from: data)
        let neededBytes = Int(header.chunkOffset) + Int(header.chunkCount) * ChunklistHeader.entrySize
        guard data.count >= neededBytes else {
            throw ChunklistVerificationError.invalidHeader("Truncated chunk table.")
        }

        var entries: [ChunklistEntry] = []
        entries.reserveCapacity(Int(header.chunkCount))

        for i in 0..<Int(header.chunkCount) {
            let base = Int(header.chunkOffset) + i * ChunklistHeader.entrySize
            var size: UInt32 = 0
            for b in 0..<4 {
                size |= UInt32(data[base + b]) << (8 * b)
            }
            let hash = data.subdata(in: (base + 4)..<(base + 36))
            entries.append(ChunklistEntry(size: size, sha256: hash))
        }
        return entries
    }

    static func verify(
        dmgURL: URL,
        chunklistURL: URL,
        progress: ((Double) -> Void)? = nil
    ) throws {
        let entries = try parseEntries(chunklistURL: chunklistURL)
        let handle = try FileHandle(forReadingFrom: dmgURL)
        defer { try? handle.close() }

        let totalChunks = max(1, entries.count)
        for (index, entry) in entries.enumerated() {
            try Task.checkCancellation()
            let chunkSize = Int(entry.size)
            let chunkData: Data = try autoreleasepool {
                guard let readData = try handle.read(upToCount: chunkSize) else {
                    return Data()
                }
                return readData
            }
            if chunkData.count != chunkSize {
                throw ChunklistVerificationError.chunkSizeMismatch(
                    index: index + 1,
                    expected: chunkSize,
                    actual: chunkData.count
                )
            }
            let digest = Data(SHA256.hash(data: chunkData))
            if digest != entry.sha256 {
                throw ChunklistVerificationError.chunkHashMismatch(index: index + 1)
            }
            progress?(Double(index + 1) / Double(totalChunks))
        }

        if let leftover = try handle.read(upToCount: 1), !leftover.isEmpty {
            throw ChunklistVerificationError.trailingDataInImage
        }
    }
}
