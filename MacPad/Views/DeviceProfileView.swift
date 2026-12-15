import SwiftUI

struct DeviceProfileView: View {
    @EnvironmentObject private var appState: AppState

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                detectedDeviceCard
                releaseMatrixSection
                presetComparisonSection
            }
            .padding(20)
        }
        .navigationTitle("iPad & Specs")
    }

    private var detectedDeviceCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Detected Host Hardware")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(appState.hardwareProfile.marketingName)
                        .font(.title2.weight(.bold))
                    Text("Machine ID: \(appState.hardwareProfile.machineIdentifier) • Chip: \(appState.hardwareProfile.chip.rawValue)")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if appState.hardwareProfile.isSimulated {
                    SpecPill(icon: "display", text: "Simulator / Fallback")
                } else {
                    SpecPill(icon: "checkmark.seal.fill", text: "Hardware Detected")
                }
            }

            HStack(spacing: 10) {
                SpecPill(icon: "memorychip", text: "\(appState.hardwareProfile.totalRAMGB) GB Physical RAM")
                if let avail = appState.hardwareProfile.availableMemoryMB {
                    SpecPill(icon: "gauge.with.dots.needle.67percent", text: "\(avail) MB Available Now")
                }
                SpecPill(icon: "shield.lefthalf.filled", text: "Safe VM Ceiling: \(appState.selectedPreset.safeVMRAMCeilingMB) MB")
                SpecPill(icon: "cpu", text: "\(appState.selectedPreset.totalCPUCores) Host Cores")
            }

            Divider()

            HStack {
                Text("Preview Recommended Specs For:")
                    .font(.subheadline.weight(.medium))
                Picker("Target iPad Preset", selection: $appState.selectedPreset) {
                    ForEach(IPadPreset.allCases) { preset in
                        Text(preset.displayName).tag(preset)
                    }
                }
                .pickerStyle(.menu)
                Spacer()
                if appState.selectedPreset != appState.hardwareProfile.preset {
                    Button("Reset to Host (\(appState.hardwareProfile.preset.shortName))") {
                        appState.selectedPreset = appState.hardwareProfile.preset
                    }
                    .font(.caption.weight(.semibold))
                }
            }
        }
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var releaseMatrixSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Recommended Specs for \(appState.selectedPreset.displayName)")
                .font(.headline)

            VStack(spacing: 10) {
                ForEach(MacOSRelease.allCases) { release in
                    let tier = IPadHardwareProfile.compatibility(for: release, on: appState.selectedPreset)
                    let rec = IPadHardwareProfile.recommendedConfiguration(for: release, preset: appState.selectedPreset)

                    HStack(spacing: 14) {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 8) {
                                Text("\(release.shortTitle) (\(release.versionNumber))")
                                    .font(.subheadline.weight(.semibold))
                                CompatibilityBadge(tier: tier)
                            }
                            if release.isSupportedOnIPad {
                                Text("\(rec.memoryMB) MB RAM • \(rec.cpuCount) vCPUs • \(rec.diskSizeGB) GB Sparse Disk • \(rec.resolution) • \(release.qemuCPUModel)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            } else {
                                Text("Apple Silicon only (ARM64). Intel x86_64 binaries removed — cannot emulate on iPadOS QEMU.")
                                    .font(.caption)
                                    .foregroundStyle(.red)
                            }
                        }
                        Spacer()
                        if release.isSupportedOnIPad {
                            Button("Configure") {
                                appState.openConfigurator(for: release)
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        }
                    }
                    .padding(12)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
            }
        }
    }

    private var presetComparisonSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("All Supported iPad Hardware Presets (A16 & M1–M5)")
                .font(.headline)

            ForEach(IPadPreset.allCases) { preset in
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            Text(preset.displayName)
                                .font(.subheadline.weight(.semibold))
                            if preset == appState.selectedPreset {
                                Text("Selected")
                                    .font(.caption2.weight(.bold))
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background(Color.accentColor.opacity(0.18), in: Capsule())
                                    .foregroundStyle(.tint)
                            }
                        }
                        Text("Safe VM RAM Ceiling: \(preset.safeVMRAMCeilingMB) MB • Default \(preset.recommendedVCPUs) vCPUs • Default Display \(preset.defaultDisplayResolution)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(preset == appState.selectedPreset ? "Active" : "Select") {
                        appState.selectedPreset = preset
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(preset == appState.selectedPreset)
                }
                .padding(12)
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
    }
}
