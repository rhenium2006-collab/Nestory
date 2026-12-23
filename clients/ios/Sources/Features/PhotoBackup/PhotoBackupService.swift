import CryptoKit
import Combine
import Foundation
import Photos
import UIKit

struct PhotoCheckRequest: Encodable {
    let device_id: String
    let local_identifiers: [String]
}

struct PhotoCheckResponse: Decodable {
    let missing_identifiers: [String]
    let existing_count: Int
}

private struct ChunkInitBody: Encodable {
    let device_id: String
    let local_identifier: String
    let file_name: String
    let total_size: Int
    let upload_id: String
    let total_chunks: Int
    let taken_at: String?
}

private struct ChunkInitResp: Decodable {
    let upload_id: String
    let uploaded_chunks: [Int]
}

private struct ChunkCompleteBody: Encodable {
    let upload_id: String
}

@MainActor
final class PhotoBackupService: ObservableObject {
    static let shared = PhotoBackupService()
    private init() {}

    @Published var statusText: StatusMessage = StatusMessage("Ready", "准备就绪") {
        didSet { if isBackingUp { runtime.describe(statusText.text) } }
    }
    @Published var isBackingUp: Bool = false
    @Published var progress: Double = 0
    @Published var backedUpCount: Int = 0
    @Published var failedCount: Int = 0
    @Published var totalToBackup: Int = 0

    @Published var backgroundAccepted = false
    private let runtime = BackupRuntime()
    private var cancelledBySystem = false
    private var cancelRequested = false
    private var server = ""
    private var lastError = ""
    private var runID = UUID()

    private func report(_ id: String, _ fraction: Double) {
        guard !cancelRequested, let old = fractions[id], fraction > old else { return }
        fractions[id] = fraction
        updateProgress()
    }
    private var halted = false
    private var fractions: [String: Double] = [:]
    private var exportingVideo = false
    @Published private(set) var remaining = 0
    @Published private(set) var active = 0

    private var scope: String {
        SHA256.hash(data: Data((APIClient.shared.baseURL + "\0" + deviceId).utf8))
            .map { String(format: "%02x", $0) }.joined()
    }

