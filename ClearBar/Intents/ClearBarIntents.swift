import AppIntents
import AppKit
import Foundation

// MARK: - App Entity (Tracked Menu Bar Apps)

struct MenuBarAppEntity: AppEntity, Sendable {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Menu Bar App"
    static let defaultQuery = MenuBarAppQuery()

    let id: String
    let name: String
    let isRunning: Bool
    let isAllowed: Bool

    var displayRepresentation: DisplayRepresentation {
        let subtitle: LocalizedStringResource = isRunning
            ? (isAllowed ? "Running · Shown" : "Running · Hidden")
            : "Not Running"
        return DisplayRepresentation(
            title: "\(name)",
            subtitle: subtitle
        )
    }
}

struct MenuBarAppQuery: EntityStringQuery, Sendable {
    func entities(for identifiers: [String]) async throws -> [MenuBarAppEntity] {
        let idSet = Set(identifiers)
        return try await loadAllEntities().filter { idSet.contains($0.id) }
    }

    func entities(matching string: String) async throws -> [MenuBarAppEntity] {
        let query = string.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let all = try await loadAllEntities()
        guard !query.isEmpty else { return all }
        return all.filter {
            $0.name.lowercased().contains(query) || $0.id.lowercased().contains(query)
        }
    }

    func suggestedEntities() async throws -> [MenuBarAppEntity] {
        try await loadAllEntities()
    }

    @MainActor
    private func loadAllEntities() async throws -> [MenuBarAppEntity] {
        ClearBarStore.shared.markEntityQueryInvocation()
        let records = try await Task.detached(priority: .userInitiated) {
            try ControlCenterAllowList.readTrackedRecords()
        }.value

        let runningByBundle = Dictionary(
            NSWorkspace.shared.runningApplications.compactMap { app -> (String, NSRunningApplication)? in
                guard let id = app.bundleIdentifier else { return nil }
                return (id, app)
            },
            uniquingKeysWith: { first, _ in first }
        )
        let selfBundleID = Bundle.main.bundleIdentifier

        return records.compactMap { record -> MenuBarAppEntity? in
            if let bid = record.bundleID, bid == selfBundleID { return nil }

            let runningApp: NSRunningApplication? = {
                if let bid = record.bundleID { return runningByBundle[bid] }
                if let path = record.filePath {
                    return NSWorkspace.shared.runningApplications.first {
                        $0.bundleURL?.path == path || $0.executableURL?.path == path
                    }
                }
                return nil
            }()

            let appURL = runningApp?.bundleURL
                ?? record.bundleID.flatMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }
                ?? record.filePath.map { URL(fileURLWithPath: $0) }

            let displayName: String = {
                if let name = runningApp?.localizedName, !name.isEmpty { return name }
                if let appURL, FileManager.default.fileExists(atPath: appURL.path) {
                    return FileManager.default.displayName(atPath: appURL.path)
                        .replacingOccurrences(of: ".app", with: "")
                }
                return record.key.split(separator: ".").last.map(String.init) ?? record.key
            }()

            return MenuBarAppEntity(
                id: record.key,
                name: displayName,
                isRunning: runningApp != nil,
                isAllowed: record.isAllowed
            )
        }
        .sorted { lhs, rhs in
            if lhs.isRunning != rhs.isRunning { return lhs.isRunning && !rhs.isRunning }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }
}

// MARK: - Parameter Enums

enum CleanModeIntentAction: String, AppEnum, Sendable {
    case toggle
    case enable
    case disable

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Clean Mode Action"
    static let caseDisplayRepresentations: [CleanModeIntentAction: DisplayRepresentation] = [
        .toggle: "Toggle",
        .enable: "Turn On",
        .disable: "Turn Off",
    ]
}

enum PeekDurationIntentOption: Int, AppEnum, Sendable {
    case seconds15 = 15
    case seconds30 = 30
    case seconds60 = 60
    case manual = 0

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Auto-Hide Duration"
    static let caseDisplayRepresentations: [PeekDurationIntentOption: DisplayRepresentation] = [
        .seconds15: "Hide after 15s",
        .seconds30: "Hide after 30s",
        .seconds60: "Hide after 60s",
        .manual: "Manual",
    ]
}

enum VisibilityIntentOption: String, AppEnum, Sendable {
    case show
    case hide

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Menu Bar Visibility"
    static let caseDisplayRepresentations: [VisibilityIntentOption: DisplayRepresentation] = [
        .show: "Show",
        .hide: "Hide",
    ]
}

// MARK: - Intents

struct ToggleCleanModeIntent: AppIntent {
    static let title: LocalizedStringResource = "Toggle Clean Mode"
    static let description = IntentDescription("Hide all menu bar icons except pinned apps, or restore them.")
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Action", default: .toggle)
    var action: CleanModeIntentAction

    @MainActor
    func perform() async throws -> some IntentResult {
        let store = ClearBarStore.shared
        store.beginIntentSession()
        switch action {
        case .toggle:
            if store.isCleanMode || store.pendingRestoreSnapshotCount > 0 {
                try await store.exitCleanModeAsync()
            } else {
                try await store.enterCleanModeAsync()
            }
        case .enable:
            try await store.enterCleanModeAsync()
        case .disable:
            try await store.exitCleanModeAsync()
        }
        store.finishIntentSessionIfEphemeral()
        return .result()
    }
}

struct PeekMenuBarAppIntent: AppIntent {
    static let title: LocalizedStringResource = "Show Menu Bar App Temporarily"
    static let description = IntentDescription("Temporarily show a hidden app in the menu bar and hide it again automatically.")
    static let openAppWhenRun: Bool = false

    @Parameter(title: "App")
    var app: MenuBarAppEntity

    @Parameter(title: "Auto-Hide", default: .seconds30)
    var duration: PeekDurationIntentOption

    @MainActor
    func perform() async throws -> some IntentResult {
        let store = ClearBarStore.shared
        store.beginIntentSession()
        try await store.peekAppFromIntent(
            bundleID: app.id,
            seconds: duration.rawValue
        )
        store.finishIntentSessionIfEphemeral(keepAliveForTimer: duration.rawValue > 0)
        return .result()
    }
}

struct SetMenuBarAppVisibilityIntent: AppIntent {
    static let title: LocalizedStringResource = "Set Menu Bar App Visibility"
    static let description = IntentDescription("Show or hide a specific app in the macOS menu bar.")
    static let openAppWhenRun: Bool = false

    @Parameter(title: "App")
    var app: MenuBarAppEntity

    @Parameter(title: "Status", default: .show)
    var visibility: VisibilityIntentOption

    @MainActor
    func perform() async throws -> some IntentResult {
        let store = ClearBarStore.shared
        store.beginIntentSession()
        try await store.setVisibilityFromIntent(
            bundleID: app.id,
            show: visibility == .show
        )
        store.finishIntentSessionIfEphemeral()
        return .result()
    }
}
