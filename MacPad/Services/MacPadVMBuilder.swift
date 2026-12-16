import Foundation

enum MacPadVMBuildError: LocalizedError {
    case unsupportedRelease(MacOSRelease)
    case missingInstallerImage

    var errorDescription: String? {
        switch self {
        case .unsupportedRelease(let release):
            return "\(release.shortTitle) is Apple Silicon-only and cannot boot on iPadOS."
        case .missingInstallerImage:
            return "Installer disk image is missing."
        }
    }
}

struct MacPadVMManifest: Codable, Equatable {
    var schemaVersion: Int = 1
    var vmUUID: UUID
    var configuration: VMConfiguration
    var openCoreFilename: String
    var installerFilename: String
    var installerIsISO: Bool
    var diskFilename: String
    var ovmfVarsFilename: String
    var macAddress: String
    var createdAt: Date
}

struct MacPadVMBuilder {
    static func sanitizedBundleName(from vmName: String) -> String {
        let disallowed = CharacterSet(charactersIn: "/:\\?%*|\"<>")
        let parts = vmName.components(separatedBy: disallowed)
        let joined = parts.joined(separator: "-").trimmingCharacters(in: .whitespacesAndNewlines)
        return joined.isEmpty ? "macOS-VM" : joined
    }

    static func randomQEMUMacAddress() -> String {
        let bytes = (0..<3).map { _ in Int.random(in: 0...255) }
        return String(format: "52:54:00:%02X:%02X:%02X", bytes[0], bytes[1], bytes[2])
    }

