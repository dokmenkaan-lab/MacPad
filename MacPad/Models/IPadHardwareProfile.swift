import Foundation
#if os(iOS)
import Darwin
#endif

enum IPadChipFamily: String, Codable, CaseIterable {
    case a16 = "A16"
    case m1 = "M1"
    case m2 = "M2"
    case m3 = "M3"
    case m4 = "M4"
    case m5 = "M5"
    case other = "Apple Silicon / Other"
}

enum CompatibilityTier: String, Codable {
    case optimal
    case playable
    case heavy
    case unsupported

    var label: String {
        switch self {
        case .optimal: return "Recommended"
        case .playable: return "Supported"
        case .heavy: return "Heavy (Slow / Tight RAM)"
        case .unsupported: return "Unsupported"
        }
    }
}

enum IPadPreset: String, Codable, CaseIterable, Identifiable {
    case a16
    case m1_8gb
    case m1_16gb
    case m2_8gb
    case m2_16gb
    case m3_8gb
    case m4_8gb
    case m4_16gb
    case m5_12gb
    case m5_16gb

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .a16: return "iPad (A16, 11th Gen) — 6 GB RAM"
        case .m1_8gb: return "iPad Air / Pro (M1) — 8 GB RAM"
        case .m1_16gb: return "iPad Pro (M1, 1–2 TB) — 16 GB RAM"
        case .m2_8gb: return "iPad Air / Pro (M2) — 8 GB RAM"
        case .m2_16gb: return "iPad Pro (M2, 1–2 TB) — 16 GB RAM"
        case .m3_8gb: return "iPad Air (M3) — 8 GB RAM"
        case .m4_8gb: return "iPad Air / Pro (M4) — 8 GB RAM"
        case .m4_16gb: return "iPad Pro (M4, 1–2 TB) — 16 GB RAM"
        case .m5_12gb: return "iPad Pro (M5, 256/512 GB) — 12 GB RAM"
        case .m5_16gb: return "iPad Pro (M5, 1–2 TB) — 16 GB RAM"
        }
    }

    var shortName: String {
        switch self {
        case .a16: return "iPad (A16)"
        case .m1_8gb: return "iPad M1 (8 GB)"
        case .m1_16gb: return "iPad M1 (16 GB)"
        case .m2_8gb: return "iPad M2 (8 GB)"
        case .m2_16gb: return "iPad M2 (16 GB)"
        case .m3_8gb: return "iPad M3 (8 GB)"
        case .m4_8gb: return "iPad M4 (8 GB)"
        case .m4_16gb: return "iPad M4 (16 GB)"
        case .m5_12gb: return "iPad M5 (12 GB)"
        case .m5_16gb: return "iPad M5 (16 GB)"
        }
    }

    var chip: IPadChipFamily {
        switch self {
        case .a16: return .a16
        case .m1_8gb, .m1_16gb: return .m1
        case .m2_8gb, .m2_16gb: return .m2
        case .m3_8gb: return .m3
        case .m4_8gb, .m4_16gb: return .m4
        case .m5_12gb, .m5_16gb: return .m5
        }
    }

    var totalRAMGB: Int {
        switch self {
        case .a16: return 6
        case .m1_8gb, .m2_8gb, .m3_8gb, .m4_8gb: return 8
        case .m5_12gb: return 12
        case .m1_16gb, .m2_16gb, .m4_16gb, .m5_16gb: return 16
        }
    }

    var totalCPUCores: Int {
        switch self {
        case .a16: return 5
        case .m1_8gb, .m1_16gb, .m2_8gb, .m2_16gb, .m3_8gb: return 8
        case .m4_8gb, .m4_16gb, .m5_12gb, .m5_16gb: return 9
        }
    }

    var safeVMRAMCeilingMB: Int {
        switch totalRAMGB {
        case ...6:
            return 3584
        case 7...8:
            return 4608
        case 9...12:
            return 7168
        default:
            return 8192
        }
    }

    var recommendedVCPUs: Int {
        switch self {
        case .a16:
            return 2
        case .m1_8gb, .m1_16gb, .m2_8gb, .m2_16gb, .m3_8gb:
            return 4
        case .m4_8gb, .m4_16gb, .m5_12gb, .m5_16gb:
            return 4
        }
    }

    var defaultDisplayResolution: String {
        switch self {
        case .a16:
            return "1280x800"
        case .m1_8gb, .m2_8gb, .m3_8gb, .m4_8gb:
            return "1440x900"
        case .m1_16gb, .m2_16gb, .m4_16gb, .m5_12gb, .m5_16gb:
            return "1600x1000"
        }
    }
}

struct IPadHardwareProfile: Codable, Equatable {
    let machineIdentifier: String
    let marketingName: String
    let chip: IPadChipFamily
    let totalRAMGB: Int
    let physicalBytes: UInt64
    let availableMemoryMB: Int?
    let preset: IPadPreset
    let isSimulated: Bool

