import SwiftUI

struct SidebarRootView: View {
    @EnvironmentObject private var appState: AppState

    var body: some View {
        NavigationSplitView {
            List(selection: $appState.selectedTab) {
                Section("Workspace") {
                    ForEach(NavigationTab.allCases) { tab in
                        NavigationLink(value: tab) {
                            HStack {
                                Label(tab.title, systemImage: tab.systemImage)
                                Spacer()
                                if tab == .library && !appState.vmStore.vms.isEmpty {
                                    Text("\(appState.vmStore.vms.count)")
                                        .font(.caption2.weight(.semibold))
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 2)
                                        .background(Color.accentColor.opacity(0.18), in: Capsule())
                                } else if tab == .jit {
                                    Circle()
                                        .fill(appState.jitCoordinator.isCSDebugged ? Color.green : Color.orange)
                                        .frame(width: 9, height: 9)
                                }
                            }
                        }
                    }
                }

                Section("Host iPad") {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Image(systemName: "cpu")
                                .foregroundStyle(.tint)
                            Text(appState.hardwareProfile.marketingName)
                                .font(.subheadline.weight(.semibold))
                        }
                        Text("\(appState.hardwareProfile.totalRAMGB) GB RAM • Preset: \(appState.selectedPreset.shortName)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        HStack(spacing: 6) {
                            StatusDot(
                                label: appState.jitCoordinator.isCSDebugged ? "JIT Active" : "JIT Idle",
                                active: appState.jitCoordinator.isCSDebugged
                            )
                            StatusDot(
                                label: appState.jitCoordinator.hasGetTaskAllow ? "Debuggable" : "No Entitlement",
                                active: appState.jitCoordinator.hasGetTaskAllow
                            )
                        }
                        .padding(.top, 2)
                    }
                    .padding(.vertical, 4)
                }
            }
            .navigationTitle("MacPad")
        } detail: {
            Group {
                switch appState.selectedTab ?? .catalog {
                case .catalog:
                    MacOSCatalogView()
                case .library:
                    VMLibraryView()
                case .jit:
                    JITControlView()
                case .hardware:
                    DeviceProfileView()
                case .guide:
                    SetupGuideView()
                }
            }
        }
        .sheet(item: $appState.configuratorDraft) { draft in
            VMConfiguratorSheet(
                release: draft.release,
                initialImportMode: draft.initialImportMode
            )
            .environmentObject(appState)
        }
        .fullScreenCover(item: $appState.activeConsoleVM) { vm in
            VMConsoleView(vm: vm)
                .environmentObject(appState)
        }
        .task {
            appState.jitCoordinator.refreshDiagnostics(queryHelperTXM: false)
        }
    }
}

struct StatusDot: View {
    let label: String
    let active: Bool

    var body: some View {
        HStack(spacing: 4) {
            Circle()
                .fill(active ? Color.green : Color.secondary.opacity(0.5))
                .frame(width: 7, height: 7)
            Text(label)
                .font(.caption2.weight(.medium))
                .foregroundStyle(active ? .primary : .secondary)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(Color.secondary.opacity(0.12), in: Capsule())
    }
}
