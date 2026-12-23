import Combine
import Foundation
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class DropService: ObservableObject {
    @Published var statusText: StatusMessage = ""
    @Published var isSending: Bool = false
    @Published var feedItems: [TransferFeedItem] = []

    func fetchFeed() async {
        do {
            var req = try APIClient.shared.makeRequest(path: "/drop/feed?limit=80", method: "GET")
            req.timeoutInterval = 3
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard (resp as? HTTPURLResponse)?.statusCode == 200 else { return }
            let decoded = try JSONDecoder().decode(TransferFeedResponse.self, from: data)
            feedItems = decoded.items
        } catch {
            // Keep existing items on transient failure
        }
    }

    func clearFeed() async {
        do {
            let req = try APIClient.shared.makeRequest(path: "/drop/feed", method: "DELETE")
            let (_, resp) = try await URLSession.shared.data(for: req)
            if (resp as? HTTPURLResponse)?.statusCode == 200 {
                feedItems = []
            }
        } catch {}
    }

    func sendText(_ text: String) async -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isSending else { return false }
        isSending = true
        defer { isSending = false }

        do {
            var request = try APIClient.shared.makeRequest(path: "/drop/send-text", method: "POST")
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(["content": trimmed])
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                let code = (response as? HTTPURLResponse)?.statusCode ?? -1
                statusText = .serverError(data, code: code)
                return false
            }
            statusText = ""
            await fetchFeed()
            return true
        } catch {
            statusText = StatusMessage("Send failed: \(error.localizedDescription)", "发送失败：\(error.localizedDescription)")
            return false
        }
    }

    func sendPhotos(items: [PhotosPickerItem]) async {
        guard !items.isEmpty, !isSending else { return }
        isSending = true
        defer { isSending = false }

        for (index, item) in items.enumerated() {
            statusText = StatusMessage("Sending \(index + 1) of \(items.count)…", "正在发送第 \(index + 1)/\(items.count) 项...")
            do {
                guard let data = try await item.loadTransferable(type: Data.self) else { continue }
                let ext = item.supportedContentTypes.first?.preferredFilenameExtension ?? "jpg"
                let fileName = "Drop_\(Int(Date().timeIntervalSince1970))_\(index + 1).\(ext)"

                let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent(fileName)
                defer { try? FileManager.default.removeItem(at: tempURL) }
                try data.write(to: tempURL)

                try await uploadToDrop(fileURL: tempURL, fileName: fileName)
            } catch {
                statusText = StatusMessage("Send failed: \(error.localizedDescription)", "发送失败：\(error.localizedDescription)")
                return
            }
        }
        statusText = ""
        await fetchFeed()
    }

    func sendFile(fileURL: URL) async {
        guard !isSending else { return }
        isSending = true
        defer { isSending = false }

        let accessing = fileURL.startAccessingSecurityScopedResource()
        defer { if accessing { fileURL.stopAccessingSecurityScopedResource() } }

        statusText = StatusMessage("Sending \(fileURL.lastPathComponent)…", "正在发送：\(fileURL.lastPathComponent)...")
        do {
            try await uploadToDrop(fileURL: fileURL, fileName: fileURL.lastPathComponent)
            statusText = ""
            await fetchFeed()
        } catch {
            statusText = StatusMessage("Send failed: \(error.localizedDescription)", "发送失败：\(error.localizedDescription)")
        }
    }

    private func uploadToDrop(fileURL: URL, fileName: String) async throws {
        let tempMultipartURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString + ".multipart")
        defer { try? FileManager.default.removeItem(at: tempMultipartURL) }

        let boundary = "Boundary-\(UUID().uuidString)"
        try MultipartBuilder.buildFile(
            to: tempMultipartURL,
            boundary: boundary,
            fields: [:],
            fileURL: fileURL,
            fileName: fileName
        )

        var request = try APIClient.shared.makeRequest(path: "/drop/send", method: "POST")
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        let (data, response) = try await URLSession.shared.upload(for: request, fromFile: tempMultipartURL)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? -1
            let body = StatusMessage.serverError(data, code: code).text
            throw NSError(domain: "DropError", code: code, userInfo: [NSLocalizedDescriptionKey: body])
        }
    }
}
