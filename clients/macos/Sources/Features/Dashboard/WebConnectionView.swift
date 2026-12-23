import SwiftUI
import CoreImage.CIFilterBuiltins

struct WebConnectionView: View {
    @Environment(\.locale) private var locale
    @ObservedObject var manager: NestoryManager
    @State private var confirm = false

    private var qr: NSImage? {
        guard !manager.pairCode.isEmpty else { return nil }
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data((manager.pageURL + "/#pair=" + manager.pairCode).utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 8, y: 8)),
              let cg = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return NSImage(cgImage: cg, size: .zero)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Label(manager.statusMessage.text, systemImage: "network")
                    .foregroundStyle(manager.isServiceRunning ? Color.green : Color.secondary)
                Text(localized("Connect your phone", "用手机浏览器连接 Mac")).font(.largeTitle.bold())
                HStack(alignment: .top, spacing: 24) {
                    VStack(alignment: .leading, spacing: 16) {
                        Text(localized("1   Join a private network", "1   连接私有网络")).font(.headline)
                        Text(localized("Connect both devices to the same Tailscale network. Check that the address below matches your Mac’s Tailscale address.", "在手机和 Mac 上登录同一个 Tailscale 网络。确认下面的地址和 Mac 的 Tailscale 地址一致，再开启手机访问。"))
                        Link(localized("Get Tailscale", "获取 Tailscale ↗"), destination: URL(string: "https://tailscale.com/download")!)
                        if !manager.tunnel.isEmpty {
                            Button(localized("Disable access and disconnect all devices", "关闭手机访问并断开所有设备")) {
                                Task { await manager.changeTunnel("") }
                            }.disabled(manager.isBusy)
                        } else if let ip = manager.candidate {
                            Button(localized("Enable phone access · ", "开启手机访问 · ") + ip) { confirm = true }
                                .buttonStyle(.borderedProminent).disabled(manager.isBusy)
                        } else {
                            Text(localized("Check your Tailscale connection. No unique private address found.", "未检测到唯一的私网地址，请检查 Tailscale 是否已连接。")).foregroundStyle(.secondary)
                        }
                        Divider()
                        Text(localized("2   Pair your browser", "2   扫码或手动配对")).font(.headline)
                        Text(manager.pageURL).font(.system(.body, design: .monospaced)).textSelection(.enabled)
                        Text(manager.tunnel.isEmpty ? localized("This address works only on this Mac.", "当前地址仅限这台 Mac 使用。") : localized("Scan the QR code or open the address above and enter the pairing code.", "用手机相机扫描右侧二维码，或在浏览器打开上方地址并输入配对码。"))
                        Button(localized("Open in browser", "在 Mac 上打开网页")) { NSWorkspace.shared.open(URL(string: manager.pageURL)!) }
                            .disabled(!manager.isServiceRunning)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    VStack(spacing: 14) {
                        if let qr {
                            Image(nsImage: qr).interpolation(.none).resizable().frame(width: 176, height: 176)
                                .padding(14).background(.white).clipShape(RoundedRectangle(cornerRadius: 14))
                        } else {
                            Image(systemName: "qrcode").font(.system(size: 78))
                                .foregroundStyle(.secondary).frame(width: 204, height: 204)
                        }
                        Text(manager.pairCode.isEmpty ? localized("Not paired", "等待配对") : manager.pairCode)
                            .font(.system(.title2, design: .monospaced).bold()).textSelection(.enabled)
                        Text(manager.pairHint.text).font(.caption).foregroundStyle(.secondary)
                        Button(manager.pairCode.isEmpty ? localized("Generate code", "生成配对码") : localized("New code", "重新生成")) {
                            Task { await manager.generateCode() }
                        }.buttonStyle(.borderedProminent).disabled(!manager.isServiceRunning || manager.isBusy)
                    }
                    .frame(width: 248).padding(.vertical, 16)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
                }
                Divider()
                HStack {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(localized("Shared folder", "共享文件夹")).font(.headline)
                        Text(localized("Paired devices can read your messages and download files from this folder.", "放入文件即可在手机上下载。已配对设备可查看这里的文件和传输消息。"))
                            .foregroundStyle(.secondary)
                        Text(localized("Changing networks or restarting the service interrupts transfers and disconnects all devices.", "切换网络或重启服务将中断传输并使配对失效。")).font(.caption)
                    }
                    Spacer()
                    Button(localized("Open in Finder", "在 Finder 中打开")) { manager.openFolder(manager.dropDirPath) }
                }
            }.padding(28)
        }
        .alert(localized("Enable phone access?", "开启手机访问？"), isPresented: $confirm) {
            Button(localized("Cancel", "取消"), role: .cancel) {}
            Button(localized("Enable", "确认开启")) {
                if let ip = manager.candidate { Task { await manager.changeTunnel(ip) } }
            }
        } message: {
            Text(localized("Verify that this is your Tailscale address. Restarting the service will interrupt transfers.", "仅在确认地址属于你自己的 Tailscale 后开启。服务会重启，当前传输将中断。"))
        }
    }
}
