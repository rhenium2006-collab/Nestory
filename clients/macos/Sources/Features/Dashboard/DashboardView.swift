import SwiftUI

struct DashboardView: View {
    @ObservedObject var manager: NestoryManager

    var body: some View {
        VStack(spacing: 0) {
            topBar
            Divider()
            if manager.standalone && manager.mainTab == 2 {
                WebConnectionView(manager: manager)
            } else if manager.mainTab == 0 {
                transferAssistantView
            } else {
                serviceControlView
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var topBar: some View {
        HStack(spacing: 12) {
            HStack(spacing: 8) {
                Circle()
                    .fill(manager.isServiceRunning ? Color.green : Color.red)
                    .frame(width: 9, height: 9)
                Text("Nestory")
                    .font(.headline)
                if let storage = manager.storage {
                    Text("· \(URL(fileURLWithPath: storage.volume).lastPathComponent) 可用 \(String(format: "%.1f", storage.free_gb)) GB")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer()

            Picker("", selection: $manager.mainTab) {
                if manager.standalone { Text("网页连接").tag(2) }
                Text("传输助手").tag(0)
                Text("服务与日志").tag(1)
            }
            .pickerStyle(.segmented)
            .frame(width: manager.standalone ? 280 : 230)

            Spacer()

            HStack(spacing: 6) {
                if manager.isServiceRunning {
                    Button("重启") { Task { await manager.restartService() } }
                        .disabled(manager.isBusy)
                } else {
                    Button("启动服务") { Task { await manager.startService() } }
                        .buttonStyle(.borderedProminent)
                        .disabled(manager.isBusy)
                }
                Button {
                    Task { await manager.refreshAll() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .help("刷新")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Color(nsColor: .controlBackgroundColor))
    }

    // MARK: - 微信文件传输助手界面
    private var transferAssistantView: some View {
        VStack(spacing: 0) {
            HStack {
                Label("手机操作与传输记录（实时同步）", systemImage: "bubble.left.and.bubble.right.fill")
                    .font(.subheadline.bold())
                    .foregroundStyle(.secondary)
                Spacer()
                if !manager.feedItems.isEmpty {
                    Button("清空记录") {
                        Task { await manager.clearFeed() }
                    }
                    .font(.caption)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(Color(nsColor: .windowBackgroundColor))

            ScrollViewReader { proxy in
                ScrollView {
                    if manager.feedItems.isEmpty {
                        VStack(spacing: 12) {
                            Image(systemName: "tray")
                                .font(.system(size: 40))
                                .foregroundStyle(.tertiary)
                            Text("暂无传输与操作记录")
                                .font(.headline)
                                .foregroundStyle(.secondary)
                            Text(manager.standalone ? "手机在网页发送的文件和文字会出现在这里。把文件放进共享文件夹，手机就能下载。" : "手机端的传输和备份记录会显示在这里。")
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                                .multilineTextAlignment(.center)
                                .frame(maxWidth: 380)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.top, 90)
                    } else {
                        LazyVStack(spacing: 12) {
                            ForEach(manager.feedItems) { item in
                                FeedBubbleRow(item: item, manager: manager)
                                    .id(item.id)
                            }
                        }
                        .padding(16)
                    }
                }
                .onChange(of: manager.feedItems.last?.id) { _, lastId in
                    if let lastId {
                        withAnimation {
                            proxy.scrollTo(lastId, anchor: .bottom)
                        }
                    }
                }
            }

            Divider()

            HStack(spacing: 10) {
                TextField("输入要发给手机的文字或链接，按回车发送...", text: $manager.textToSend)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit {
                        Task { await manager.pushTextToPhone() }
                    }
                Button(manager.sendToast.isEmpty ? "发送给手机" : manager.sendToast) {
                    Task { await manager.pushTextToPhone() }
                }
                .buttonStyle(.borderedProminent)
                .disabled(!manager.isServiceRunning || manager.textToSend.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(14)
            .background(Color(nsColor: .controlBackgroundColor))
        }
    }

    // MARK: - 服务与日志界面
    private var serviceControlView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                headerCard
                if !manager.standalone {
                    HStack(alignment: .top, spacing: 16) {
                        storageCard
                        statsCard
                    }
                    quickActionsCard
                    tokenCard
                }
                logsCard
            }
            .padding(20)
        }
    }

    private var headerCard: some View {
        HStack(spacing: 14) {
            Image(systemName: manager.isServiceRunning ? "server.rack" : "exclamationmark.triangle")
                .font(.system(size: 32))
                .foregroundStyle(manager.isServiceRunning ? .green : .orange)
                .frame(width: 48, height: 48)
                .background(Color.secondary.opacity(0.1))
                .clipShape(RoundedRectangle(cornerRadius: 12))

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text("Mac 私有云服务")
                        .font(.title2.bold())
                    Text(manager.isServiceRunning ? "运行中" : "已停止")
                        .font(.caption.bold())
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background((manager.isServiceRunning ? Color.green : Color.red).opacity(0.15))
                        .foregroundStyle(manager.isServiceRunning ? .green : .red)
                        .clipShape(Capsule())
                }
                Text("\(manager.statusMessage)  ·  PID: \(manager.servicePID)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            HStack(spacing: 8) {
                if manager.isServiceRunning {
                    Button("重启") { Task { await manager.restartService() } }
                        .disabled(manager.isBusy)
                    Button("停止") { Task { await manager.stopService() } }
                        .disabled(manager.isBusy)
                } else {
                    Button("启动服务") { Task { await manager.startService() } }
                        .buttonStyle(.borderedProminent)
                        .disabled(manager.isBusy)
                }
            }
        }
        .padding(16)
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private var storageCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("外接硬盘 (DataHub)", systemImage: "externaldrive.connected.to.line.below")
                .font(.headline)

            if let storage = manager.storage {
                let used = max(0, storage.total_gb - storage.free_gb)
                let ratio = storage.total_gb > 0 ? used / storage.total_gb : 0
                ProgressView(value: ratio)
                    .tint(ratio > 0.9 ? .red : .blue)
                HStack {
                    Text("可用 \(String(format: "%.1f", storage.free_gb)) GB")
                        .font(.subheadline.bold())
                    Spacer()
                    Text("总容量 \(String(format: "%.1f", storage.total_gb)) GB")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else {
                Text("未检测到硬盘或服务未运行")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private var statsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("备份统计", systemImage: "photo.on.rectangle.angled")
                .font(.headline)

            if let stats = manager.photoStats {
                HStack(spacing: 20) {
                    VStack(alignment: .leading) {
                        Text("\(stats.total_records)")
                            .font(.title2.bold())
                        Text("索引记录")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    VStack(alignment: .leading) {
                        Text("\(stats.unique_files)")
                            .font(.title2.bold())
                        Text("去重文件")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    VStack(alignment: .leading) {
                        Text("\(String(format: "%.2f", stats.indexed_size_gb)) GB")
                            .font(.title2.bold())
                        Text("已备份体积")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            } else {
                Text("启动服务后显示统计")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private var quickActionsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("快捷打开目录", systemImage: "folder")
                .font(.headline)
            HStack(spacing: 10) {
                Button("照片备份 (PhotoBackup)") {
                    manager.openFolder("/Volumes/DataHub/PhotoBackup")
                }
                Button("文件备份 (FileBackup)") {
                    manager.openFolder("/Volumes/DataHub/FileBackup")
                }
                Button("隔空快传文件夹") {
                    manager.openFolder(manager.dropDirPath)
                }
                Button("项目目录 (Nestory)") {
                    manager.openFolder(manager.projectRoot)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private var tokenCard: some View {
        HStack {
            Label("iOS 客户端 Token", systemImage: "key.fill")
                .font(.headline)
            Spacer()
            Text(manager.showToken ? manager.apiToken : String(repeating: "•", count: max(8, min(24, manager.apiToken.count))))
                .font(.system(.body, design: .monospaced))
                .foregroundStyle(.secondary)
            Button(manager.showToken ? "隐藏" : "显示") {
                manager.showToken.toggle()
            }
            Button {
                manager.copyToken()
                manager.copiedToast = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                    manager.copiedToast = false
                }
            } label: {
                Image(systemName: manager.copiedToast ? "checkmark" : "doc.on.doc")
            }
            .help("复制 Token")
        }
        .padding(16)
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private var logsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("运行日志", systemImage: "doc.text.magnifyingglass")
                    .font(.headline)
                Picker("", selection: $manager.selectedLogTab) {
                    Text("错误日志 (err)").tag(0)
                    Text("输出日志 (out)").tag(1)
                }
                .pickerStyle(.segmented)
                .frame(width: 240)
                Spacer()
                Button("刷新日志") { manager.refreshLogs() }
                Button("清空日志") { manager.clearLogs() }
            }

            ScrollView {
                Text(manager.selectedLogTab == 0 ? manager.errLog : manager.outLog)
                    .font(.system(size: 11, design: .monospaced))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
                    .padding(8)
            }
            .frame(height: 150)
            .background(Color(nsColor: .textBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 8))
        }
        .padding(16)
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }
}
