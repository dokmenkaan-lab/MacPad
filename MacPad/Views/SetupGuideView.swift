import SwiftUI

struct SetupGuideView: View {
    @EnvironmentObject private var appState: AppState

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                headerCard

                guideStepCard(
                    number: 1,
                    title: "Download or Build Standalone MacPad.ipa",
                    icon: "hammer.fill",
                    bullets: [
                        "Download the latest compiled MacPad.ipa directly from GitHub Releases, or build locally on macOS with ./scripts/build_ipa.sh.",
                        "MacPad bundles upstream QEMU 9.2.2 (MacPadQEMU.framework), UEFI OVMF firmware, and MacPadJITHelper.appex inside one self-contained app."
                    ]
                )

                guideStepCard(
                    number: 2,
                    title: "Sideload MacPad with JIT Entitlements",
                    icon: "arrow.down.app.fill",
                    bullets: [
                        "Install MacPad.ipa on your iPad using SideStore, AltStore, or Sideloadly.",
                        "Keep 'App Extensions' / 'Main Profile' enabled so MacPadJITHelper.appex is signed alongside get-task-allow.",
                        "Avoid LiveContainer if you want Built-in StikJIT, because LiveContainer disables embedded helper extensions (use StikDebug instead)."
                    ]
                )

                guideStepCard(
                    number: 3,
                    title: "Import Pairing File & Connect LocalDevVPN",
                    icon: "bolt.shield.fill",
                    bullets: [
                        "Generate your iPad's pairingFile.plist via SideStore, idevicepair, or JitterbugPair and import it in the Built-in JIT tab.",
                        "Connect LocalDevVPN (10.7.0.1 loopback) and tap 'Prepare Device' once after rebooting or updating iPadOS."
                    ]
                )

                guideStepCard(
                    number: 4,
                    title: "Download macOS & Apply Recommended iPad Specs",
                    icon: "macwindow.on.rectangle",
                    bullets: [
                        "Pick any supported release from macOS Catalina (10.15) up to macOS Tahoe (26) in the macOS Catalog.",
                        "Select your iPad profile (iPad A16 6 GB or M1–M5 8–16 GB) so MacPad configures Jetsam-safe RAM, vCPUs, CPU flags, and sparse QCOW2 storage.",
                        "Tap 'Download macOS & Set Up on iPad' (downloads BaseSystem.dmg from osrecovery.apple.com, verifies Apple CNKL SHA-256 chunks, converts UDIF DMG to raw IMG, and stages OpenCore + OVMF NVRAM)."
                    ]
                )

                guideStepCard(
                    number: 5,
                    title: "Enable Built-in JIT & Boot macOS Inside MacPad",
                    icon: "play.circle.fill",
                    bullets: [
                        "Open Built-in JIT and tap 'Enable JIT for MacPad Now' to activate CS_DEBUGGED and prepare your split-W^X QEMU translation cache.",
                        "Go to My VMs and tap 'Boot macOS'. MacPad launches QEMU in-process and renders the live macOS display right inside the app.",
                        "At the OpenCore boot menu, choose 'macOS Base System', open Disk Utility, erase the QEMU disk as APFS (GUID Partition Map), and run Reinstall macOS."
                    ]
                )

                goldenGateExplanationCard
            }
            .padding(20)
        }
        .navigationTitle("Setup Guide")
    }

    private var headerCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Running macOS on iPad (100% Standalone)")
                .font(.title2.weight(.bold))
            Text("Follow these five steps to sideload MacPad, activate built-in JIT, download official Apple Recovery images, and boot macOS directly inside MacPad with no external VM app.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            HStack(spacing: 12) {
                Button {
                    appState.selectedTab = .catalog
                } label: {
                    Label("Browse macOS Catalog", systemImage: "square.stack.3d.up.fill")
                }
                .buttonStyle(.borderedProminent)

                Button {
                    appState.selectedTab = .jit
                } label: {
                    Label("Open Built-in JIT", systemImage: "bolt.shield.fill")
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func guideStepCard(number: Int, title: String, icon: String, bullets: [String]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Text("\(number)")
                    .font(.headline.monospacedDigit())
                    .foregroundStyle(.white)
                    .frame(width: 28, height: 28)
                    .background(Color.accentColor, in: Circle())

                Label(title, systemImage: icon)
                    .font(.headline)
            }

            ForEach(bullets, id: \.self) { bullet in
                HStack(alignment: .top, spacing: 8) {
                    Text("•")
                        .foregroundStyle(.secondary)
                    Text(bullet)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var goldenGateExplanationCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Why macOS 27 Golden Gate Requires Apple Silicon Hardware", systemImage: "exclamationmark.octagon.fill")
                .font(.headline)
                .foregroundStyle(.red)
            Text(MacOSRelease.goldenGate.goldenGateTechnicalExplanation ?? "")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color.red.opacity(0.25), lineWidth: 1)
        }
    }
}
