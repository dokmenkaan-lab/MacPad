import Foundation

struct VMConfiguration: Codable, Equatable, Identifiable {
    var id: UUID = UUID()
    var vmName: String
    var release: MacOSRelease
    var targetPreset: IPadPreset
    var memoryMB: Int
    var cpuCount: Int
    var forceMulticore: Bool
    var diskSizeGB: Int
    var displayHardware: String
    var resolution: String
    var enableSound: Bool
    var networkHardware: String
    var openCoreFlavor: OpenCoreFlavor
    var jitCacheSizeMB: Int
    var verboseBoot: Bool

    static let appleSMCKey = "ourhardworkbythesewordsguardedpleasedontsteal(c)AppleComputerInc"

    var resolutionDimensions: (width: Int, height: Int) {
        let parts = resolution.split(separator: "x").compactMap { Int($0) }
        if parts.count == 2 {
            return (parts[0], parts[1])
        }
        return (1280, 800)
    }

    var jetsamWarning: String? {
        let ceiling = targetPreset.safeVMRAMCeilingMB
        if memoryMB > ceiling {
            return "Exceeds recommended \(ceiling) MB Jetsam-safe limit for \(targetPreset.shortName) (\(targetPreset.totalRAMGB) GB total RAM). iPadOS may terminate QEMU if memory pressure rises."
        }
        return nil
    }

    func buildQEMUArguments(hasCustomInstallerCD: Bool = false) -> [String] {
        var args: [String] = [
            "-device",
            "isa-applesmc,osk=\(Self.appleSMCKey)",
            "-smbios",
            "type=2",
            "-global",
            "ICH9-LPC.acpi-pci-hotplug-with-bridge-support=off",
            "-global",
            "nec-usb-xhci.msi=off",
            "-cpu",
            release.qemuCPUFlags
        ]

        if release == .sequoia || release == .tahoe {
            args.append(contentsOf: [
                "-device",
                "usb-kbd,bus=ehci.0,port=2"
            ])
        }

        if verboseBoot {
            args.append(contentsOf: ["-serial", "stdio"])
        }

        if hasCustomInstallerCD {
            args.append(contentsOf: ["-boot", "order=c"])
        }

        return args
    }
}
