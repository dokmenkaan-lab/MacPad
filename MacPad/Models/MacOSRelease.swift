import Foundation

enum MacOSArchitectureSupport: String, Codable, CaseIterable {
    case x86_64
    case appleSiliconOnly

    var badgeText: String {
        switch self {
        case .x86_64:
            return "Intel x86_64 (QEMU TCG + JIT)"
        case .appleSiliconOnly:
            return "Apple Silicon Only (ARM64)"
        }
    }
}

enum OpenCoreFlavor: String, Codable, CaseIterable, Identifiable {
    case universal
    case legacyKVM

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .universal:
            return "OSX-KVM OpenCore (Universal Big Sur – Tahoe)"
        case .legacyKVM:
            return "KVM-OpenCore v21 (Catalina / Legacy)"
        }
    }

    var shortLabel: String {
        switch self {
        case .universal: return "OpenCore Universal"
        case .legacyKVM: return "KVM-OpenCore v21"
        }
    }

    var downloadURL: URL {
        switch self {
        case .universal:
            return URL(string: "https://raw.githubusercontent.com/kholia/OSX-KVM/master/OpenCore/OpenCore.qcow2")!
        case .legacyKVM:
            return URL(string: "https://github.com/thenickdude/KVM-Opencore/releases/download/v21/OpenCore-v21.iso.gz")!
        }
    }

    var cachedFilename: String {
        switch self {
        case .universal: return "OpenCore-universal.qcow2"
        case .legacyKVM: return "OpenCore-v21.img"
        }
    }
}

enum MacOSRelease: String, Codable, CaseIterable, Identifiable {
    case catalina
    case bigSur
    case monterey
    case ventura
    case sonoma
    case sequoia
    case tahoe
    case goldenGate

    var id: String { rawValue }

    var name: String {
        switch self {
        case .catalina: return "macOS Catalina"
        case .bigSur: return "macOS Big Sur"
        case .monterey: return "macOS Monterey"
        case .ventura: return "macOS Ventura"
        case .sonoma: return "macOS Sonoma"
        case .sequoia: return "macOS Sequoia"
        case .tahoe: return "macOS Tahoe"
        case .goldenGate: return "macOS Golden Gate"
        }
    }

    var versionNumber: String {
        switch self {
        case .catalina: return "10.15"
        case .bigSur: return "11"
        case .monterey: return "12"
        case .ventura: return "13"
        case .sonoma: return "14"
        case .sequoia: return "15"
        case .tahoe: return "26"
        case .goldenGate: return "27"
        }
    }

    var shortTitle: String {
        "\(name) \(versionNumber)"
    }

    var releaseYear: Int {
        switch self {
        case .catalina: return 2019
        case .bigSur: return 2020
        case .monterey: return 2021
        case .ventura: return 2022
        case .sonoma: return 2023
        case .sequoia: return 2024
        case .tahoe: return 2025
        case .goldenGate: return 2026
        }
    }

    var isSupportedOnIPad: Bool {
        self != .goldenGate
    }

    var architecture: MacOSArchitectureSupport {
        switch self {
        case .goldenGate:
            return .appleSiliconOnly
        default:
            return .x86_64
        }
    }

    var boardID: String {
        switch self {
        case .catalina: return "Mac-00BE6ED71E35EB86"
        case .bigSur: return "Mac-2BD1B31983FE1663"
        case .monterey: return "Mac-E43C1C25D4880AD6"
        case .ventura: return "Mac-B4831CEBD52A0C4C"
        case .sonoma: return "Mac-827FAC58A8FDFA22"
        case .sequoia: return "Mac-7BA5B2D9E42DDD94"
        case .tahoe: return "Mac-CFF7D910A743CAAF"
        case .goldenGate: return ""
        }
    }

    var mlb: String {
        "00000000000000000"
    }

    var recoveryOSType: String {
        switch self {
        case .tahoe: return "latest"
        default: return "default"
        }
    }

    var qemuCPUModel: String {
        switch self {
        case .catalina, .bigSur, .monterey:
            return "Penryn"
        case .ventura, .sonoma:
            return "Haswell-noTSX"
        case .sequoia, .tahoe:
            return "Skylake-Client"
        case .goldenGate:
            return "host"
        }
    }

