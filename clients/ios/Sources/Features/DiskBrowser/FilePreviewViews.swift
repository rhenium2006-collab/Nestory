import AVKit
import QuickLook
import SwiftUI

struct LocalPreview: Identifiable {
    let url: URL
    var id: URL { url }
}

struct LocalFilePreview: View {
    @Environment(\.locale) private var locale
    let url: URL
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button { dismiss() } label: {
                    Image(systemName: "xmark").frame(width: 44, height: 44)
                }
                .accessibilityLabel(localized("Close preview", "关闭预览"))
                Text(url.lastPathComponent)
                    .font(.headline)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: .infinity)
                ShareLink(item: url) {
                    Image(systemName: "square.and.arrow.up").frame(width: 44, height: 44)
                }
                .accessibilityLabel(localized("Share file", "分享文件"))
            }
            .padding(.horizontal, 8)
            .padding(.top, 12)
            .contentShape(Rectangle())
            // Keep the dismiss gesture outside Quick Look's scrolling and zooming surface.
            .simultaneousGesture(DragGesture(minimumDistance: 10).onEnded { drag in
                let down = drag.translation.height
                if down > abs(drag.translation.width),
                   down > 38 || (down > 14 && drag.predictedEndTranslation.height > 110) {
                    dismiss()
                }
            })
            Divider()
            QuickLookPreview(url: url)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

private struct QuickLookPreview: UIViewControllerRepresentable {
    let url: URL

    func makeCoordinator() -> Coordinator {
        Coordinator(url: url)
    }

    func makeUIViewController(context: Context) -> QLPreviewController {
        let controller = QLPreviewController()
        controller.dataSource = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: QLPreviewController, context: Context) {
        guard context.coordinator.url != url else { return }
        context.coordinator.url = url
        controller.reloadData()
    }

    final class Coordinator: NSObject, QLPreviewControllerDataSource {
        var url: URL

        init(url: URL) {
            self.url = url
        }

        func numberOfPreviewItems(in controller: QLPreviewController) -> Int {
            1
        }

        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem {
            url as NSURL
        }
    }
}

struct VideoStreamPlayerView: View {
    @Environment(\.locale) private var locale
    let title: String
    let url: URL
    let token: String

    @State private var player: AVPlayer?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if let player {
                    VideoPlayer(player: player)
                        .ignoresSafeArea(edges: .bottom)
                } else {
                    ProgressView(localized("Buffering video…", "正在缓冲视频..."))
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(localized("Close", "关闭")) {
                        player?.pause()
                        dismiss()
                    }
                }
            }
            .onAppear {
                let headers = ["Authorization": "Bearer \(token)"]
                let asset = AVURLAsset(url: url, options: ["AVURLAssetHTTPHeaderFieldsKey": headers])
                let item = AVPlayerItem(asset: asset)
                let avPlayer = AVPlayer(playerItem: item)
                player = avPlayer
                avPlayer.play()
            }
            .onDisappear {
                player?.pause()
            }
        }
    }
}
