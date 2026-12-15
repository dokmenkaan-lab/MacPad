import Foundation

enum QCOW2Error: LocalizedError {
    case invalidSizeGB(Int)

    var errorDescription: String? {
        switch self {
        case .invalidSizeGB(let gb):
            return "Virtual disk size \(gb) GB is out of valid range (16–2048 GB)."
        }
    }
}

struct QCOW2Creator {
    static let magic: UInt32 = 0x514649FB
    static let version: UInt32 = 3
    static let clusterBits: UInt32 = 16
    static let clusterSize: Int = 1 << 16 // 65,536 bytes
    static let refcountOrder: UInt32 = 4  // 16-bit refcounts (2 bytes/entry)
    static let headerLength: UInt32 = 104

    static func createSparseImage(at url: URL, sizeGB: Int) throws {
        guard (16...2048).contains(sizeGB) else {
            throw QCOW2Error.invalidSizeGB(sizeGB)
        }

        let virtualSizeBytes = UInt64(sizeGB) * 1024 * 1024 * 1024
        let l2EntriesPerCluster = UInt64(clusterSize / 8) // 8,192 entries -> 512 MiB per L2 table
        let bytesPerL2Table = l2EntriesPerCluster * UInt64(clusterSize)
        let l1Entries = UInt32((virtualSizeBytes + bytesPerL2Table - 1) / bytesPerL2Table)
        let l1Bytes = Int(l1Entries) * 8
        let l1Clusters = max(1, (l1Bytes + clusterSize - 1) / clusterSize)

        let refcountTableCluster: UInt64 = 1
        let refcountBlockCluster: UInt64 = 2
        let l1TableCluster: UInt64 = 3
        let totalMetadataClusters = 3 + l1Clusters

        let refcountTableOffset = refcountTableCluster * UInt64(clusterSize)
        let refcountBlockOffset = refcountBlockCluster * UInt64(clusterSize)
        let l1TableOffset = l1TableCluster * UInt64(clusterSize)

        // Cluster 0: QCOW2 v3 header (padded to 64 KiB)
        var headerCluster = Data(count: clusterSize)
        writeBE32(&headerCluster, at: 0, value: magic)
        writeBE32(&headerCluster, at: 4, value: version)
        writeBE64(&headerCluster, at: 8, value: 0)  // backing_file_offset
        writeBE32(&headerCluster, at: 16, value: 0) // backing_file_size
        writeBE32(&headerCluster, at: 20, value: clusterBits)
        writeBE64(&headerCluster, at: 24, value: virtualSizeBytes)
        writeBE32(&headerCluster, at: 32, value: 0) // crypt_method
        writeBE32(&headerCluster, at: 36, value: l1Entries)
        writeBE64(&headerCluster, at: 40, value: l1TableOffset)
        writeBE64(&headerCluster, at: 48, value: refcountTableOffset)
        writeBE32(&headerCluster, at: 56, value: 1) // refcount_table_clusters
        writeBE32(&headerCluster, at: 60, value: 0) // nb_snapshots
        writeBE64(&headerCluster, at: 64, value: 0) // snapshots_offset
        writeBE64(&headerCluster, at: 72, value: 0) // incompatible_features
        writeBE64(&headerCluster, at: 80, value: 0) // compatible_features
        writeBE64(&headerCluster, at: 88, value: 0) // autoclear_features
        writeBE32(&headerCluster, at: 96, value: refcountOrder)
        writeBE32(&headerCluster, at: 100, value: headerLength)

        // Cluster 1: Refcount table pointing entry 0 -> cluster 2
        var refcountTableClusterData = Data(count: clusterSize)
        writeBE64(&refcountTableClusterData, at: 0, value: refcountBlockOffset)

        // Cluster 2: Refcount block marking metadata clusters [0 ..< totalMetadataClusters] as refcount = 1
        var refcountBlockClusterData = Data(count: clusterSize)
        for clusterIndex in 0..<totalMetadataClusters {
            writeBE16(&refcountBlockClusterData, at: clusterIndex * 2, value: 1)
        }

        // Cluster 3..: Zeroed L1 table
        let l1TableClusterData = Data(count: l1Clusters * clusterSize)

        let fm = FileManager.default
        if fm.fileExists(atPath: url.path) {
            try fm.removeItem(at: url)
        }
        fm.createFile(atPath: url.path, contents: nil)
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }

        try handle.write(contentsOf: headerCluster)
        try handle.write(contentsOf: refcountTableClusterData)
        try handle.write(contentsOf: refcountBlockClusterData)
        try handle.write(contentsOf: l1TableClusterData)
        try handle.synchronize()
    }

    private static func writeBE16(_ data: inout Data, at offset: Int, value: UInt16) {
        data[offset] = UInt8((value >> 8) & 0xFF)
        data[offset + 1] = UInt8(value & 0xFF)
    }

    private static func writeBE32(_ data: inout Data, at offset: Int, value: UInt32) {
        data[offset] = UInt8((value >> 24) & 0xFF)
        data[offset + 1] = UInt8((value >> 16) & 0xFF)
        data[offset + 2] = UInt8((value >> 8) & 0xFF)
        data[offset + 3] = UInt8(value & 0xFF)
    }

    private static func writeBE64(_ data: inout Data, at offset: Int, value: UInt64) {
        for i in 0..<8 {
            data[offset + i] = UInt8((value >> (8 * (7 - i))) & 0xFF)
        }
    }
}
