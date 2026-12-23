import SwiftUI

@main
struct NestoryMacApp: App {
    @StateObject private var manager = NestoryManager()
    @Environment(\.openWindow) private var openWindow

    @AppStorage("language") private var language = "en"

    var body: some Scene {
        Window(localized("Nestory Transfers", "Nestory 传输助手"), id: "main") {
            DashboardView(manager: manager)
                .environment(\.locale, Locale(identifier: language))
                .frame(minWidth: 860, minHeight: 580)
        }
        .defaultSize(width: 900, height: 660)

        MenuBarExtra {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Circle()
                        .fill(manager.isServiceRunning ? Color.green : Color.red)
                        .frame(width: 9, height: 9)
                    Text(manager.isServiceRunning ? localized("Nestory is running", "Nestory 运行中") : localized("Nestory is stopped", "Nestory 已停止"))
                        .font(.headline)
                }

                if let storage = manager.storage {
                    Text(localized("\(URL(fileURLWithPath: storage.volume).lastPathComponent) · \(String(format: "%.1f", storage.free_gb)) GB free of \(String(format: "%.1f", storage.total_gb)) GB", "\(URL(fileURLWithPath: storage.volume).lastPathComponent) 可用：\(String(format: "%.1f", storage.free_gb)) GB / \(String(format: "%.1f", storage.total_gb)) GB"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if let stats = manager.photoStats {
                    Text(localized("Backups: \(stats.total_records) · Unique files: \(stats.unique_files)", "已备份：\(stats.total_records) 条（去重 \(stats.unique_files)）"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Divider()

                Button(localized("Open Nestory", "打开 Nestory 传输助手")) {
                    NSApp.activate(ignoringOtherApps: true)
                    openWindow(id: "main")
                }

                if manager.isServiceRunning {
                    Button(localized("Restart service", "重启服务")) { Task { await manager.restartService() } }
                    Button(localized("Stop service", "停止服务")) { Task { await manager.stopService() } }
                } else {
                    Button(localized("Start service", "启动服务")) { Task { await manager.startService() } }
                }

                Divider()

                if !manager.standalone {
                    Button(localized("Open photo backups", "打开照片备份目录")) { manager.openBackupFolder(manager.photoFolder) }
                }
                Button(localized("Open transfer folder", "打开隔空快传目录")) { manager.openFolder(manager.dropDirPath) }

                Divider()

                Button(manager.standalone ? localized("Quit Nestory and stop sharing", "退出 Nestory 并停止网页服务") : localized("Quit and keep service running", "退出界面（不影响后台服务）")) {
                    NSApp.terminate(nil)
                }
            }
            .padding(12)
            .frame(width: 290)
        } label: {
            Image(systemName: manager.isServiceRunning ? "externaldrive.fill.badge.checkmark" : "externaldrive.badge.xmark")
        }
        .menuBarExtraStyle(.window)
    }
}
