import SwiftUI
import UIKit

struct DiskBrowserView: View {
    @Environment(\.locale) private var locale
    let initialPath: String

    @State private var items: [DiskItem] = []
    @State private var volumeName: String = localized("Drive", "硬盘")
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var searchText = ""

    @State private var videoPreviewItem: DiskItem?
    @State private var videoPreviewURL: URL?

    @State private var preview: LocalPreview?
    @State private var isDownloading = false

    @State private var showNewFolderAlert = false
    @State private var newFolderName = ""

    @State private var renameTarget: DiskItem?
    @State private var renameText = ""

    init(path: String = "") {
        self.initialPath = path
    }

    private var filteredItems: [DiskItem] {
        guard !searchText.isEmpty else { return items }
        return items.filter { $0.name.localizedCaseInsensitiveContains(searchText) }
    }

    var body: some View {
        if initialPath.isEmpty {
            NavigationStack {
                folderContent
            }
        } else {
            folderContent
        }
    }

    private var folderContent: some View {
        List {
            if isLoading && items.isEmpty {
                HStack {
                    Spacer()
                    ProgressView(localized("Loading drive…", "正在读取硬盘目录..."))
                    Spacer()
                }
                .padding(.vertical, 32)
            } else if let error = errorMessage {
                VStack(alignment: .leading, spacing: 10) {
                    Label(localized("Cannot open folder", "无法读取目录"), systemImage: "exclamationmark.triangle.fill")
                        .font(.headline)
                        .foregroundStyle(.orange)
                    Text(error)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Button(localized("Retry", "重试")) {
                        Task { await loadDirectory() }
                    }
                    .buttonStyle(.borderedProminent)
                }
                .padding(.vertical, 12)
            } else if filteredItems.isEmpty {
                Text(searchText.isEmpty ? localized("This folder is empty", "当前文件夹为空") : localized("No matching files", "没有匹配的文件"))
                    .foregroundStyle(.secondary)
            } else {
                ForEach(filteredItems) { item in
                    rowView(for: item)
                        .contextMenu {
                            Button {
                                renameTarget = item
                                renameText = item.name
                            } label: {
                                Label(localized("Rename", "重命名"), systemImage: "pencil")
                            }

                            Button(role: .destructive) {
                                Task { await deleteItem(item) }
                            } label: {
                                Label(localized("Delete", "删除"), systemImage: "trash")
                            }
                        }
                }
            }
        }
        .navigationTitle(initialPath.isEmpty ? volumeName : (initialPath as NSString).lastPathComponent)
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $searchText, prompt: localized("Search this folder", "搜索当前目录"))
        .refreshable {
            await loadDirectory()
        }
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if isDownloading {
                    ProgressView()
                }
                Button {
                    newFolderName = ""
                    showNewFolderAlert = true
                } label: {
                    Image(systemName: "folder.badge.plus")
                }
                Button {
                    Task { await loadDirectory() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
            }
        }
        .task {
            if items.isEmpty {
                await loadDirectory()
            }
        }
        .alert(localized("New folder", "新建文件夹"), isPresented: $showNewFolderAlert) {
            TextField(localized("Folder name", "文件夹名称"), text: $newFolderName)
            Button(localized("Create", "创建")) {
                Task { await createNewFolder() }
            }
            Button(localized("Cancel", "取消"), role: .cancel) {}
        }
        .alert(localized("Rename", "重命名"), isPresented: Binding(
            get: { renameTarget != nil },
            set: { if !$0 { renameTarget = nil } }
        )) {
            TextField(localized("New name", "新名称"), text: $renameText)
            Button(localized("OK", "确定")) {
                if let target = renameTarget {
                    Task { await performRename(target) }
                }
            }
            Button(localized("Cancel", "取消"), role: .cancel) { renameTarget = nil }
        }
        .sheet(item: $videoPreviewItem) { item in
            if let url = videoPreviewURL {
                VideoStreamPlayerView(
                    title: item.name,
                    url: url,
                    token: APIClient.shared.apiToken
                )
                .presentationDragIndicator(.visible)
            }
        }
        .sheet(item: $preview) { file in
            LocalFilePreview(url: file.url)
                .presentationDragIndicator(.visible)
        }
    }

    @ViewBuilder
    private func rowView(for item: DiskItem) -> some View {
        if item.is_dir {
            NavigationLink {
                DiskBrowserView(path: item.relative_path)
            } label: {
                DiskItemRow(item: item)
            }
        } else {
            Button {
                Task { await openFile(item) }
            } label: {
                DiskItemRow(item: item)
            }
            .foregroundStyle(.primary)
        }
    }

    private func loadDirectory() async {
        if let cached = DiskBrowserService.shared.cachedBrowse(path: initialPath) {
            volumeName = cached.volume_name
            items = cached.items
        }
        isLoading = items.isEmpty
        errorMessage = nil
        defer { isLoading = false }
        do {
            let resp = try await DiskBrowserService.shared.browse(path: initialPath)
            volumeName = resp.volume_name
            items = resp.items
        } catch {
            if items.isEmpty {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func openFile(_ item: DiskItem) async {
        if item.is_video {
            do {
                videoPreviewURL = try DiskBrowserService.shared.rawFileURL(path: item.relative_path)
                videoPreviewItem = item
            } catch {
                errorMessage = localized("Cannot play video: \(error.localizedDescription)", "无法播放视频：\(error.localizedDescription)")
            }
            return
        }

        isDownloading = true
        defer { isDownloading = false }
        do {
            let localURL = try await DiskBrowserService.shared.downloadToTempFile(item: item)
            preview = LocalPreview(url: localURL)
        } catch {
            errorMessage = localized("Cannot preview file: \(error.localizedDescription)", "预览文件失败：\(error.localizedDescription)")
        }
    }

    private func createNewFolder() async {
        let trimmed = newFolderName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        do {
            try await DiskBrowserService.shared.createFolder(parentPath: initialPath, name: trimmed)
            await loadDirectory()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func performRename(_ item: DiskItem) async {
        let trimmed = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
        renameTarget = nil
        guard !trimmed.isEmpty, trimmed != item.name else { return }
        do {
            try await DiskBrowserService.shared.renameItem(path: item.relative_path, newName: trimmed, parentPath: initialPath)
            await loadDirectory()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func deleteItem(_ item: DiskItem) async {
        do {
            try await DiskBrowserService.shared.deleteItem(path: item.relative_path, parentPath: initialPath)
            await loadDirectory()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

private struct DiskItemRow: View {
    @Environment(\.locale) private var locale
    let item: DiskItem

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: item.systemIcon)
                .font(.title3)
                .foregroundStyle(item.is_dir ? .blue : .secondary)
                .frame(width: 28)

            VStack(alignment: .leading, spacing: 3) {
                Text(item.name)
                    .font(.body)
                    .lineLimit(1)
                Text(item.formattedSize)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}
