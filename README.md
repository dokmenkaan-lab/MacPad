# MacPad

**MacPad** is an iPadOS SwiftUI app project for downloading, configuring, and running **macOS on iPad with JIT** via a sideloaded `.ipa`, tuned specifically for **iPad (A16)** as well as **M1–M5 iPads**.

- **Website:** https://dokmenkaan-lab.github.io/MacPad/
- **Repository:** https://github.com/dokmenkaan-lab/MacPad
- **Download `.ipa`:** https://github.com/dokmenkaan-lab/MacPad/releases/latest/download/MacPad.ipa
- **Releases & Builds:** [GitHub Releases](https://github.com/dokmenkaan-lab/MacPad/releases/latest) · [GitHub Actions](https://github.com/dokmenkaan-lab/MacPad/actions/workflows/build-ipa.yml)

## Supported macOS Versions

MacPad supports every Intel (`x86_64`) macOS release capable of running under QEMU TCG + JIT on iPadOS:

| macOS Release | Version | Bootloader | Recommended QEMU CPU | iPad (A16, 6 GB) | M1–M4 (8 GB) | M1–M5 (12–16 GB) |
| --- | --- | --- | --- | --- | --- | --- |
| **macOS Catalina** | 10.15 | KVM-OpenCore v21 | Penryn | **Recommended** (3 GB, 2 vCPUs) | **Recommended** | **Recommended** |
| **macOS Big Sur** | 11 | OSX-KVM OpenCore | Penryn | **Recommended** (3 GB, 2 vCPUs) | **Recommended** | **Recommended** |
| **macOS Monterey** | 12 | OSX-KVM OpenCore | Penryn | **Recommended** (3 GB, 2 vCPUs) | **Recommended** | **Recommended** |
| **macOS Ventura** | 13 | OSX-KVM OpenCore | Haswell-noTSX | Supported (3.5 GB, 2 vCPUs) | **Recommended** | **Recommended** |
| **macOS Sonoma** | 14 | OSX-KVM OpenCore | Haswell-noTSX | Supported (3.5 GB, 2 vCPUs) | Supported | **Recommended** |
| **macOS Sequoia** | 15 | OSX-KVM OpenCore | Skylake-Client | Heavy (3.5 GB, 2 vCPUs) | Supported | **Recommended** |
| **macOS Tahoe** | 26 | OSX-KVM OpenCore | Skylake-Client | Heavy (3.5 GB, 2 vCPUs) | Supported | **Recommended** |
| **macOS Golden Gate** | 27 | — | Apple Silicon Only | Unsupported | Unsupported | Unsupported |

### Why macOS 27 Golden Gate Cannot Run on iPadOS
macOS 27 **Golden Gate** dropped all Intel (`x86_64`) binaries and ships exclusively for Apple Silicon. Apple does not expose `Virtualization.framework` (`VZMacOSVirtualMachineConfiguration`) to iPadOS sideloaded or App Store apps, and QEMU has no emulator for Apple Silicon SoC components (`iBoot`, `SEP`, `AppleInterruptController`). MacPad surfaces Golden Gate transparently in the catalog and guides users to **macOS 26 Tahoe** (the final Intel-compatible release) or earlier.

## Features

- **One-Tap Apple OS Recovery Downloader + Converter**:
  - Downloads `BaseSystem.dmg` and `BaseSystem.chunklist` directly from `osrecovery.apple.com` with OpenCore board IDs/MLBs for Catalina through Tahoe.
  - Verifies SHA-256 chunks against Apple `CNKL` chunklists (`ChunklistVerifier`).
  - Converts compressed UDIF DMGs (`raw`, `zero`, `ADC`, `zlib`, `LZFSE`) cleanly into raw bootable disk images (`DMGToRawConverter`).
  - Also supports importing local `.iso`, `.dmg`, `.img`, or custom OpenCore images via the iPadOS Files picker.
- **iPad (A16) & M1–M5 Spec Auto-Tuner**:
  - Detects host iPad machine identifiers (`iPad15,7`/`15,8` A16 6 GB through `iPad17,1`–`iPad17,4` M5 12/16 GB) and lets users preview/apply recommended specs (`Apply Recommended Specs`), Jetsam-safe RAM ceilings, sparse `QCOW2 v3` system disks (`QCOW2Creator`), OpenCore EFI images (`OpenCoreManager`), and complete UTM v4 `.utm` bundles (`UTMBundleBuilder`).
- **Built-in JIT (`MacPadJITHelper` + StikJIT + StikDebug Handoff)**:
  - Embeds `StikJIT.xcframework` in `MacPad.app/Frameworks` and runs StikJIT preparation/enablement inside the classic `MacPadJITHelper.appex` extension (`com.apple.ar.viewer`) so bundle ID renaming during sideloading works cleanly.
  - Includes real-time telemetry (`get-task-allow`, `CS_DEBUGGED`, `P_TRACED`, `TXM Status`, `LocalDevVPN` `10.7.0.1` probe), LiveContainer detection, pairing file import (`pairingFile.plist`), `Prepare Device`, `Reset Cached DDI`, `Force JIT Script` (disabled by default), `Wait for Debugger`, and one-tap **Enable JIT for UTM** (`stikdebug://enable-jit?...`).

## Building the Unsigned `.ipa`

### Option 1: GitHub Actions (Recommended)
1. Push this repository to GitHub.
2. Go to **Actions -> Build MacPad IPA -> Run workflow**.
3. Download the `MacPad-IPA` artifact containing `MacPad.ipa` and `MacPad.ipa.sha256`.

### Option 2: Local macOS Build
Requires **macOS** with **Xcode 16+**, **XcodeGen** (`brew install xcodegen`), and `curl`/`unzip`:
```bash
cd MacPad
chmod +x scripts/fetch_stikjit.sh scripts/build_ipa.sh
./scripts/build_ipa.sh
```
The compiled unsigned `.ipa` is written to `dist/MacPad.ipa`.

## Sideloading & Running on iPad

1. Sideload `MacPad.ipa` (and **UTM** v4+ if not installed) with **SideStore**, **AltStore**, or **Sideloadly**, preserving app extensions so `MacPadJITHelper.appex` and `get-task-allow` stay intact.
2. Import your iPad's `pairingFile.plist` in the **Built-in JIT** tab and connect **LocalDevVPN**.
3. Open **macOS Catalog**, select your iPad profile (**iPad (A16)** or **M1–M5**), pick a macOS release (**Catalina–Tahoe**), and tap **Download macOS & Set Up on iPad**.
4. In **My VMs**, share the generated `.utm` bundle into UTM, tap **Enable JIT for UTM**, launch UTM, boot OpenCore -> `macOS Base System`, format the QEMU disk as APFS (GUID Partition Map) in Disk Utility, and install macOS.
