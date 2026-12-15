import Foundation
import Compression

enum DMGConversionError: LocalizedError {
    case invalidTrailer
    case missingResourceForkPlist
    case invalidMishBlock(String)
    case unsupportedCompressionType(UInt32)
    case decompressionFailed(String)

    var errorDescription: String? {
        switch self {
        case .invalidTrailer:
            return "The file does not contain a valid UDIF 'koly' trailer. You can import raw .iso/.img directly if it is already uncompressed."
        case .missingResourceForkPlist:
            return "UDIF XML resource-fork blkx metadata is missing or corrupt."
        case .invalidMishBlock(let detail):
            return "Invalid UDIF blkx mish block: \(detail)"
        case .unsupportedCompressionType(let kind):
            return String(format: "Unsupported DMG block compression type 0x%08X.", kind)
        case .decompressionFailed(let detail):
            return "Failed to decompress DMG payload: \(detail)"
        }
    }
}

struct UDIFKolyTrailer: Equatable {
    static let size = 512
    static let magic = Data("koly".utf8)

    let dataForkOffset: UInt64
    let dataForkLength: UInt64
    let xmlOffset: UInt64
    let xmlLength: UInt64
    let sectorCount: UInt64

    static func parse(from data: Data) throws -> UDIFKolyTrailer {
        guard data.count == size, data.subdata(in: 0..<4) == magic else {
            throw DMGConversionError.invalidTrailer
        }
        return UDIFKolyTrailer(
            dataForkOffset: readBE64(data, at: 0x18),
            dataForkLength: readBE64(data, at: 0x20),
            xmlOffset: readBE64(data, at: 0xD8),
            xmlLength: readBE64(data, at: 0xE0),
            sectorCount: readBE64(data, at: 0x1EC)
        )
    }
}

struct DMGBlockRun: Equatable {
    let entryType: UInt32
    let sectorNumber: UInt64
    let sectorCount: UInt64
    let compOffset: UInt64
    let compLength: UInt64
}

struct UDIFMishTable: Equatable {
    static let headerSize = 204
    static let runSize = 40
    static let magic = Data("mish".utf8)

    let sectorNumber: UInt64
    let sectorCount: UInt64
    let dataOffset: UInt64
    let runs: [DMGBlockRun]

    static func parse(from data: Data) throws -> UDIFMishTable {
        guard data.count >= headerSize, data.subdata(in: 0..<4) == magic else {
            throw DMGConversionError.invalidMishBlock("Missing mish signature.")
        }
        let startSector = readBE64(data, at: 8)
        let totalSectors = readBE64(data, at: 16)
        let dOffset = readBE64(data, at: 24)
        let runCount = Int(readBE32(data, at: 200))
        guard data.count >= headerSize + runCount * runSize else {
            throw DMGConversionError.invalidMishBlock("Truncated mish block run table.")
        }

        var runs: [DMGBlockRun] = []
        runs.reserveCapacity(runCount)
        for i in 0..<runCount {
            let base = headerSize + i * runSize
            let entryType = readBE32(data, at: base)
            let sNum = readBE64(data, at: base + 8)
            let sCount = readBE64(data, at: base + 16)
            let cOffset = readBE64(data, at: base + 24)
            let cLength = readBE64(data, at: base + 32)
            runs.append(
                DMGBlockRun(
                    entryType: entryType,
                    sectorNumber: sNum,
                    sectorCount: sCount,
                    compOffset: cOffset,
                    compLength: cLength
                )
            )
        }
        return UDIFMishTable(
            sectorNumber: startSector,
            sectorCount: totalSectors,
            dataOffset: dOffset,
            runs: runs
        )
    }
}

struct DMGToRawConverter {
    private static let sectorBytes: UInt64 = 512
    private static let streamChunkSize = 256 * 1024

    static func isUDIFCompressedDMG(url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        guard let fileSize = try? handle.seekToEnd(), fileSize >= UInt64(UDIFKolyTrailer.size) else {
            return false
        }
        try? handle.seek(toOffset: fileSize - UInt64(UDIFKolyTrailer.size))
        guard let trailer = try? handle.read(upToCount: UDIFKolyTrailer.size) else { return false }
        return (try? UDIFKolyTrailer.parse(from: trailer)) != nil
    }

