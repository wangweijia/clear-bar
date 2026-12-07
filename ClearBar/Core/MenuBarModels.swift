import AppKit
import Foundation
import SwiftUI

nonisolated enum AppLanguageMode: String, CaseIterable, Identifiable, Sendable {
    case system = "system"
    case english = "en"
    case simplifiedChinese = "zh-Hans"

    static let storageKey = "appLanguageMode"

    var id: String { rawValue }

    var locale: Locale {
        switch self {
        case .system: .autoupdatingCurrent
        case .english: Locale(identifier: "en")
        case .simplifiedChinese: Locale(identifier: "zh-Hans")
        }
    }

    var localizedBundle: Bundle {
        switch self {
        case .system:
            return .main
        case .english, .simplifiedChinese:
            if let path = Bundle.main.path(forResource: rawValue, ofType: "lproj"),
               let bundle = Bundle(path: path) {
                return bundle
            }
            return .main
        }
    }

    var localizedKey: LocalizedStringKey {
        switch self {
        case .system: "System"
        case .english: "English"
        case .simplifiedChinese: "简体中文"
        }
    }

}

nonisolated enum L10n {
    static func string(_ key: String.LocalizationValue) -> String {
        let saved = UserDefaults.standard.string(forKey: AppLanguageMode.storageKey)
        let mode = saved.flatMap(AppLanguageMode.init(rawValue:)) ?? .system
        return String(localized: key, bundle: mode.localizedBundle, locale: mode.locale)
    }
}

enum TrackedAppIssue: Hashable, Sendable {
    case pathMismatch(recordedPath: String)
    case crossAppBinding(foreignTarget: String)

    var shortLabel: String {
        switch self {
        case .pathMismatch:
            return L10n.string("Path mismatch — switch may not work")
        case .crossAppBinding(let target):
            return L10n.string("Mismatched entry (\(target))")
        }
    }

    var helpText: String {
        switch self {
        case .pathMismatch(let path):
            return L10n.string("System record points to an old path: \(path). Click Fix to reset it and relaunch the app.")
        case .crossAppBinding(let target):
            return L10n.string("System record includes another app (\(target)). Click Fix to reset it.")
        }
    }
}

struct TrackedAppItem: Identifiable, Hashable, Sendable {
    var id: String { bundleID }
    let bundleID: String
    let name: String
    let appURL: URL?
    let isAllowed: Bool
    let isRunning: Bool
    let pid: pid_t?
    let issue: TrackedAppIssue?

    @MainActor
    func loadIcon() -> NSImage {
        if let appURL, FileManager.default.fileExists(atPath: appURL.path) {
            return NSWorkspace.shared.icon(forFile: appURL.path)
        }
        if let fallbackURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            return NSWorkspace.shared.icon(forFile: fallbackURL.path)
        }
        return NSImage(systemSymbolName: "app.dashed", accessibilityDescription: name) ?? NSImage()
    }
}

enum AutoRehideOption: Int, CaseIterable, Identifiable {
    case seconds15 = 15
    case seconds30 = 30
    case seconds60 = 60
    case manual = 0

    var id: Int { rawValue }

    var localizedKey: LocalizedStringKey {
        switch self {
        case .seconds15: "Hide after 15s"
        case .seconds30: "Hide after 30s"
        case .seconds60: "Hide after 60s"
        case .manual: "Manual"
        }
    }

}

enum AppThemeMode: String, CaseIterable, Identifiable {
    case auto = "auto"
    case light = "light"
    case dark = "dark"

    var id: String { rawValue }

    var localizedKey: LocalizedStringKey {
        switch self {
        case .auto: "Auto"
        case .light: "Light"
        case .dark: "Dark"
        }
    }
}
