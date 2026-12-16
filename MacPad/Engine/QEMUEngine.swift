import Combine
import Foundation

enum VMLifecycleState: Equatable {
    case idle
    case starting
    case running
    case paused
    case stopping
    case stopped
    case failed(String)

    var label: String {
        switch self {
        case .idle: return "Idle"
        case .starting: return "Starting QEMU"
        case .running: return "Running"
        case .paused: return "Paused"
        case .stopping: return "Stopping"
        case .stopped: return "Stopped"
        case .failed: return "Error"
        }
    }

    var isActiveSession: Bool {
        switch self {
        case .starting, .running, .paused, .stopping:
            return true
        case .idle, .stopped, .failed:
            return false
        }
    }
}

private final class QEMUBridgeContext {
    weak var engine: QEMUEngine?

    init(engine: QEMUEngine) {
        self.engine = engine
    }
}

private func qemuLogTrampoline(_ cLine: UnsafePointer<CChar>?, _ ctxPtr: UnsafeMutableRawPointer?) {
    guard let cLine, let ctxPtr else { return }
    let line = String(cString: cLine)
    let box = Unmanaged<QEMUBridgeContext>.fromOpaque(ctxPtr).takeUnretainedValue()
    DispatchQueue.main.async {
        box.engine?.appendConsoleLog(line)
    }
}

private func qemuExitTrampoline(_ exitCode: Int32, _ ctxPtr: UnsafeMutableRawPointer?) {
    guard let ctxPtr else { return }
    let box = Unmanaged<QEMUBridgeContext>.fromOpaque(ctxPtr).takeRetainedValue()
    DispatchQueue.main.async {
        box.engine?.handleQEMUExited(code: exitCode)
    }
}

@MainActor
final class QEMUEngine: ObservableObject {
    @Published private(set) var state: VMLifecycleState = .idle
    @Published private(set) var activeVM: ManagedVM?
    @Published private(set) var consoleLogs: [String] = []
    @Published private(set) var hasCompletedSessionInProcess: Bool = false
    @Published private(set) var lastLaunchArguments: [String] = []

    let rfbClient = RFBClient()
    let qmpClient = QMPClient()

    private var cancellables: Set<AnyCancellable> = []
    private var currentVNCPort: UInt16 = 5901
    private var currentQMPPort: UInt16 = 4444

    init() {
        rfbClient.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
    }

    func start(
        vm: ManagedVM,
        vmDirectory: URL,
        jitCoordinator: JITCoordinator
    ) async {
        guard !state.isActiveSession else { return }

        guard !hasCompletedSessionInProcess else {
            state = .failed("Upstream QEMU already completed a VM run in this process. Force-close and reopen MacPad before booting another VM.")
            appendConsoleLog("Blocked second QEMU run in same process to prevent stale global state.")
            return
        }

        guard MacPadIsQEMUFrameworkAvailable() else {
            state = .failed("Embedded MacPadQEMU.framework is missing in this build. Rebuild MacPad using GitHub Actions or ./scripts/build_ipa.sh.")
            return
        }

        guard let biosDirectory = Self.locateBIOSDirectory() else {
            state = .failed("QEMUBios firmware directory (edk2-x86_64-code.fd) is missing inside MacPad.app.")
            return
        }

        guard MacPadIsCSDebugged() else {
            state = .failed("JIT (CS_DEBUGGED) is not enabled yet. Tap 'Enable Built-in JIT' first before booting macOS.")
            return
        }

        guard jitCoordinator.ensureJITPoolReady(requestedMB: vm.configuration.jitCacheSizeMB) else {
            state = .failed("Failed to prepare the split-W^X QEMU JIT pool. Re-enable JIT in the Built-in JIT tab.")
            return
        }

        guard let manifest = MacPadVMBuilder.loadManifest(in: vmDirectory) else {
            state = .failed("Missing or invalid vm.json manifest inside \(vm.bundleFolderName).")
            return
        }

        consoleLogs.removeAll()
        activeVM = vm
        state = .starting

        let vncDisplay: UInt16 = 1
        currentVNCPort = 5900 + vncDisplay
        currentQMPPort = 4444

        let args = MacPadVMBuilder.buildLaunchArguments(
            manifest: manifest,
            vmDirectory: vmDirectory,
            biosDirectory: biosDirectory,
            vncDisplay: Int(vncDisplay),
            qmpPort: Int(currentQMPPort)
        )
        lastLaunchArguments = args
        appendConsoleLog("Launching MacPadQEMU (\(args.count) args) on VNC :\(vncDisplay) / QMP :\(currentQMPPort)...")

        let ctxBox = QEMUBridgeContext(engine: self)
        let retainedCtx = Unmanaged.passRetained(ctxBox).toOpaque()

        var cStrings: [UnsafeMutablePointer<CChar>?] = args.map { strdup($0) }
        defer {
            for ptr in cStrings {
                free(ptr)
            }
        }

        let started: Bool = cStrings.withUnsafeMutableBufferPointer { buf in
            let constPtr = buf.baseAddress.map { UnsafePointer<UnsafePointer<CChar>?>(OpaquePointer($0)) }
            return MacPadStartQEMU(
                Int32(args.count),
                constPtr,
                qemuLogTrampoline,
                qemuExitTrampoline,
                retainedCtx
            )
        }

        guard started else {
            _ = Unmanaged<QEMUBridgeContext>.fromOpaque(retainedCtx).takeRetainedValue()
            state = .failed("Failed to spawn QEMU worker thread.")
            return
        }

        // Wait for QEMU to open local VNC and QMP loopback listeners
        var connectedVNC = false
        for attempt in 1...40 {
            if case .stopped = state { return }
            if case .failed = state { return }

            do {
                try await rfbClient.connect(port: currentVNCPort)
                connectedVNC = true
                break
            } catch {
                if attempt == 40 {
                    state = .failed("Timed out waiting for QEMU VNC display on port \(currentVNCPort): \(error.localizedDescription)")
                    return
                }
                try? await Task.sleep(nanoseconds: 250_000_000)
            }
        }

        if connectedVNC {
            do {
                try await qmpClient.connect(port: currentQMPPort, timeoutSeconds: 4.0)
                appendConsoleLog("QMP control channel connected on 127.0.0.1:\(currentQMPPort).")
            } catch {
                appendConsoleLog("QMP notice: \(error.localizedDescription)")
            }
            if case .starting = state {
                state = .running
            }
        }
    }

