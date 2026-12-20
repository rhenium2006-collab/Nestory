import Foundation

struct StorageInfo: Decodable, Sendable {
    let mounted: Bool
    let volume: String
    let free_gb: Double
    let total_gb: Double
}

struct PhotoStats: Decodable, Sendable {
    let total_records: Int
    let unique_files: Int
    let indexed_size_gb: Double
    let latest_backup_at: String?
}

struct StatsResponse: Decodable, Sendable {
    let storage: StorageInfo
    let photos: PhotoStats
}

struct HealthResponse: Decodable, Sendable {
    let status: String
    let storage: StorageInfo
}

struct TransferFeedItem: Identifiable, Decodable, Hashable, Sendable {
    let id: String
    let direction: String
    let kind: String
    let title: String
    let content: String
    let file_path: String?
    let file_size: Int64?
    let created_at: String

    var isFromPhone: Bool { direction == "phone_to_mac" }

    var iconName: String {
        switch kind {
        case "text": return "text.bubble"
        case "file": return "paperplane"
        case "photo_backup": return "photo"
        case "file_backup": return "doc"
        default: return "bolt"
        }
    }

    var formattedTime: String {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let date = iso.date(from: created_at) ?? ISO8601DateFormatter().date(from: created_at)
        guard let date else { return "" }
        let df = DateFormatter()
        #if os(macOS)
        df.dateFormat = "MM-dd HH:mm:ss"
        #else
        df.dateFormat = "MM-dd HH:mm"
        #endif
        return df.string(from: date)
    }

    var formattedSize: String? {
        guard let size = file_size else { return nil }
        let f = ByteCountFormatter()
        f.allowedUnits = [.useBytes, .useKB, .useMB, .useGB]
        f.countStyle = .file
        return f.string(fromByteCount: size)
    }
}

struct TransferFeedResponse: Decodable, Sendable {
    let items: [TransferFeedItem]
}
