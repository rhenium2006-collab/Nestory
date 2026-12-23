import SwiftUI

nonisolated func localized(_ english: String, _ chinese: String) -> String {
    UserDefaults.standard.string(forKey: "language") == "zh-Hans" ? chinese : english
}

struct LanguagePicker: View {
    @AppStorage("language") private var language = "en"

    var body: some View {
        Picker(localized("Language", "语言"), selection: $language) {
            Text("English").tag("en")
            Text("简体中文").tag("zh-Hans")
        }
    }
}

// Feed entries may come from earlier Chinese-only servers.
nonisolated func activityTitle(_ title: String) -> String {
    switch title {
    case "Message from Mac", "Mac 发送文本": return localized("Message from Mac", "Mac 发送文本")
    case "Web message", "网页发送文本": return localized("Web message", "网页发送文本")
    case "Web upload", "网页上传": return localized("Web upload", "网页上传")
    case "Photo already backed up", "相册备份（去重跳过）": return localized("Photo already backed up", "相册备份（去重跳过）")
    case "Photo backup", "相册备份": return localized("Photo backup", "相册备份")
    case "File backup", "备份文件到硬盘": return localized("File backup", "备份文件到硬盘")
    case "New folder", "新建文件夹": return localized("New folder", "新建文件夹")
    case "Rename", "重命名": return localized("Rename", "重命名")
    case "Item deleted", "删除项目": return localized("Item deleted", "删除项目")
    case "File transfer", "隔空快传文件": return localized("File transfer", "隔空快传文件")
    case "Message from phone", "手机发送文本": return localized("Message from phone", "手机发送文本")
    default: return title
    }
}

// Keep both versions of long-lived status messages across language changes.
nonisolated struct StatusMessage: Equatable, ExpressibleByStringLiteral {
    let english: String
    let chinese: String

    init(_ english: String, _ chinese: String) {
        self.english = english
        self.chinese = chinese
    }

    init(stringLiteral value: String) {
        self.init(value, value)
    }

    var text: String { localized(english, chinese) }
}
