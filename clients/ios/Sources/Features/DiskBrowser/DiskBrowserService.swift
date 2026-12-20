import Foundation

struct DiskItem: Identifiable, Decodable, Hashable {
    private static let sizeFormatter: ByteCountFormatter = {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useBytes, .useKB, .useMB, .useGB]
        formatter.countStyle = .file
        return formatter
    }()

    var id: String { relative_path }
    let name: String
    let relative_path: String
    let is_dir: Bool
    let size: Int64
    let modified_at: String
    let is_image: Bool
    let is_video: Bool

    var formattedSize: String {
        if is_dir { return "文件夹" }
        return Self.sizeFormatter.string(fromByteCount: size)
    }

    var systemIcon: String {
        if is_dir { return "folder.fill" }
        if is_image { return "photo.fill" }
        if is_video { return "film.fill" }
        let ext = (name as NSString).pathExtension.lowercased()
        switch ext {
        case "pdf": return "doc.richtext.fill"
        case "zip", "rar", "7z", "tar", "gz": return "doc.zipper"
        case "txt", "md", "json", "csv", "log": return "doc.text.fill"
        case "mp3", "m4a", "wav", "flac": return "music.note"
        default: return "doc.fill"
        }
    }
}

struct DiskBrowseResponse: Decodable {
    let volume_name: String
    let current_path: String
    let parent_path: String?
    let items: [DiskItem]
}

final class DiskBrowserService {
    static let shared = DiskBrowserService()

    private let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = 8
        config.httpMaximumConnectionsPerHost = 4
        return URLSession(configuration: config)
    }()

    private var cache: [String: DiskBrowseResponse] = [:]

    private init() {}

    func cachedBrowse(path: String) -> DiskBrowseResponse? {
        cache[path]
    }

    func browse(path: String) async throws -> DiskBrowseResponse {
        var components = URLComponents(string: "\(APIClient.shared.baseURL)/files/browse")
        components?.queryItems = [URLQueryItem(name: "path", value: path)]
        guard let url = components?.url else { throw URLError(.badURL) }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("Bearer \(APIClient.shared.apiToken)", forHTTPHeaderField: "Authorization")

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw URLError(.badServerResponse)
        }
        guard http.statusCode == 200 else {
            if let err = try? JSONDecoder().decode([String: String].self, from: data),
               let detail = err["detail"] {
                throw NSError(domain: "DiskBrowser", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: detail])
            }
            throw NSError(domain: "DiskBrowser", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: "HTTP \(http.statusCode)"])
        }
        let decoded = try JSONDecoder().decode(DiskBrowseResponse.self, from: data)
        cache[path] = decoded
        return decoded
    }

    func rawFileURL(path: String) throws -> URL {
        var components = URLComponents(string: "\(APIClient.shared.baseURL)/files/raw")
        components?.queryItems = [URLQueryItem(name: "path", value: path)]
        guard let url = components?.url else { throw URLError(.badURL) }
        return url
    }

    func downloadData(path: String) async throws -> Data {
        let url = try rawFileURL(path: path)

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 60
        request.setValue("Bearer \(APIClient.shared.apiToken)", forHTTPHeaderField: "Authorization")

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw URLError(.badServerResponse)
        }
        return data
    }

    func downloadToTempFile(item: DiskItem) async throws -> URL {
        let data = try await downloadData(path: item.relative_path)
        let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent(item.name)
        try data.write(to: tempURL, options: .atomic)
        return tempURL
    }

    func createFolder(parentPath: String, name: String) async throws {
        var request = try APIClient.shared.makeRequest(path: "/files/mkdir", method: "POST")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(["parent_path": parentPath, "name": name])
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            let msg = (try? JSONDecoder().decode([String: String].self, from: data))?["detail"] ?? "创建失败"
            throw NSError(domain: "DiskBrowser", code: -1, userInfo: [NSLocalizedDescriptionKey: msg])
        }
        cache.removeValue(forKey: parentPath)
    }

    func renameItem(path: String, newName: String, parentPath: String) async throws {
        var request = try APIClient.shared.makeRequest(path: "/files/rename", method: "POST")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(["path": path, "new_name": newName])
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            let msg = (try? JSONDecoder().decode([String: String].self, from: data))?["detail"] ?? "重命名失败"
            throw NSError(domain: "DiskBrowser", code: -1, userInfo: [NSLocalizedDescriptionKey: msg])
        }
        cache.removeValue(forKey: parentPath)
    }

    func deleteItem(path: String, parentPath: String) async throws {
        var components = URLComponents(string: "\(APIClient.shared.baseURL)/files/item")
        components?.queryItems = [URLQueryItem(name: "path", value: path)]
        guard let url = components?.url else { throw URLError(.badURL) }

        var request = URLRequest(url: url)
        request.httpMethod = "DELETE"
        request.setValue("Bearer \(APIClient.shared.apiToken)", forHTTPHeaderField: "Authorization")

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            let msg = (try? JSONDecoder().decode([String: String].self, from: data))?["detail"] ?? "删除失败"
            throw NSError(domain: "DiskBrowser", code: -1, userInfo: [NSLocalizedDescriptionKey: msg])
        }
        cache.removeValue(forKey: parentPath)
    }
}
