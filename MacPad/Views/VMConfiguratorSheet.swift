import SwiftUI
import UniformTypeIdentifiers

struct VMConfiguratorSheet: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss

    let release: MacOSRelease
    let initialImportMode: Bool

    @State private var configuration: VMConfiguration
    @State private var useCustomInstaller: Bool
    @State private var customInstallerURL: URL?
    @State private var customOpenCoreURL: URL?
    @State private var showingInstallerImporter = false
    @State private var showingOpenCoreImporter = false
    @State private var showAdvancedQEMU = false
    @State private var didApplyInitialPreset = false
    @State private var buildTask: Task<Void, Never>?

    private let resolutionOptions = [
        "1280x800",
        "1440x900",
        "1600x1000",
        "1920x1200"
    ]

    private let nicOptions = [
        "vmxnet3",
        "e1000-82545em",
        "virtio-net-pci"
    ]

    private let jitCacheOptions = [128, 256, 512, 1024]

    init(release: MacOSRelease, initialImportMode: Bool = false) {
        self.release = release
        self.initialImportMode = initialImportMode
        _useCustomInstaller = State(initialValue: initialImportMode)
        _configuration = State(
            initialValue: IPadHardwareProfile.recommendedConfiguration(
                for: release,
                preset: .a16
            )
        )
    }

    private var compatibilityTier: CompatibilityTier {
        IPadHardwareProfile.compatibility(for: release, on: configuration.targetPreset)
    }

    private var installerContentTypes: [UTType] {
        var types: [UTType] = [.diskImage, .data]
        for ext in ["iso", "dmg", "img", "raw", "qcow2"] {
            if let utType = UTType(filenameExtension: ext) {
                types.append(utType)
            }
        }
        return types
    }

    private var openCoreContentTypes: [UTType] {
        var types: [UTType] = [.diskImage, .data]
        for ext in ["qcow2", "img", "iso", "gz"] {
            if let utType = UTType(filenameExtension: ext) {
                types.append(utType)
            }
        }
        return types
    }

    private var canStartBuild: Bool {
        guard !appState.isBuildingVM else { return false }
        if useCustomInstaller && customInstallerURL == nil {
            return false
        }
        return !configuration.vmName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        NavigationStack {
            Form {
                releaseHeaderSection
                targetHardwareSection
                installerSourceSection
                computeAndStorageSection
                displayNetworkBootSection

                if appState.isBuildingVM || appState.buildErrorMessage != nil || !appState.buildStageMessage.isEmpty {
                    buildStatusSection
                }
            }
            .navigationTitle("Configure \(release.shortTitle)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") {
                        if appState.isBuildingVM {
                            buildTask?.cancel()
                            appState.cancelActiveBuild()
                        }
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(useCustomInstaller ? "Import & Build" : "Download & Build") {
                        startBuild()
                    }
                    .fontWeight(.semibold)
                    .disabled(!canStartBuild)
                }
            }
            .onAppear {
                if !didApplyInitialPreset {
                    didApplyInitialPreset = true
                    applyRecommendedSpecs(for: appState.selectedPreset)
                }
            }
            .fileImporter(
                isPresented: $showingInstallerImporter,
                allowedContentTypes: installerContentTypes,
                allowsMultipleSelection: false
            ) { result in
                if case .success(let urls) = result, let first = urls.first {
                    customInstallerURL = first
                }
            }
            .fileImporter(
                isPresented: $showingOpenCoreImporter,
                allowedContentTypes: openCoreContentTypes,
                allowsMultipleSelection: false
            ) { result in
                if case .success(let urls) = result, let first = urls.first {
                    customOpenCoreURL = first
                }
            }
        }
    }

    private var releaseHeaderSection: some View {
        Section {
            HStack(alignment: .top, spacing: 14) {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.accentColor.opacity(0.15))
                    .frame(width: 48, height: 48)
                    .overlay {
                        Image(systemName: "macwindow.on.rectangle")
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(.tint)
                    }

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("\(release.name) (\(release.versionNumber))")
                            .font(.headline)
                        Spacer()
                        CompatibilityBadge(tier: compatibilityTier)
                    }
                    Text(release.summary)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    HStack(spacing: 8) {
                        SpecPill(icon: "cpu", text: release.qemuCPUModel)
                        SpecPill(icon: "tag", text: release.boardID)
                    }
                }
            }
            .padding(.vertical, 4)
        }
    }

    private var targetHardwareSection: some View {
        Section {
            Picker("Target iPad Profile", selection: Binding(
                get: { configuration.targetPreset },
                set: { newPreset in
                    appState.selectedPreset = newPreset
                    applyRecommendedSpecs(for: newPreset)
                }
            )) {
                ForEach(IPadPreset.allCases) { preset in
                    Text(preset.displayName).tag(preset)
                }
            }

            Button {
                applyRecommendedSpecs(for: configuration.targetPreset)
            } label: {
                Label("Apply Recommended Specs for \(configuration.targetPreset.shortName)", systemImage: "wand.and.stars")
                    .font(.subheadline.weight(.semibold))
            }

            if let warning = configuration.jetsamWarning {
                Label {
                    Text(warning)
                        .font(.caption)
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
                .foregroundStyle(.orange)
            }
        } header: {
            Text("iPad Hardware Tuning")
        } footer: {
            Text("Detected device: \(appState.hardwareProfile.marketingName) (\(appState.hardwareProfile.machineIdentifier), \(appState.hardwareProfile.totalRAMGB) GB RAM). Safe VM RAM ceiling for \(configuration.targetPreset.shortName) is \(configuration.targetPreset.safeVMRAMCeilingMB) MB.")
        }
    }

    private var installerSourceSection: some View {
        Section {
            Picker("Installer Source", selection: $useCustomInstaller) {
                Text("Apple OS Recovery").tag(false)
                Text("Custom ISO / DMG / IMG").tag(true)
            }
            .pickerStyle(.segmented)

            if !useCustomInstaller {
                VStack(alignment: .leading, spacing: 6) {
                    Label("Downloads official BaseSystem.dmg & chunklist from Apple", systemImage: "arrow.down.circle.fill")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.tint)
                    Text("Board ID: \(release.boardID) • OS Type: \(release.recoveryOSType) • Automatically verifies SHA-256 chunklist and converts UDIF DMG into a raw bootable installer image.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    if let url = customInstallerURL {
                        HStack {
                            Label(url.lastPathComponent, systemImage: "opticaldisc.fill")
                                .font(.subheadline.weight(.medium))
                                .lineLimit(1)
                            Spacer()
                            Button("Change") {
                                showingInstallerImporter = true
                            }
                            .font(.caption.weight(.semibold))
                        }
                    } else {
                        Button {
                            showingInstallerImporter = true
                        } label: {
                            Label("Choose .iso, .dmg, or .img Installer...", systemImage: "doc.badge.plus")
                        }
                    }
                    Text("Compressed UDIF .dmg files are automatically verified and converted into raw disk images on iPad.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
            }
        } header: {
            Text("macOS Installer Media")
        }
    }

    private var computeAndStorageSection: some View {
        Section {
            TextField("VM Name", text: $configuration.vmName)
                .textInputAutocapitalization(.words)

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("VM Memory (RAM)")
                    Spacer()
                    Text("\(configuration.memoryMB) MB (\(String(format: "%.1f", Double(configuration.memoryMB) / 1024.0)) GB)")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                Slider(
                    value: Binding(
                        get: { Double(configuration.memoryMB) },
                        set: { configuration.memoryMB = Int($0) }
                    ),
                    in: 2048...10240,
                    step: 512
                )
            }

            Stepper(value: $configuration.cpuCount, in: 1...8) {
                HStack {
                    Text("Virtual CPU Cores")
                    Spacer()
                    Text("\(configuration.cpuCount) vCPUs")
                        .foregroundStyle(.secondary)
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Virtual Disk Size (Sparse QCOW2)")
                    Spacer()
                    Text("\(configuration.diskSizeGB) GB")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                Slider(
                    value: Binding(
                        get: { Double(configuration.diskSizeGB) },
                        set: { configuration.diskSizeGB = Int($0) }
                    ),
                    in: 32...160,
                    step: 8
                )
            }
        } header: {
            Text("Specs & Storage")
        } footer: {
            Text("The macOS system disk is created as a thin-provisioned QCOW2 v3 sparse image so it uses only minimal flash space until macOS files are written.")
        }
    }

    private var displayNetworkBootSection: some View {
        Section {
            Picker("Display Resolution", selection: $configuration.resolution) {
                ForEach(resolutionOptions, id: \.self) { res in
                    Text(res).tag(res)
                }
            }

            Picker("Network Adapter", selection: $configuration.networkHardware) {
                ForEach(nicOptions, id: \.self) { nic in
                    Text(nic).tag(nic)
                }
            }

            Picker("OpenCore Bootloader", selection: $configuration.openCoreFlavor) {
                ForEach(OpenCoreFlavor.allCases) { flavor in
                    Text(flavor.shortLabel).tag(flavor)
                }
            }

            HStack {
                if let customOC = customOpenCoreURL {
                    Label(customOC.lastPathComponent, systemImage: "cpu.fill")
                        .font(.caption)
                        .lineLimit(1)
                    Spacer()
                    Button("Clear") {
                        customOpenCoreURL = nil
                    }
                    .font(.caption)
                } else {
                    Button {
                        showingOpenCoreImporter = true
                    } label: {
                        Label("Import Custom OpenCore EFI (Optional)", systemImage: "folder.badge.plus")
                            .font(.subheadline)
                    }
                }
            }

            Picker("JIT Cache Size", selection: $configuration.jitCacheSizeMB) {
                ForEach(jitCacheOptions, id: \.self) { mb in
                    Text("\(mb) MB").tag(mb)
                }
            }

            Toggle("Emulate Audio (AC97 / HDA)", isOn: $configuration.enableSound)
            Toggle("Force TCG Multicore", isOn: $configuration.forceMulticore)
            Toggle("Verbose Boot (-serial stdio / -v)", isOn: $configuration.verboseBoot)

            DisclosureGroup("Preview Generated QEMU Arguments", isExpanded: $showAdvancedQEMU) {
                Text(configuration.buildQEMUArguments(hasCustomInstallerCD: customInstallerURL?.pathExtension.lowercased() == "iso").joined(separator: " "))
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
        } header: {
            Text("OpenCore, Display & QEMU")
        }
    }

    private var buildStatusSection: some View {
        Section {
            if appState.isBuildingVM {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text(appState.buildStageMessage)
                            .font(.subheadline.weight(.medium))
                        Spacer()
                        Text("\(Int((appState.buildProgress * 100).rounded()))%")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    ProgressView(value: min(max(appState.buildProgress, 0.0), 1.0))
                    Button("Cancel Download & Build", role: .destructive) {
                        buildTask?.cancel()
                        appState.cancelActiveBuild()
                    }
                    .font(.subheadline)
                }
                .padding(.vertical, 4)
            } else if let error = appState.buildErrorMessage {
                Label {
                    Text(error)
                        .font(.caption)
                } icon: {
                    Image(systemName: "xmark.octagon.fill")
                        .foregroundStyle(.red)
                }
                .foregroundStyle(.red)
            } else if !appState.buildStageMessage.isEmpty {
                Label(appState.buildStageMessage, systemImage: "checkmark.circle.fill")
                    .font(.subheadline)
                    .foregroundStyle(.green)
            }

            Button {
                startBuild()
            } label: {
                HStack {
                    Spacer()
                    Label(
                        useCustomInstaller ? "Import Image & Set Up on iPad" : "Download macOS & Set Up on iPad",
                        systemImage: useCustomInstaller ? "square.and.arrow.down.on.square" : "arrow.down.circle.fill"
                    )
                    .font(.headline)
                    Spacer()
                }
                .padding(.vertical, 4)
            }
            .disabled(!canStartBuild)
        } header: {
            Text("Build VM Bundle")
        }
    }

    private func applyRecommendedSpecs(for preset: IPadPreset) {
        let currentName = configuration.vmName
        let previousAutoName = IPadHardwareProfile.recommendedConfiguration(
            for: release,
            preset: configuration.targetPreset
        ).vmName
        var recommended = IPadHardwareProfile.recommendedConfiguration(
            for: release,
            preset: preset,
            vmName: nil
        )
        let trimmed = currentName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty && trimmed != previousAutoName {
            recommended.vmName = currentName
        }
        configuration = recommended
    }

    private func startBuild() {
        let chosenInstaller = useCustomInstaller ? customInstallerURL : nil
        let chosenOC = customOpenCoreURL
        let snapshotConfig = configuration

        buildTask?.cancel()
        buildTask = Task {
            let success = await appState.buildVM(
                configuration: snapshotConfig,
                customInstallerURL: chosenInstaller,
                customOpenCoreURL: chosenOC
            )
            if success {
                dismiss()
            }
        }
    }
}
