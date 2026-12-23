import SwiftUI

struct FeedBubbleRow: View {
    @Environment(\.locale) private var locale
    let item: TransferFeedItem
    @ObservedObject var manager: NestoryManager

    var body: some View {
        HStack {
            if !item.isFromPhone { Spacer(minLength: 80) }

            VStack(alignment: item.isFromPhone ? .leading : .trailing, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: item.iconName + ".fill")
                        .font(.caption)
                    Text(activityTitle(item.title))
                        .font(.caption.weight(.medium))
                    if let sizeStr = item.formattedSize {
                        Text("· \(sizeStr)")
                            .font(.caption2)
                    }
                    Text("· \(item.formattedTime)")
                        .font(.caption2)
                }
                .foregroundStyle(.secondary)

                HStack(alignment: .top, spacing: 10) {
                    Text(item.content)
                        .font(.body)
                        .textSelection(.enabled)
                        .foregroundStyle(.primary)

                    if item.kind == "text" {
                        Button {
                            manager.copyFeedText(item)
                        } label: {
                            Image(systemName: manager.copiedFeedId == item.id ? "checkmark" : "doc.on.doc")
                                .font(.caption)
                                .foregroundStyle(manager.copiedFeedId == item.id ? .green : .secondary)
                                .frame(width: 22, height: 22)
                        }
                        .buttonStyle(.plain)
                        .help(localized("Copy", "复制"))
                    }
                }

                if let path = item.file_path, FileManager.default.fileExists(atPath: path) {
                    HStack(spacing: 10) {
                        Button {
                            manager.revealInFinder(path)
                        } label: {
                            Label("Finder", systemImage: "folder")
                                .font(.caption)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        Button {
                            NSWorkspace.shared.open(URL(fileURLWithPath: path))
                        } label: {
                            Label(localized("Open", "打开"), systemImage: "arrow.up.right.square")
                                .font(.caption)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(
                item.isFromPhone
                    ? Color(nsColor: .controlBackgroundColor)
                    : Color.secondary.opacity(0.10)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(Color.secondary.opacity(0.16), lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 10))

            if item.isFromPhone { Spacer(minLength: 80) }
        }
    }
}
