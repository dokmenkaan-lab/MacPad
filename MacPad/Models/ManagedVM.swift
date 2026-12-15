import Foundation

enum InstallerMediaSource: String, Codable, Equatable {
    case appleRecovery
    case importedImage

    var label: String {
        switch self {
        case .appleRecovery: return "Apple OS Recovery"
        case .importedImage: return "Imported ISO / DMG"
        }
    }
}

struct ManagedVM: Codable, Identifiable, Equatable {
    var id: UUID
    var configuration: VMConfiguration
    var bundleFolderName: String
    var installerSource: InstallerMediaSource
    var installerFilename: String
    var createdAt: Date
    var recoveryProductID: String?
    var totalBundleSizeBytes: UInt64

    var formattedCreatedDate: String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter.string(from: createdAt)
    }
}
