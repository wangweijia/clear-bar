import Foundation

/// 项目与作者的公开信息（设置页「关于」使用）
nonisolated enum ProjectInfo {
    static let authorName = "Marco Lee"
    static let authorHandle = "limingming66"
    static let repositoryName = "\(authorHandle)/clear-bar"

    static let repositoryURL = URL(string: "https://github.com/\(repositoryName)")!
    static let authorURL = URL(string: "https://github.com/\(authorHandle)")!
    static let licenseURL = URL(string: "https://github.com/\(repositoryName)/blob/main/LICENSE")!
}
