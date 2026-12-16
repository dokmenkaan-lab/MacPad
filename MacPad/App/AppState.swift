import Combine
import Foundation
import UIKit

enum NavigationTab: String, CaseIterable, Identifiable {
    case catalog
    case library
    case jit
    case hardware
    case guide

    var id: String { rawValue }

    var title: String {
        switch self {
        case .catalog: return "macOS Catalog"
        case .library: return "My VMs"
        case .jit: return "Built-in JIT"
        case .hardware: return "iPad & Specs"
        case .guide: return "Setup Guide"
        }
    }

    var systemImage: String {
        switch self {
        case .catalog: return "square.stack.3d.up.fill"
        case .library: return "internaldrive.fill"
        case .jit: return "bolt.shield.fill"
        case .hardware: return "ipad.landscape"
        case .guide: return "book.pages.fill"
        }
    }
}

struct ConfiguratorDraft: Identifiable {
    let id = UUID()
    let release: MacOSRelease
    let initialImportMode: Bool
}

@MainActor
final class AppState: ObservableObject {
    @Published var selectedTab: NavigationTab? = .catalog
    @Published var hardwareProfile: IPadHardwareProfile
    @Published var selectedPreset: IPadPreset
    @Published var configuratorDraft: ConfiguratorDraft?

    @Published var isBuildingVM: Bool = false
    @Published var buildProgress: Double = 0.0
    @Published var buildStageMessage: String = ""
    @Published var buildErrorMessage: String?
    @Published var activeConsoleVM: ManagedVM?

    let vmStore: VMStore
    let jitCoordinator: JITCoordinator
    let qemuEngine: QEMUEngine
    private let recoveryClient = OSRecoveryClient()
    private let openCoreManager = OpenCoreManager()
    private var activeBuildTask: Task<Bool, Never>?
    private var cancellables: Set<AnyCancellable> = []

    init() {
        let detected = IPadHardwareProfile.detectCurrent()
        self.hardwareProfile = detected
        self.selectedPreset = detected.preset
        self.vmStore = VMStore()
        self.jitCoordinator = JITCoordinator()
        self.qemuEngine = QEMUEngine()

        self.vmStore.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
        self.jitCoordinator.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
        self.qemuEngine.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
    }

    func openConfigurator(for release: MacOSRelease, importMode: Bool = false) {
        guard release.isSupportedOnIPad else { return }
        configuratorDraft = ConfiguratorDraft(release: release, initialImportMode: importMode)
    }

    func openConsole(for vm: ManagedVM) {
        activeConsoleVM = vm
    }

    func cancelActiveBuild() {
        activeBuildTask?.cancel()
        activeBuildTask = nil
        isBuildingVM = false
        buildStageMessage = "Cancelled."
    }

