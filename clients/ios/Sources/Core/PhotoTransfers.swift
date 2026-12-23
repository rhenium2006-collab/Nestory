import Foundation
import UIKit
import BackgroundTasks

@MainActor
final class BackupAppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String,
                     completionHandler: @escaping () -> Void) {
        guard identifier == PhotoTransfers.identifier else { completionHandler(); return }
        PhotoTransfers.shared.reconnect(completionHandler)
    }
}

@MainActor
final class PhotoTransfers: NSObject, URLSessionTaskDelegate {
    static let shared = PhotoTransfers()
    static let identifier = Bundle.main.bundleIdentifier! + ".photoUploads"
    private var completion: (() -> Void)?
    struct Receipt: Codable {
        let scope: String
        let asset: String
    }
    private var recoveredWrites = 0
    private var finishedEvents = false

    private struct Transfer {
        let task: URLSessionUploadTask
        let isImmediate: Bool
        let continuation: CheckedContinuation<Int, Error>
        let progress: (Double) -> Void
    }
    private var pending: [ObjectIdentifier: Transfer] = [:]
    static let staging = FileManager.default.temporaryDirectory.appendingPathComponent("PhotoBackup", isDirectory: true)

    private lazy var session: URLSession = {
        let config = URLSessionConfiguration.background(withIdentifier: Self.identifier)
        config.httpMaximumConnectionsPerHost = 3
        config.sessionSendsLaunchEvents = true
        config.isDiscretionary = false
        config.timeoutIntervalForRequest = 120
        config.timeoutIntervalForResource = 1800
        return URLSession(configuration: config, delegate: self, delegateQueue: .main)
    }()

    // Background-session requests submitted after leaving the foreground can
    // be deferred. Use the running continued task's execution time for new work.
    private lazy var immediate: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpMaximumConnectionsPerHost = 3
        config.timeoutIntervalForRequest = 90
        config.timeoutIntervalForResource = 600
        return URLSession(configuration: config, delegate: self, delegateQueue: .main)
    }()

    func stopImmediateTransfers() {
        for item in pending.values where item.isImmediate {
            item.task.cancel()
        }
    }

    func reconnect(_ handler: @escaping () -> Void) {
        completion = handler
        _ = session
        finishIfReady()
    }

    func cancel() {
        for transfer in pending.values { transfer.task.cancel() }
    }

    // Let the system finish uploads inherited from an earlier process before
    // reconciling their SQLite rows with the Mac or reclaiming their files.
    func prepare(cancelled: () -> Bool) async throws {
        while true {
            let tasks = await session.allTasks
            if cancelled() {
                for task in tasks { task.cancel() }
                throw CancellationError()
            }
            if tasks.isEmpty && recoveredWrites == 0 { break }
            try await Task.sleep(for: .milliseconds(500))
        }
        let files = FileManager.default
        try files.createDirectory(at: Self.staging, withIntermediateDirectories: true)
        for file in try files.contentsOfDirectory(at: Self.staging, includingPropertiesForKeys: nil) {
            try files.removeItem(at: file)
        }
    }

    func upload(_ request: URLRequest, file: URL, continued: Bool, receipt: Receipt?, progress: @escaping (Double) -> Void) async throws -> Int {
        try await withCheckedThrowingContinuation { continuation in
            let runNow = continued && UIApplication.shared.applicationState == .background
            let task = (runNow ? immediate : session).uploadTask(with: request, fromFile: file)
            if !runNow, let receipt, let json = try? JSONEncoder().encode(receipt) {
                task.taskDescription = String(decoding: json, as: UTF8.self)
            }
            pending[ObjectIdentifier(task)] = Transfer(task: task, isImmediate: runNow, continuation: continuation, progress: progress)
            task.resume()
        }
    }

    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask,
                                didSendBodyData bytesSent: Int64, totalBytesSent: Int64,
                                totalBytesExpectedToSend: Int64) {
        MainActor.assumeIsolated {
            guard let item = pending[ObjectIdentifier(task)], totalBytesExpectedToSend > 0 else { return }
            item.progress(min(1, Double(totalBytesSent) / Double(totalBytesExpectedToSend)))
        }
    }

    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask,
                                didCompleteWithError error: Error?) {
        MainActor.assumeIsolated {
            guard let continuation = pending.removeValue(forKey: ObjectIdentifier(task))?.continuation else {
                // A relaunched app has no suspended Swift continuation. Only a whole-file
                // 200 is final. A successful chunk still needs the Mac merge step.
                guard error == nil, (task.response as? HTTPURLResponse)?.statusCode == 200,
                      let description = task.taskDescription,
                      let receipt = try? JSONDecoder().decode(Receipt.self, from: Data(description.utf8))
                else { return }
                recoveredWrites += 1
                Task { @MainActor in
                    defer {
                        recoveredWrites -= 1
                        finishIfReady()
                    }
                    // On storage errors keep the sending row for the next server check.
                    if let queue = try? PhotoBackupService.openQueue(scope: receipt.scope) {
                        try? await queue.confirmRecoveredUpload(receipt.asset)
                    }
                    await PhotoBackupService.shared.refreshQueue()
                }
                return
            }
            if let error { continuation.resume(throwing: error) }
            else { continuation.resume(returning: (task.response as? HTTPURLResponse)?.statusCode ?? 0) }
        }
    }

    nonisolated func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        MainActor.assumeIsolated {
            finishedEvents = true
            finishIfReady()
        }
    }

    private func finishIfReady() {
        guard finishedEvents, recoveredWrites == 0, let handler = completion else { return }
        finishedEvents = false
        completion = nil
        handler()
    }
}

