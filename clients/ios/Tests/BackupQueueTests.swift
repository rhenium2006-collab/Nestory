import Foundation

@main
struct BackupQueueTests {
    static func main() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("queue.sqlite")
        let ids = (0..<403).map { "图片/\($0)" }
        do {
            let queue = try BackupQueue(file: file, scope: "A")
            try await queue.replace(with: ids + [ids[0]])
            let page = try await queue.unchecked()
            precondition(page == Array(ids.prefix(200)))
            try await queue.checked(page, missing: Set(ids.prefix(5)))
        }
        let queue = try BackupQueue(file: file, scope: "A")
        try await queue.recover()
        let second = try await queue.unchecked()
        precondition(second == Array(ids[200..<400]))
        try await queue.checked(second, missing: [])
        let third = try await queue.unchecked()
        precondition(third == Array(ids.suffix(3)))
        try await queue.checked(third, missing: [])
        let other = try BackupQueue(file: file, scope: "B")
        try await other.replace(with: ["other"])
        async let one = queue.claim()
        async let two = queue.claim()
        async let three = queue.claim()
        let claimed = try await [one, two, three].compactMap { $0 }
        precondition(Set(claimed) == Set(ids.prefix(3)))
        try await queue.confirm(ids[0])
        try await queue.failed(ids[1])
        // No callback for the third task: Mac saved it before the app terminated.
        let restart = try BackupQueue(file: file, scope: "A")
        try await restart.recover()
        let uncertain = try await restart.unchecked()
        precondition(uncertain == [ids[1], ids[2]])
        try await restart.checked(uncertain, missing: [ids[1]])
        var remaining: [String] = []
        while let id = try await restart.claim() {
            remaining.append(id)
            try await restart.confirm(id)
        }
        precondition(remaining == [ids[1], ids[3], ids[4]])
        let count = try await restart.count()
        let isolated = try await other.unchecked()
        precondition(count == 0 && isolated == ["other"])
        // Delayed callbacks must not delete rows from a new scan.
        try await restart.replace(with: ["asset"])
        try await restart.confirmRecoveredUpload("asset")
        let pending = try await restart.unchecked()
        precondition(pending == ["asset"])
        try await restart.checked(pending, missing: ["asset"])
        let current = try await restart.claim()
        precondition(current == "asset")
        try await restart.confirmRecoveredUpload("asset")
        let cleaned = try await restart.count()
        precondition(cleaned == 0)
        print("PASS: paging, interruption, concurrent claims, confirmations, retry, isolation")
    }
}
