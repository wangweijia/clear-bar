import Foundation

/// 通过 GitHub Releases 检查新版本。仅在用户手动触发时联网，不下载、不安装任何内容。
nonisolated enum UpdateChecker {
    static let repository = ProjectInfo.repositoryName

    struct Release: Sendable, Equatable {
        let version: String
        let pageURL: URL
    }

    enum Outcome: Sendable, Equatable {
        case upToDate
        case available(Release)
    }

    enum CheckError: LocalizedError, Sendable {
        case network(String)
        case badResponse(Int)
        case invalidPayload

        var errorDescription: String? {
            switch self {
            case .network(let detail):
                return L10n.string("Could not reach GitHub (\(detail)).")
            case .badResponse(let code):
                return L10n.string("GitHub returned an unexpected response (\(code)).")
            case .invalidPayload:
                return L10n.string("Could not read the latest release information.")
            }
        }
    }

    private struct Payload: Decodable {
        let tag_name: String
        let html_url: String
    }

    static func check(currentVersion: String) async throws -> Outcome {
        var request = URLRequest(url: URL(string: "https://api.github.com/repos/\(repository)/releases/latest")!)
        request.timeoutInterval = 10
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("ClearBar/\(currentVersion)", forHTTPHeaderField: "User-Agent")

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            throw CheckError.network((error as? URLError)?.localizedDescription ?? error.localizedDescription)
        }

        guard let http = response as? HTTPURLResponse else { throw CheckError.invalidPayload }
        // 尚无任何 Release 时 GitHub 返回 404，视为已是最新
        if http.statusCode == 404 { return .upToDate }
        guard http.statusCode == 200 else { throw CheckError.badResponse(http.statusCode) }

        guard let payload = try? JSONDecoder().decode(Payload.self, from: data),
              let pageURL = validatedReleasePage(payload.html_url)
        else {
            throw CheckError.invalidPayload
        }

        let latest = payload.tag_name.trimmingCharacters(in: CharacterSet(charactersIn: "vV "))
        return isNewer(latest, than: currentVersion)
            ? .available(Release(version: latest, pageURL: pageURL))
            : .upToDate
    }

    /// 仅接受指向本仓库的 https GitHub 链接，避免打开接口返回的任意 URL
    static func validatedReleasePage(_ string: String) -> URL? {
        guard let url = URL(string: string),
              url.scheme == "https",
              url.host == "github.com",
              url.path.hasPrefix("/\(repository)/")
        else { return nil }
        return url
    }

    /// 按数字段比较版本号（1.10 > 1.9）；含预发布后缀（如 1.2-beta）时只比较数字部分
    static func isNewer(_ candidate: String, than current: String) -> Bool {
        let lhs = numericComponents(candidate)
        let rhs = numericComponents(current)
        guard !lhs.isEmpty else { return false }
        for index in 0..<max(lhs.count, rhs.count) {
            let a = index < lhs.count ? lhs[index] : 0
            let b = index < rhs.count ? rhs[index] : 0
            if a != b { return a > b }
        }
        return false
    }

    private static func numericComponents(_ version: String) -> [Int] {
        let core = version.split(whereSeparator: { $0 == "-" || $0 == "+" }).first.map(String.init) ?? version
        let parts = core.split(separator: ".").map { Int($0) }
        return parts.contains(where: { $0 == nil }) ? [] : parts.compactMap { $0 }
    }
}
