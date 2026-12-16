import CoreGraphics
import Foundation
import Network
import QuartzCore

enum RFBError: LocalizedError {
    case disconnected
    case invalidHandshake(String)
    case unsupportedSecurity([UInt8])
    case authFailed
    case invalidEncoding(Int32)

    var errorDescription: String? {
        switch self {
        case .disconnected:
            return "Disconnected from QEMU display server."
        case .invalidHandshake(let detail):
            return "RFB protocol handshake error: \(detail)"
        case .unsupportedSecurity(let types):
            return "QEMU VNC server did not offer unauthenticated local access (types: \(types))."
        case .authFailed:
            return "Local RFB security negotiation failed."
        case .invalidEncoding(let enc):
            return "Unsupported RFB rectangle encoding \(enc)."
        }
    }
}

@MainActor
final class RFBClient: ObservableObject {
    @Published private(set) var isConnected: Bool = false
    @Published private(set) var framebufferImage: CGImage?
    @Published private(set) var framebufferSize: CGSize = CGSize(width: 1280, height: 800)
    @Published private(set) var desktopName: String = "macOS"
    @Published private(set) var supportsQEMUExtendedKey: Bool = false

    private var connection: NWConnection?
    private let ioQueue = DispatchQueue(label: "com.macpad.rfb.io")
    private var readBuffer = Data()
    private var readerTask: Task<Void, Never>?

    private var fbWidth: Int = 0
    private var fbHeight: Int = 0
    private var fbPixels: [UInt8] = []
    private var lastFramePublishTime: CFTimeInterval = 0

    // MARK: - Wire Format Builders (Unit-Tested)

    static func setPixelFormatPacket() -> Data {
        var packet = Data(count: 20)
        packet[0] = 0 // SetPixelFormat
        // bytes 1..3 padding = 0
        packet[4] = 32 // bits-per-pixel
        packet[5] = 24 // depth
        packet[6] = 0  // big-endian-flag = 0 (little-endian BGRA)
        packet[7] = 1  // true-colour-flag = 1
        writeBE16(&packet, at: 8, value: 255)  // red-max
        writeBE16(&packet, at: 10, value: 255) // green-max
        writeBE16(&packet, at: 12, value: 255) // blue-max
        packet[14] = 16 // red-shift
        packet[15] = 8  // green-shift
        packet[16] = 0  // blue-shift
        return packet
    }

    static func setEncodingsPacket(_ encodings: [Int32]) -> Data {
        var packet = Data(count: 4 + encodings.count * 4)
        packet[0] = 2 // SetEncodings
        writeBE16(&packet, at: 2, value: UInt16(encodings.count))
        for (idx, enc) in encodings.enumerated() {
            writeBE32(&packet, at: 4 + idx * 4, value: UInt32(bitPattern: enc))
        }
        return packet
    }

    static func framebufferUpdateRequestPacket(
        incremental: Bool,
        x: UInt16,
        y: UInt16,
        width: UInt16,
        height: UInt16
    ) -> Data {
        var packet = Data(count: 10)
        packet[0] = 3 // FramebufferUpdateRequest
        packet[1] = incremental ? 1 : 0
        writeBE16(&packet, at: 2, value: x)
        writeBE16(&packet, at: 4, value: y)
        writeBE16(&packet, at: 6, value: width)
        writeBE16(&packet, at: 8, value: height)
        return packet
    }

    static func pointerPacket(x: UInt16, y: UInt16, buttonMask: UInt8) -> Data {
        var packet = Data(count: 6)
        packet[0] = 5 // PointerEvent
        packet[1] = buttonMask
        writeBE16(&packet, at: 2, value: x)
        writeBE16(&packet, at: 4, value: y)
        return packet
    }

    static func keyPacket(down: Bool, keysym: UInt32) -> Data {
        var packet = Data(count: 8)
        packet[0] = 4 // KeyEvent
        packet[1] = down ? 1 : 0
        writeBE32(&packet, at: 4, value: keysym)
        return packet
    }

    static func qemuExtendedKeyPacket(down: Bool, keysym: UInt32, qcode: UInt32) -> Data {
        var packet = Data(count: 12)
        packet[0] = 255 // QEMU Client Message
        packet[1] = 0   // Subtype: Extended Key Event
        writeBE16(&packet, at: 2, value: down ? 1 : 0)
        writeBE32(&packet, at: 4, value: keysym)
        writeBE32(&packet, at: 8, value: qcode)
        return packet
    }