    static func detectCurrent() -> IPadHardwareProfile {
        let machine = readMachineIdentifier()
        let bytes = ProcessInfo.processInfo.physicalMemory
        let detectedRAMGB = max(4, Int((Double(bytes) / 1_073_741_824.0).rounded()))
        let availMB = readAvailableMemoryMB()

        return profile(
            forMachineIdentifier: machine,
            physicalBytes: bytes,
            detectedRAMGB: detectedRAMGB,
            availableMemoryMB: availMB
        )
    }

    static func profile(
        forMachineIdentifier machine: String,
        physicalBytes: UInt64 = 6 * 1_073_741_824,
        detectedRAMGB: Int = 6,
        availableMemoryMB: Int? = nil
    ) -> IPadHardwareProfile {
        let isSim = machine.contains("arm64") || machine.contains("x86_64") || machine == "Unknown"

        switch machine {
        case "iPad15,7", "iPad15,8":
            return IPadHardwareProfile(
                machineIdentifier: machine,
                marketingName: "iPad (A16)",
                chip: .a16,
                totalRAMGB: 6,
                physicalBytes: physicalBytes,
                availableMemoryMB: availableMemoryMB,
                preset: .a16,
                isSimulated: false
            )
        case "iPad13,4", "iPad13,5", "iPad13,6", "iPad13,7",
             "iPad13,8", "iPad13,9", "iPad13,10", "iPad13,11":
            let is16 = detectedRAMGB >= 14
            return IPadHardwareProfile(
                machineIdentifier: machine,
                marketingName: "iPad Pro (M1)",
                chip: .m1,
                totalRAMGB: is16 ? 16 : 8,
                physicalBytes: physicalBytes,
                availableMemoryMB: availableMemoryMB,
                preset: is16 ? .m1_16gb : .m1_8gb,
                isSimulated: false
            )
        case "iPad13,16", "iPad13,17":
            return IPadHardwareProfile(
                machineIdentifier: machine,
                marketingName: "iPad Air (M1)",
                chip: .m1,
                totalRAMGB: 8,
                physicalBytes: physicalBytes,
                availableMemoryMB: availableMemoryMB,
                preset: .m1_8gb,
                isSimulated: false
            )
        case "iPad14,3", "iPad14,4", "iPad14,5", "iPad14,6":
            let is16 = detectedRAMGB >= 14
            return IPadHardwareProfile(
                machineIdentifier: machine,
                marketingName: "iPad Pro (M2)",
                chip: .m2,
                totalRAMGB: is16 ? 16 : 8,
                physicalBytes: physicalBytes,
                availableMemoryMB: availableMemoryMB,
                preset: is16 ? .m2_16gb : .m2_8gb,
                isSimulated: false
            )
        case "iPad14,8", "iPad14,9", "iPad14,10", "iPad14,11":
            return IPadHardwareProfile(
                machineIdentifier: machine,
                marketingName: "iPad Air (M2)",
                chip: .m2,
                totalRAMGB: 8,
                physicalBytes: physicalBytes,
                availableMemoryMB: availableMemoryMB,
                preset: .m2_8gb,
                isSimulated: false
            )
        case "iPad15,3", "iPad15,4", "iPad15,5", "iPad15,6":
            return IPadHardwareProfile(
                machineIdentifier: machine,
                marketingName: "iPad Air (M3)",
                chip: .m3,
                totalRAMGB: 8,
                physicalBytes: physicalBytes,
                availableMemoryMB: availableMemoryMB,
                preset: .m3_8gb,
                isSimulated: false
            )
        case "iPad16,3", "iPad16,4", "iPad16,5", "iPad16,6":
            let is16 = detectedRAMGB >= 14
            return IPadHardwareProfile(
                machineIdentifier: machine,
                marketingName: "iPad Pro (M4)",
                chip: .m4,
                totalRAMGB: is16 ? 16 : 8,
                physicalBytes: physicalBytes,
                availableMemoryMB: availableMemoryMB,
                preset: is16 ? .m4_16gb : .m4_8gb,
                isSimulated: false
            )
        case "iPad16,8", "iPad16,9", "iPad16,10", "iPad16,11":
            return IPadHardwareProfile(
                machineIdentifier: machine,
                marketingName: "iPad Air (M4)",
                chip: .m4,
                totalRAMGB: 8,
                physicalBytes: physicalBytes,
                availableMemoryMB: availableMemoryMB,
                preset: .m4_8gb,
                isSimulated: false
            )
        case "iPad17,1", "iPad17,2", "iPad17,3", "iPad17,4":
            let is16 = detectedRAMGB >= 14
            return IPadHardwareProfile(
                machineIdentifier: machine,
                marketingName: "iPad Pro (M5)",
                chip: .m5,
                totalRAMGB: is16 ? 16 : 12,
                physicalBytes: physicalBytes,
                availableMemoryMB: availableMemoryMB,
                preset: is16 ? .m5_16gb : .m5_12gb,
                isSimulated: false
            )
        default:
            let fallbackPreset: IPadPreset
            if detectedRAMGB <= 6 {
                fallbackPreset = .a16
            } else if detectedRAMGB <= 9 {
                fallbackPreset = .m1_8gb
            } else if detectedRAMGB <= 13 {
                fallbackPreset = .m5_12gb
            } else {
                fallbackPreset = .m4_16gb
            }
            return IPadHardwareProfile(
                machineIdentifier: machine,
                marketingName: isSim ? "iPad Simulator (A16 Baseline)" : "iPad (\(machine))",
                chip: isSim ? .a16 : .other,
                totalRAMGB: detectedRAMGB,
                physicalBytes: physicalBytes,
                availableMemoryMB: availableMemoryMB,
                preset: fallbackPreset,
                isSimulated: isSim
            )
        }
    }

