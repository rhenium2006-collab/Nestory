import SwiftUI

struct ContentView: View {
    var body: some View {
        TabView {
            BackupHubView()
                .tabItem {
                    Label("备份中心", systemImage: "externaldrive.badge.icloud")
                }

            DiskBrowserView()
                .tabItem {
                    Label("硬盘浏览", systemImage: "externaldrive.fill")
                }

            DropView()
                .tabItem {
                    Label("隔空快传", systemImage: "paperplane.circle")
                }

            SettingsView()
                .tabItem {
                    Label("设置", systemImage: "gearshape")
                }
        }
    }
}

#Preview {
    ContentView()
}