    // MARK: - Lifecycle

    func connect(port: UInt16) async throws {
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
                case .failed(let error):
                    finish(.failure(error))
                case .cancelled:
                    finish(.failure(RFBError.disconnected))
                default:
                    break
                }
            }
            conn.start(queue: self.ioQueue)

            self.ioQueue.asyncAfter(deadline: .now() + 8.0) {
                finish(.failure(RFBError.invalidHandshake("Timed out connecting to display port \(port).")))
            }
        }

        try await performHandshake(on: conn)
        isConnected = true

        readerTask = Task { [weak self] in
            await self?.runFramebufferLoop(on: conn)
        }
    }

    func disconnect() {
        readerTask?.cancel()
        readerTask = nil
        connection?.cancel()
        connection = nil
        readBuffer.removeAll(keepingCapacity: false)
        isConnected = false
        supportsQEMUExtendedKey = false
    }

    // MARK: - Input Dispatch

    func sendPointerEvent(x: Int, y: Int, buttonMask: UInt8) {
        guard isConnected, let connection, fbWidth > 0, fbHeight > 0 else { return }
        let clampedX = UInt16(max(0, min(fbWidth - 1, x)))
        let clampedY = UInt16(max(0, min(fbHeight - 1, y)))
        let packet = Self.pointerPacket(x: clampedX, y: clampedY, buttonMask: buttonMask)
        connection.send(content: packet, completion: .idempotent)
    }

    func sendKey(down: Bool, keysym: UInt32, qcode: UInt32? = nil) {
        guard isConnected, let connection else { return }
        let packet: Data
        if supportsQEMUExtendedKey, let qcode {
            packet = Self.qemuExtendedKeyPacket(down: down, keysym: keysym, qcode: qcode)
        } else {
            packet = Self.keyPacket(down: down, keysym: keysym)
        }
        connection.send(content: packet, completion: .idempotent)
    }

    func tapKey(keysym: UInt32, qcode: UInt32? = nil) {
        sendKey(down: true, keysym: keysym, qcode: qcode)
        Task {
            try? await Task.sleep(nanoseconds: 25_000_000)
            self.sendKey(down: false, keysym: keysym, qcode: qcode)
        }
    }

    // MARK: - Handshake & Framebuffer Loop

    private func performHandshake(on conn: NWConnection) async throws {
        let serverVersionData = try await readExactly(12, on: conn)
        let serverVersion = String(data: serverVersionData, encoding: .ascii) ?? ""
        guard serverVersion.hasPrefix("RFB ") else {
            throw RFBError.invalidHandshake("Invalid banner '\(serverVersion)'.")
        }

        try await send(Data("RFB 003.008\n".utf8), on: conn)

        let secCountData = try await readExactly(1, on: conn)
        let secCount = Int(secCountData[0])
        if secCount == 0 {
            let reasonLenData = try await readExactly(4, on: conn)
            let reasonLen = Int(Self.readBE32(reasonLenData, at: 0))
            let reasonData = try await readExactly(min(reasonLen, 4096), on: conn)
            let reason = String(data: reasonData, encoding: .utf8) ?? "Server rejected handshake."
            throw RFBError.invalidHandshake(reason)
        }

        let secTypes = Array(try await readExactly(secCount, on: conn))
        guard secTypes.contains(1) else {
            throw RFBError.unsupportedSecurity(secTypes)
        }

        try await send(Data([1]), on: conn)

        let secResult = Self.readBE32(try await readExactly(4, on: conn), at: 0)
        guard secResult == 0 else {
            throw RFBError.authFailed
        }

        // ClientInit (shared = 1)
        try await send(Data([1]), on: conn)

        // ServerInit (24 bytes + desktop name)
        let serverInit = try await readExactly(24, on: conn)
        let initialWidth = Int(Self.readBE16(serverInit, at: 0))
        let initialHeight = Int(Self.readBE16(serverInit, at: 2))
        let nameLen = Int(Self.readBE32(serverInit, at: 20))
        if nameLen > 0 && nameLen < 65_536 {
            let nameData = try await readExactly(nameLen, on: conn)
            desktopName = String(data: nameData, encoding: .utf8) ?? "macOS"
        }

        resizeBackingBuffer(width: max(1, initialWidth), height: max(1, initialHeight))

        try await send(Self.setPixelFormatPacket(), on: conn)
        try await send(Self.setEncodingsPacket([0, 1, -223, -258]), on: conn)
        try await send(
            Self.framebufferUpdateRequestPacket(
                incremental: false,
                x: 0,
                y: 0,
                width: UInt16(fbWidth),
                height: UInt16(fbHeight)
            ),
            on: conn
        )
    }

    private func runFramebufferLoop(on conn: NWConnection) async {
        do {
            while !Task.isCancelled && isConnected {
                let msgHeader = try await readExactly(1, on: conn)
                let msgType = msgHeader[0]

                switch msgType {
                case 0: // FramebufferUpdate
                    let hdr = try await readExactly(3, on: conn)
                    let rectCount = Int(Self.readBE16(hdr, at: 1))
                    var dirty = false

                    for _ in 0..<rectCount {
                        let rectHdr = try await readExactly(12, on: conn)
                        let rx = Int(Self.readBE16(rectHdr, at: 0))
                        let ry = Int(Self.readBE16(rectHdr, at: 2))
                        let rw = Int(Self.readBE16(rectHdr, at: 4))
                        let rh = Int(Self.readBE16(rectHdr, at: 6))
                        let encoding = Int32(bitPattern: Self.readBE32(rectHdr, at: 8))

                        switch encoding {
                        case 0: // Raw BGRA32
                            let byteCount = rw * rh * 4
                            let pixelData = try await readExactly(byteCount, on: conn)
                            applyRawRect(x: rx, y: ry, w: rw, h: rh, pixelData: pixelData)
                            dirty = true
                        case 1: // CopyRect
                            let srcData = try await readExactly(4, on: conn)
                            let srcX = Int(Self.readBE16(srcData, at: 0))
                            let srcY = Int(Self.readBE16(srcData, at: 2))
                            applyCopyRect(srcX: srcX, srcY: srcY, dstX: rx, dstY: ry, w: rw, h: rh)
                            dirty = true
                        case -223: // DesktopSize pseudo-encoding
                            resizeBackingBuffer(width: max(1, rw), height: max(1, rh))
                            dirty = true
                        case -258: // QEMUExtendedKeyEvent pseudo-encoding
                            supportsQEMUExtendedKey = true
                        default:
                            throw RFBError.invalidEncoding(encoding)
                        }
                    }

                    if dirty {
                        publishFrameIfNeeded(force: rectCount > 0 && fbPixels.isEmpty == false)
                    }

                    try await send(
                        Self.framebufferUpdateRequestPacket(
                            incremental: true,
                            x: 0,
                            y: 0,
                            width: UInt16(max(1, fbWidth)),
                            height: UInt16(max(1, fbHeight))
                        ),
                        on: conn
                    )

                case 1: // SetColourMapEntries
                    let hdr = try await readExactly(5, on: conn)
                    let numColors = Int(Self.readBE16(hdr, at: 3))
                    _ = try await readExactly(numColors * 6, on: conn)

                case 2: // Bell
                    break

                case 3: // ServerCutText
                    let hdr = try await readExactly(7, on: conn)
                    let textLen = Int(Self.readBE32(hdr, at: 3))
                    if textLen > 0 && textLen < 4_194_304 {
                        _ = try await readExactly(textLen, on: conn)
                    }

                default:
                    throw RFBError.invalidHandshake("Unknown RFB message type \(msgType).")
                }
            }
        } catch is CancellationError {
            // Normal shutdown
        } catch {
            if isConnected {
                disconnect()
            }
        }
    }

    private func resizeBackingBuffer(width: Int, height: Int) {
        guard width != fbWidth || height != fbHeight else { return }
        fbWidth = width
        fbHeight = height
        fbPixels = [UInt8](repeating: 0, count: width * height * 4)
        framebufferSize = CGSize(width: width, height: height)
    }

    private func applyRawRect(x: Int, y: Int, w: Int, h: Int, pixelData: Data) {
        guard x >= 0, y >= 0, w > 0, h > 0, x + w <= fbWidth, y + h <= fbHeight else { return }
        let dstStride = fbWidth * 4
        let srcStride = w * 4
        pixelData.withUnsafeBytes { rawSrc in
            guard let srcBase = rawSrc.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return }
            fbPixels.withUnsafeMutableBytes { rawDst in
                guard let dstBase = rawDst.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return }
                for row in 0..<h {
                    let dstOffset = (y + row) * dstStride + x * 4
                    let srcOffset = row * srcStride
                    memcpy(dstBase.advanced(by: dstOffset), srcBase.advanced(by: srcOffset), srcStride)
                }
            }
        }
    }

    private func applyCopyRect(srcX: Int, srcY: Int, dstX: Int, dstY: Int, w: Int, h: Int) {
        guard srcX >= 0, srcY >= 0, dstX >= 0, dstY >= 0,
              srcX + w <= fbWidth, srcY + h <= fbHeight,
              dstX + w <= fbWidth, dstY + h <= fbHeight else { return }

        let rowStride = fbWidth * 4
        let rowBytes = w * 4
        let reverseRows = dstY > srcY
        fbPixels.withUnsafeMutableBytes { raw in
            guard let base = raw.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return }
            if reverseRows {
                for row in Swift.stride(from: h - 1, through: 0, by: -1) {
                    let s = base.advanced(by: (srcY + row) * rowStride + srcX * 4)
                    let d = base.advanced(by: (dstY + row) * rowStride + dstX * 4)
                    memmove(d, s, rowBytes)
                }
            } else {
                for row in 0..<h {
                    let s = base.advanced(by: (srcY + row) * rowStride + srcX * 4)
                    let d = base.advanced(by: (dstY + row) * rowStride + dstX * 4)
                    memmove(d, s, rowBytes)
                }
            }
        }
    }

    private func publishFrameIfNeeded(force: Bool = false) {
        let now = CACurrentMediaTime()
        if !force && (now - lastFramePublishTime) < (1.0 / 60.0) {
            return
        }
        if (now - lastFramePublishTime) < (1.0 / 60.0) && framebufferImage != nil {
            return
        }
        lastFramePublishTime = now

        guard fbWidth > 0, fbHeight > 0 else { return }
        let data = Data(fbPixels)
        guard let provider = CGDataProvider(data: data as CFData) else { return }
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue)

        if let cgImage = CGImage(
            width: fbWidth,
            height: fbHeight,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: fbWidth * 4,
            space: colorSpace,
            bitmapInfo: bitmapInfo,
            provider: provider,
            decode: nil,
            shouldInterpolate: true,
            intent: .defaultIntent
        ) {
            framebufferImage = cgImage
        }
    }

    private func send(_ data: Data, on conn: NWConnection) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            conn.send(content: data, completion: .contentProcessed { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
            })
        }
    }

    private func readExactly(_ count: Int, on conn: NWConnection) async throws -> Data {
        guard count > 0 else { return Data() }
        while readBuffer.count < count {
            let chunk: Data = try await withCheckedThrowingContinuation { continuation in
                conn.receive(minimumIncompleteLength: 1, maximumLength: max(4096, count - readBuffer.count)) { data, _, isComplete, error in
                    if let error {
                        continuation.resume(throwing: error)
                    } else if let data, !data.isEmpty {
                        continuation.resume(returning: data)
                    } else if isComplete {
                        continuation.resume(throwing: RFBError.disconnected)
                    } else {
                        continuation.resume(returning: Data())
                    }
                }
            }
            if chunk.isEmpty {
                throw RFBError.disconnected
            }
            readBuffer.append(chunk)
        }

        let slice = readBuffer.subdata(in: 0..<count)
        readBuffer.removeSubrange(0..<count)
        return slice
    }

    private static func readBE16(_ data: Data, at offset: Int) -> UInt16 {
        (UInt16(data[offset]) << 8) | UInt16(data[offset + 1])
    }

    private static func readBE32(_ data: Data, at offset: Int) -> UInt32 {
        (0..<4).reduce(0) { ($0 << 8) | UInt32(data[offset + $1]) }
    }

    private static func writeBE16(_ data: inout Data, at offset: Int, value: UInt16) {
        data[offset] = UInt8((value >> 8) & 0xFF)
        data[offset + 1] = UInt8(value & 0xFF)
    }

    private static func writeBE32(_ data: inout Data, at offset: Int, value: UInt32) {
        data[offset] = UInt8((value >> 24) & 0xFF)
        data[offset + 1] = UInt8((value >> 16) & 0xFF)
        data[offset + 2] = UInt8((value >> 8) & 0xFF)
        data[offset + 3] = UInt8(value & 0xFF)
    }
}
