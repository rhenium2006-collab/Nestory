import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct DropView: View {
    @Environment(\.locale) private var locale
    @StateObject private var service = DropService()
    @State private var selectedPhotos: [PhotosPickerItem] = []
    @State private var showPhotoPicker = false
    @State private var showFilePicker = false
    @State private var showOfflineAlert = false
    @State private var textInput: String = ""
    @State private var copiedId: String?
    @FocusState private var isInputFocused: Bool

    @Environment(\.openURL) private var openURL

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if !service.statusText.text.isEmpty {
                    HStack(spacing: 6) {
                        if service.isSending {
                            ProgressView()
                                .controlSize(.small)
                        }
                        Text(service.statusText.text)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 6)
                    .background(Color(uiColor: .secondarySystemBackground))
                }

                ScrollViewReader { proxy in
                    ScrollView {
                        if service.feedItems.isEmpty {
                            VStack(spacing: 10) {
                                Image(systemName: "bubble.left.and.bubble.right")
                                    .font(.system(size: 36))
                                    .foregroundStyle(.tertiary)
                                Text(localized("No transfers yet", "暂无传输记录"))
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(.secondary)
                                Text(localized("Enter text below or tap + to send photos and files to your Mac.", "在下方输入文字或点击 + 发送照片、文件到 Mac"))
                                    .font(.caption)
                                    .foregroundStyle(.tertiary)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.top, 100)
                        } else {
                            LazyVStack(spacing: 10) {
                                ForEach(service.feedItems) { item in
                                    DropChatBubble(
                                        item: item,
                                        isCopied: copiedId == item.id,
                                        onCopy: {
                                            UIPasteboard.general.string = item.content
                                            copiedId = item.id
                                            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                                                if copiedId == item.id { copiedId = nil }
                                            }
                                        }
                                    )
                                    .id(item.id)
                                }
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 12)
                        }
                    }
                    .scrollDismissesKeyboard(.interactively)
                    .onTapGesture {
                        isInputFocused = false
                    }
                    .refreshable {
                        await service.fetchFeed()
                    }
                    .onChange(of: service.feedItems.last?.id) { _, lastId in
                        if let lastId {
                            withAnimation {
                                proxy.scrollTo(lastId, anchor: .bottom)
                            }
                        }
                    }
                }

                Divider()

                bottomInputBar
            }
            .navigationTitle(localized("Transfers", "隔空快传"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if !service.feedItems.isEmpty {
                        Button {
                            Task { await service.clearFeed() }
                        } label: {
                            Image(systemName: "trash")
                        }
                    }
                    Button {
                        Task { await service.fetchFeed() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                }
            }
            .task {
                await service.fetchFeed()
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 3_000_000_000)
                    if !Task.isCancelled {
                        await service.fetchFeed()
                    }
                }
            }
            .photosPicker(
                isPresented: $showPhotoPicker,
                selection: $selectedPhotos,
                maxSelectionCount: 20,
                matching: .any(of: [.images, .videos])
            )
            .onChange(of: selectedPhotos) { _, newItems in
                guard !newItems.isEmpty else { return }
                Task {
                    if await APIClient.shared.isServerReachable() {
                        await service.sendPhotos(items: newItems)
                    } else {
                        showOfflineAlert = true
                    }
                    selectedPhotos = []
                }
            }
            .fileImporter(
                isPresented: $showFilePicker,
                allowedContentTypes: [.item]
            ) { result in
                if case .success(let url) = result {
                    Task { await service.sendFile(fileURL: url) }
                }
            }
            .alert(localized("Mac unavailable", "未连接到 Mac"), isPresented: $showOfflineAlert) {
                Button(localized("Open Tailscale", "打开 Tailscale")) {
                    if let url = URL(string: "tailscale://") {
                        openURL(url)
                    }
                }
                Button(localized("Cancel", "取消"), role: .cancel) {}
            } message: {
                Text(localized("Check that the Mac server is running and your network or Tailscale is connected.", "当前无法访问 Mac 服务端，请确认服务器已启动且网络或 Tailscale 连接正常。"))
            }
        }
    }

    private var bottomInputBar: some View {
        HStack(alignment: .bottom, spacing: 10) {
            Menu {
                Button {
                    Task {
                        if await APIClient.shared.isServerReachable() {
                            showPhotoPicker = true
                        } else {
                            showOfflineAlert = true
                        }
                    }
                } label: {
                    Label(localized("Send photos or videos", "发送照片/视频"), systemImage: "photo")
                }

                Button {
                    Task {
                        if await APIClient.shared.isServerReachable() {
                            showFilePicker = true
                        } else {
                            showOfflineAlert = true
                        }
                    }
                } label: {
                    Label(localized("Send files", "发送文件"), systemImage: "doc")
                }
            } label: {
                Image(systemName: "plus.circle")
                    .font(.system(size: 26))
                    .foregroundStyle(.secondary)
            }
            .disabled(service.isSending)

            TextField(localized("Send text or a link to Mac…", "发送文字或链接到 Mac..."), text: $textInput, axis: .vertical)
                .focused($isInputFocused)
                .lineLimit(1...4)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Color(uiColor: .secondarySystemBackground))
                .clipShape(RoundedRectangle(cornerRadius: 18))

            Button {
                let content = textInput
                Task {
                    if await APIClient.shared.isServerReachable() {
                        if await service.sendText(content) {
                            textInput = ""
                        }
                    } else {
                        showOfflineAlert = true
                    }
                }
            } label: {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.system(size: 28))
                    .foregroundStyle(
                        textInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || service.isSending
                            ? Color.secondary.opacity(0.4)
                            : Color.primary
                    )
            }
            .disabled(service.isSending || textInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color(uiColor: .systemBackground))
    }
}

private struct DropChatBubble: View {
    @Environment(\.locale) private var locale
    let item: TransferFeedItem
    let isCopied: Bool
    let onCopy: () -> Void

    var body: some View {
        HStack {
            if item.isFromPhone { Spacer(minLength: 56) }

            VStack(alignment: item.isFromPhone ? .trailing : .leading, spacing: 5) {
                HStack(spacing: 5) {
                    Image(systemName: item.iconName)
                        .font(.caption2)
                    Text(activityTitle(item.title))
                        .font(.caption2.weight(.medium))
                    if let sizeStr = item.formattedSize {
                        Text("· \(sizeStr)")
                            .font(.caption2)
                    }
                    Text("· \(item.formattedTime)")
                        .font(.caption2)
                }
                .foregroundStyle(.secondary)

                HStack(alignment: .top, spacing: 8) {
                    Text(item.content)
                        .font(.body)
                        .textSelection(.enabled)
                        .foregroundStyle(.primary)

                    if item.kind == "text" {
                        Button(action: onCopy) {
                            Image(systemName: isCopied ? "checkmark" : "doc.on.doc")
                                .font(.caption)
                                .foregroundStyle(isCopied ? .green : .secondary)
                                .frame(width: 22, height: 22)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(
                item.isFromPhone
                    ? Color.secondary.opacity(0.10)
                    : Color(uiColor: .secondarySystemBackground)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(Color.secondary.opacity(0.16), lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 12))

            if !item.isFromPhone { Spacer(minLength: 56) }
        }
    }
}
