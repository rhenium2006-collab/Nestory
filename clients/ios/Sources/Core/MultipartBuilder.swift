import Foundation

enum MultipartBuilder {
    nonisolated static func buildFile(
        to destination: URL,
        boundary: String,
        fields: [String: String],
        fileURL: URL,
        fileName: String
    ) throws {
        guard FileManager.default.createFile(atPath: destination.path, contents: nil,
                                             attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        let handle = try FileHandle(forWritingTo: destination)
        defer { try? handle.close() }

        for (key, value) in fields where !value.isEmpty {
            var part = "--\(boundary)\r\n"
            part += "Content-Disposition: form-data; name=\"\(key)\"\r\n\r\n"
            part += "\(value)\r\n"
            try handle.write(contentsOf: Data(part.utf8))
        }

        var fileHeader = "--\(boundary)\r\n"
        fileHeader += "Content-Disposition: form-data; name=\"file\"; filename=\"\(fileName)\"\r\n"
        fileHeader += "Content-Type: application/octet-stream\r\n\r\n"
        try handle.write(contentsOf: Data(fileHeader.utf8))

        let input = try FileHandle(forReadingFrom: fileURL)
        defer { try? input.close() }
        while let chunk = try input.read(upToCount: 1024 * 1024), !chunk.isEmpty {
            try handle.write(contentsOf: chunk)
        }

        try handle.write(contentsOf: Data("\r\n--\(boundary)--\r\n".utf8))
    }
}