    static func openQueue(scope: String) throws -> BackupQueue {
        let folder = URL.applicationSupportDirectory.appendingPathComponent("PhotoBackup", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        var directory = folder
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try directory.setResourceValues(values)
        return try BackupQueue(file: folder.appendingPathComponent("queue.sqlite"), scope: scope)
    }

    func refreshQueue() async {
        guard !isBackingUp else { return }
        do {
            let count = try await Self.openQueue(scope: scope).count()
            if !isBackingUp { remaining = count }
        } catch { statusText = StatusMessage(error.localizedDescription, error.localizedDescription) }
    }

    private func updateProgress() {
        active = fractions.count
        guard totalToBackup > 0 else { return }
        let work = Double(backedUpCount) + fractions.values.reduce(0, +)
        progress = min(1, work / Double(totalToBackup))
        runtime.update(0.05 + 0.95 * progress)
    }

    private struct ResponseError: LocalizedError {
        let code: Int
        var errorDescription: String? {
            switch code {
            case 401: return localized("Check your API token", "认证失败，请检查 API Token")
            case 403: return localized("Check the Mac server’s drive permissions", "Mac 拒绝访问，请检查服务账户的外接盘权限")
            case 503: return localized("Drive offline or photo folder unavailable", "外接盘未挂载或照片目录不可用")
            case 507: return localized("Not enough space on Mac", "Mac 存储空间不足")
            default: return localized("Server returned HTTP \(code)", "服务器返回 HTTP \(code)")
            }
        }
    }

    private func send(_ request: URLRequest, file: URL? = nil, assetID: String? = nil, part: Int = 0, count: Int = 1) async throws -> Data {
        for attempt in 0...4 {
            guard !cancelRequested else { throw CancellationError() }
            guard server == APIClient.shared.baseURL else { throw URLError(.badURL) }
            do {
                let data: Data
                let code: Int
                if let file, let assetID {
                    data = Data()
                    code = try await PhotoTransfers.shared.upload(request, file: file, continued: runtime.running,
                        receipt: count == 1 ? .init(scope: scope, asset: assetID) : nil) { [weak self] sent in
                        guard let self else { return }
                        let itemProgress = (Double(part) + sent * 0.99) / Double(count)
                        self.report(assetID, 0.15 + 0.84 * itemProgress)
                    }
                } else {
                    let response: URLResponse
                    (data, response) = try await URLSession.shared.data(for: request)
                    code = (response as? HTTPURLResponse)?.statusCode ?? 0
                }
                guard code == 200 else { throw ResponseError(code: code) }
                return data
            } catch {
                let retry: Bool
                if let http = error as? ResponseError {
                    retry = [408, 429, 500, 502, 503, 504].contains(http.code)
                } else if let network = error as? URLError {
                    retry = [.timedOut, .networkConnectionLost, .notConnectedToInternet,
                             .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed,
                             .backgroundSessionWasDisconnected].contains(network.code)
                } else { retry = false }
                guard retry, attempt < 4 else { throw error }
                statusText = StatusMessage("\(error.localizedDescription) · Retrying \(attempt + 1)/4", "\(error.localizedDescription)，正在重试 \(attempt + 1)/4")
                for _ in 0..<(1 << attempt) {
                    guard !cancelRequested else { throw CancellationError() }
                    try await Task.sleep(for: .seconds(1))
                }
            }
        }
        throw URLError(.unknown)
    }

    @concurrent private nonisolated static func sessionID(for file: URL, context: String, size: Int,
        progress: @MainActor @Sendable (Double) throws -> Void) async throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hash = SHA256()
        hash.update(data: Data(context.utf8))
        var bytes = 0
        while let block = try handle.read(upToCount: 1024 * 1024), !block.isEmpty {
            hash.update(data: block)
            bytes += block.count
            if bytes % (16 * 1024 * 1024) == 0 || bytes == size {
                try await progress(Double(bytes) / Double(size))
            }
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }
    private let chunkThreshold = 30 * 1024 * 1024 // 30 MB 以上走分片上传
    private let chunkSize = 4 * 1024 * 1024       // 每片 4 MB

    private var deviceId: String {
        UIDevice.current.identifierForVendor?.uuidString ?? "iphone-unknown"
    }

    func cancelBackup() {
        cancelRequested = true
        PhotoTransfers.shared.cancel()
        statusText = StatusMessage("Pausing after the current read…", "正在暂停，等待当前读取结束…")
    }

    func startBackup(rescan: Bool = false) async {
        guard !isBackingUp else { return }
        runID = UUID()
        isBackingUp = true
        cancelRequested = false
        halted = false
        fractions.removeAll()
        progress = 0
        backedUpCount = 0
        failedCount = 0
        totalToBackup = 0
        lastError = ""
        server = APIClient.shared.baseURL
        cancelledBySystem = false
        var success = false
        defer {
            if cancelRequested {
                let reason = cancelledBySystem ? localized("Background task paused. Unconfirmed items remain queued", "后台任务已暂停，未确认项目保留在队列中") : localized("Paused", "已暂停")
                statusText = StatusMessage("\(reason). Completed: \(backedUpCount). Tap Backup to resume.", "\(reason)，已完成 \(backedUpCount) 项。再次点击备份可续传。")
            }
            runtime.finish(success && !cancelRequested)
            isBackingUp = false
            backgroundAccepted = false
        }

        let authStatus = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        guard authStatus == .authorized || authStatus == .limited else {
            statusText = StatusMessage("Allow photo access in Settings", "请在系统设置中允许访问相册")
            return
        }

        guard !cancelRequested else { return }
        backgroundAccepted = await runtime.begin { [weak self] in
            self?.cancelledBySystem = true
            self?.cancelRequested = true
            self?.backgroundAccepted = false
            self?.statusText = StatusMessage("Background task interrupted. Unconfirmed items remain queued.", "后台执行已中断，保留未确认任务")
            PhotoTransfers.shared.stopImmediateTransfers()
        }
        do {
            statusText = StatusMessage("Checking background uploads…", "正在核对之前提交的后台上传…")
            try await PhotoTransfers.shared.prepare { self.cancelRequested }
            guard server == APIClient.shared.baseURL else { throw URLError(.badURL) }
            let queue = try Self.openQueue(scope: scope)
            remaining = try await queue.count()
            if rescan || remaining == 0 {
                statusText = StatusMessage("Scanning photos…", "正在扫描本地相册…")
                let options = PHFetchOptions()
                options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
                let assets = PHAsset.fetchAssets(with: options)
                var ids: [String] = []
                assets.enumerateObjects { asset, _, _ in ids.append(asset.localIdentifier) }
                guard !cancelRequested else { return }
                try await queue.replace(with: ids)
                remaining = ids.count
            } else {
                try await queue.recover()
            }

            let initial = max(1, remaining)
            var checked = 0
            while !cancelRequested {
                let batch = try await queue.unchecked()
                if batch.isEmpty { break }
                statusText = StatusMessage("Checking queue with Mac: \(checked) checked", "正在与 Mac 核对队列，已检查 \(checked) 项")
                let missing = Set(try await checkMissing(identifiers: batch))
                try await queue.checked(batch, missing: missing)
                checked += batch.count
                remaining -= batch.count - missing.count
                runtime.update(0.05 * Double(checked) / Double(initial))
            }
            guard !cancelRequested else { return }
            totalToBackup = try await queue.count()
            remaining = totalToBackup
            guard totalToBackup > 0 else {
                statusText = StatusMessage("All queued items backed up", "当前队列已全部备份")
                success = true
                progress = 1
                runtime.update(1)
                return
            }

            // Each worker owns one asset until Mac confirms it, then refills its slot.
            await withTaskGroup(of: Void.self) { group in
                for _ in 0..<min(3, totalToBackup) {
                    group.addTask { await self.worker(queue) }
                }
            }
            remaining = try await queue.count()
            if halted || failedCount > 0 {
                statusText = StatusMessage("Confirmed: \(backedUpCount) · Pending: \(remaining). \(lastError)", "已确认 \(backedUpCount) 项，保留 \(remaining) 项。\(lastError)")
            } else if remaining == 0 {
                success = true
                statusText = StatusMessage("Backup complete. Items saved: \(backedUpCount)", "队列已完成，共备份 \(backedUpCount) 项")
            }
        } catch {
            statusText = StatusMessage("\(error.localizedDescription) Tap to resume backup.", "\(error.localizedDescription)。再次点击可继续备份。")
        }
    }

    private func worker(_ queue: BackupQueue) async {
        do {
            while !cancelRequested && !halted {
                guard let id = try await queue.claim() else { return }
                guard !cancelRequested && !halted else { return }
                fractions[id] = 0
                updateProgress()
                defer {
                    fractions[id] = nil
                    updateProgress()
                }
                do {
                    try await uploadWithUnlockRetry(id)
                } catch {
                    guard !cancelRequested && !halted else { return }
                    if error is ResponseError || error is URLError {
                        halted = true
                        lastError = error.localizedDescription
                        return
                    }
                    try await queue.failed(id)
                    failedCount += 1
                    if !halted { lastError = error.localizedDescription }
                    continue
                }
                try await queue.confirm(id)
                backedUpCount += 1
                remaining -= 1
            }
        } catch {
            halted = true
            lastError = error.localizedDescription
        }
    }

    private func uploadWithUnlockRetry(_ id: String) async throws {
        do {
            try await uploadByID(id)
        } catch {
            // A locked library may temporarily hide an asset. Retry the same claim
            // once after unlock, without marking every queued photo as missing.
            guard !UIApplication.shared.isProtectedDataAvailable,
                  !(error is ResponseError), !(error is URLError),
                  !(error is CancellationError) else { throw error }
            statusText = StatusMessage("Unlock your iPhone to read the original", "原片暂时无法读取，解锁 iPhone 后继续")
            while !UIApplication.shared.isProtectedDataAvailable {
                guard !cancelRequested && !halted else { throw CancellationError() }
                try await Task.sleep(for: .seconds(1))
            }
            guard !cancelRequested && !halted else { throw CancellationError() }
            try await uploadByID(id)
        }
    }

    private func uploadByID(_ id: String) async throws {
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject else {
            throw CocoaError(.fileReadNoSuchFile)
        }
        // Avoid exporting several potentially multi-GB videos at once.
        if asset.mediaType == .video {
            while exportingVideo {
                guard !cancelRequested && !halted else { throw CancellationError() }
                try await Task.sleep(for: .milliseconds(250))
            }
            guard !cancelRequested && !halted else { throw CancellationError() }
            exportingVideo = true
            defer { exportingVideo = false }
            try await uploadAsset(asset)
        } else {
            try await uploadAsset(asset)
        }
    }

    private func checkMissing(identifiers: [String]) async throws -> [String] {
        var request = try APIClient.shared.makeRequest(path: "/photos/check", method: "POST")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(
            PhotoCheckRequest(device_id: deviceId, local_identifiers: identifiers)
        )
        let data = try await send(request)
        return try JSONDecoder().decode(PhotoCheckResponse.self, from: data).missing_identifiers
    }

    private func uploadAsset(_ asset: PHAsset) async throws {
        let resources = PHAssetResource.assetResources(for: asset)
        guard let resource = resources.first(where: { $0.type == .photo || $0.type == .video }) ?? resources.first else {
            throw CocoaError(.fileReadNoSuchFile)
        }

        let name = resource.filename ?? (resource.type == .video ? "video.mov" : "photo.heic")
        let tempRawURL = PhotoTransfers.staging.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: tempRawURL) }

