import XCTest
import CryptoKit
@testable import MacPad

final class MacPadCoreTests: XCTestCase {

    func testSupportedMacOSReleasesIncludeCatalinaThroughTahoeAndExcludeGoldenGate() {
        let supported = MacOSRelease.supportedReleases
        XCTAssertEqual(supported.count, 7)
        XCTAssertTrue(supported.contains(.catalina))
        XCTAssertTrue(supported.contains(.bigSur))
        XCTAssertTrue(supported.contains(.monterey))
        XCTAssertTrue(supported.contains(.ventura))
        XCTAssertTrue(supported.contains(.sonoma))
        XCTAssertTrue(supported.contains(.sequoia))
        XCTAssertTrue(supported.contains(.tahoe))
        XCTAssertFalse(supported.contains(.goldenGate))

        XCTAssertFalse(MacOSRelease.goldenGate.isSupportedOnIPad)
        XCTAssertEqual(MacOSRelease.goldenGate.architecture, .appleSiliconOnly)
        XCTAssertNotNil(MacOSRelease.goldenGate.goldenGateTechnicalExplanation)
    }

    func testHardwareDetectionAndRecommendedSpecsForA16AndM1ThroughM5() {
        let a16 = IPadHardwareProfile.profile(
            forMachineIdentifier: "iPad15,7",
            physicalBytes: 6 * 1_073_741_824,
            detectedRAMGB: 6
        )
        XCTAssertEqual(a16.chip, .a16)
        XCTAssertEqual(a16.preset, .a16)
        XCTAssertFalse(a16.isSimulated)

        for release in MacOSRelease.supportedReleases {
            let rec = IPadHardwareProfile.recommendedConfiguration(for: release, preset: .a16)
            XCTAssertLessThanOrEqual(rec.memoryMB, IPadPreset.a16.safeVMRAMCeilingMB)
            XCTAssertNil(rec.jetsamWarning)
            XCTAssertEqual(rec.cpuCount, 2)
        }

        let m5Base = IPadHardwareProfile.profile(
            forMachineIdentifier: "iPad17,1",
            physicalBytes: 12 * 1_073_741_824,
            detectedRAMGB: 12
        )
        XCTAssertEqual(m5Base.chip, .m5)
        XCTAssertEqual(m5Base.preset, .m5_12gb)

        let m5High = IPadHardwareProfile.profile(
            forMachineIdentifier: "iPad17,4",
            physicalBytes: 16 * 1_073_741_824,
            detectedRAMGB: 16
        )
        XCTAssertEqual(m5High.chip, .m5)
        XCTAssertEqual(m5High.preset, .m5_16gb)

        let m1 = IPadHardwareProfile.profile(
            forMachineIdentifier: "iPad13,4",
            physicalBytes: 8 * 1_073_741_824,
            detectedRAMGB: 8
        )
        XCTAssertEqual(m1.chip, .m1)
        XCTAssertEqual(m1.preset, .m1_8gb)

        XCTAssertEqual(
            IPadHardwareProfile.compatibility(for: .goldenGate, on: .m5_16gb),
            .unsupported
        )
        XCTAssertEqual(
            IPadHardwareProfile.compatibility(for: .catalina, on: .a16),
            .optimal
        )
    }

    func testQCOW2SparseImageHeaderAndRefcounts() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let qcowURL = tempDir.appendingPathComponent("macOS-Disk.qcow2")
        try QCOW2Creator.createSparseImage(at: qcowURL, sizeGB: 64)

        let data = try Data(contentsOf: qcowURL)
        let clusterSize = QCOW2Creator.clusterSize
        XCTAssertGreaterThanOrEqual(data.count, 4 * clusterSize)

        XCTAssertEqual(readBE32(data, at: 0), QCOW2Creator.magic)
        XCTAssertEqual(readBE32(data, at: 4), 3)
        XCTAssertEqual(readBE32(data, at: 20), 16)
        XCTAssertEqual(readBE64(data, at: 24), UInt64(64) * 1024 * 1024 * 1024)
        XCTAssertEqual(readBE64(data, at: 40), UInt64(3 * clusterSize))
        XCTAssertEqual(readBE64(data, at: 48), UInt64(1 * clusterSize))
        XCTAssertEqual(readBE32(data, at: 96), 4)
        XCTAssertEqual(readBE32(data, at: 100), 104)

        // Refcount table entry 0 -> cluster 2
        XCTAssertEqual(readBE64(data, at: 1 * clusterSize), UInt64(2 * clusterSize))

