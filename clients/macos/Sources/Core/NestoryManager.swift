import AppKit
import Combine
import Foundation

@MainActor
final class NestoryManager: ObservableObject {
    @Published var isServiceRunning = false
    @Published var servicePID: String = "-"
    @Published var storage: StorageInfo?
    @Published var photoStats: PhotoStats?
    @Published var statusMessage: StatusMessage = StatusMessage("Checking…", "正在检测...")
    @Published var isBusy = false
    @Published var apiToken: String = ""
    @Published var outLog: String = ""
    @Published var errLog: String = ""
    @Published var showToken = false
    @Published var selectedLogTab = 0
    @Published var copiedToast = false
    @Published var textToSend = ""
    @Published var sendToast: StatusMessage = ""
    @Published var feedItems: [TransferFeedItem] = []
    @Published var mainTab = 0
    @Published var copiedFeedId: String?

    let embedded = EmbeddedServer()
    var standalone: Bool { embedded.bundled }
    @Published var tunnel = ""
    @Published var candidate: String?
    @Published var pairCode = ""
    @Published var pairHint: StatusMessage = ""
    var pageURL: String { "http://\(tunnel.isEmpty ? "127.0.0.1" : tunnel):\(port)" }

    func changeTunnel(_ address: String) async {
        guard !isBusy, standalone else { return }
        tunnel = address
        await restartService()
    }

    func generateCode() async {
        guard standalone, isServiceRunning else { return }
        var req = URLRequest(url: URL(string: apiBase + "/pair/new")!)
        req.httpMethod = "POST"
        req.setValue("Bearer " + apiToken, forHTTPHeaderField: "Authorization")
        do {
            let (data, _) = try await URLSession.shared.data(for: req)
            guard let code = try JSONDecoder().decode([String:String].self, from: data)["code"] else {
                throw URLError(.badServerResponse)
            }
            pairCode = code
            pairHint = StatusMessage("Single use · Expires in 2 minutes", "一次有效 · 2 分钟后过期")
            Task {
                try? await Task.sleep(for: .seconds(120))
                if pairCode == code { pairCode = ""; pairHint = StatusMessage("Code expired. Generate a new one.", "配对码已过期，请重新生成") }
            }
        } catch { pairHint = StatusMessage("Check the web service and try again.", "生成失败，请检查网页服务") }
    }

    private var port: UInt16 { standalone ? embedded.port : legacyPort }
    private let legacyPort = UInt16(ProcessInfo.processInfo.environment["NESTORY_PORT"]
        ?? "") ?? 8000
    private var apiBase: String { "http://127.0.0.1:\(port)/api/v1" }
    private var serverHome: URL { embedded.home.appendingPathComponent("Server") }
    private var envPath: String { serverHome.appendingPathComponent(".env").path }
    @Published private(set) var photoFolder = ""
    @Published private(set) var fileFolder = ""
    @Published private(set) var dataDirectory = URL.applicationSupportDirectory
        .appendingPathComponent("Nestory/Server/data")

    private func logPath(_ filename: String) -> String {
        let logs = standalone ? embedded.home : serverHome.appendingPathComponent("data/logs")
        return logs.appendingPathComponent(filename).path
    }

    var outLogPath: String { logPath("server.out.log") }
    var errLogPath: String { logPath("server.err.log") }
    private var agentLabel: String {
        let file = serverHome.appendingPathComponent("agent-label")
        if let label = try? String(contentsOf: file, encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines),
           label.range(of: "^[A-Za-z0-9_-]+([.][A-Za-z0-9_-]+)*$", options: .regularExpression) != nil {
            return label
        }
        return "org.nestory.server"
    }
    var plistPath: String {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/" + agentLabel + ".plist").path
    }
    var dropDirPath: String {
        if standalone { return embedded.home.appendingPathComponent("Shared").path }
        return dataDirectory.appendingPathComponent("Transfers").path
    }

    private var timer: Timer?

