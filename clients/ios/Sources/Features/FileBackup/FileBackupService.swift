import Combine
import Foundation

private final class UploadProgressDelegate: NSObject, URLSessionTaskDelegate {
    let onProgress: @Sendable (Double) -> Void

    init(onProgress: @escaping @Sendable (Double) -> Void) {
        self.onProgress = onProgress
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didSendBodyData bytesSent: Int64,
        totalBytesSent: Int64,
        totalBytesExpectedToSend: Int64
    ) {
        guard totalBytesExpectedToSend > 0 else { return }
        onProgress(Double(totalBytesSent) / Double(totalBytesExpectedToSend))
    }
}

@MainActor
final class FileBackupService: ObservableObject {
    private static let targetFolderKey = "file_backup_target_folder"

    @Published var statusText: StatusMessage = StatusMessage("Select files to back up to your Mac", "选择一个或多个文件备份到 Mac")
    @Published var isUploading: Bool = false
    @Published var uploadProgress: Double = 0
    @Published var targetFolder: String = UserDefaults.standard.string(forKey: FileBackupService.targetFolderKey) ?? "" {
        didSet {
            UserDefaults.standard.set(targetFolder, forKey: Self.targetFolderKey)
        }
    }

    func uploadFiles(fileURLs: [URL]) async {
        guard !fileURLs.isEmpty, !isUploading else { return }
        isUploading = true
        uploadProgress = 0
        defer { isUploading = false }

        var successCount = 0
        var failCount = 0
        let total = fileURLs.count
        let trimmedTarget = targetFolder.trimmingCharacters(in: .whitespacesAndNewlines)

        for (index, fileURL) in fileURLs.enumerated() {
            let accessing = fileURL.startAccessingSecurityScopedResource()
            defer {
                if accessing { fileURL.stopAccessingSecurityScopedResource() }
            }

            let tempMultipartURL = FileManager.default.temporaryDirectory
                .appendingPathComponent(UUID().uuidString + ".multipart")
            defer { try? FileManager.default.removeItem(at: tempMultipartURL) }

            do {
                statusText = total > 1
                    ? StatusMessage("Uploading \(index + 1) of \(total): \(fileURL.lastPathComponent)…", "正在上传 (\(index + 1)/\(total))：\(fileURL.lastPathComponent)...")
                    : StatusMessage("Uploading \(fileURL.lastPathComponent)…", "正在上传：\(fileURL.lastPathComponent)...")
                uploadProgress = 0

                let boundary = "Boundary-\(UUID().uuidString)"
                var fields: [String: String] = [:]
                if !trimmedTarget.isEmpty {
                    fields["target_dir"] = trimmedTarget
                }
                try MultipartBuilder.buildFile(
                    to: tempMultipartURL,
                    boundary: boundary,
                    fields: fields,
                    fileURL: fileURL,
                    fileName: fileURL.lastPathComponent
                )

                var request = try APIClient.shared.makeRequest(path: "/files/upload", method: "POST")
                request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")

                let delegate = UploadProgressDelegate { [weak self] pct in
                    Task { @MainActor [weak self] in
                        self?.uploadProgress = (Double(index) + pct) / Double(total)
                    }
                }
                let session = URLSession(configuration: .default, delegate: delegate, delegateQueue: nil)
                defer { session.finishTasksAndInvalidate() }

                let (data, response) = try await session.upload(for: request, fromFile: tempMultipartURL)
                guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                    let code = (response as? HTTPURLResponse)?.statusCode ?? -1
                    statusText = .serverError(data, code: code)
                    failCount += 1
                    continue
                }
                successCount += 1
            } catch {
                failCount += 1
                statusText = StatusMessage("Upload failed: \(error.localizedDescription)", "上传出错：\(error.localizedDescription)")
            }
        }

        uploadProgress = 1.0
        let destDisplay = trimmedTarget.isEmpty
            ? localized("default folder", "默认文件夹")
            : (trimmedTarget == "." ? localized("drive root", "硬盘根目录") : "/\(trimmedTarget)")
        if failCount == 0 {
            statusText = total > 1
                ? StatusMessage("Saved \(successCount) files to \(destDisplay)", "批量备份完成！共 \(successCount) 个文件已存至 \(destDisplay)")
                : StatusMessage("Saved to \(destDisplay)", "上传成功！已存至 \(destDisplay)")
        } else {
            statusText = StatusMessage("Succeeded: \(successCount) · Failed: \(failCount)", "完成：成功 \(successCount) 个，失败 \(failCount) 个")
        }
    }
}
