import SwiftUI

struct SetupGuideView: View {
    @EnvironmentObject private var appState: AppState

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                headerCard

                guideStepCard(
                    number: 1,
                    title: "Build the Unsigned Sideloadable .ipa",
                    icon: "hammer.fill",
                    bullets: [
                        "Push this repository to GitHub and trigger the included 'Build MacPad IPA' workflow (.github/workflows/build-ipa.yml) on macOS, or run ./scripts/build_ipa.sh locally on a Mac with Xcode 16+ and XcodeGen.",
                        "The build script fetches StikJIT.xcframework, compiles MacPad + MacPadJITHelper.appex, embeds StikJIT in MacPad.app/Frameworks, and outputs dist/MacPad.ipa."
                    ]
                )

                guideStepCard(
                    number: 2,
                    title: "Sideload MacPad & UTM with JIT Entitlements",
                    icon: "arrow.down.app.fill",
                    bullets: [
                        "Install MacPad.ipa (and UTM v4+ if not already installed) using SideStore, AltStore, or Sideloadly.",
                        "Ensure 'Keep App Extensions' / 'Use Main Profile' is enabled so MacPadJITHelper.appex is signed and preserved alongside get-task-allow.",
                        "Avoid running MacPad inside LiveContainer if you want Built-in StikJIT, because LiveContainer disables embedded helper extensions (use StikDebug instead)."
                    ]
                )

                guideStepCard(
                    number: 3,
                    title: "Import Pairing File & Connect LocalDevVPN",
                    icon: "bolt.shield.fill",
                    bullets: [
                        "Generate a pairing file for your iPad using SideStore, idevicepair, or JitterbugPair, then import pairingFile.plist in the Built-in JIT tab.",
                        "Connect LocalDevVPN (or StosVPN) so the 10.7.0.1 loopback interface is active.",
                        "Tap 'Prepare Device' once after rebooting or updating iPadOS to mount the Developer Disk Image (DDI)."
                    ]
                )

                guideStepCard(
                    number: 4,
                    title: "Download macOS & Auto-Tune iPad Specs",
                    icon: "macwindow.on.rectangle",
                    bullets: [
                        "Pick any supported release from macOS Catalina (10.15) up to macOS Tahoe (26) in the macOS Catalog.",
                        "Choose your iPad model (iPad A16 6 GB, or M1–M5 8–16 GB) and let MacPad apply Jetsam-safe RAM, vCPU, NIC, and OpenCore settings.",
                        "Tap 'Download macOS & Set Up on iPad' (downloads official BaseSystem.dmg from osrecovery.apple.com, verifies Apple CNKL SHA-256 chunklist, converts UDIF DMG to raw IMG, attaches OpenCore, creates a sparse QCOW2 disk, and writes config.plist)."
                    ]
                )

                guideStepCard(
                    number: 5,
                    title: "Export .utm to UTM, Enable JIT & Install macOS",
                    icon: "play.circle.fill",
                    bullets: [
                        "Open My VMs and tap 'Open in UTM / Share .utm' to import the generated VM bundle into UTM.",
                        "Tap 'Enable JIT for UTM' (or trigger StikDebug / Built-in StikJIT) before booting so QEMU x86_64 TCG runs with full JIT compilation.",
                        "Inside OpenCore, pick 'macOS Base System' (or 'Install macOS'). Open Disk Utility first, show all devices, erase the QEMU HARDDISK as APFS + GUID Partition Map, then click Reinstall macOS."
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
            Text("Running macOS on iPad (A16 & M1–M5)")
                .font(.title2.weight(.bold))
            Text("Follow these five steps to build the sideloadable .ipa, prepare on-device JIT, download official Apple Recovery images, and boot macOS on iPadOS 17.4+.")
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