    static func compatibility(for release: MacOSRelease, on preset: IPadPreset) -> CompatibilityTier {
        guard release.isSupportedOnIPad else { return .unsupported }

        switch preset {
        case .a16:
            switch release {
            case .catalina, .bigSur, .monterey:
                return .optimal
            case .ventura, .sonoma:
                return .playable
            case .sequoia, .tahoe:
                return .heavy
            case .goldenGate:
                return .unsupported
            }
        case .m1_8gb, .m2_8gb, .m3_8gb, .m4_8gb:
            switch release {
            case .catalina, .bigSur, .monterey, .ventura:
                return .optimal
            case .sonoma, .sequoia, .tahoe:
                return .playable
            case .goldenGate:
                return .unsupported
            }
        case .m1_16gb, .m2_16gb, .m4_16gb, .m5_12gb, .m5_16gb:
            return .optimal
        }
    }

    static func recommendedConfiguration(
        for release: MacOSRelease,
        preset: IPadPreset,
        vmName: String? = nil
    ) -> VMConfiguration {
        let ceilingMB = preset.safeVMRAMCeilingMB
        let ramMB: Int
        switch preset {
        case .a16:
            ramMB = (release == .catalina || release == .bigSur || release == .monterey) ? 3072 : 3584
        case .m1_8gb, .m2_8gb, .m3_8gb, .m4_8gb:
            ramMB = min(ceilingMB, max(4096, release.idealRAMMB == 8192 ? 4608 : 4096))
        case .m5_12gb:
            ramMB = min(ceilingMB, release.idealRAMMB >= 6144 ? 6144 : 4096)
        case .m1_16gb, .m2_16gb, .m4_16gb, .m5_16gb:
            ramMB = min(ceilingMB, release.idealRAMMB)
        }

        let vcpuCount: Int
        if preset == .a16 {
            vcpuCount = 2
        } else if release == .sequoia || release == .tahoe {
            vcpuCount = (preset.totalRAMGB >= 12) ? 6 : 4
        } else {
            vcpuCount = preset.recommendedVCPUs
        }

        let diskGB: Int
        if preset == .a16 && release.recommendedDiskGB > 64 {
            diskGB = 64
        } else {
            diskGB = release.recommendedDiskGB
        }

        return VMConfiguration(
            vmName: vmName ?? "\(release.shortTitle) (\(preset.shortName))",
            release: release,
            targetPreset: preset,
            memoryMB: ramMB,
            cpuCount: vcpuCount,
            forceMulticore: false,
            diskSizeGB: diskGB,
            displayHardware: "vmware-svga",
            resolution: preset.defaultDisplayResolution,
            enableSound: preset != .a16,
            networkHardware: release.nicHardware,
            openCoreFlavor: release.defaultOpenCoreFlavor,
            jitCacheSizeMB: preset == .a16 ? 256 : 512,
            verboseBoot: false
        )
    }

    private static func readMachineIdentifier() -> String {
        #if os(iOS)
        #if targetEnvironment(simulator)
        return ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] ?? "iPad15,7"
        #else
        var systemInfo = utsname()
        uname(&systemInfo)
        let mirror = Mirror(reflecting: systemInfo.machine)
        let identifier = mirror.children.reduce(into: "") { result, element in
            guard let value = element.value as? Int8, value != 0 else { return }
            result.append(Character(UnicodeScalar(UInt8(value))))
        }
        return identifier.isEmpty ? "Unknown" : identifier
        #endif
        #else
        return "iPad15,7"
        #endif
    }

    private static func readAvailableMemoryMB() -> Int? {
        #if os(iOS)
        let bytes = os_proc_available_memory()
        if bytes > 0 {
            return Int(bytes / 1_048_576)
        }
        #endif
        return nil
    }
}