    static func convert(
        dmgURL: URL,
        to rawURL: URL,
        progress: ((Double) -> Void)? = nil
    ) throws {
        let inputHandle = try FileHandle(forReadingFrom: dmgURL)
        defer { try? inputHandle.close() }

        let fileSize = try inputHandle.seekToEnd()
        guard fileSize >= UInt64(UDIFKolyTrailer.size) else {
            throw DMGConversionError.invalidTrailer
        }

        try inputHandle.seek(toOffset: fileSize - UInt64(UDIFKolyTrailer.size))
        guard let trailerData = try inputHandle.read(upToCount: UDIFKolyTrailer.size) else {
            throw DMGConversionError.invalidTrailer
        }
        let trailer = try UDIFKolyTrailer.parse(from: trailerData)

        try inputHandle.seek(toOffset: trailer.xmlOffset)
        guard let xmlData = try inputHandle.read(upToCount: Int(trailer.xmlLength)) else {
            throw DMGConversionError.missingResourceForkPlist
        }

        guard let plist = try PropertyListSerialization.propertyList(from: xmlData, options: [], format: nil) as? [String: Any],
              let resourceFork = plist["resource-fork"] as? [String: Any],
              let blkxArray = resourceFork["blkx"] as? [[String: Any]] else {
            throw DMGConversionError.missingResourceForkPlist
        }

        var tables: [UDIFMishTable] = []
        var totalActiveSectors: UInt64 = 0
        for item in blkxArray {
            guard let mishData = item["Data"] as? Data else { continue }
            let table = try UDIFMishTable.parse(from: mishData)
            tables.append(table)
            for run in table.runs where run.entryType != 0x7FFFFFFE && run.entryType != 0xFFFFFFFF {
                totalActiveSectors += run.sectorCount
            }
        }

        let fm = FileManager.default
        if fm.fileExists(atPath: rawURL.path) {
            try fm.removeItem(at: rawURL)
        }
        fm.createFile(atPath: rawURL.path, contents: nil)
        let outputHandle = try FileHandle(forWritingTo: rawURL)
        defer { try? outputHandle.close() }

        let totalBytes = max(
            trailer.sectorCount * sectorBytes,
            tables.map { ($0.sectorNumber + $0.sectorCount) * sectorBytes }.max() ?? 0
        )
        try outputHandle.truncate(atOffset: totalBytes)

        var processedSectors: UInt64 = 0
        let denominator = Double(max(1, totalActiveSectors))
        let zeroBuffer = Data(count: streamChunkSize)

        for table in tables {
            for run in table.runs {
                try Task.checkCancellation()
                switch run.entryType {
                case 0x7FFFFFFE, 0xFFFFFFFF:
                    continue
                case 0x00000000, 0x00000002:
                    // Zero-fill or ignored sparse sector run (already zeroed by truncate, write explicitly if non-sparse needed)
                    let outOffset = (table.sectorNumber + run.sectorNumber) * sectorBytes
                    let byteLen = run.sectorCount * sectorBytes
                    if byteLen > 0 && run.entryType == 0x00000000 && byteLen <= UInt64(4 * 1024 * 1024) {
                        try outputHandle.seek(toOffset: outOffset)
                        var remaining = Int(byteLen)
                        while remaining > 0 {
                            let step = min(remaining, streamChunkSize)
                            try outputHandle.write(contentsOf: zeroBuffer.prefix(step))
                            remaining -= step
                        }
                    }
                case 0x00000001:
                    let inOffset = trailer.dataForkOffset + table.dataOffset + run.compOffset
                    let outOffset = (table.sectorNumber + run.sectorNumber) * sectorBytes
                    try copyRaw(
                        from: inputHandle,
                        inOffset: inOffset,
                        length: run.compLength,
                        to: outputHandle,
                        outOffset: outOffset
                    )
                case 0x80000004:
                    let inOffset = trailer.dataForkOffset + table.dataOffset + run.compOffset
                    let outOffset = (table.sectorNumber + run.sectorNumber) * sectorBytes
                    try decompressADC(
                        from: inputHandle,
                        inOffset: inOffset,
                        compLength: Int(run.compLength),
                        to: outputHandle,
                        outOffset: outOffset
                    )
                case 0x80000005:
                    let inOffset = trailer.dataForkOffset + table.dataOffset + run.compOffset
                    let outOffset = (table.sectorNumber + run.sectorNumber) * sectorBytes
                    try decompressZlib(
                        from: inputHandle,
                        inOffset: inOffset,
                        compLength: run.compLength,
                        to: outputHandle,
                        outOffset: outOffset
                    )
                case 0x80000007:
                    let inOffset = trailer.dataForkOffset + table.dataOffset + run.compOffset
                    let outOffset = (table.sectorNumber + run.sectorNumber) * sectorBytes
                    try decompressLZFSE(
                        from: inputHandle,
                        inOffset: inOffset,
                        compLength: Int(run.compLength),
                        expectedOutLength: Int(run.sectorCount * sectorBytes),
                        to: outputHandle,
                        outOffset: outOffset
                    )
                default:
                    throw DMGConversionError.unsupportedCompressionType(run.entryType)
                }

                processedSectors += run.sectorCount
                progress?(min(1.0, Double(processedSectors) / denominator))
            }
        }

        try outputHandle.synchronize()
        progress?(1.0)
    }

