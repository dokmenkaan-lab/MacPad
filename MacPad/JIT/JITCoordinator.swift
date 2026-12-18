import Foundation
import UIKit

enum JITMethod: String, Codable, CaseIterable, Identifiable {
    case builtInStikJIT
    case stikDebug
    case waitForDebugger

    var id: String { rawValue }

    var title: String {
        switch self {
        case .builtInStikJIT: return "Built-in StikJIT"
        case .stikDebug: return "StikDebug"
        case .waitForDebugger: return "Wait for Debugger"
        }
    }

    var subtitle: String {
        switch self {
        case .builtInStikJIT:
            return "Uses MacPad's embedded StikJIT helper extension directly on-device."
        case .stikDebug:
            return "Hands off via stikdebug:// URL scheme to the StikDebug app for MacPad."
        case .waitForDebugger:
            return "Compatibility mode for external LLDB / Xcode / AltJIT / SideStore."
        }
    }
}

@MainActor
final class JITCoordinator: ObservableObject {
    @Published var selectedMethod: JITMethod {
        didSet {
            UserDefaults.standard.set(selectedMethod.rawValue, forKey: Self.methodDefaultsKey)
        }
    }

    @Published var forceScript: Bool {
        didSet {
            UserDefaults.standard.set(forceScript, forKey: Self.forceScriptDefaultsKey)
        }
    }

    @Published var jitPoolSizeMB: Int {
        didSet {
            UserDefaults.standard.set(jitPoolSizeMB, forKey: Self.jitPoolSizeDefaultsKey)
        }
    }

    @Published private(set) var hasGetTaskAllow: Bool = false
    @Published private(set) var isCSDebugged: Bool = false
    @Published private(set) var isDebuggerAttached: Bool = false
    @Published private(set) var isRunningInLiveContainer: Bool = false
    @Published private(set) var helperBundleIdentifier: String?
    @Published private(set) var isStikDebugInstalled: Bool = false
    @Published private(set) var isQEMUEngineAvailable: Bool = false
    @Published private(set) var preparedJITPoolMB: Int = 0
    @Published private(set) var pairingFilePresent: Bool = false
    @Published private(set) var pairingFilename: String = "Not imported"
    @Published private(set) var txmStatus: TXMPresence = .unknown
    @Published private(set) var readinessState: JITReadinessKind = .unknown
    @Published private(set) var readinessDetail: String = "Not checked yet."
    @Published private(set) var loopbackProbe: LoopbackProbeResult = LoopbackProbeResult(
        hasTunnelInterface: false,
        tunnelAddress: nil,
        port49152Open: false,
        port62078Open: false
    )
    @Published private(set) var isBusy: Bool = false
    @Published private(set) var jitLogs: [String] = []

    private static let methodDefaultsKey = "macpad.jit.method"
    private static let forceScriptDefaultsKey = "macpad.jit.forceScript"
    private static let jitPoolSizeDefaultsKey = "macpad.jit.poolSizeMB"

    init() {
        let savedMethodRaw = UserDefaults.standard.string(forKey: Self.methodDefaultsKey)
        let liveContainer = getenv("LC_HOME_PATH") != nil
        self.isRunningInLiveContainer = liveContainer

        if let raw = savedMethodRaw, let method = JITMethod(rawValue: raw) {
            if liveContainer && method == .builtInStikJIT {
                self.selectedMethod = .stikDebug
            } else {
                self.selectedMethod = method
            }
        } else {
            self.selectedMethod = liveContainer ? .stikDebug : .builtInStikJIT
        }

        self.forceScript = UserDefaults.standard.bool(forKey: Self.forceScriptDefaultsKey)

        let savedPool = UserDefaults.standard.integer(forKey: Self.jitPoolSizeDefaultsKey)
        if savedPool >= 64 {
            self.jitPoolSizeMB = savedPool
        } else {
            let ramGB = max(4, Int((Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824.0).rounded()))
            switch ramGB {
            case ...6:
                self.jitPoolSizeMB = 256
            case 7...9:
                self.jitPoolSizeMB = 384
            default:
                self.jitPoolSizeMB = 512
            }
        }
    }

