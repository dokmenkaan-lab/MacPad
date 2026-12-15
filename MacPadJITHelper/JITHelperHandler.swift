import Foundation
#if canImport(StikJIT)
import StikJIT
#endif

@objc(JITHelperHandler)
final class JITHelperHandler: NSObject, NSExtensionRequestHandling {
    // StikJIT preparation and enablement APIs are synchronous and blocking;
    // serialize all work on one dedicated background queue.
    private static let serialQueue = DispatchQueue(label: "com.macpad.jithelper.serial")

    func beginRequest(with context: NSExtensionContext) {
        guard let item = context.inputItems.first as? NSExtensionItem,
              let requestData = item.userInfo?["MacPadJITRequest"] as? Data,
              let request = try? JSONDecoder().decode(JITHelperRequest.self, from: requestData) else {
            finish(
                context: context,
                response: JITHelperResponse(
                    success: false,
                    readinessKind: .preparationFailed,
                    txmStatus: .unknown,
                    message: "Invalid or missing JIT helper request payload.",
                    logs: []
                )
            )
            return
        }

        Self.serialQueue.async {
            let response = self.handleSync(request: request)
            self.finish(context: context, response: response)
        }
    }

    private func handleSync(request: JITHelperRequest) -> JITHelperResponse {
        #if canImport(StikJIT)
        let libraryDir = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
        let cacheRoot = libraryDir.appendingPathComponent("StikJIT", isDirectory: true)
        try? FileManager.default.createDirectory(at: cacheRoot, withIntermediateDirectories: true)
        let paths = DDIPaths.default(in: cacheRoot)

        let txm = mapTXMPresence(StikJIT.isTXMPresent)
        var logs: [String] = []

        switch request.action {
        case .checkTXM:
            return JITHelperResponse(
                success: true,
                readinessKind: .unknown,
                txmStatus: txm,
                message: "TXM/SPTM status: \(txm.rawValue)",
                logs: []
            )

        case .resetDDI:
            do {
                try StikJIT.resetCachedDDI(at: paths)
                return JITHelperResponse(
                    success: true,
                    readinessKind: .unknown,
                    txmStatus: txm,
                    message: "Cached Developer Disk Image files cleared.",
                    logs: ["Developer Disk Image cache reset successfully."]
                )
            } catch {
                return JITHelperResponse(
                    success: false,
                    readinessKind: .preparationFailed,
                    txmStatus: txm,
                    message: "Failed resetting DDI cache: \(error.localizedDescription)",
                    logs: ["DDI reset error: \(error.localizedDescription)"]
                )
            }

        case .prepareDevice:
            guard let pairingData = request.pairingData else {
                return JITHelperResponse(
                    success: false,
                    readinessKind: .preparationFailed,
                    txmStatus: txm,
                    message: "No pairing data received by JIT helper.",
                    logs: []
                )
            }
            let tempPairing = FileManager.default.temporaryDirectory
                .appendingPathComponent("macpad-pairing-\(UUID().uuidString).plist")
            defer { try? FileManager.default.removeItem(at: tempPairing) }

            do {
                try pairingData.write(to: tempPairing, options: .atomic)
            } catch {
                return JITHelperResponse(
                    success: false,
                    readinessKind: .preparationFailed,
                    txmStatus: txm,
                    message: "Unable to stage extension pairing file: \(error.localizedDescription)",
                    logs: []
                )
            }

            let readiness = StikJIT.prepareDevice(pairingFile: tempPairing, paths: paths) { stage in
                logs.append("[Prep] \(String(describing: stage))")
            }

            let updatedTXM = mapTXMPresence(StikJIT.isTXMPresent)
            switch readiness {
            case .ready:
                return JITHelperResponse(
                    success: true,
                    readinessKind: .ready,
                    txmStatus: updatedTXM,
                    message: "Device ready (Loopback reachable, DDI mounted).",
                    logs: logs
                )
            case .unreachable(let reason):
                return JITHelperResponse(
                    success: false,
                    readinessKind: .unreachable,
                    txmStatus: updatedTXM,
                    message: "Unreachable: \(reason)",
                    logs: logs
                )
            case .preparationFailed(let reason):
                return JITHelperResponse(
                    success: false,
                    readinessKind: .preparationFailed,
                    txmStatus: updatedTXM,
                    message: "Not Ready: \(reason)",
                    logs: logs
                )
            @unknown default:
                return JITHelperResponse(
                    success: false,
                    readinessKind: .preparationFailed,
                    txmStatus: updatedTXM,
                    message: "Unknown device preparation result.",
                    logs: logs
                )
            }

        case .enableJIT:
            guard let pairingData = request.pairingData else {
                return JITHelperResponse(
                    success: false,
                    readinessKind: .preparationFailed,
                    txmStatus: txm,
                    message: "No pairing data received by JIT helper.",
                    logs: []
                )
            }
            let tempPairing = FileManager.default.temporaryDirectory
                .appendingPathComponent("macpad-pairing-\(UUID().uuidString).plist")
            defer { try? FileManager.default.removeItem(at: tempPairing) }

            do {
                try pairingData.write(to: tempPairing, options: .atomic)
                let selectedScript: StikJIT.Script = .universal
                try StikJIT.enableJIT(
                    targetPID: pid_t(request.targetPID),
                    pairingFile: tempPairing,
                    ddiPaths: paths,
                    script: selectedScript,
                    forceScript: request.forceScript,
                    preparationProgress: { stage in
                        logs.append("[Prep] \(String(describing: stage))")
                    },
                    progress: { message in
                        logs.append("[JIT] \(String(describing: message))")
                    }
                )
                let updatedTXM = mapTXMPresence(StikJIT.isTXMPresent)
                return JITHelperResponse(
                    success: true,
                    readinessKind: .ready,
                    txmStatus: updatedTXM,
                    message: "JIT enabled cleanly via Built-in StikJIT.",
                    logs: logs
                )
            } catch {
                let updatedTXM = mapTXMPresence(StikJIT.isTXMPresent)
                return JITHelperResponse(
                    success: false,
                    readinessKind: .preparationFailed,
                    txmStatus: updatedTXM,
                    message: error.localizedDescription,
                    logs: logs
                )
            }
        }
        #else
        return JITHelperResponse(
            success: false,
            readinessKind: .preparationFailed,
            txmStatus: .unknown,
            message: "StikJIT.xcframework was not linked into this build. Run scripts/fetch_stikjit.sh and rebuild, or use StikDebug.",
            logs: ["StikJIT module not present at compile time."]
        )
        #endif
    }

    private func mapTXMPresence(_ value: Any) -> TXMPresence {
        let desc = String(describing: value).lowercased()
        if desc.contains("notpresent") || desc.contains("not_present") || desc.contains("absent") || desc == "false" || desc == "optional(false)" {
            return .notPresent
        }
        if desc.contains("present") || desc == "true" || desc == "optional(true)" {
            return .present
        }
        return .unknown
    }

    private func finish(context: NSExtensionContext, response: JITHelperResponse) {
        let item = NSExtensionItem()
        if let data = try? JSONEncoder().encode(response) {
            item.userInfo = ["MacPadJITResponse": data]
        }
        context.completeRequest(returningItems: [item], completionHandler: nil)
    }
}