    func buildVM(
        configuration: VMConfiguration,
        customInstallerURL: URL?,
        customOpenCoreURL: URL?
    ) async -> Bool {
        guard configuration.release.isSupportedOnIPad else {
            buildErrorMessage = configuration.release.goldenGateTechnicalExplanation
            return false
        }

        activeBuildTask?.cancel()
        isBuildingVM = true
        buildErrorMessage = nil
        buildProgress = 0.02
        buildStageMessage = "Preparing workspace..."

        let task = Task<Bool, Never> { @MainActor in
            let fm = FileManager.default
            let scratchDir = fm.temporaryDirectory.appendingPathComponent("macpad-build-\(UUID().uuidString)", isDirectory: true)

            do {
                try fm.createDirectory(at: scratchDir, withIntermediateDirectories: true)
                defer { try? fm.removeItem(at: scratchDir) }
                try Task.checkCancellation()

                var recoveryProductID: String?
                let stagedInstallerURL: URL
                var installerIsISO = false
                let installerSource: InstallerMediaSource

                if let customURL = customInstallerURL {
                    installerSource = .importedImage
                    let accessed = customURL.startAccessingSecurityScopedResource()
                    defer {
                        if accessed {
                            customURL.stopAccessingSecurityScopedResource()
                        }
                    }

                    let ext = customURL.pathExtension.lowercased()
                    let localCopy = scratchDir.appendingPathComponent(customURL.lastPathComponent)
                    buildStageMessage = "Copying \(customURL.lastPathComponent)..."
                    buildProgress = 0.15
                    try fm.copyItem(at: customURL, to: localCopy)
                    try Task.checkCancellation()

                    if ext == "dmg" && DMGToRawConverter.isUDIFCompressedDMG(url: localCopy) {
                        buildStageMessage = "Converting UDIF DMG to raw bootable image..."
                        let rawURL = scratchDir.appendingPathComponent("BaseSystem.img")
                        try await Task.detached(priority: .userInitiated) {
                            try DMGToRawConverter.convert(dmgURL: localCopy, to: rawURL) { frac in
                                Task { @MainActor in
                                    self.buildProgress = 0.20 + frac * 0.45
                                    self.buildStageMessage = "Converting DMG to raw IMG (\(Int((frac * 100).rounded()))%)..."
                                }
                            }
                        }.value
                        try Task.checkCancellation()
                        stagedInstallerURL = rawURL
                        installerIsISO = false
                    } else {
                        stagedInstallerURL = localCopy
                        installerIsISO = (ext == "iso")
                        buildProgress = 0.65
                    }
                } else {
                    installerSource = .appleRecovery
                    let recoveryResult = try await recoveryClient.downloadRecoveryAssets(
                        for: configuration.release,
                        into: scratchDir
                    ) { message, fraction in
                        Task { @MainActor in
                            self.buildStageMessage = message
                            self.buildProgress = 0.02 + fraction * 0.43
                        }
                    }
                    try Task.checkCancellation()
                    recoveryProductID = recoveryResult.metadata.productID

                    buildStageMessage = "Verifying DMG against Apple chunklist..."
                    buildProgress = 0.46
                    try await Task.detached(priority: .userInitiated) {
                        try ChunklistVerifier.verify(
                            dmgURL: recoveryResult.dmgURL,
                            chunklistURL: recoveryResult.chunklistURL
                        ) { frac in
                            Task { @MainActor in
                                self.buildProgress = 0.46 + frac * 0.10
                            }
                        }
                    }.value
                    try Task.checkCancellation()

                    buildStageMessage = "Converting BaseSystem.dmg to raw image..."
                    buildProgress = 0.56
                    let rawImgURL = scratchDir.appendingPathComponent("BaseSystem.img")
                    try await Task.detached(priority: .userInitiated) {
                        try DMGToRawConverter.convert(dmgURL: recoveryResult.dmgURL, to: rawImgURL) { frac in
                            Task { @MainActor in
                                self.buildProgress = 0.56 + frac * 0.14
                                self.buildStageMessage = "Converting DMG to raw IMG (\(Int((frac * 100).rounded()))%)..."
                            }
                        }
                    }.value
                    try Task.checkCancellation()

                    stagedInstallerURL = rawImgURL
                    installerIsISO = false
                }

                var customOCLocalCopy: URL?
                if let customOC = customOpenCoreURL {
                    let accessed = customOC.startAccessingSecurityScopedResource()
                    defer {
                        if accessed {
                            customOC.stopAccessingSecurityScopedResource()
                        }
                    }
                    let copyURL = scratchDir.appendingPathComponent(customOC.lastPathComponent)
                    try fm.copyItem(at: customOC, to: copyURL)
                    customOCLocalCopy = copyURL
                }

                buildStageMessage = "Preparing OpenCore bootloader..."
                buildProgress = 0.72
                let openCoreURL = try await openCoreManager.ensureOpenCoreImage(
                    flavor: configuration.openCoreFlavor,
                    customLocalURL: customOCLocalCopy
                ) { message, frac in
                    Task { @MainActor in
                        self.buildStageMessage = message
                        self.buildProgress = 0.72 + frac * 0.12
                    }
                }
                try Task.checkCancellation()

                buildStageMessage = "Creating standalone .macpadvm bundle and QCOW2 disk..."
                buildProgress = 0.85
                let rootDir = vmStore.rootDirectory
                let ovmfVarsTemplate = MacPadVMBuilder.locateBundledOVMFVars()
                let assembled = try await Task.detached(priority: .userInitiated) {
                    try MacPadVMBuilder.assembleBundle(
                        configuration: configuration,
                        openCoreImageURL: openCoreURL,
                        installerImageURL: stagedInstallerURL,
                        installerIsISO: installerIsISO,
                        destinationDirectory: rootDir,
                        ovmfVarsTemplateURL: ovmfVarsTemplate
                    ) { message, frac in
                        Task { @MainActor in
                            self.buildStageMessage = message
                            self.buildProgress = 0.85 + frac * 0.14
                        }
                    }
                }.value
                try Task.checkCancellation()

                let managed = ManagedVM(
                    id: assembled.vmUUID,
                    configuration: configuration,
                    bundleFolderName: assembled.bundleURL.lastPathComponent,
                    installerSource: installerSource,
                    installerFilename: assembled.installerFilename,
                    createdAt: Date(),
                    recoveryProductID: recoveryProductID,
                    totalBundleSizeBytes: assembled.totalBytes
                )
                vmStore.add(managed)

                buildProgress = 1.0
                buildStageMessage = "Ready! Boot '\(configuration.vmName)' directly inside MacPad."
                isBuildingVM = false
                selectedTab = .library
                return true
            } catch is CancellationError {
                buildStageMessage = "Cancelled."
                isBuildingVM = false
                return false
            } catch {
                buildErrorMessage = error.localizedDescription
                buildStageMessage = "Failed: \(error.localizedDescription)"
                isBuildingVM = false
                return false
            }
        }

        activeBuildTask = task
        let result = await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
        if activeBuildTask == task {
            activeBuildTask = nil
        }
        return result
    }
}
