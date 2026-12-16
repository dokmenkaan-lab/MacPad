# MacPad

**MacPad** is a 100% standalone iPadOS SwiftUI application that downloads, configures, and runs **macOS on iPad with JIT** via a single sideloaded `.ipa`, tuned specifically for **iPad (A16)** as well as **M1–M5 iPads** — bundling upstream **QEMU 9.2.2** (`x86_64-softmmu`), UEFI OVMF firmware, a pure-Swift RFB 3.8 display console, QMP power controls, and built-in **StikJIT** with no external VM app required.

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

## Architecture & Features

- **Embedded Upstream QEMU 9.2.2 (`MacPadQEMU.framework`)**:
  - Cross-compiled directly from official upstream QEMU 9.2.2 (`x86_64-softmmu`), `libucontext`, `pixman`, `glib`, and `libslirp` into an embeddable dynamic framework (`macpad_qemu_run`) running on a dedicated 8 MB-stack worker thread inside MacPad.
- **Native In-App Display Console & QMP Control**:
  - Pure-Swift **RFB 3.8** VNC client (`RFBClient.swift`) over `Network.framework` (`Raw BGRA32`, `CopyRect`, `DesktopSize`, `QEMUExtendedKeyEvent`) rendering directly into `VMConsoleView` with touch pointer mapping, hardware keyboard capture, and OpenCore quick-keys.
  - Pure-Swift **QMP** control client (`QMPClient.swift`) providing Pause/Resume, ACPI Power Down, System Reset, and Force Stop.
- **One-Tap Apple OS Recovery Downloader + Converter**:
  - Downloads `BaseSystem.dmg` and `BaseSystem.chunklist` directly from `osrecovery.apple.com` with OpenCore board IDs/MLBs for Catalina through Tahoe, verifies SHA-256 chunks (`ChunklistVerifier`), and stream-converts UDIF DMGs (`raw`, `zero`, `ADC`, `zlib`, `LZFSE`) cleanly into raw bootable disk images (`DMGToRawConverter`), or imports local `.iso`/`.dmg`/`.img` files.
- **iPad (A16) & M1–M5 Spec Auto-Tuner**:
  - Detects host iPad machine identifiers (`iPad15,7`/`15,8` A16 6 GB through `iPad17,1`–`iPad17,4` M5 12/16 GB), applies Jetsam-safe RAM/vCPU/disk recommendations (`Apply Recommended Specs`), creates sparse QCOW2 v3 disks (`QCOW2Creator`), stages OpenCore + OVMF NVRAM (`MacPadVMBuilder`), and manages `.macpadvm` bundles.
- **Built-in JIT (`MacPadJITHelper` + Split-W^X TXM Pool)**:
  - Embeds `StikJIT.framework` in `MacPad.app/Frameworks`, runs StikJIT preparation inside `MacPadJITHelper.appex` (`com.apple.ar.viewer`), prepares a split-W^X RW/RX `vm_remap` translation cache pool (`macpad_jit_acquire_region`) while the debugger is attached (compatible with TXM on iOS 26+), and supports StikDebug & Wait-for-Debugger fallbacks.

## Building the Unsigned `.ipa`

### Option 1: GitHub Releases / GitHub Actions (Recommended)
1. Download the prebuilt `MacPad.ipa` directly from [GitHub Releases](https://github.com/dokmenkaan-lab/MacPad/releases/latest).
2. Or run **Actions -> Build MacPad iPadOS IPA -> Run workflow** in your fork to rebuild `MacPadQEMU.framework`, `StikJIT.framework`, and `MacPad.ipa` on GitHub macOS runners.

### Option 2: Local macOS Build
Requires **macOS** with **Xcode 16+**, **XcodeGen**, **Meson**, **Ninja**, and **pkg-config** (`brew install xcodegen meson ninja pkg-config`):
```bash
cd MacPad
chmod +x scripts/fetch_stikjit.sh scripts/build_qemu_ios.sh scripts/build_ipa.sh
./scripts/build_ipa.sh
```
The compiled standalone unsigned `.ipa` is written to `dist/MacPad.ipa`.

## Sideloading & Running on iPad

1. Sideload `MacPad.ipa` with **SideStore**, **AltStore**, or **Sideloadly**, preserving app extensions so `MacPadJITHelper.appex` and `get-task-allow` stay intact.
2. Import your iPad's `pairingFile.plist` in the **Built-in JIT** tab, connect **LocalDevVPN**, tap **Prepare Device**, and tap **Enable JIT for MacPad Now**.
3. Open **macOS Catalog**, select your iPad profile (**iPad (A16)** or **M1–M5**), pick a macOS release (**Catalina–Tahoe**), and tap **Download macOS & Set Up on iPad**.
4. Open **My VMs** and tap **Boot macOS**. Inside OpenCore, choose `macOS Base System`, open **Disk Utility**, erase the QEMU disk as **APFS (GUID Partition Map)**, and install macOS.