    func togglePause() async {
        switch state {
        case .running:
            do {
                try await qmpClient.pause()
                state = .paused
                appendConsoleLog("VM paused.")
            } catch {
                appendConsoleLog("Pause failed: \(error.localizedDescription)")
            }
        case .paused:
            do {
                try await qmpClient.resume()
                state = .running
                appendConsoleLog("VM resumed.")
            } catch {
                appendConsoleLog("Resume failed: \(error.localizedDescription)")
            }
        default:
            break
        }
    }

    func sendPowerdown() async {
        state = .stopping
        appendConsoleLog("Sending ACPI powerdown signal to macOS...")
        do {
            try await qmpClient.powerdown()
        } catch {
            appendConsoleLog("ACPI powerdown failed: \(error.localizedDescription)")
        }
    }

    func sendReset() async {
        appendConsoleLog("Sending system reset signal...")
        do {
            try await qmpClient.reset()
        } catch {
            appendConsoleLog("Reset failed: \(error.localizedDescription)")
        }
    }

    func forceQuit() async {
        state = .stopping
        appendConsoleLog("Requesting immediate QEMU shutdown...")
        do {
            try await qmpClient.quit()
        } catch {
            appendConsoleLog("QMP quit notice: \(error.localizedDescription)")
        }
        rfbClient.disconnect()
        qmpClient.disconnect()
    }

    func appendConsoleLog(_ line: String) {
        consoleLogs.append(line)
        if consoleLogs.count > 400 {
            consoleLogs.removeFirst(consoleLogs.count - 400)
        }
    }

    func handleQEMUExited(code: Int32) {
        rfbClient.disconnect()
        qmpClient.disconnect()
        hasCompletedSessionInProcess = true
        appendConsoleLog("QEMU exited with status \(code).")
        if code == 0 {
            state = .stopped
        } else {
            state = .failed("QEMU exited with code \(code). Check console logs for details.")
        }
    }

    static func locateBIOSDirectory() -> URL? {
        if let url = Bundle.main.url(forResource: "QEMUBios", withExtension: nil) {
            let codeFD = url.appendingPathComponent("edk2-x86_64-code.fd")
            if FileManager.default.isReadableFile(atPath: codeFD.path) {
                return url
            }
        }
        if let resDir = Bundle.main.resourceURL?.appendingPathComponent("QEMUBios", isDirectory: true) {
            let codeFD = resDir.appendingPathComponent("edk2-x86_64-code.fd")
            if FileManager.default.isReadableFile(atPath: codeFD.path) {
                return resDir
            }
        }
        return nil
    }
}