    var qemuCPUFlags: String {
        switch self {
        case .catalina, .bigSur, .monterey:
            return "Penryn,vendor=GenuineIntel,+invtsc,vmware-cpuid-freq=on,+ssse3,+sse4.2,+popcnt,+aes"
        case .ventura, .sonoma:
            return "Haswell-noTSX,vendor=GenuineIntel,+invtsc,vmware-cpuid-freq=on,+avx,+avx2,+aes,+fma,+bmi1,+bmi2"
        case .sequoia, .tahoe:
            return "Skylake-Client,-hle,-rtm,vendor=GenuineIntel,+invtsc,vmware-cpuid-freq=on,+ssse3,+sse4.2,+popcnt,+avx,+avx2,+aes,+fma,+bmi1,+bmi2,+xsave,+xsaveopt,check"
        case .goldenGate:
            return ""
        }
    }

    var nicHardware: String {
        switch self {
        case .catalina:
            return "e1000-82545em"
        default:
            return "vmxnet3"
        }
    }

    var defaultOpenCoreFlavor: OpenCoreFlavor {
        switch self {
        case .catalina:
            return .legacyKVM
        default:
            return .universal
        }
    }

    var minimumRAMMB: Int {
        switch self {
        case .catalina, .bigSur, .monterey:
            return 3072
        case .ventura, .sonoma, .sequoia, .tahoe:
            return 4096
        case .goldenGate:
            return 8192
        }
    }

    var idealRAMMB: Int {
        switch self {
        case .catalina: return 4096
        case .bigSur: return 4096
        case .monterey: return 4096
        case .ventura: return 6144
        case .sonoma: return 6144
        case .sequoia: return 8192
        case .tahoe: return 8192
        case .goldenGate: return 8192
        }
    }

    var recommendedDiskGB: Int {
        switch self {
        case .catalina, .bigSur: return 48
        case .monterey, .ventura, .sonoma: return 64
        case .sequoia, .tahoe: return 80
        case .goldenGate: return 80
        }
    }

    var accentHex: String {
        switch self {
        case .catalina: return "#3A7BD5"
        case .bigSur: return "#E85D75"
        case .monterey: return "#6E56CF"
        case .ventura: return "#F59E0B"
        case .sonoma: return "#10B981"
        case .sequoia: return "#0EA5E9"
        case .tahoe: return "#38BDF8"
        case .goldenGate: return "#EF4444"
        }
    }

    var summary: String {
        switch self {
        case .catalina:
            return "Lightest modern 64-bit Intel macOS. Best responsiveness on iPad (A16) with 6 GB RAM."
        case .bigSur:
            return "Introduced the modern macOS UI; runs well on iPad (A16) and M1–M5 iPads via Penryn TCG."
        case .monterey:
            return "Balanced stability and modern app support without requiring AVX2 emulation."
        case .ventura:
            return "Requires Haswell-noTSX / AVX2 emulation. Smooth on M1–M5; heavy on 6 GB A16 iPad."
        case .sonoma:
            return "Desktop widgets & modern Safari; benefits significantly from 8 GB+ M-series RAM."
        case .sequoia:
            return "Requires Skylake-Client CPU flags and 80 GB sparse disk; best on M2–M5 iPads."
        case .tahoe:
            return "Final x86_64-compatible macOS release (macOS 26) with Liquid Glass UI. Uses Skylake-Client + OpenCore."
        case .goldenGate:
            return "Apple Silicon-only release (macOS 27). Cannot boot on iPadOS because Intel x86_64 support was removed."
        }
    }

    var goldenGateTechnicalExplanation: String? {
        guard self == .goldenGate else { return nil }
        return """
        macOS 27 Golden Gate dropped all x86_64 (Intel) kernel and userspace binaries and runs exclusively on Apple Silicon Macs (M-series / A18 Pro MacBook Neo).

        On iPadOS, Apple does not expose Virtualization.framework (VZMacOSVirtualMachineConfiguration) to sideloaded or App Store apps, and QEMU has no emulator for Apple Silicon SoC hardware (iBoot, SEP, AppleInterruptController, or proprietary device trees).

        To run the latest compatible macOS on your iPad with JIT, select macOS 26 Tahoe (final Intel-capable macOS) or macOS Catalina–Sequoia.
        """
    }

    static var supportedReleases: [MacOSRelease] {
        allCases.filter(\.isSupportedOnIPad)
    }
}