    private static func copyRaw(
        from input: FileHandle,
        inOffset: UInt64,
        length: UInt64,
        to output: FileHandle,
        outOffset: UInt64
    ) throws {
        try input.seek(toOffset: inOffset)
        try output.seek(toOffset: outOffset)
        var remaining = length
        while remaining > 0 {
            let toRead = Int(min(remaining, UInt64(streamChunkSize)))
            try autoreleasepool {
                guard let chunk = try input.read(upToCount: toRead), !chunk.isEmpty else {
                    throw DMGConversionError.decompressionFailed("Unexpected EOF in raw UDIF run.")
                }
                try output.write(contentsOf: chunk)
                remaining -= UInt64(chunk.count)
            }
        }
    }

    private static func decompressZlib(
        from input: FileHandle,
        inOffset: UInt64,
        compLength: UInt64,
        to output: FileHandle,
        outOffset: UInt64
    ) throws {
        try input.seek(toOffset: inOffset)
        try output.seek(toOffset: outOffset)

        var stream = z_stream()
        let initStatus = inflateInit_(&stream, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size))
        guard initStatus == Z_OK else {
            throw DMGConversionError.decompressionFailed("inflateInit_ failed (\(initStatus)).")
        }
        defer { inflateEnd(&stream) }

        var remaining = compLength
        var outBuffer = [UInt8](repeating: 0, count: streamChunkSize)
        var reachedStreamEnd = false

