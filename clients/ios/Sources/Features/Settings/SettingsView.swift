import SwiftUI

struct SettingsView: View {
    @AppStorage("server_base_url") private var baseURL = APIClient.defaultBaseURL
    @State private var apiToken = TokenStore.read()
    @State private var testResult: String = ""
    @Environment(\.openURL) private var openURL

    var body: some View {
        NavigationStack {
            Form {
                Section("Mac 服务器配置") {
                    TextField("http://Mac地址:8000/api/v1", text: $baseURL)
                        .keyboardType(.URL)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)

                    SecureField("API Token 密码", text: $apiToken)
                        .onChange(of: apiToken) { _, value in
                            testResult = TokenStore.save(value) ? "" : "无法写入钥匙串，请重新输入"
                        }
                }

                Section("连接与工具") {
                    Button("测试服务器连通性") {
                        Task {
                            testResult = "正在测试..."
                            let ok = await APIClient.shared.isServerReachable()
                            testResult = ok ? "✅ 连接成功（硬盘在线）" : "❌ 连接失败，请检查网络或 Tailscale"
                        }
                    }

                    if !testResult.isEmpty {
                        Text(testResult)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }

                    Button("跳转到 Tailscale App") {
                        if let url = URL(string: "tailscale://") {
                            openURL(url)
                        }
                    }
                }
            }
            .navigationTitle("设置")
        }
    }
}
