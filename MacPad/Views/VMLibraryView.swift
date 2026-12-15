import SwiftUI
import UIKit

struct VMLibraryView: View {
    @EnvironmentObject private var appState: AppState
    @State private var sharingBundleURL: URL?
    @State private var inspectingVM: ManagedVM?
    @State private var pendingDeleteVM: ManagedVM?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                runtimeBanner

                if appState.vmStore.vms.isEmpty {
                    emptyStateView
                } else {
                    LazyVStack(spacing: 14) {
                        ForEach(appState.vmStore.vms) { vm in
                            VMCardView(
                                vm: vm,
                                bundleExists: FileManager.default.fileExists(atPath: appState.vmStore.bundleURL(for: vm).path),
                                onShareToUTM: {
                                    sharingBundleURL = appState.vmStore.bundleURL(for: vm)
                                },
                                onEnableJITForUTM: {
                                    Task { await appState.jitCoordinator.enableJITForUTM() }
                                },
                                onLaunchUTM: {
                                    Task { await appState.launchUTMApp() }
                                },
                                onInspectConfig: {
                                    inspectingVM = vm
                                },
                                onRequestDelete: {
                                    pendingDeleteVM = vm
                                }
                            )
                        }
                    }
                }
            }
            .padding(20)
        }
        .navigationTitle("My VMs")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    appState.selectedTab = .catalog
                } label: {
                    Label("New macOS VM", systemImage: "plus")
                }
            }
        }
        .sheet(isPresented: Binding(
            get: { sharingBundleURL != nil },
            set: { if !$0 { sharingBundleURL = nil } }
        )) {
            if let url = sharingBundleURL {
                ActivityShareSheet(items: [url])
            }
        }
        .sheet(item: $inspectingVM) { vm in
            ConfigPlistInspectorSheet(
                vmName: vm.configuration.vmName,
                plistContent: appState.vmStore.configPlistContents(for: vm)
            )
        }
        .alert("Delete VM Bundle?", isPresented: Binding(
            get: { pendingDeleteVM != nil },
            set: { if !$0 { pendingDeleteVM = nil } }
        )) {
            Button("Delete", role: .destructive) {
                if let vm = pendingDeleteVM {
                    appState.vmStore.delete(vm)
                }
                pendingDeleteVM = nil
            }
            Button("Cancel", role: .cancel) {
                pendingDeleteVM = nil
            }
        } message: {
            Text("Deletes \(pendingDeleteVM?.configuration.vmName ?? "this VM") and its virtual disk image from MacPad storage.")
        }
        .onAppear {
            appState.vmStore.load()
            appState.jitCoordinator.refreshDiagnostics()
        }
    }

    private var runtimeBanner: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("UTM & JIT Handoff")
                    .font(.headline)
                Text("Share generated .utm bundles directly into UTM, enable JIT via StikDebug / Built-in StikJIT, and launch QEMU x86_64.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 6) {
                StatusDot(label: appState.jitCoordinator.isUTMInstalled ? "UTM Installed" : "UTM Not Detected", active: appState.jitCoordinator.isUTMInstalled)
                StatusDot(label: appState.jitCoordinator.isCSDebugged ? "MacPad JIT Active" : "MacPad JIT Standby", active: appState.jitCoordinator.isCSDebugged)
            }
        }
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var emptyStateView: some View {
        ContentUnavailableView {
            Label("No macOS VMs Built Yet", systemImage: "internaldrive")
        } description: {
            Text("Choose a release from Catalina (10.15) through Tahoe (26) in the macOS Catalog to download official Apple Recovery media or import an ISO/DMG with recommended iPad specs.")
        } actions: {
            Button("Open macOS Catalog") {
                appState.selectedTab = .catalog
            }
            .buttonStyle(.borderedProminent)
        }
        .padding(.vertical, 40)
    }
}

private struct VMCardView: View {
    let vm: ManagedVM
    let bundleExists: Bool
    let onShareToUTM: () -> Void
    let onEnableJITForUTM: () -> Void
    let onLaunchUTM: () -> Void
    let onInspectConfig: () -> Void
    let onRequestDelete: () -> Void

    private var compatibilityTier: CompatibilityTier {
        IPadHardwareProfile.compatibility(for: vm.configuration.release, on: vm.configuration.targetPreset)
    }

    private var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: Int64(vm.totalBundleSizeBytes), countStyle: .file)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(vm.configuration.vmName)
                        .font(.title3.weight(.semibold))
                    Text("\(vm.configuration.release.name) (\(vm.configuration.release.versionNumber)) • Built \(vm.formattedCreatedDate)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                CompatibilityBadge(tier: compatibilityTier)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    SpecPill(icon: "ipad", text: vm.configuration.targetPreset.shortName)
                    SpecPill(icon: "memorychip", text: "\(vm.configuration.memoryMB) MB RAM")
                    SpecPill(icon: "cpu", text: "\(vm.configuration.cpuCount) vCPUs")
                    SpecPill(icon: "internaldrive", text: "\(vm.configuration.diskSizeGB) GB Sparse (\(formattedSize))")
                    SpecPill(icon: "display", text: vm.configuration.resolution)
                    SpecPill(icon: "shippingbox", text: vm.configuration.openCoreFlavor.shortLabel)
                }
            }

            HStack(spacing: 8) {
                Image(systemName: "opticaldisc")
                    .foregroundStyle(.secondary)
                Text("Source: \(vm.installerSource.label) (\(vm.installerFilename))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let productID = vm.recoveryProductID {
                    Text("• Board/Product \(productID)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if !bundleExists {
                Label("Bundle directory missing on disk.", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }

            HStack(spacing: 10) {
                Button {
                    onShareToUTM()
                } label: {
                    Label("Open in UTM / Share .utm", systemImage: "square.and.arrow.up")
                        .font(.subheadline.weight(.semibold))
                }
                .buttonStyle(.borderedProminent)
                .disabled(!bundleExists)

                Button {
                    onEnableJITForUTM()
                } label: {
                    Label("Enable JIT for UTM", systemImage: "bolt.fill")
                        .font(.subheadline.weight(.medium))
                }
                .buttonStyle(.bordered)

                Button {
                    onLaunchUTM()
                } label: {
                    Label("Launch UTM", systemImage: "play.fill")
                        .font(.subheadline.weight(.medium))
                }
                .buttonStyle(.bordered)

                Spacer()

                Menu {
                    Button {
                        onInspectConfig()
                    } label: {
                        Label("Inspect config.plist", systemImage: "doc.text.magnifyingglass")
                    }
                    Button(role: .destructive) {
                        onRequestDelete()
                    } label: {
                        Label("Delete VM", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.title3)
                        .padding(.horizontal, 4)
                }
            }
        }
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

private struct ActivityShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

private struct ConfigPlistInspectorSheet: View {
    @Environment(\.dismiss) private var dismiss
    let vmName: String
    let plistContent: String
    @State private var copied = false

    var body: some View {
        NavigationStack {
            ScrollView([.vertical, .horizontal]) {
                Text(plistContent)
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                    .padding(16)
            }
            .navigationTitle("\(vmName) — config.plist")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button(copied ? "Copied" : "Copy") {
                        UIPasteboard.general.string = plistContent
                        copied = true
                    }
                }
            }
        }
    }
}
