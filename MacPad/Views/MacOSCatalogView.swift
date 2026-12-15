import SwiftUI

struct MacOSCatalogView: View {
    @EnvironmentObject private var appState: AppState
    @State private var goldenGateAlertVisible = false

    private let columns = [
        GridItem(.adaptive(minimum: 310, maximum: 460), spacing: 16)
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                headerBanner

                LazyVGrid(columns: columns, spacing: 16) {
                    ForEach(MacOSRelease.supportedReleases) { release in
                        ReleaseCard(
                            release: release,
                            preset: appState.selectedPreset,
                            onDownloadConfigure: {
                                appState.openConfigurator(for: release, importMode: false)
                            },
                            onImportISO: {
                                appState.openConfigurator(for: release, importMode: true)
                            }
                        )
                    }

                    GoldenGateUnsupportedCard(
                        onSelectTahoe: {
                            appState.openConfigurator(for: .tahoe, importMode: false)
                        },
                        onShowDetails: {
                            goldenGateAlertVisible = true
                        }
                    )
                }
            }
            .padding(20)
        }
        .navigationTitle("macOS Catalog")
        .alert("Why macOS 27 Golden Gate Cannot Run on iPadOS", isPresented: $goldenGateAlertVisible) {
            Button("Configure macOS 26 Tahoe Instead") {
                appState.openConfigurator(for: .tahoe, importMode: false)
            }
            Button("OK", role: .cancel) {}
        } message: {
            Text(MacOSRelease.goldenGate.goldenGateTechnicalExplanation ?? "")
        }
    }

    private var headerBanner: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Run macOS on iPad with JIT")
                        .font(.title2.weight(.bold))
                    Text("Download official Apple OS Recovery media, pair with OpenCore EFI, and tune specs for \(appState.selectedPreset.displayName).")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    appState.selectedTab = .jit
                } label: {
                    Label(
                        appState.jitCoordinator.isCSDebugged ? "JIT Active" : "Configure JIT",
                        systemImage: appState.jitCoordinator.isCSDebugged ? "checkmark.shield.fill" : "bolt.fill"
                    )
                    .font(.subheadline.weight(.semibold))
                }
                .buttonStyle(.borderedProminent)
                .tint(appState.jitCoordinator.isCSDebugged ? .green : .accentColor)
            }

            HStack(spacing: 12) {
                Text("Target iPad Profile:")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                Picker("Target iPad Preset", selection: $appState.selectedPreset) {
                    ForEach(IPadPreset.allCases) { preset in
                        Text(preset.displayName).tag(preset)
                    }
                }
                .pickerStyle(.menu)

                if appState.selectedPreset != appState.hardwareProfile.preset {
                    Button("Use Detected (\(appState.hardwareProfile.preset.shortName))") {
                        appState.selectedPreset = appState.hardwareProfile.preset
                    }
                    .font(.caption.weight(.medium))
                }
            }
        }
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

private struct ReleaseCard: View {
    let release: MacOSRelease
    let preset: IPadPreset
    let onDownloadConfigure: () -> Void
    let onImportISO: () -> Void

    private var tier: CompatibilityTier {
        IPadHardwareProfile.compatibility(for: release, on: preset)
    }

    private var recommended: VMConfiguration {
        IPadHardwareProfile.recommendedConfiguration(for: release, preset: preset)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(release.shortTitle)
                        .font(.headline.weight(.bold))
                    Text("\(release.releaseYear) • \(release.architecture.badgeText)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                CompatibilityBadge(tier: tier)
            }

            Text(release.summary)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                SpecPill(icon: "memorychip", text: "\(recommended.memoryMB) MB RAM")
                SpecPill(icon: "cpu", text: "\(recommended.cpuCount) vCPU")
                SpecPill(icon: "internaldrive", text: "\(recommended.diskSizeGB) GB")
                SpecPill(icon: "gearshape.2", text: release.qemuCPUModel)
            }

            Divider()

            HStack(spacing: 10) {
                Button(action: onDownloadConfigure) {
                    Label("Download macOS & Set Up", systemImage: "arrow.down.circle.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)

                Button(action: onImportISO) {
                    Label("ISO / DMG", systemImage: "doc.badge.plus")
                }
                .buttonStyle(.bordered)
            }
            .font(.subheadline.weight(.semibold))
        }
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.06), lineWidth: 1)
        )
    }
}

private struct GoldenGateUnsupportedCard: View {
    let onSelectTahoe: () -> Void
    let onShowDetails: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(MacOSRelease.goldenGate.shortTitle)
                        .font(.headline.weight(.bold))
                    Text("2026 • Apple Silicon Only (ARM64)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                CompatibilityBadge(tier: .unsupported)
            }

            Text("macOS 27 Golden Gate dropped Intel x86_64 binaries. Neither QEMU nor iPadOS supports booting Apple Silicon macOS guests.")
                .font(.subheadline)
                .foregroundStyle(.secondary)

            HStack(spacing: 10) {
                Button(action: onSelectTahoe) {
                    Label("Use macOS 26 Tahoe", systemImage: "sparkles")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)

                Button(action: onShowDetails) {
                    Label("Why?", systemImage: "info.circle")
                }
                .buttonStyle(.bordered)
            }
            .font(.subheadline.weight(.semibold))
        }
        .padding(16)
        .background(Color.red.opacity(0.06), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.red.opacity(0.28), lineWidth: 1)
        )
    }
}

struct CompatibilityBadge: View {
    let tier: CompatibilityTier

    private var color: Color {
        switch tier {
        case .optimal: return .green
        case .playable: return .blue
        case .heavy: return .orange
        case .unsupported: return .red
        }
    }

    var body: some View {
        Text(tier.label)
            .font(.caption2.weight(.bold))
            .foregroundStyle(color)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(color.opacity(0.14), in: Capsule())
    }
}

struct SpecPill: View {
    let icon: String
    let text: String

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
            Text(text)
        }
        .font(.caption2.weight(.medium))
        .padding(.horizontal, 7)
        .padding(.vertical, 4)
        .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}