        statusText = StatusMessage("Reading original from device or iCloud…", "正在读取原片（可能需要从 iCloud 下载）")
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = true
        let id = asset.localIdentifier
        let generation = runID
        options.progressHandler = { [weak self] fraction in
            Task { @MainActor in
                guard let self, self.runID == generation else { return }
                self.report(id, 0.1 * fraction)
            }
        }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            PHAssetResourceManager.default().writeData(for: resource, toFile: tempRawURL, options: options) { error in
                if let error = error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: ())
                }
            }
        }

        guard !cancelRequested else { throw CancellationError() }
        report(id, 0.1)
        try FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                                              ofItemAtPath: tempRawURL.path)
        let attrs = try FileManager.default.attributesOfItem(atPath: tempRawURL.path)
        let fileSize = (attrs[.size] as? NSNumber)?.intValue ?? 0
        guard fileSize > 0 else { throw CocoaError(.fileReadCorruptFile) }
        let takenAtISO = asset.creationDate.map { ISO8601DateFormatter().string(from: $0) }

        statusText = StatusMessage("Uploading photo…", "正在上传照片")
        if fileSize > chunkThreshold {
            try await uploadChunked(
                rawURL: tempRawURL,
                fileName: name,
                totalSize: fileSize,
                localIdentifier: asset.localIdentifier,
                takenAt: takenAtISO
            )
        } else {
            try await uploadSingle(
                rawURL: tempRawURL,
                fileName: name,
                localIdentifier: asset.localIdentifier,
                takenAt: takenAtISO ?? ""
            )
        }
    }

    @concurrent private nonisolated static func multipart(to url: URL, boundary: String, fields: [String: String],
                                                         fileURL: URL, fileName: String) async throws {
        try MultipartBuilder.buildFile(to: url, boundary: boundary, fields: fields, fileURL: fileURL, fileName: fileName)
    }

    private func uploadSingle(rawURL: URL, fileName: String, localIdentifier: String, takenAt: String) async throws {
        let tempMultipartURL = PhotoTransfers.staging
            .appendingPathComponent(UUID().uuidString + ".multipart")
        defer { try? FileManager.default.removeItem(at: tempMultipartURL) }

        let boundary = "Boundary-\(UUID().uuidString)"
        try await Self.multipart(
            to: tempMultipartURL,
            boundary: boundary,
            fields: [
                "device_id": deviceId,
                "local_identifier": localIdentifier,
                "taken_at": takenAt
            ],
            fileURL: rawURL,
            fileName: fileName
        )

        var request = try APIClient.shared.makeRequest(path: "/photos/upload", method: "POST")
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        do {
            _ = try await send(request, file: tempMultipartURL, assetID: localIdentifier)
        } catch {
            // An interrupted HTTP response does not tell us whether Mac committed the file.
            guard !cancelRequested, error is URLError,
                  let missing = try? await checkMissing(identifiers: [localIdentifier]),
                  missing.isEmpty else { throw error }
        }
    }

    private func uploadChunked(
        rawURL: URL,
        fileName: String,
        totalSize: Int,
        localIdentifier: String,
        takenAt: String?
    ) async throws {
        let totalChunks = max(1, (totalSize + chunkSize - 1) / chunkSize)
        let context = [deviceId, localIdentifier, fileName, takenAt ?? "", String(chunkSize)].joined(separator: "\0")
        statusText = StatusMessage("Checking file to resume upload…", "正在校验大文件以恢复分片")
        let sessionID = try await Self.sessionID(for: rawURL, context: context, size: totalSize) { fraction in
            guard !self.cancelRequested else { throw CancellationError() }
            self.report(localIdentifier, 0.1 + 0.05 * fraction)
        }
        var initReq = try APIClient.shared.makeRequest(path: "/photos/chunk/init", method: "POST")
        initReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
        initReq.httpBody = try JSONEncoder().encode(
            ChunkInitBody(
                device_id: deviceId,
                local_identifier: localIdentifier,
                file_name: fileName,
                total_size: totalSize,
                upload_id: sessionID,
                total_chunks: totalChunks,
                taken_at: takenAt
            )
        )
        let initData = try await send(initReq)
        let sessionInfo = try JSONDecoder().decode(ChunkInitResp.self, from: initData)
        let doneSet = Set(sessionInfo.uploaded_chunks)

        let handle = try FileHandle(forReadingFrom: rawURL)
        defer { try? handle.close() }

        for idx in 0..<totalChunks {
            if cancelRequested { throw CancellationError() }
            if doneSet.contains(idx) { continue }

            try handle.seek(toOffset: UInt64(idx) * UInt64(chunkSize))
            let length = min(chunkSize, totalSize - idx * chunkSize)
            let chunkData = try handle.read(upToCount: length) ?? Data()
            guard chunkData.count == length else { throw CocoaError(.fileReadCorruptFile) }
            let partURL = PhotoTransfers.staging.appendingPathComponent(UUID().uuidString + ".part")
            let mpURL = PhotoTransfers.staging.appendingPathComponent(UUID().uuidString + ".mp")
            defer {
                try? FileManager.default.removeItem(at: partURL)
                try? FileManager.default.removeItem(at: mpURL)
            }
            try chunkData.write(to: partURL, options: .completeFileProtectionUntilFirstUserAuthentication)

            let boundary = "Boundary-\(UUID().uuidString)"
            try await Self.multipart(
                to: mpURL,
                boundary: boundary,
                fields: [
                    "upload_id": sessionInfo.upload_id,
                    "chunk_index": "\(idx)"
                ],
                fileURL: partURL,
                fileName: "chunk_\(idx).part"
            )
            var upReq = try APIClient.shared.makeRequest(path: "/photos/chunk/upload", method: "POST")
            upReq.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
            statusText = StatusMessage("Uploading part \(idx + 1) of \(totalChunks)", "正在上传分片 \(idx + 1)/\(totalChunks)")
            _ = try await send(upReq, file: mpURL, assetID: localIdentifier, part: idx, count: totalChunks)
            report(localIdentifier, 0.15 + 0.84 * Double(idx + 1) / Double(totalChunks))
        }

        var compReq = try APIClient.shared.makeRequest(path: "/photos/chunk/complete", method: "POST")
        compReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
        compReq.httpBody = try JSONEncoder().encode(ChunkCompleteBody(upload_id: sessionInfo.upload_id))
        statusText = StatusMessage("Mac is merging and verifying parts…", "Mac 正在合并并校验分片")
        compReq.timeoutInterval = 600
        do {
            _ = try await send(compReq)
        } catch {
            // A lost response can follow a successful merge and session cleanup.
            guard !cancelRequested,
                  let missing = try? await checkMissing(identifiers: [localIdentifier]),
                  missing.isEmpty else { throw error }
        }
    }
}
