import SwiftUI

struct ContentView: View {
    @Environment(\.locale) private var locale
    @AppStorage("language") private var language = "en"

    var body: some View {
        TabView {
            BackupHubView()
                .tabItem {
                    Label(localized("Backup", "备份中心"), systemImage: "externaldrive.badge.icloud")
                }

            DiskBrowserView()
                .tabItem {
                    Label(localized("Drive", "硬盘浏览"), systemImage: "externaldrive.fill")
                }

            DropView()
                .tabItem {
                    Label(localized("Transfers", "隔空快传"), systemImage: "paperplane.circle")
                }

            SettingsView()
                .tabItem {
                    Label(localized("Settings", "设置"), systemImage: "gearshape")
                }
        }
        .environment(\.locale, Locale(identifier: language))
    }
}

#Preview {
    ContentView()
}