@MainActor
final class BackupRuntime {
    private let identifier = Bundle.main.bundleIdentifier! + ".backup.photos"
    private var task: BGContinuedProcessingTask?
    var running: Bool { task != nil }
    private var registered = false
    private var expiration: (() -> Void)?
    private var units: Int64 = 0
    private var subtitle = localized("Checking against Mac", "正在与 Mac 比对")

    func describe(_ value: String) {
        guard value != subtitle else { return }
        subtitle = value
        task?.updateTitle(localized("Photo backup", "相册备份"), subtitle: value)
    }

    func begin(expired: @escaping () -> Void) async -> Bool {
        if !registered {
            registered = BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: .main) { job in
                MainActor.assumeIsolated {
                    guard let job = job as? BGContinuedProcessingTask, self.expiration != nil else {
                        job.setTaskCompleted(success: false)
                        return
                    }
                    self.task = job
                    job.updateTitle(localized("Photo backup", "相册备份"), subtitle: self.subtitle)
                    job.progress.totalUnitCount = 1000000000
                    job.progress.completedUnitCount = self.units
                    job.expirationHandler = {
                        Task { @MainActor in
                            guard self.task === job else { return }
                            self.expiration?()
                            self.finish(false)
                        }
                    }
                }
            }
        }
        guard registered else { return false }
        units = 0
        subtitle = localized("Checking against Mac", "正在与 Mac 比对")
        expiration = expired
        let request = BGContinuedProcessingTaskRequest(identifier: identifier, title: localized("Photo backup", "相册备份"), subtitle: localized("Checking against Mac", "正在与 Mac 比对"))
        request.strategy = .fail
        do {
            try await BGTaskScheduler.shared.submitTaskRequest(request)
            return true
        } catch {
            expiration = nil
            return false
        }
    }

    func update(_ fraction: Double) {
        units = max(units, Int64(fraction * 1000000000))
        task?.progress.completedUnitCount = units
    }

    func finish(_ success: Bool) {
        expiration = nil
        if let task {
            if success { task.progress.completedUnitCount = task.progress.totalUnitCount }
            task.setTaskCompleted(success: success)
        }
        else { BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: identifier) }
        task = nil
    }
}
