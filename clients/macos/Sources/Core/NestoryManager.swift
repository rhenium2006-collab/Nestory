import AppKit
import Combine
import Foundation

@MainActor
final class NestoryManager: ObservableObject {
    @Published var isServiceRunning = false
    @Published var servicePID: String = "-"
    @Published var storage: StorageInfo?
    @Published var photoStats: PhotoStats?
    @Published var statusMessage: String = "正在检测..."
    @Published var isBusy = false
    @Published var apiToken: String = ""
    @Published var outLog: String = ""
    @Published var errLog: String = ""
    @Published var showToken = false
    @Published var selectedLogTab = 0
    @Published var copiedToast = false
    @Published var textToSend = ""
    @Published var sendToast = ""
    @Published var feedItems: [TransferFeedItem] = []
    @Published var mainTab = 0
    @Published var copiedFeedId: String?

    let embedded = EmbeddedServer()
    var standalone: Bool { embedded.bundled }
    @Published var tunnel = ""
    @Published var candidate: String?
    @Published var pairCode = ""
    @Published var pairHint = ""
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
            pairHint = "一次有效 · 2 分钟后过期"
            Task {
                try? await Task.sleep(for: .seconds(120))
                if pairCode == code { pairCode = ""; pairHint = "配对码已过期，请重新生成" }
            }
        } catch { pairHint = "生成失败，请检查网页服务" }
    }

    let projectRoot: String = {
        let environment = ProcessInfo.processInfo.environment
        if let configured = environment["NESTORY_ROOT"] ?? environment["MACMINIHUB_ROOT"], !configured.isEmpty {
            return configured
        }
        // Resolve from the build checkout independently of the source folder depth.
        var directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        while directory.path != "/" {
            if FileManager.default.fileExists(atPath: directory.appendingPathComponent("server/run.py").path) {
                return directory.path
            }
            directory.deleteLastPathComponent()
        }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Nestory").path
    }()
    private var port: UInt16 { standalone ? embedded.port : legacyPort }
    private let legacyPort = UInt16(ProcessInfo.processInfo.environment["NESTORY_PORT"]
        ?? ProcessInfo.processInfo.environment["MACMINIHUB_PORT"] ?? "") ?? 8000
    private var apiBase: String { "http://127.0.0.1:\(port)/api/v1" }
    var envPath: String { "\(projectRoot)/server/.env" }
    var outLogPath: String { standalone ? embedded.home.appendingPathComponent("server.out.log").path : "\(projectRoot)/data/logs/server.out.log" }
    var errLogPath: String { standalone ? embedded.home.appendingPathComponent("server.err.log").path : "\(projectRoot)/data/logs/server.err.log" }
    private var agentLabel: String {
        let directory = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/LaunchAgents")
        let legacy = "com.junlai.macminihub"
        let current = "com.junlai.nestory"
        if !FileManager.default.fileExists(atPath: directory.appendingPathComponent(current + ".plist").path),
           FileManager.default.fileExists(atPath: directory.appendingPathComponent(legacy + ".plist").path) {
            return legacy
        }
        return current
    }
    var plistPath: String {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/" + agentLabel + ".plist").path
    }
    var dropDirPath: String {
        if standalone { return embedded.home.appendingPathComponent("Shared").path }
        let downloads = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads")
        let legacy = downloads.appendingPathComponent("MacMiniDrop").path
        let current = downloads.appendingPathComponent("NestoryDrop").path
        return !FileManager.default.fileExists(atPath: current) && FileManager.default.fileExists(atPath: legacy)
            ? legacy : current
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
        guard let content = try? String(contentsOfFile: envPath, encoding: .utf8) else { return }
        for line in content.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("API_TOKEN=") {
                apiToken = String(trimmed.dropFirst("API_TOKEN=".count))
            }
        }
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
                if !isBusy && statusMessage != "已停止" { statusMessage = "服务未启动，请检查端口 18765 或日志" }
                return
            }
            var req = URLRequest(url: URL(string: apiBase + "/health")!, timeoutInterval: 2)
            req.setValue("Bearer " + apiToken, forHTTPHeaderField: "Authorization")
            guard let (data, _) = try? await URLSession.shared.data(for: req),
                  let health = try? JSONDecoder().decode(HealthResponse.self, from: data) else {
                isServiceRunning = false
                statusMessage = "等待网页服务启动…"
                return
            }
            isServiceRunning = true
            storage = health.storage
            statusMessage = tunnel.isEmpty ? "仅本机访问" : "已开启私网访问"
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
                statusMessage = "服务运行中 (端口 \(port))"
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
        statusMessage = foundRunning ? "服务启动中或硬盘未挂载" : "服务已停止"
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
            statusMessage = "正在停止…"
            await embedded.stop()
        }
        if !start { statusMessage = "已停止"; return }
        do {
            try embedded.start(address: tunnel)
            apiToken = embedded.secret
            statusMessage = "正在启动网页服务…"
            try? await Task.sleep(for: .milliseconds(900))
            await refreshAll()
        } catch { statusMessage = error.localizedDescription }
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
            sendToast = "已发送"
            await fetchFeed()
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            sendToast = ""
        } else {
            sendToast = "发送失败"
        }
    }

    private func tailFile(_ path: String, maxLines: Int) -> String {
        guard let handle = FileHandle(forReadingAtPath: path) else { return "暂无日志" }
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
