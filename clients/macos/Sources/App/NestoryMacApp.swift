import SwiftUI

@main
struct NestoryMacApp: App {
    @StateObject private var manager = NestoryManager()
    @Environment(\.openWindow) private var openWindow

    var body: some Scene {
        Window("Nestory 传输助手", id: "main") {
            DashboardView(manager: manager)
                .frame(minWidth: 760, minHeight: 580)
        }
        .defaultSize(width: 840, height: 660)

        MenuBarExtra {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Circle()
                        .fill(manager.isServiceRunning ? Color.green : Color.red)
                        .frame(width: 9, height: 9)
                    Text(manager.isServiceRunning ? "Nestory 运行中" : "Nestory 已停止")
                        .font(.headline)
                }

                if let storage = manager.storage {
                    Text("\(URL(fileURLWithPath: storage.volume).lastPathComponent) 可用：\(String(format: "%.1f", storage.free_gb)) GB / \(String(format: "%.1f", storage.total_gb)) GB")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if let stats = manager.photoStats {
                    Text("已备份：\(stats.total_records) 条（去重 \(stats.unique_files)）")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Divider()

                Button("打开 Nestory 传输助手") {
                    NSApp.activate(ignoringOtherApps: true)
                    openWindow(id: "main")
                }

                if manager.isServiceRunning {
                    Button("重启服务") { Task { await manager.restartService() } }
                    Button("停止服务") { Task { await manager.stopService() } }
                } else {
                    Button("启动服务") { Task { await manager.startService() } }
                }

                Divider()

                if !manager.standalone {
                    Button("打开照片备份目录") { manager.openFolder("/Volumes/DataHub/PhotoBackup") }
                }
                Button("打开隔空快传目录") { manager.openFolder(manager.dropDirPath) }

                Divider()

                Button(manager.standalone ? "退出 Nestory 并停止网页服务" : "退出界面（不影响后台服务）") {
                    NSApp.terminate(nil)
                }
            }
            .padding(12)
            .frame(width: 240)
        } label: {
            Image(systemName: manager.isServiceRunning ? "externaldrive.fill.badge.checkmark" : "externaldrive.badge.xmark")
        }
        .menuBarExtraStyle(.window)
    }
}
