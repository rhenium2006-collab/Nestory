import Foundation

final class APIClient {
    static let defaultBaseURL = ""
    static let shared = APIClient()

    var baseURL: String {
        UserDefaults.standard.string(forKey: "server_base_url") ?? Self.defaultBaseURL
    }

    var apiToken: String {
        TokenStore.read()
    }

    private init() {}

    func makeRequest(path: String, method: String = "GET") throws -> URLRequest {
        let trimmedBase = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: "\(trimmedBase)\(path)"),
              let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              url.host != nil else {
            throw URLError(.badURL)
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("Bearer \(apiToken)", forHTTPHeaderField: "Authorization")
        return request
    }

    /// 2.5 秒快速探测 Mac 服务端是否可达
    func isServerReachable() async -> Bool {
        do {
            var request = try makeRequest(path: "/health", method: "GET")
            request.timeoutInterval = 2.5
            let (_, response) = try await URLSession.shared.data(for: request)
            return (response as? HTTPURLResponse)?.statusCode == 200
        } catch {
            return false
        }
    }

    /// 获取 Mac 硬盘容量与备份统计
    func fetchStats() async -> StatsResponse? {
        do {
            var request = try makeRequest(path: "/stats", method: "GET")
            request.timeoutInterval = 3.0
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
            return try JSONDecoder().decode(StatsResponse.self, from: data)
        } catch {
            return nil
        }
    }
}

// Show known errors without exposing raw server responses in the UI.
extension StatusMessage {
    static func serverError(_ data: Data, code: Int) -> StatusMessage {
        let detail = (try? JSONDecoder().decode([String: String].self, from: data))?["detail"]
        switch detail {
        case "Invalid folder name": return StatusMessage("Invalid folder name", "文件夹名称无效")
        case "Parent folder not found": return StatusMessage("Parent folder not found", "找不到上级文件夹")
        case "Folder already exists": return StatusMessage("Folder already exists", "文件夹已存在")
        case "Invalid name": return StatusMessage("Invalid name", "名称无效")
        case "Name already in use": return StatusMessage("Name already in use", "名称已被占用")
        case "Invalid path": return StatusMessage("Invalid path", "路径无效")
        case "Drive is read-only": return StatusMessage("Drive is read-only", "硬盘为只读")
        case "Message cannot be empty": return StatusMessage("Enter a message", "请输入消息")
        default: break
        }
        switch code {
        case 401: return StatusMessage("Check your API token", "请检查 API 令牌")
        case 403: return StatusMessage("Check access permissions on your Mac", "请检查 Mac 上的访问权限")
        case 404: return StatusMessage("Item not found", "找不到项目")
        case 413: return StatusMessage("File too large", "文件过大")
        case 503: return StatusMessage("Check the drive and backup folder", "请检查硬盘和备份目录")
        case 507: return StatusMessage("Not enough space on Mac", "Mac 存储空间不足")
        default: return StatusMessage("Request failed (HTTP \(code))", "请求失败（HTTP \(code)）")
        }
    }
}
