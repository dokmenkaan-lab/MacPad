import Foundation

@MainActor
final class VMStore: ObservableObject {
    @Published private(set) var vms: [ManagedVM] = []
    @Published var lastErrorMessage: String?

    let rootDirectory: URL
    private let indexURL: URL

    init(rootDirectory: URL? = nil) {
        if let rootDirectory {
            self.rootDirectory = rootDirectory
        } else {
            let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            self.rootDirectory = docs.appendingPathComponent("VMs", isDirectory: true)
        }
        self.indexURL = self.rootDirectory.appendingPathComponent("library.json")
        try? FileManager.default.createDirectory(at: self.rootDirectory, withIntermediateDirectories: true)
        load()
    }

    func load() {
        guard FileManager.default.fileExists(atPath: indexURL.path) else {
            vms = []
            return
        }
        do {
            let data = try Data(contentsOf: indexURL)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let decoded = try decoder.decode([ManagedVM].self, from: data)
            vms = decoded.filter { FileManager.default.fileExists(atPath: bundleURL(for: $0).path) }
            if vms.count != decoded.count {
                try? save()
            }
        } catch {
            lastErrorMessage = "Failed to load saved VMs: \(error.localizedDescription)"
        }
    }

    func add(_ vm: ManagedVM) {
        vms.insert(vm, at: 0)
        do {
            try save()
        } catch {
            lastErrorMessage = "Failed to save VM library: \(error.localizedDescription)"
        }
    }

    func delete(_ vm: ManagedVM) {
        let url = bundleURL(for: vm)
        try? FileManager.default.removeItem(at: url)
        vms.removeAll { $0.id == vm.id }
        try? save()
    }

    func bundleURL(for vm: ManagedVM) -> URL {
        rootDirectory.appendingPathComponent(vm.bundleFolderName, isDirectory: true)
    }

    func loadManifest(for vm: ManagedVM) -> MacPadVMManifest? {
        MacPadVMBuilder.loadManifest(in: bundleURL(for: vm))
    }

    func vmManifestContents(for vm: ManagedVM) -> String {
        let manifestURL = bundleURL(for: vm).appendingPathComponent("vm.json")
        return (try? String(contentsOf: manifestURL, encoding: .utf8)) ?? "Unable to read vm.json."
    }

    private func save() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(vms)
        try data.write(to: indexURL, options: .atomic)
    }
}
