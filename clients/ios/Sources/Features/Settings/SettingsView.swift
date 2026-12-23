import SwiftUI

struct SettingsView: View {
    @Environment(\.locale) private var locale
    @AppStorage("server_base_url") private var baseURL = APIClient.defaultBaseURL
    @State private var apiToken = TokenStore.read()
    @State private var testResult: StatusMessage = ""
    @Environment(\.openURL) private var openURL

    var body: some View {
        NavigationStack {
            Form {
                LanguagePicker()
                Section(localized("Mac server", "Mac 服务器配置")) {
                    TextField("http://mac.local:8000/api/v1", text: $baseURL)
                        .keyboardType(.URL)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)

                    SecureField(localized("API token", "API Token 密码"), text: $apiToken)
                        .onChange(of: apiToken) { _, value in
                            testResult = TokenStore.save(value) ? "" : StatusMessage("Could not save to Keychain. Try again.", "无法写入钥匙串，请重新输入")
                        }
                }

                Section(localized("Connection", "连接与工具")) {
                    Button(localized("Test connection", "测试服务器连通性")) {
                        Task {
                            testResult = StatusMessage("Testing…", "正在测试...")
                            let ok = await APIClient.shared.isServerReachable()
                            testResult = ok ? StatusMessage("Connected. Drive online.", "连接成功（硬盘在线）") : StatusMessage("Connection failed. Check your network or Tailscale.", "连接失败，请检查网络或 Tailscale")
                        }
                    }

                    if !testResult.text.isEmpty {
                        Text(testResult.text)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }

                    Button(localized("Open Tailscale", "跳转到 Tailscale App")) {
                        if let url = URL(string: "tailscale://") {
                            openURL(url)
                        }
                    }
                }
            }
            .navigationTitle(localized("Settings", "设置"))
        }
    }
}
