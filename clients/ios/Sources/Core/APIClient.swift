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