    var pairingFileURL: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return docs
            .appendingPathComponent("StikJIT", isDirectory: true)
            .appendingPathComponent("pairingFile.plist")
    }

    func refreshDiagnostics(queryHelperTXM: Bool = false) {
        if let prev = UserDefaults.standard.string(forKey: "macpad.lastUncaughtException") {
            UserDefaults.standard.removeObject(forKey: "macpad.lastUncaughtException")
            appendLog("Recovered from previous exception: \(prev)")
        }

        hasGetTaskAllow = MacPadHasGetTaskAllow()
        isCSDebugged = MacPadIsCSDebugged()
        isDebuggerAttached = MacPadIsDebuggerAttached()
        isRunningInLiveContainer = getenv("LC_HOME_PATH") != nil
        helperBundleIdentifier = MacPadDiscoverJITHelperIdentifier()
        isQEMUEngineAvailable = MacPadIsQEMUFrameworkAvailable()
        preparedJITPoolMB = Int(MacPadGetPreparedJITPoolBytes() / 1_048_576)

        if let stikURL = URL(string: "stikdebug://") {
            isStikDebugInstalled = UIApplication.shared.canOpenURL(stikURL)
        }

        let exists = FileManager.default.isReadableFile(atPath: pairingFileURL.path)
        pairingFilePresent = exists
        pairingFilename = exists ? pairingFileURL.lastPathComponent : "Not imported"

        Task {
            let probe = await LocalLoopbackProbe.check()
            self.loopbackProbe = probe
        }

        if queryHelperTXM && helperBundleIdentifier != nil && !isRunningInLiveContainer {
            Task {
                await queryTXMStatusFromHelper()
            }
        }
    }

    func importPairingFile(from sourceURL: URL) throws {
        let accessed = sourceURL.startAccessingSecurityScopedResource()
        defer {
            if accessed {
                sourceURL.stopAccessingSecurityScopedResource()
            }
        }

        // Read and validate non-empty pairing file without ever logging its contents.
        let data = try Data(contentsOf: sourceURL)
        guard !data.isEmpty else {
            throw NSError(
                domain: "com.macpad.jit",
                code: 2001,
                userInfo: [NSLocalizedDescriptionKey: "Selected pairing file is empty."]
            )
        }

        let dir = pairingFileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try data.write(to: pairingFileURL, options: .atomic)

        pairingFilePresent = true
        pairingFilename = sourceURL.lastPathComponent
        readinessState = .unknown
        readinessDetail = "Pairing file updated (\(sourceURL.lastPathComponent)). Run Prepare Device to verify."
        appendLog("Imported pairing file (\(data.count) bytes) -> Documents/StikJIT/pairingFile.plist")
    }

    func buildStikDebugURL(
        targetBundleID: String,
        targetPID: Int32? = nil,
        txmOverride: TXMPresence? = nil
    ) -> URL? {
        var components = URLComponents()
        components.scheme = "stikdebug"
        components.host = "enable-jit"
        var items = [URLQueryItem(name: "bundle-id", value: targetBundleID)]
        if let targetPID {
            items.append(URLQueryItem(name: "pid", value: String(targetPID)))
        }
        let resolvedTXM = txmOverride ?? txmStatus
        if resolvedTXM != .notPresent || forceScript {
            items.append(URLQueryItem(name: "script-name", value: "universal.js"))
        }
        components.queryItems = items
        return components.url
    }

    func ensureJITPoolReady(requestedMB: Int) -> Bool {
        isCSDebugged = MacPadIsCSDebugged()
        isDebuggerAttached = MacPadIsDebuggerAttached()

        let existingBytes = MacPadGetPreparedJITPoolBytes()
        if existingBytes > 0 {
            preparedJITPoolMB = Int(existingBytes / 1_048_576)
            return true
        }

        guard isCSDebugged else {
            return false
        }

        let targetMB = max(64, min(512, requestedMB))
        let targetBytes = size_t(targetMB) * 1_048_576
        let useTXM = (txmStatus == .present || forceScript) && isDebuggerAttached

        let ok = MacPadPrepareSplitWXJITPool(targetBytes, useTXM)
        preparedJITPoolMB = Int(MacPadGetPreparedJITPoolBytes() / 1_048_576)
        if ok {
            appendLog("Prepared split-W^X QEMU JIT pool (\(preparedJITPoolMB) MB).")
        } else {
            appendLog("Could not prepare split-W^X QEMU JIT pool (TXM=\(txmStatus.rawValue), P_TRACED=\(isDebuggerAttached)).")
        }
        return ok
    }

    func prepareDevice() async {
        guard validateBuiltInPrerequisites() else { return }
        guard let pairingData = try? Data(contentsOf: pairingFileURL) else {
            readinessState = .preparationFailed
            readinessDetail = "Import a valid pairing file before preparing JIT."
            return
        }

        isBusy = true
        defer { isBusy = false }
        appendLog("Starting Built-in StikJIT device preparation...")

        let request = JITHelperRequest(
            action: .prepareDevice,
            targetPID: getpid(),
            pairingData: pairingData,
            forceScript: forceScript
        )

        do {
            let response = try await invokeHelper(request: request)
            txmStatus = response.txmStatus
            readinessState = response.readinessKind
            readinessDetail = response.message
            response.logs.forEach { appendLog($0) }
        } catch {
            readinessState = .preparationFailed
            readinessDetail = error.localizedDescription
            appendLog("Prepare Device failed: \(error.localizedDescription)")
        }
        refreshDiagnostics()
    }

    func enableJITForMacPad() async {
        refreshDiagnostics()

        guard hasGetTaskAllow else {
            readinessState = .preparationFailed
            readinessDetail = "This installation lacks get-task-allow. Reinstall MacPad using SideStore, AltStore, or Sideloadly."
            appendLog(readinessDetail)
            return
        }

        if MacPadIsCSDebugged() {
            isCSDebugged = true
            let poolReady = ensureJITPoolReady(requestedMB: jitPoolSizeMB)
            readinessState = .ready
            readinessDetail = poolReady
                ? "JIT active (CS_DEBUGGED) with \(preparedJITPoolMB) MB split-W^X pool ready."
                : "JIT is active (CS_DEBUGGED)."
            appendLog(readinessDetail)
            return
        }

        switch selectedMethod {
        case .builtInStikJIT:
            await runBuiltInJITEnablement()
        case .stikDebug:
            guard let bundleID = Bundle.main.bundleIdentifier,
                  let url = buildStikDebugURL(targetBundleID: bundleID, targetPID: getpid()) else {
                readinessDetail = "Could not build StikDebug URL."
                return
            }
            appendLog("Launching StikDebug for \(bundleID) (pid \(getpid()))...")
            await UIApplication.shared.open(url)
        case .waitForDebugger:
            isBusy = true
            appendLog("Waiting up to 15s for external debugger / AltJIT / SideStore...")
            let active = await waitForCSDebugged(timeoutSeconds: 15)
            isBusy = false
            isCSDebugged = active
            if active {
                _ = ensureJITPoolReady(requestedMB: jitPoolSizeMB)
            }
            readinessState = active ? .ready : .preparationFailed
            readinessDetail = active
                ? "External debugger attached and CS_DEBUGGED active."
                : "Timed out waiting for external debugger."
            appendLog(readinessDetail)
        }
    }

    func resetCachedDDI() async {
        guard let helperID = helperBundleIdentifier else {
            appendLog("MacPadJITHelper extension is missing from this IPA.")
            return
        }

        isBusy = true
        defer { isBusy = false }

        let request = JITHelperRequest(
            action: .resetDDI,
            targetPID: getpid(),
            pairingData: nil,
            forceScript: forceScript
        )

        do {
            let response = try await invokeHelper(request: request, explicitHelperID: helperID)
            readinessState = .unknown
            readinessDetail = response.message
            response.logs.forEach { appendLog($0) }
        } catch {
            appendLog("Reset DDI failed: \(error.localizedDescription)")
        }
    }

    private func runBuiltInJITEnablement() async {
        guard validateBuiltInPrerequisites() else { return }
        guard let pairingData = try? Data(contentsOf: pairingFileURL) else {
            readinessState = .preparationFailed
            readinessDetail = "Import a valid pairing file before enabling JIT."
            return
        }

        isBusy = true
        defer { isBusy = false }

        if txmStatus == .unknown {
            await queryTXMStatusFromHelper()
        }

        appendLog("Invoking Built-in StikJIT helper extension (TXM: \(txmStatus.rawValue))...")

        let request = JITHelperRequest(
            action: .enableJIT,
            targetPID: getpid(),
            pairingData: pairingData,
            forceScript: forceScript
        )

        async let helperTask: JITHelperResponse = invokeHelper(request: request)
        let sawDebugged = await waitForCSDebugged(timeoutSeconds: 15)

        if sawDebugged && MacPadIsDebuggerAttached() {
            let useTXM = (txmStatus == .present || forceScript)
            let poolBytes = size_t(max(64, min(512, jitPoolSizeMB))) * 1_048_576
            appendLog("Debugger attached (CS_DEBUGGED + P_TRACED). Preparing \(jitPoolSizeMB) MB split-W^X QEMU JIT pool (TXM=\(useTXM))...")
            let prepared = MacPadPrepareSplitWXJITPool(poolBytes, useTXM)
            preparedJITPoolMB = Int(MacPadGetPreparedJITPoolBytes() / 1_048_576)
            appendLog(prepared
                ? "Split-W^X QEMU JIT pool ready (\(preparedJITPoolMB) MB)."
                : "Split-W^X pool allocation returned false; falling back to standard JIT region.")
        }

        do {
            let response = try await helperTask
            txmStatus = response.txmStatus
            response.logs.forEach { appendLog($0) }
            isCSDebugged = MacPadIsCSDebugged()
            isDebuggerAttached = MacPadIsDebuggerAttached()
            preparedJITPoolMB = Int(MacPadGetPreparedJITPoolBytes() / 1_048_576)

            if response.success && isCSDebugged {
                readinessState = .ready
                readinessDetail = preparedJITPoolMB > 0
                    ? "Built-in StikJIT succeeded. \(preparedJITPoolMB) MB JIT pool active."
                    : "Built-in StikJIT succeeded. JIT is active for this session."
            } else {
                readinessState = response.readinessKind == .unknown ? .preparationFailed : response.readinessKind
                readinessDetail = response.message
            }
        } catch {
            readinessState = .preparationFailed
            readinessDetail = error.localizedDescription
            appendLog("Built-in StikJIT error: \(error.localizedDescription)")
        }
    }

    private func queryTXMStatusFromHelper() async {
        let request = JITHelperRequest(
            action: .checkTXM,
            targetPID: getpid(),
            pairingData: nil,
            forceScript: forceScript
        )
        if let response = try? await invokeHelper(request: request) {
            txmStatus = response.txmStatus
        }
    }

    private func validateBuiltInPrerequisites() -> Bool {
        guard #available(iOS 17.4, *) else {
            readinessState = .preparationFailed
            readinessDetail = "Built-in StikJIT requires iPadOS 17.4 or later."
            appendLog(readinessDetail)
            return false
        }
        guard !isRunningInLiveContainer else {
            readinessState = .preparationFailed
            readinessDetail = "Built-in StikJIT cannot run inside LiveContainer because helper extensions are blocked. Choose StikDebug or Wait for Debugger."
            appendLog(readinessDetail)
            return false
        }
        guard hasGetTaskAllow else {
            readinessState = .preparationFailed
            readinessDetail = "This installation does not have get-task-allow. Reinstall with SideStore, AltStore, or Sideloadly."
            appendLog(readinessDetail)
            return false
        }
        guard helperBundleIdentifier != nil else {
            readinessState = .preparationFailed
            readinessDetail = "MacPadJITHelper.appex was not found. Make sure your sideloader preserved app extensions, or switch JIT Method to StikDebug."
            appendLog(readinessDetail)
            return false
        }
        guard FileManager.default.isReadableFile(atPath: pairingFileURL.path) else {
            readinessState = .preparationFailed
            readinessDetail = "Import a valid pairing file (Documents/StikJIT/pairingFile.plist) before enabling JIT."
            appendLog(readinessDetail)
            return false
        }
        return true
    }

    private func invokeHelper(
        request: JITHelperRequest,
        explicitHelperID: String? = nil
    ) async throws -> JITHelperResponse {
        guard let helperID = explicitHelperID ?? helperBundleIdentifier ?? MacPadDiscoverJITHelperIdentifier() else {
            throw NSError(
                domain: "com.macpad.jit",
                code: 3001,
                userInfo: [NSLocalizedDescriptionKey: "MacPadJITHelper.appex extension identifier not found."]
            )
        }

        let payload = try JSONEncoder().encode(request)
        return try await withCheckedThrowingContinuation { continuation in
            MacPadInvokeJITHelperExtension(helperID, payload) { data, error in
                if let error {
                    continuation.resume(throwing: error)
                    return
                }
                guard let data else {
                    continuation.resume(
                        throwing: NSError(
                            domain: "com.macpad.jit",
                            code: 3002,
                            userInfo: [NSLocalizedDescriptionKey: "Empty response from JIT helper extension."]
                        )
                    )
                    return
                }
                do {
                    let response = try JSONDecoder().decode(JITHelperResponse.self, from: data)
                    continuation.resume(returning: response)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private func waitForCSDebugged(timeoutSeconds: Double) async -> Bool {
        let deadline = Date().addingTimeInterval(timeoutSeconds)
        while Date() < deadline {
            if MacPadIsCSDebugged() {
                return true
            }
            try? await Task.sleep(nanoseconds: 35_000_000)
        }
        return MacPadIsCSDebugged()
    }

    private func appendLog(_ line: String) {
        let timestamp = Self.logFormatter.string(from: Date())
        jitLogs.append("[\(timestamp)] \(line)")
        if jitLogs.count > 200 {
            jitLogs.removeFirst(jitLogs.count - 200)
        }
    }

    private static let logFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()
}
