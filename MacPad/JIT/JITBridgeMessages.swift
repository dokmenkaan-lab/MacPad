import Foundation

enum JITHelperAction: String, Codable {
    case checkTXM
    case prepareDevice
    case enableJIT
    case resetDDI
}

enum TXMPresence: String, Codable {
    case present = "Present"
    case notPresent = "Not Present"
    case unknown = "Unknown"
}

enum JITReadinessKind: String, Codable {
    case ready
    case unreachable
    case preparationFailed
    case unknown
}

struct JITHelperRequest: Codable {
    let action: JITHelperAction
    let targetPID: Int32
    let pairingData: Data?
    let forceScript: Bool
}

struct JITHelperResponse: Codable {
    let success: Bool
    let readinessKind: JITReadinessKind
    let txmStatus: TXMPresence
    let message: String
    let logs: [String]
}
