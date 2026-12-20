import SwiftUI
import UniformTypeIdentifiers

struct BackupHubView: View {
    @StateObject private var photoService = PhotoBackupService.shared
    @StateObject private var fileService = FileBackupService()

    @State private var showFilePicker = false
    @State private var showFolderPicker = false
    @State private var showTailscaleAlert = false
    @State private var serverStats: StatsResponse?
    @State private var isServerOnline = false
    @State private var isCheckingServer = false

    @Environment(\.openURL) private var openURL

    private var isBusy: Bool {
        photoService.isBackingUp || fileService.isUploading
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    serverStatusCard
                    photoBackupCard
                    fileBackupCard
                }
                .padding()
            }
            .navigationTitle("备份中心")
            .refreshable {
                await refreshServerStatus()
            }
            .task {
                await photoService.refreshQueue()
                await refreshServerStatus()
            }
            .fileImporter(
                isPresented: $showFilePicker,
                allowedContentTypes: [.item],
                allowsMultipleSelection: true
            ) { result in
                if case .success(let urls) = result {
                    Task { await fileService.uploadFiles(fileURLs: urls) }
                }
            }
            .sheet(isPresented: $showFolderPicker) {
                FolderPickerView(selectedPath: $fileService.targetFolder) {
                    showFolderPicker = false
                }
            }
            .alert("未连接到 Mac", isPresented: $showTailscaleAlert) {
                Button("打开 Tailscale") {
                    if let url = URL(string: "tailscale://") {
                        openURL(url)
                    }
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("当前无法访问 Mac 服务端，请确认服务器已启动且网络或 Tailscale 连接正常。")
            }
        }
    }

    private var serverStatusCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Circle()
                    .fill(isServerOnline ? Color.green : Color.red)
                    .frame(width: 9, height: 9)
                Text(isServerOnline ? "Mac 服务端在线" : (isCheckingServer ? "正在检测 Mac 状态..." : "Mac 服务端离线"))
                    .font(.subheadline.bold())
                Spacer()
                if let stats = serverStats {
                    Text("已备份 \(stats.photos.total_records) 张")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if let storage = serverStats?.storage {
                let used = max(0, storage.total_gb - storage.free_gb)
                let ratio = storage.total_gb > 0 ? used / storage.total_gb : 0
                ProgressView(value: ratio)
                    .tint(ratio > 0.9 ? .red : .green)
                HStack {
                    Text("\(URL(fileURLWithPath: storage.volume).lastPathComponent) 可用 \(String(format: "%.1f", storage.free_gb)) GB")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("共 \(String(format: "%.1f", storage.total_gb)) GB")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding()
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
    }

    private var photoBackupCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("相册增量备份", systemImage: "photo.on.rectangle.angled")
                .font(.headline)
                .foregroundStyle(.blue)

            Text(photoService.statusText)
                .font(.subheadline)
                .foregroundStyle(.secondary)

            if photoService.isBackingUp && photoService.totalToBackup > 0 {
                Text("已确认 \(photoService.backedUpCount)/\(photoService.totalToBackup) · 处理中 \(photoService.active) · 失败 \(photoService.failedCount)")
                    .font(.caption.monospacedDigit())
            } else if !photoService.isBackingUp && photoService.remaining > 0 {
                Text("上次队列还有 \(photoService.remaining) 项待核对或上传")
                    .font(.caption)
                Button("重新扫描相册（包含新增照片）") {
                    Task {
                        await photoService.startBackup(rescan: true)
                        await refreshServerStatus()
                    }
                }
                .disabled(isBusy)
            }

            if photoService.isBackingUp && !photoService.backgroundAccepted {
                Text("系统未批准持续后台运行，请保持前台。已提交的上传仍可在后台传输。")
                    .font(.caption).foregroundStyle(.orange)
            }
            if photoService.isBackingUp || photoService.progress > 0 {
                ProgressView(value: photoService.progress)
            }

            HStack(spacing: 10) {
                Button {
                    Task {
                        await photoService.startBackup()
                        await refreshServerStatus()
                    }
                } label: {
                    Label(
                        photoService.isBackingUp ? "正在备份照片..." : (photoService.remaining > 0 ? "继续上次备份" : "立即备份新照片"),
                        systemImage: "arrow.up.circle.fill"
                    )
                    .font(.body.bold())
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                }
                .buttonStyle(.borderedProminent)
                .disabled(isBusy)

                if photoService.isBackingUp {
                    Button("暂停") {
                        photoService.cancelBackup()
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
        .padding()
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
    }

    private var fileBackupCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("任意文件备份（支持多选）", systemImage: "folder.badge.plus")
                .font(.headline)
                .foregroundStyle(.orange)

            Text(fileService.statusText)
                .font(.subheadline)
                .foregroundStyle(.secondary)

            if fileService.isUploading {
                ProgressView(value: fileService.uploadProgress)
                    .tint(.orange)
            }

            HStack {
                Image(systemName: "folder")
                    .foregroundStyle(.orange)
                Text(
                    fileService.targetFolder.isEmpty
                        ? "默认位置：FileBackup/年月"
                        : (fileService.targetFolder == "." ? "目标：DataHub 根目录" : "目标：DataHub/\(fileService.targetFolder)")
                )
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                Spacer()
                if !fileService.targetFolder.isEmpty {
                    Button("默认") {
                        fileService.targetFolder = ""
                    }
                    .font(.caption)
                }
                Button("选择位置") {
                    Task {
                        await triggerWithConnectionCheck {
                            showFolderPicker = true
                        }
                    }
                }
                .font(.caption.bold())
                .disabled(isBusy)
            }
            .padding(.vertical, 2)

            Button {
                Task {
                    await triggerWithConnectionCheck {
                        showFilePicker = true
                    }
                }
            } label: {
                Label(
                    fileService.isUploading ? "正在上传文件..." : "选择文件并备份",
                    systemImage: "doc.badge.arrow.up"
                )
                .font(.body.bold())
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
            }
            .buttonStyle(.borderedProminent)
            .tint(.orange)
            .disabled(isBusy)
        }
        .padding()
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
    }

    private func refreshServerStatus() async {
        isCheckingServer = true
        defer { isCheckingServer = false }
        if let stats = await APIClient.shared.fetchStats() {
            serverStats = stats
            isServerOnline = true
        } else {
            isServerOnline = await APIClient.shared.isServerReachable()
            if !isServerOnline { serverStats = nil }
        }
    }

    private func triggerWithConnectionCheck(_ action: @escaping () async -> Void) async {
        let reachable = await APIClient.shared.isServerReachable()
        if reachable {
            isServerOnline = true
            await action()
        } else {
            isServerOnline = false
            showTailscaleAlert = true
        }
    }
}