        // Metadata clusters 0..3 marked with refcount 1 in cluster 2
        for c in 0..<4 {
            let refcountOffset = 2 * clusterSize + c * 2
            let val = (UInt16(data[refcountOffset]) << 8) | UInt16(data[refcountOffset + 1])
            XCTAssertEqual(val, 1)
        }
    }

    func testChunklistVerificationAcceptsValidPayloadAndRejectsCorruption() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let chunk1 = Data(repeating: 0xAB, count: 4096)
        let chunk2 = Data(repeating: 0xCD, count: 1536)
        let dmgURL = tempDir.appendingPathComponent("BaseSystem.dmg")
        let chunklistURL = tempDir.appendingPathComponent("BaseSystem.chunklist")

        var dmgData = Data()
        dmgData.append(chunk1)
        dmgData.append(chunk2)
        try dmgData.write(to: dmgURL)

        let chunkOffset = UInt64(ChunklistHeader.headerSize)
        let chunkCount = UInt64(2)
        let signatureOffset = chunkOffset + chunkCount * UInt64(ChunklistHeader.entrySize)

        var cl = Data()
        cl.append(contentsOf: "CNKL".utf8)
        appendLE32(&cl, UInt32(ChunklistHeader.headerSize))
        cl.append(1) // fileVersion
        cl.append(1) // chunkMethod
        cl.append(2) // signatureMethod
        cl.append(0) // reserved
        appendLE64(&cl, chunkCount)
        appendLE64(&cl, chunkOffset)
        appendLE64(&cl, signatureOffset)

        for chunk in [chunk1, chunk2] {
            appendLE32(&cl, UInt32(chunk.count))
            cl.append(contentsOf: SHA256.hash(data: chunk))
        }
        cl.append(Data(count: 64)) // signature placeholder
        try cl.write(to: chunklistURL)

        let header = try ChunklistHeader.parse(from: cl)
        XCTAssertEqual(header.chunkCount, 2)
        XCTAssertEqual(header.chunkOffset, chunkOffset)
        XCTAssertEqual(header.signatureOffset, signatureOffset)

        try ChunklistVerifier.verify(dmgURL: dmgURL, chunklistURL: chunklistURL)

        var tampered = dmgData
        tampered[100] ^= 0xFF
        try tampered.write(to: dmgURL)

        XCTAssertThrowsError(try ChunklistVerifier.verify(dmgURL: dmgURL, chunklistURL: chunklistURL))
    }

    func testUDIFDMGToRawConverterDecompressesRawZeroAndZlibRuns() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        var rawSector0 = Data(count: 512)
        for i in 0..<512 { rawSector0[i] = UInt8(i & 0xFF) }
        let zeroSector1 = Data(count: 512)
        let rawSector2 = Data(repeating: 0x5A, count: 512)
        let zlibSector2 = makeStoredZlibRFC1950Stream(rawSector2)

        var dmgPayload = Data()
        let rawRunOffset = UInt64(dmgPayload.count)
        dmgPayload.append(rawSector0)
        let zlibRunOffset = UInt64(dmgPayload.count)
        dmgPayload.append(zlibSector2)

        // Build mish table (204-byte header + 3 x 40-byte runs)
        var mish = Data(count: UDIFMishTable.headerSize)
        mish.replaceSubrange(0..<4, with: Data("mish".utf8))
        writeBE32(&mish, at: 4, value: 1) // version
        writeBE64(&mish, at: 8, value: 0) // start sector
        writeBE64(&mish, at: 16, value: 3) // sector count
        writeBE64(&mish, at: 24, value: 0) // data offset
        writeBE32(&mish, at: 200, value: 3) // run count

        mish.append(makeMishRun(entryType: 0x00000001, sectorNumber: 0, sectorCount: 1, compOffset: rawRunOffset, compLength: UInt64(rawSector0.count)))
        mish.append(makeMishRun(entryType: 0x00000002, sectorNumber: 1, sectorCount: 1, compOffset: 0, compLength: 0))
        mish.append(makeMishRun(entryType: 0x80000005, sectorNumber: 2, sectorCount: 1, compOffset: zlibRunOffset, compLength: UInt64(zlibSector2.count)))

        let plistDict: [String: Any] = [
            "resource-fork": [
                "blkx": [
                    ["Data": mish]
                ]
            ]
        ]
        let xmlData = try PropertyListSerialization.data(fromPropertyList: plistDict, format: .xml, options: 0)
        let xmlOffset = UInt64(dmgPayload.count)
        let xmlLength = UInt64(xmlData.count)

        var koly = Data(count: UDIFKolyTrailer.size)
        koly.replaceSubrange(0..<4, with: Data("koly".utf8))
        writeBE32(&koly, at: 4, value: 4)
        writeBE32(&koly, at: 8, value: UInt32(UDIFKolyTrailer.size))
        writeBE64(&koly, at: 0x18, value: 0) // dataForkOffset
        writeBE64(&koly, at: 0x20, value: xmlOffset) // dataForkLength
        writeBE64(&koly, at: 0xD8, value: xmlOffset)
        writeBE64(&koly, at: 0xE0, value: xmlLength)
        writeBE64(&koly, at: 0x1EC, value: 3) // sectorCount

        var fullDMG = Data()
        fullDMG.append(dmgPayload)
        fullDMG.append(xmlData)
        fullDMG.append(koly)

        let dmgURL = tempDir.appendingPathComponent("synthetic.dmg")
        let outURL = tempDir.appendingPathComponent("synthetic.img")
        try fullDMG.write(to: dmgURL)

        XCTAssertTrue(DMGToRawConverter.isUDIFCompressedDMG(url: dmgURL))
        try DMGToRawConverter.convert(dmgURL: dmgURL, to: outURL)

        let reconstructed = try Data(contentsOf: outURL)
        var expected = Data()
        expected.append(rawSector0)
        expected.append(zeroSector1)
        expected.append(rawSector2)
        XCTAssertEqual(reconstructed, expected)
    }

    func testMacPadVMManifestAndQEMULaunchArgs() throws {
        let config = IPadHardwareProfile.recommendedConfiguration(for: .tahoe, preset: .a16, vmName: "Tahoe A16")
        let manifest = MacPadVMManifest(
            vmUUID: UUID(),
            configuration: config,
            openCoreFilename: "OpenCore.qcow2",
            installerFilename: "BaseSystem.img",
            installerIsISO: false,
            diskFilename: "macOS-Disk.qcow2",
            ovmfVarsFilename: "OVMF_VARS.fd",
            macAddress: "52:54:00:11:22:33",
            createdAt: Date()
        )

        let vmDir = URL(fileURLWithPath: "/tmp/Tahoe-A16.macpadvm")
        let biosDir = URL(fileURLWithPath: "/tmp/QEMUBios")
        let args = MacPadVMBuilder.buildLaunchArguments(
            manifest: manifest,
            vmDirectory: vmDir,
            biosDirectory: biosDir,
            vncDisplay: 1,
            qmpPort: 4444
        )

        XCTAssertTrue(args.contains("q35,accel=tcg,usb=on"))
        XCTAssertTrue(args.contains("tcg,tb-size=\(config.jitCacheSizeMB),split-wx=on,thread=single"))
        XCTAssertTrue(args.contains("vmware-svga,vgamem_mb=64"))
        XCTAssertTrue(args.contains("vnc=127.0.0.1:1,password=off"))
        XCTAssertTrue(args.contains("tcp:127.0.0.1:4444,server=on,wait=off"))
        XCTAssertTrue(args.contains("\(config.networkHardware),netdev=net0,mac=52:54:00:11:22:33"))
        XCTAssertTrue(args.contains("/tmp/QEMUBios/edk2-x86_64-code.fd") || args.contains("if=pflash,format=raw,readonly=on,file=/tmp/QEMUBios/edk2-x86_64-code.fd"))
    }

    func testRFBPacketEncoding() {
        let pixelFmt = RFBClient.setPixelFormatPacket()
        XCTAssertEqual(pixelFmt.count, 20)
        XCTAssertEqual(pixelFmt[0], 0)
        XCTAssertEqual(pixelFmt[4], 32)
        XCTAssertEqual(pixelFmt[5], 24)
        XCTAssertEqual(pixelFmt[6], 0)
        XCTAssertEqual(pixelFmt[7], 1)

        let ptr = RFBClient.pointerPacket(x: 640, y: 400, buttonMask: 1)
        XCTAssertEqual(ptr.count, 6)
        XCTAssertEqual(ptr[0], 5)
        XCTAssertEqual(ptr[1], 1)
        XCTAssertEqual((UInt16(ptr[2]) << 8) | UInt16(ptr[3]), 640)
        XCTAssertEqual((UInt16(ptr[4]) << 8) | UInt16(ptr[5]), 400)

        let extKey = RFBClient.qemuExtendedKeyPacket(down: true, keysym: 0xFF1B, qcode: 0x01)
        XCTAssertEqual(extKey.count, 12)
        XCTAssertEqual(extKey[0], 255)
        XCTAssertEqual(extKey[1], 0)
    }

    func testQMPCommandEncoding() throws {
        let data = try QMPClient.commandData(execute: "system_powerdown")
        let str = String(data: data, encoding: .utf8)
        XCTAssertEqual(str, "{\"execute\":\"system_powerdown\"}\r\n")
    }

    @MainActor
    func testStikDebugURLGeneration() {
        let coordinator = JITCoordinator()
        let urlWithTXM = coordinator.buildStikDebugURL(
            targetBundleID: "com.macpad.app",
            targetPID: 4242,
            txmOverride: .present
        )
        XCTAssertNotNil(urlWithTXM)
        XCTAssertEqual(urlWithTXM?.scheme, "stikdebug")
        XCTAssertEqual(urlWithTXM?.host, "enable-jit")
        XCTAssertTrue(urlWithTXM?.absoluteString.contains("bundle-id=com.macpad.app") == true)
        XCTAssertTrue(urlWithTXM?.absoluteString.contains("script-name=universal.js") == true)

        let urlWithoutTXM = coordinator.buildStikDebugURL(
            targetBundleID: "com.macpad.app",
            targetPID: 4242,
            txmOverride: .notPresent
        )
        XCTAssertNotNil(urlWithoutTXM)
        XCTAssertTrue(urlWithoutTXM?.absoluteString.contains("pid=4242") == true)
        if !coordinator.forceScript {
            XCTAssertFalse(urlWithoutTXM?.absoluteString.contains("script-name=universal.js") == true)
        }
    }

    // MARK: - Binary Test Helpers

    private func readBE32(_ data: Data, at offset: Int) -> UInt32 {
        (0..<4).reduce(0) { ($0 << 8) | UInt32(data[offset + $1]) }
    }

    private func readBE64(_ data: Data, at offset: Int) -> UInt64 {
        (0..<8).reduce(0) { ($0 << 8) | UInt64(data[offset + $1]) }
    }

    private func writeBE32(_ data: inout Data, at offset: Int, value: UInt32) {
        for i in 0..<4 {
            data[offset + i] = UInt8((value >> (8 * (3 - i))) & 0xFF)
        }
    }

    private func writeBE64(_ data: inout Data, at offset: Int, value: UInt64) {
        for i in 0..<8 {
            data[offset + i] = UInt8((value >> (8 * (7 - i))) & 0xFF)
        }
    }

    private func appendLE32(_ data: inout Data, _ value: UInt32) {
        for i in 0..<4 {
            data.append(UInt8((value >> (8 * i)) & 0xFF))
        }
    }

    private func appendLE64(_ data: inout Data, _ value: UInt64) {
        for i in 0..<8 {
            data.append(UInt8((value >> (8 * i)) & 0xFF))
        }
    }

    private func makeMishRun(
        entryType: UInt32,
        sectorNumber: UInt64,
        sectorCount: UInt64,
        compOffset: UInt64,
        compLength: UInt64
    ) -> Data {
        var run = Data(count: UDIFMishTable.runSize)
        writeBE32(&run, at: 0, value: entryType)
        writeBE32(&run, at: 4, value: 0)
        writeBE64(&run, at: 8, value: sectorNumber)
        writeBE64(&run, at: 16, value: sectorCount)
        writeBE64(&run, at: 24, value: compOffset)
        writeBE64(&run, at: 32, value: compLength)
        return run
    }

    private func makeStoredZlibRFC1950Stream(_ payload: Data) -> Data {
        precondition(payload.count <= 65535)
        var out = Data()
        out.append(contentsOf: [0x78, 0x01]) // CMF/FLG (no preset dict, FCHECK valid)
        out.append(0x01) // BFINAL = 1, BTYPE = 00 (stored block)
        let len = UInt16(payload.count)
        let nlen = ~len
        out.append(UInt8(len & 0xFF))
        out.append(UInt8((len >> 8) & 0xFF))
        out.append(UInt8(nlen & 0xFF))
        out.append(UInt8((nlen >> 8) & 0xFF))
        out.append(payload)

        // Adler-32 checksum (big-endian)
        let mod: UInt32 = 65521
        var s1: UInt32 = 1
        var s2: UInt32 = 0
        for byte in payload {
            s1 = (s1 + UInt32(byte)) % mod
            s2 = (s2 + s1) % mod
        }
        let adler = (s2 << 16) | s1
        out.append(UInt8((adler >> 24) & 0xFF))
        out.append(UInt8((adler >> 16) & 0xFF))
        out.append(UInt8((adler >> 8) & 0xFF))
        out.append(UInt8(adler & 0xFF))
        return out
    }
}
