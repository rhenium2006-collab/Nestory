import SwiftUI

struct FolderPickerView: View {
    @Binding var selectedPath: String
    let currentPath: String
    let onDone: () -> Void

    @State private var folders: [DiskItem] = []
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var showNewFolderAlert = false
    @State private var newFolderName = ""

    init(selectedPath: Binding<String>, currentPath: String = "", onDone: @escaping () -> Void) {
        self._selectedPath = selectedPath
        self.currentPath = currentPath
        self.onDone = onDone
    }

    var body: some View {
        if currentPath.isEmpty {
            NavigationStack {
                content
            }
        } else {
            content
        }
    }

    private var content: some View {
        List {
            Section {
                Button {
                    selectedPath = currentPath.isEmpty ? "." : currentPath
                    onDone()
                } label: {
                    Label(
                        currentPath.isEmpty ? "选择根目录 (DataHub)" : "备份到当前文件夹：\(currentPath)",
                        systemImage: "checkmark.circle.fill"
                    )
                    .font(.body.bold())
                    .foregroundStyle(.blue)
                }

                if currentPath.isEmpty && !selectedPath.isEmpty {
                    Button(role: .destructive) {
                        selectedPath = ""
                        onDone()
                    } label: {
                        Label("恢复默认位置 (FileBackup/年月)", systemImage: "arrow.uturn.backward")
                    }
                }
            }

            Section("子文件夹") {
                if isLoading && folders.isEmpty {
                    HStack {
                        Spacer()
                        ProgressView("正在读取目录...")
                        Spacer()
                    }
                } else if let error = errorMessage {
                    Text(error)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else if folders.isEmpty {
                    Text("没有子文件夹")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(folders) { folder in
                        NavigationLink {
                            FolderPickerView(
                                selectedPath: $selectedPath,
                                currentPath: folder.relative_path,
                                onDone: onDone
                            )
                        } label: {
                            Label(folder.name, systemImage: "folder.fill")
                        }
                    }
                }
            }
        }
        .navigationTitle(currentPath.isEmpty ? "选择备份位置" : (currentPath as NSString).lastPathComponent)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if currentPath.isEmpty {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { onDone() }
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    newFolderName = ""
                    showNewFolderAlert = true
                } label: {
                    Image(systemName: "folder.badge.plus")
                }
            }
        }
        .alert("新建文件夹", isPresented: $showNewFolderAlert) {
            TextField("文件夹名称", text: $newFolderName)
            Button("创建") {
                Task { await createNewFolder() }
            }
            Button("取消", role: .cancel) {}
        }
        .task {
            if folders.isEmpty {
                await loadFolders()
            }
        }
    }

    private func loadFolders() async {
        if let cached = DiskBrowserService.shared.cachedBrowse(path: currentPath) {
            folders = cached.items.filter { $0.is_dir }
        }
        isLoading = folders.isEmpty
        errorMessage = nil
        defer { isLoading = false }
        do {
            let resp = try await DiskBrowserService.shared.browse(path: currentPath)
            folders = resp.items.filter { $0.is_dir }
        } catch {
            if folders.isEmpty {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func createNewFolder() async {
        let trimmed = newFolderName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        do {
            try await DiskBrowserService.shared.createFolder(parentPath: currentPath, name: trimmed)
            await loadFolders()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