        while remaining > 0 && !reachedStreamEnd {
            let chunkLen = Int(min(remaining, UInt64(streamChunkSize)))
            guard let inChunk = try input.read(upToCount: chunkLen), !inChunk.isEmpty else {
                throw DMGConversionError.decompressionFailed("Unexpected EOF in zlib UDIF run.")
            }
            remaining -= UInt64(inChunk.count)

            try inChunk.withUnsafeBytes { rawIn in
                guard let baseIn = rawIn.bindMemory(to: Bytef.self).baseAddress else { return }
                stream.next_in = UnsafeMutablePointer<Bytef>(mutating: baseIn)
                stream.avail_in = uInt(inChunk.count)

                repeat {
                    let produced: Int = try outBuffer.withUnsafeMutableBytes { rawOut in
                        guard let baseOut = rawOut.bindMemory(to: Bytef.self).baseAddress else { return 0 }
                        stream.next_out = baseOut
                        stream.avail_out = uInt(streamChunkSize)
                        let res = inflate(&stream, Z_NO_FLUSH)
                        if res != Z_OK && res != Z_STREAM_END && res != Z_BUF_ERROR {
                            throw DMGConversionError.decompressionFailed("zlib inflate error \(res).")
                        }
                        if res == Z_STREAM_END {
                            reachedStreamEnd = true
                        }
                        return streamChunkSize - Int(stream.avail_out)
                    }
                    if produced > 0 {
                        try output.write(contentsOf: Data(outBuffer[0..<produced]))
                    }
                } while stream.avail_out == 0 && !reachedStreamEnd
            }
        }
    }

    private static func decompressLZFSE(
        from input: FileHandle,
        inOffset: UInt64,
        compLength: Int,
        expectedOutLength: Int,
        to output: FileHandle,
        outOffset: UInt64
    ) throws {
        try input.seek(toOffset: inOffset)
        try output.seek(toOffset: outOffset)
        guard let compressed = try input.read(upToCount: compLength), compressed.count == compLength else {
            throw DMGConversionError.decompressionFailed("Truncated LZFSE block.")
        }

        let dstCapacity = max(expectedOutLength, compLength * 4)
        var decompressed = [UInt8](repeating: 0, count: dstCapacity)
        let decodedCount = compressed.withUnsafeBytes { srcRaw -> Int in
            guard let srcPtr = srcRaw.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return 0 }
            return compression_decode_buffer(
                &decompressed,
                dstCapacity,
                srcPtr,
                compLength,
                nil,
                COMPRESSION_LZFSE
            )
        }
        guard decodedCount > 0 else {
            throw DMGConversionError.decompressionFailed("LZFSE decode returned 0 bytes.")
        }
        try output.write(contentsOf: Data(decompressed[0..<decodedCount]))
    }

    private static func decompressADC(
        from input: FileHandle,
        inOffset: UInt64,
        compLength: Int,
        to output: FileHandle,
        outOffset: UInt64
    ) throws {
        try input.seek(toOffset: inOffset)
        try output.seek(toOffset: outOffset)
        guard let compressed = try input.read(upToCount: compLength), compressed.count == compLength else {
            throw DMGConversionError.decompressionFailed("Truncated ADC block.")
        }

        var out: [UInt8] = []
        out.reserveCapacity(compLength * 2)
        var i = 0
        while i < compressed.count {
            let ctrl = compressed[i]
            i += 1
            if (ctrl & 0x80) != 0 {
                let count = Int(ctrl & 0x7F) + 1
                guard i + count <= compressed.count else {
                    throw DMGConversionError.decompressionFailed("ADC literal out of bounds.")
                }
                out.append(contentsOf: compressed[i..<(i + count)])
                i += count
            } else if (ctrl & 0x40) != 0 {
                guard i + 1 < compressed.count else {
                    throw DMGConversionError.decompressionFailed("ADC 3-byte match out of bounds.")
                }
                let count = Int(ctrl & 0x3F) + 4
                let offset = (Int(compressed[i]) << 8) | Int(compressed[i + 1]) + 1
                i += 2
                guard offset > 0 && offset <= out.count else {
                    throw DMGConversionError.decompressionFailed("Invalid ADC back-reference offset.")
                }
                for _ in 0..<count {
                    out.append(out[out.count - offset])
                }
            } else {
                guard i < compressed.count else {
                    throw DMGConversionError.decompressionFailed("ADC 2-byte match out of bounds.")
                }
                let count = Int((ctrl >> 2) & 0x0F) + 3
                let offset = ((Int(ctrl & 0x03) << 8) | Int(compressed[i])) + 1
                i += 1
                guard offset > 0 && offset <= out.count else {
                    throw DMGConversionError.decompressionFailed("Invalid ADC short back-reference offset.")
                }
                for _ in 0..<count {
                    out.append(out[out.count - offset])
                }
            }
        }
        try output.write(contentsOf: Data(out))
    }
}

private func readBE32(_ data: Data, at offset: Int) -> UInt32 {
    (UInt32(data[offset]) << 24)
        | (UInt32(data[offset + 1]) << 16)
        | (UInt32(data[offset + 2]) << 8)
        | UInt32(data[offset + 3])
}

private func readBE64(_ data: Data, at offset: Int) -> UInt64 {
    var value: UInt64 = 0
    for i in 0..<8 {
        value = (value << 8) | UInt64(data[offset + i])
    }
    return value
}