    init() {
        if standalone {
            mainTab = 2
            Task { await startService() }
        } else {
            loadEnv()
            Task { await refreshAll() }
        }
        timer = Timer.scheduledTimer(withTimeInterval: 2.5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                await self?.refreshStatusOnly()
            }
        }
    }

    func loadEnv() {
        guard !standalone else { return }
        let content = (try? String(contentsOfFile: envPath, encoding: .utf8)) ?? ""
        var values: [String: String] = [:]
        for line in content.components(separatedBy: .newlines) {
            let parts = line.split(separator: "=", maxSplits: 1)
            guard parts.count == 2 else { continue }
            let key = parts[0].trimmingCharacters(in: .whitespaces)
            let value = parts[1].trimmingCharacters(in: .whitespaces)
            values[key] = value.trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
        }
        apiToken = values["API_TOKEN"] ?? ""
        photoFolder = values["PHOTO_BACKUP_DIR"] ?? ""
        fileFolder = values["FILE_BACKUP_DIR"] ?? ""
        if let path = values["LOCAL_DATA_DIR"], path.hasPrefix("/") {
            dataDirectory = URL(fileURLWithPath: path)
        } else {
            dataDirectory = serverHome.appendingPathComponent("data")
        }
    }

    func openBackupFolder(_ path: String) {
        guard path.hasPrefix("/"), FileManager.default.fileExists(atPath: path) else { return }
        NSWorkspace.shared.open(URL(fileURLWithPath: path))
    }

    func refreshAll() async {
        loadEnv()
        await refreshStatusOnly()
        refreshLogs()
    }

    func refreshStatusOnly() async {
        if standalone {
            let ip = EmbeddedServer.tunnelIP()
            if candidate != ip { candidate = ip }
            if !tunnel.isEmpty && candidate != tunnel && !isBusy {
                await changeTunnel("")
                return
            }
            servicePID = embedded.pid
            guard embedded.running else {
                isServiceRunning = false
                if !isBusy && statusMessage != StatusMessage("Stopped", "已停止") { statusMessage = StatusMessage("Service unavailable. Check port 18765 or the logs.", "服务未启动，请检查端口 18765 或日志") }
                return
            }
            var req = URLRequest(url: URL(string: apiBase + "/health")!, timeoutInterval: 2)
            req.setValue("Bearer " + apiToken, forHTTPHeaderField: "Authorization")
            guard let (data, _) = try? await URLSession.shared.data(for: req),
                  let health = try? JSONDecoder().decode(HealthResponse.self, from: data) else {
                isServiceRunning = false
                statusMessage = StatusMessage("Waiting for web service…", "等待网页服务启动…")
                return
            }
            isServiceRunning = true
            storage = health.storage
            statusMessage = tunnel.isEmpty ? StatusMessage("This Mac only", "仅本机访问") : StatusMessage("Private network access enabled", "已开启私网访问")
            await fetchFeed()
            return
        }
        let launchInfo = await runProcess("/bin/launchctl", args: ["list"])
        var foundRunning = false
        var pidStr = "-"
        let label = agentLabel
        for line in launchInfo.output.components(separatedBy: .newlines) {
            if line.split(separator: "\t").last == Substring(label) {
                let cols = line.split(separator: "\t")
                if let first = cols.first, first != "-" {
                    pidStr = String(first)
                    foundRunning = true
                }
            }
        }

        do {
            let healthURL = URL(string: "\(apiBase)/health")!
            var req = URLRequest(url: healthURL)
            req.timeoutInterval = 2.0
            let (data, resp) = try await URLSession.shared.data(for: req)
            if let http = resp as? HTTPURLResponse, http.statusCode == 200 {
                let health = try JSONDecoder().decode(HealthResponse.self, from: data)
                storage = health.storage
                isServiceRunning = true
                servicePID = pidStr
                statusMessage = StatusMessage("Running on port \(port)", "服务运行中 (端口 \(port))")
                await fetchStats()
                await fetchFeed()
                return
            }
        } catch {
            // Fall through to offline state
        }

        isServiceRunning = foundRunning
        servicePID = pidStr
        storage = nil
        photoStats = nil
        statusMessage = foundRunning ? StatusMessage("Starting or drive offline", "服务启动中或硬盘未挂载") : StatusMessage("Service stopped", "服务已停止")
    }

    private func fetchStats() async {
        guard !apiToken.isEmpty, let url = URL(string: "\(apiBase)/stats") else { return }
        var req = URLRequest(url: url)
        req.timeoutInterval = 2.0
        req.setValue("Bearer \(apiToken)", forHTTPHeaderField: "Authorization")
        if let (data, resp) = try? await URLSession.shared.data(for: req),
           let http = resp as? HTTPURLResponse, http.statusCode == 200,
           let stats = try? JSONDecoder().decode(StatsResponse.self, from: data) {
            storage = stats.storage
            photoStats = stats.photos
        }
    }

    private func controlEmbedded(start: Bool, restart: Bool = false) async {
        guard !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        pairCode = ""
        pairHint = ""
        isServiceRunning = false
        if !start || restart {
            statusMessage = StatusMessage("Stopping…", "正在停止…")
            await embedded.stop()
        }
        if !start { statusMessage = StatusMessage("Stopped", "已停止"); return }
        do {
            try embedded.start(address: tunnel)
            apiToken = embedded.secret
            statusMessage = StatusMessage("Starting web service…", "正在启动网页服务…")
            try? await Task.sleep(for: .milliseconds(900))
            await refreshAll()
        } catch { statusMessage = StatusMessage(error.localizedDescription, error.localizedDescription) }
    }

    func startService() async {
        if standalone { await controlEmbedded(start: true); return }
        isBusy = true
        defer { isBusy = false }
        _ = await runProcess("/bin/launchctl", args: ["load", plistPath])
        try? await Task.sleep(nanoseconds: 1_000_000_000)
        await refreshAll()
    }

    func stopService() async {
        if standalone { await controlEmbedded(start: false); return }
        isBusy = true
        defer { isBusy = false }
        _ = await runProcess("/bin/launchctl", args: ["unload", plistPath])
        try? await Task.sleep(nanoseconds: 600_000_000)
        await refreshAll()
    }

    func restartService() async {
        if standalone { await controlEmbedded(start: true, restart: true); return }
        isBusy = true
        defer { isBusy = false }
        _ = await runProcess("/bin/launchctl", args: ["unload", plistPath])
        try? await Task.sleep(nanoseconds: 500_000_000)
        _ = await runProcess("/bin/launchctl", args: ["load", plistPath])
        try? await Task.sleep(nanoseconds: 1_000_000_000)
        await refreshAll()
    }

    func refreshLogs() {
        outLog = tailFile(outLogPath, maxLines: 120)
        errLog = tailFile(errLogPath, maxLines: 120)
    }

    func clearLogs() {
        for path in [outLogPath, errLogPath] {
            if let handle = FileHandle(forWritingAtPath: path) {
                try? handle.truncate(atOffset: 0)
                try? handle.close()
            }
        }
        refreshLogs()
    }

    func openFolder(_ path: String) {
        let url = URL(fileURLWithPath: path)
        if !FileManager.default.fileExists(atPath: path) {
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
        NSWorkspace.shared.open(url)
    }

    func fetchFeed() async {
        guard !apiToken.isEmpty, let url = URL(string: "\(apiBase)/drop/feed?limit=80") else { return }
        var req = URLRequest(url: url)
        req.timeoutInterval = 2.0
        req.setValue("Bearer \(apiToken)", forHTTPHeaderField: "Authorization")
        if let (data, resp) = try? await URLSession.shared.data(for: req),
           let http = resp as? HTTPURLResponse, http.statusCode == 200,
           let decoded = try? JSONDecoder().decode(TransferFeedResponse.self, from: data) {
            feedItems = decoded.items
        }
    }

    func clearFeed() async {
        guard !apiToken.isEmpty, let url = URL(string: "\(apiBase)/drop/feed") else { return }
        var req = URLRequest(url: url)
        req.httpMethod = "DELETE"
        req.setValue("Bearer \(apiToken)", forHTTPHeaderField: "Authorization")
        if let (_, resp) = try? await URLSession.shared.data(for: req),
           let http = resp as? HTTPURLResponse, http.statusCode == 200 {
            feedItems = []
        }
    }

    func revealInFinder(_ path: String) {
        let url = URL(fileURLWithPath: path)
        if FileManager.default.fileExists(atPath: path) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }

    func copyFeedText(_ item: TransferFeedItem) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(item.content, forType: .string)
        copiedFeedId = item.id
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            if self?.copiedFeedId == item.id { self?.copiedFeedId = nil }
        }
    }

    func copyToken() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(apiToken, forType: .string)
    }

    func pushTextToPhone() async {
        let trimmed = textToSend.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !apiToken.isEmpty else { return }
        guard let url = URL(string: "\(apiBase)/drop/push-text") else { return }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("Bearer \(apiToken)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONEncoder().encode(["content": trimmed])

        if let (_, resp) = try? await URLSession.shared.data(for: req),
           let http = resp as? HTTPURLResponse, http.statusCode == 200 {
            textToSend = ""
            sendToast = StatusMessage("Sent", "已发送")
            await fetchFeed()
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            sendToast = ""
        } else {
            sendToast = StatusMessage("Send failed", "发送失败")
        }
    }

    private func tailFile(_ path: String, maxLines: Int) -> String {
        guard let handle = FileHandle(forReadingAtPath: path) else { return localized("No logs yet", "暂无日志") }
        defer { try? handle.close() }
        let fileSize = handle.seekToEndOfFile()
        let readBytes = min(fileSize, 32_768)
        handle.seek(toFileOffset: fileSize - readBytes)
        let data = handle.readDataToEndOfFile()
        let text = String(data: data, encoding: .utf8) ?? ""
        let lines = text.components(separatedBy: .newlines)
        return lines.suffix(maxLines).joined(separator: "\n")
    }

    private func runProcess(_ launchPath: String, args: [String]) async -> (code: Int32, output: String) {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: launchPath)
                proc.arguments = args
                let pipe = Pipe()
                proc.standardOutput = pipe
                proc.standardError = pipe
                do {
                    try proc.run()
                    proc.waitUntilExit()
                    let data = pipe.fileHandleForReading.readDataToEndOfFile()
                    let out = String(data: data, encoding: .utf8) ?? ""
                    continuation.resume(returning: (proc.terminationStatus, out))
                } catch {
                    continuation.resume(returning: (-1, error.localizedDescription))
                }
            }
        }
    }
}
