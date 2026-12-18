import SwiftUI
import UniformTypeIdentifiers

struct JITControlView: View {
    @EnvironmentObject private var appState: AppState
    @State private var showingPairingImporter = false
    @State private var pairingAlertMessage: String?
    @State private var confirmResetDDI = false

    private let jitPoolSizes = [128, 256, 384, 512]

    private var jit: JITCoordinator {
        appState.jitCoordinator
    }

    private var pairingFileContentTypes: [UTType] {
        var types: [UTType] = [.propertyList, .xml, .data]
        if let mobileDevicePairing = UTType(filenameExtension: "mobiledevicepairing") {
            types.append(mobileDevicePairing)
        }
        return types
    }

    var body: some View {
        List {
            if jit.isRunningInLiveContainer {
                liveContainerWarningSection
            }

            diagnosticsSection
            jitMethodSection
            builtInStikJITSection
            qemuJITCacheSection
            minimumSetupChecklistSection
            logsSection
        }
        .navigationTitle("Built-in JIT")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    jit.refreshDiagnostics(queryHelperTXM: true)
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .disabled(jit.isBusy)
            }
        }
        .fileImporter(
            isPresented: $showingPairingImporter,
            allowedContentTypes: pairingFileContentTypes,
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }
                do {
                    try jit.importPairingFile(from: url)
                } catch {
                    pairingAlertMessage = error.localizedDescription
                }
            case .failure(let error):
                pairingAlertMessage = error.localizedDescription
            }
        }
        .alert("Pairing File Import", isPresented: Binding(
            get: { pairingAlertMessage != nil },
            set: { if !$0 { pairingAlertMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(pairingAlertMessage ?? "")
        }
        .confirmationDialog(
            "Reset Cached Developer Disk Image (DDI)?",
            isPresented: $confirmResetDDI,
            titleVisibility: .visible
        ) {
            Button("Reset Cached DDI", role: .destructive) {
                Task { await jit.resetCachedDDI() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Clears the cached DDI state inside the StikJIT helper extension. Use this if device preparation stalls after an iPadOS update.")
        }
        .onAppear {
            jit.refreshDiagnostics(queryHelperTXM: true)
        }
    }

    private var liveContainerWarningSection: some View {
        Section {
            Label {
                VStack(alignment: .leading, spacing: 4) {
                    Text("LiveContainer Detected (LC_HOME_PATH Active)")
                        .font(.subheadline.weight(.semibold))
                    Text("Built-in StikJIT helper extensions are disabled inside LiveContainer. Select StikDebug or Wait for Debugger below.")
                        .font(.caption)
                }
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            }
            .foregroundStyle(.orange)
        }
    }

    private var diagnosticsSection: some View {
        Section {
            LabeledContent("JIT Readiness") {
                Text(jitReadinessTitle(jit.readinessState))
                    .fontWeight(.semibold)
                    .foregroundStyle(jitReadinessColor(jit.readinessState))
            }

            Text(jit.readinessDetail)
                .font(.caption)
                .foregroundStyle(.secondary)

            HStack(spacing: 14) {
                StatusDot(label: "get-task-allow", active: jit.hasGetTaskAllow)
                StatusDot(label: "CS_DEBUGGED", active: jit.isCSDebugged)
                StatusDot(label: "P_TRACED", active: jit.isDebuggerAttached)
            }
            .padding(.vertical, 2)

            LabeledContent("TXM Status") {
                Text(jit.txmStatus.rawValue)
                    .fontWeight(.medium)
                    .foregroundStyle(jit.txmStatus == .unknown ? Color.secondary : Color.primary)
            }

            LabeledContent("LocalDevVPN Loopback") {
                Text(jit.loopbackProbe.summaryText)
                    .font(.caption)
                    .foregroundStyle(jit.loopbackProbe.isReadyForStikJIT ? .green : .orange)
            }

            LabeledContent("Helper Extension") {
                Text(jit.helperBundleIdentifier ?? "Not Found in PlugIns")
                    .font(.caption.monospaced())
                    .foregroundStyle(jit.helperBundleIdentifier == nil ? Color.red : Color.secondary)
            }

            LabeledContent("Pairing File") {
                Text(jit.pairingFilePresent ? jit.pairingFilename : "Not Imported")
                    .font(.caption)
                    .foregroundStyle(jit.pairingFilePresent ? .green : .orange)
            }
        } header: {
            Text("Device & JIT Telemetry")
        }
    }

    private var jitMethodSection: some View {
        Section {
            ForEach(JITMethod.allCases) { method in
                let blockedByLC = jit.isRunningInLiveContainer && method == .builtInStikJIT
                Button {
                    guard !blockedByLC else { return }
                    jit.selectedMethod = method
                } label: {
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: jit.selectedMethod == method ? "largecircle.fill.circle" : "circle")
                            .foregroundStyle(blockedByLC ? .secondary : (jit.selectedMethod == method ? Color.accentColor : Color.secondary))
                            .padding(.top, 2)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(method.title)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(blockedByLC ? .secondary : .primary)
                            Text(blockedByLC ? "Unavailable inside LiveContainer." : method.subtitle)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(blockedByLC)
            }
        } header: {
            Text("JIT Activation Method")
        } footer: {
            Text("Choose one JIT activation method. Built-in StikJIT runs inside MacPadJITHelper; StikDebug and Wait for Debugger remain available as fallbacks.")
        }
    }

    private var builtInStikJITSection: some View {
        Section {
            Button {
                showingPairingImporter = true
            } label: {
                Label(
                    jit.pairingFilePresent ? "Replace Pairing File (.plist / .mobiledevicepairing)" : "Import Pairing File (.plist / .mobiledevicepairing)",
                    systemImage: "key.fill"
                )
            }

            Button {
                Task { await jit.prepareDevice() }
            } label: {
                Label("Prepare Device (Mount DDI / Check Loopback)", systemImage: "wrench.and.screwdriver.fill")
            }
            .disabled(jit.isBusy || jit.isRunningInLiveContainer || !jit.pairingFilePresent)

            Button {
                Task { await jit.enableJITForMacPad() }
            } label: {
                HStack {
                    Label("Enable JIT for MacPad Now", systemImage: "bolt.shield.fill")
                        .fontWeight(.semibold)
                    Spacer()
                    if jit.isBusy {
                        ProgressView()
                    }
                }
            }
            .disabled(jit.isBusy)

            Toggle(isOn: Binding(
                get: { jit.forceScript },
                set: { jit.forceScript = $0 }
            )) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Force JIT Script")
                    Text("Disabled by default. Forces universal TXM JIT region script even if TXM status reports Not Present.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Button("Reset Cached DDI", role: .destructive) {
                confirmResetDDI = true
            }
            .disabled(jit.isBusy || jit.isRunningInLiveContainer)
        } header: {
            Text("Built-in StikJIT Controls")
        } footer: {
            Text("Pairing files are stored privately inside MacPad Documents/StikJIT and never printed to diagnostics logs.")
        }
    }

    private var qemuJITCacheSection: some View {
        Section {
            LabeledContent("Embedded QEMU Engine") {
                Text(jit.isQEMUEngineAvailable ? "MacPadQEMU 9.2.2 Ready" : "Not Bundled")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(jit.isQEMUEngineAvailable ? .green : .orange)
            }

            Picker("Split-W^X TCG Pool", selection: Binding(
                get: { jit.jitPoolSizeMB },
                set: { jit.jitPoolSizeMB = $0 }
            )) {
                ForEach(jitPoolSizes, id: \.self) { mb in
                    Text("\(mb) MB").tag(mb)
                }
            }

            LabeledContent("Prepared TXM / Split-W^X Pool") {
                Text(jit.preparedJITPoolMB > 0 ? "\(jit.preparedJITPoolMB) MB Active" : "Not Allocated Yet")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(jit.preparedJITPoolMB > 0 ? .green : .secondary)
            }
        } header: {
            Text("In-App QEMU JIT Memory")
        } footer: {
            Text("When enabling JIT, MacPad pre-allocates a split RW/RX vm_remap code buffer in-process for QEMU x86_64 TCG. On iPad (A16), keep 256 MB selected to stay well within Jetsam limits.")
        }
    }

    private var minimumSetupChecklistSection: some View {
        Section {
            checklistRow(
                done: jit.hasGetTaskAllow,
                title: "1. Sideload MacPad with get-task-allow",
                detail: "Install via SideStore, AltStore, or Sideloadly so the get-task-allow entitlement and MacPadJITHelper.appex are preserved."
            )
            checklistRow(
                done: jit.pairingFilePresent,
                title: "2. Import Device Pairing File",
                detail: "Generate your iPad's pairingFile.plist via SideStore / idevicepair / JitterbugPair and import it above."
            )
            checklistRow(
                done: jit.loopbackProbe.isReadyForStikJIT,
                title: "3. Connect LocalDevVPN",
                detail: "Enable LocalDevVPN (10.7.0.1 tunnel) so Built-in StikJIT can reach lockdownd over local loopback."
            )
            checklistRow(
                done: jit.isCSDebugged,
                title: "4. Prepare Device & Enable JIT",
                detail: "Tap Prepare Device once per reboot/iPadOS update, then Enable JIT before booting macOS directly inside MacPad."
            )
        } header: {
            Text("Minimum StikJIT Setup Checklist")
        }
    }

    private var logsSection: some View {
        Section {
            if jit.jitLogs.isEmpty {
                Text("No JIT events recorded yet.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(jit.jitLogs.enumerated()), id: \.offset) { _, line in
                            Text(line)
                                .font(.system(.caption2, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(minHeight: 110, maxHeight: 220)
            }
        } header: {
            Text("Session Diagnostics Log")
        }
    }

    private func checklistRow(done: Bool, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: done ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(done ? .green : .secondary)
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.medium))
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func jitReadinessTitle(_ state: JITReadinessKind) -> String {
        switch state {
        case .ready: return "Ready"
        case .unreachable: return "Device Unreachable"
        case .preparationFailed: return "Preparation Failed"
        case .unknown: return "Not Checked"
        }
    }

    private func jitReadinessColor(_ state: JITReadinessKind) -> Color {
        switch state {
        case .ready: return .green
        case .unreachable, .preparationFailed: return .orange
        case .unknown: return .secondary
        }
    }
}