    static func assembleBundle(
        configuration: VMConfiguration,
        openCoreImageURL: URL,
        installerImageURL: URL,
        installerIsISO: Bool,
        destinationDirectory: URL,
        ovmfVarsTemplateURL: URL? = nil,
        progress: ((String, Double) -> Void)? = nil
    ) throws -> (bundleURL: URL, vmUUID: UUID, installerFilename: String, totalBytes: UInt64) {
        guard configuration.release.isSupportedOnIPad else {
            throw MacPadVMBuildError.unsupportedRelease(configuration.release)
        }
        let fm = FileManager.default
        guard fm.fileExists(atPath: installerImageURL.path) else {
            throw MacPadVMBuildError.missingInstallerImage
        }

        let safeName = sanitizedBundleName(from: configuration.vmName)
        var bundleURL = destinationDirectory.appendingPathComponent("\(safeName).macpadvm", isDirectory: true)
        if fm.fileExists(atPath: bundleURL.path) {
            let suffix = String(UUID().uuidString.prefix(6))
            bundleURL = destinationDirectory.appendingPathComponent("\(safeName)-\(suffix).macpadvm", isDirectory: true)
        }

        let dataDir = bundleURL.appendingPathComponent("Data", isDirectory: true)
        try fm.createDirectory(at: dataDir, withIntermediateDirectories: true)

        progress?("Copying OpenCore bootloader...", 0.25)
        let ocExt = openCoreImageURL.pathExtension.isEmpty ? "qcow2" : openCoreImageURL.pathExtension
        let openCoreFilename = "OpenCore.\(ocExt)"
        let ocDest = dataDir.appendingPathComponent(openCoreFilename)
        try fm.copyItem(at: openCoreImageURL, to: ocDest)

        progress?("Staging macOS installer image...", 0.55)
        let instExt = installerImageURL.pathExtension.isEmpty ? (installerIsISO ? "iso" : "img") : installerImageURL.pathExtension
        let installerFilename = "macOS-Installer.\(instExt)"
        let instDest = dataDir.appendingPathComponent(installerFilename)
        try fm.copyItem(at: installerImageURL, to: instDest)

        progress?("Creating \(configuration.diskSizeGB) GB sparse QCOW2 v3 disk...", 0.80)
        let diskFilename = "macOS-Disk.qcow2"
        let diskDest = dataDir.appendingPathComponent(diskFilename)
        try QCOW2Creator.createSparseImage(at: diskDest, sizeGB: configuration.diskSizeGB)

        progress?("Preparing OVMF NVRAM variables...", 0.90)
        let ovmfVarsFilename = "OVMF_VARS.fd"
        let ovmfVarsDest = dataDir.appendingPathComponent(ovmfVarsFilename)
        let resolvedVarsTemplate = ovmfVarsTemplateURL ?? locateBundledOVMFVars()
        if let templateURL = resolvedVarsTemplate, fm.fileExists(atPath: templateURL.path) {
            try fm.copyItem(at: templateURL, to: ovmfVarsDest)
        } else {
            try Data(count: 512 * 1024).write(to: ovmfVarsDest, options: .atomic)
        }

        progress?("Writing vm.json manifest...", 0.96)
        let vmUUID = UUID()
        let manifest = MacPadVMManifest(
            vmUUID: vmUUID,
            configuration: configuration,
            openCoreFilename: openCoreFilename,
            installerFilename: installerFilename,
            installerIsISO: installerIsISO,
            diskFilename: diskFilename,
            ovmfVarsFilename: ovmfVarsFilename,
            macAddress: randomQEMUMacAddress(),
            createdAt: Date()
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let manifestData = try encoder.encode(manifest)
        try manifestData.write(to: bundleURL.appendingPathComponent("vm.json"), options: .atomic)

        let totalBytes = directorySize(at: bundleURL)
        progress?("Standalone MacPad VM created.", 1.0)
        return (bundleURL, vmUUID, installerFilename, totalBytes)
    }

    static func loadManifest(in bundleURL: URL) -> MacPadVMManifest? {
        let manifestURL = bundleURL.appendingPathComponent("vm.json")
        guard let data = try? Data(contentsOf: manifestURL) else {
            return nil
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(MacPadVMManifest.self, from: data)
    }

    static func buildLaunchArguments(
        manifest: MacPadVMManifest,
        vmDirectory: URL,
        biosDirectory: URL,
        vncDisplay: Int = 1,
        qmpPort: Int = 4444
    ) -> [String] {
        let config = manifest.configuration
        let dataDir = vmDirectory.appendingPathComponent("Data", isDirectory: true)

        let openCorePath = dataDir.appendingPathComponent(manifest.openCoreFilename).path
        let installerPath = dataDir.appendingPathComponent(manifest.installerFilename).path
        let diskPath = dataDir.appendingPathComponent(manifest.diskFilename).path
        let ovmfVarsPath = dataDir.appendingPathComponent(manifest.ovmfVarsFilename).path
        let ovmfCodePath = biosDirectory.appendingPathComponent("edk2-x86_64-code.fd").path

        let ocFormat = manifest.openCoreFilename.lowercased().hasSuffix(".qcow2") ? "qcow2" : "raw"
        let instFormat = manifest.installerFilename.lowercased().hasSuffix(".qcow2") ? "qcow2" : "raw"
        let instMedia = manifest.installerIsISO ? "cdrom" : "disk"
        let threadMode = config.forceMulticore ? "multi" : "single"

        var args: [String] = [
            "qemu-system-x86_64",
            "-L", biosDirectory.path,
            "-name", config.vmName,
            "-machine", "q35,accel=tcg,usb=on",
            "-accel", "tcg,tb-size=\(config.jitCacheSizeMB),split-wx=on,thread=\(threadMode)",
            "-m", "\(config.memoryMB)",
            "-smp", "cpus=\(config.cpuCount),cores=\(config.cpuCount),threads=1,sockets=1",
            "-cpu", config.release.qemuCPUFlags,
            "-global", "ICH9-LPC.acpi-pci-hotplug-with-bridge-support=off",
            "-global", "nec-usb-xhci.msi=off",
            "-smbios", "type=2",
            "-device", "isa-applesmc,osk=\(VMConfiguration.appleSMCKey)",
            "-drive", "if=pflash,format=raw,readonly=on,file=\(ovmfCodePath)",
            "-drive", "if=pflash,format=raw,file=\(ovmfVarsPath)",
            "-device", "ich9-ahci,id=sata",
            "-drive", "id=OpenCoreBoot,if=none,format=\(ocFormat),file=\(openCorePath)",
            "-device", "ide-hd,bus=sata.0,drive=OpenCoreBoot,bootindex=0",
            "-drive", "id=MacInstaller,if=none,format=\(instFormat),readonly=on,file=\(installerPath)",
            "-device", manifest.installerIsISO ? "ide-cd,bus=sata.1,drive=MacInstaller,bootindex=1" : "ide-hd,bus=sata.1,drive=MacInstaller,bootindex=1",
            "-drive", "id=MacSystemDisk,if=none,format=qcow2,file=\(diskPath)",
            "-device", "ide-hd,bus=sata.2,drive=MacSystemDisk,bootindex=2",
            "-vga", "none",
            "-device", "vmware-svga,vgamem_mb=64",
            "-device", "usb-ehci,id=ehci",
            "-device", "usb-tablet,bus=ehci.0,port=1",
            "-device", "usb-kbd,bus=ehci.0,port=2",
            "-netdev", "user,id=net0",
            "-device", "\(config.networkHardware),netdev=net0,mac=\(manifest.macAddress)",
            "-display", "vnc=127.0.0.1:\(vncDisplay),password=off",
            "-qmp", "tcp:127.0.0.1:\(qmpPort),server=on,wait=off",
            "-k", "en-us",
            "-no-reboot",
            "-msg", "timestamp=on"
        ]

        if config.verboseBoot {
            args.append(contentsOf: ["-serial", "stdio"])
        }
        _ = instMedia
        return args
    }

    static func locateBundledOVMFVars() -> URL? {
        if let url = Bundle.main.url(forResource: "QEMUBios", withExtension: nil) {
            let candidate = url.appendingPathComponent("edk2-i386-vars.fd")
            if FileManager.default.isReadableFile(atPath: candidate.path) {
                return candidate
            }
        }
        return nil
    }

    static func directorySize(at url: URL) -> UInt64 {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: url,
            includingPropertiesForKeys: [.fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else { return 0 }

        var sum: UInt64 = 0
        for case let fileURL as URL in enumerator {
            if let values = try? fileURL.resourceValues(forKeys: [.fileSizeKey]),
               let fileSize = values.fileSize {
                sum += UInt64(fileSize)
            }
        }
        return sum
    }
}
