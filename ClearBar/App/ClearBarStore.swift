import AppKit
import Foundation
import Observation

enum AppFilterMode: String, CaseIterable, Identifiable {
    case hidden = "已隐藏"
    case all = "全部"

    var id: String { rawValue }
}

@Observable
@MainActor
final class ClearBarStore {
    static let shared = ClearBarStore()

    private static let cleanModeSnapshotKey = "cleanModeSnapshotBundleIDs"
    private static let pinnedBundleIDsKey = "pinnedBundleIDs"

    var items: [TrackedAppItem] = []
    var temporarilyShownBundleIDs: Set<String> = []
    var rehideDeadlines: [String: Date] = [:]
    var busyBundleID: String?
    var errorMessage: String?
    var menuBarReloadError: String?

    var hasFullDiskAccess: Bool = false
    var filterMode: AppFilterMode = .hidden

    /// 控制 ClearBar 自身图标是否显示在顶部菜单栏（极简模式下会同步隐藏）
    var isMenuBarIconVisible: Bool = true
    var isCleanMode: Bool = false
    var pendingRestoreSnapshotCount: Int = 0

    /// 用于识别 Spotlight / 快捷指令冷启动的后台 Intent 会话（用完即走，避免残留无响应图标）
    let launchDate = Date()
    var hasEverOpenedPopover = false
    var isEphemeralIntentLaunch = false
    var skipRestoreOnQuit = false

    var autoRehide: AutoRehideOption {
        didSet {
            UserDefaults.standard.set(autoRehide.rawValue, forKey: "autoRehideSeconds")
        }
    }

    /// 极简模式下依然保留显示的常驻应用（钉住 / 始终显示）
    var pinnedBundleIDs: Set<String> {
        didSet {
            UserDefaults.standard.set(Array(pinnedBundleIDs).sorted(), forKey: Self.pinnedBundleIDsKey)
        }
    }

    var themeMode: AppThemeMode {
        didSet {
            UserDefaults.standard.set(themeMode.rawValue, forKey: "appThemeMode")
            applyAppearance()
        }
    }

    var languageMode: AppLanguageMode {
        didSet {
            UserDefaults.standard.set(languageMode.rawValue, forKey: AppLanguageMode.storageKey)
            applyLanguagePreference()
        }
    }

    private var rehideTasks: [String: Task<Void, Never>] = [:]
    private var workspaceObservers: [NSObjectProtocol] = []

    init() {
        let savedSeconds = UserDefaults.standard.object(forKey: "autoRehideSeconds") as? Int
        self.autoRehide = savedSeconds.flatMap(AutoRehideOption.init(rawValue:)) ?? .seconds30
        let savedPinned = UserDefaults.standard.stringArray(forKey: Self.pinnedBundleIDsKey) ?? []
        self.pinnedBundleIDs = Set(savedPinned)
        let savedTheme = UserDefaults.standard.string(forKey: "appThemeMode")
        self.themeMode = savedTheme.flatMap(AppThemeMode.init(rawValue:)) ?? .auto
        let savedLanguage = UserDefaults.standard.string(forKey: AppLanguageMode.storageKey)
        self.languageMode = savedLanguage.flatMap(AppLanguageMode.init(rawValue:)) ?? .system

        if let leftover = UserDefaults.standard.stringArray(forKey: Self.cleanModeSnapshotKey), !leftover.isEmpty {
            self.pendingRestoreSnapshotCount = leftover.count
        }

        applyAppearance()
        setupWorkspaceObservers()
    }

    func applyAppearance() {
        let appearance: NSAppearance? = switch themeMode {
        case .auto: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
        NSApp.appearance = appearance
        for window in NSApp.windows {
            window.appearance = appearance
        }
    }

    private func applyLanguagePreference() {
        switch languageMode {
        case .system:
            UserDefaults.standard.removeObject(forKey: "AppleLanguages")
        case .english, .simplifiedChinese:
            UserDefaults.standard.set([languageMode.rawValue], forKey: "AppleLanguages")
        }
    }

    var hiddenRunningCount: Int {
        peekableHiddenItems.count
    }

    var allTrackedCount: Int {
        items.count
    }

    var allRunningCount: Int {
        items.filter(\.isRunning).count
    }

    /// 所有已钉住的应用（与当前是否运行或显示完全正交，仅影响极简模式）
    var pinnedItems: [TrackedAppItem] {
        items.filter { pinnedBundleIDs.contains($0.bundleID) }
    }

    var pinnedAppNames: [String] {
        pinnedItems.map(\.name)
    }

    /// 当前运行中且存在路径错绑/跨应用错绑的应用数（极简模式前预警）
    var runningIssueCount: Int {
        items.filter { $0.isRunning && $0.issue != nil }.count
    }

    func isPinned(_ bundleID: String) -> Bool {
        pinnedBundleIDs.contains(bundleID)
    }

    func togglePinned(for item: TrackedAppItem) {
        if pinnedBundleIDs.contains(item.bundleID) {
            pinnedBundleIDs.remove(item.bundleID)
        } else {
            pinnedBundleIDs.insert(item.bundleID)
        }
    }

    /// 「快速唤出」仅针对当前正在运行且处于隐藏（或临时显示中）的应用
    var peekableHiddenItems: [TrackedAppItem] {
        items.filter { $0.isRunning && (!$0.isAllowed || temporarilyShownBundleIDs.contains($0.bundleID)) }
    }

    /// 「开关管理」中正在运行的应用
    var allRunningItems: [TrackedAppItem] {
        items.filter(\.isRunning)
    }

    /// 「开关管理」中未运行的应用
    var allNotRunningItems: [TrackedAppItem] {
        items.filter { !$0.isRunning }
    }

    func remainingSeconds(for bundleID: String, at now: Date) -> Int? {
        guard let deadline = rehideDeadlines[bundleID] else { return nil }
        let remaining = Int(ceil(deadline.timeIntervalSince(now)))
        return remaining > 0 ? remaining : nil
    }

    func refresh() {
        errorMessage = nil

        Task {
            do {
                let records = try await Task.detached(priority: .userInitiated) {
                    try ControlCenterAllowList.readTrackedRecords()
                }.value

                self.hasFullDiskAccess = true

                let runningByBundle = Dictionary(
                    NSWorkspace.shared.runningApplications.compactMap { app -> (String, NSRunningApplication)? in
                        guard let id = app.bundleIdentifier else { return nil }
                        return (id, app)
                    },
                    uniquingKeysWith: { first, _ in first }
                )

                let selfBundleID = Bundle.main.bundleIdentifier
                let mapped: [TrackedAppItem] = records.compactMap { record in
                    if let bid = record.bundleID, bid == selfBundleID { return nil }

                    let runningApp: NSRunningApplication? = {
                        if let bid = record.bundleID {
                            return runningByBundle[bid]
                        }
                        if let path = record.filePath {
                            return NSWorkspace.shared.runningApplications.first { app in
                                app.bundleURL?.path == path || app.executableURL?.path == path
                            }
                        }
                        return nil
                    }()

                    let appURL: URL? = runningApp?.bundleURL
                        ?? record.bundleID.flatMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }
                        ?? record.filePath.map { URL(fileURLWithPath: $0) }

                    let displayName: String = {
                        if let name = runningApp?.localizedName, !name.isEmpty {
                            return name
                        }
                        if let appURL, FileManager.default.fileExists(atPath: appURL.path) {
                            return FileManager.default.displayName(atPath: appURL.path)
                                .replacingOccurrences(of: ".app", with: "")
                        }
                        return record.key.split(separator: ".").last.map(String.init) ?? record.key
                    }()

                    let issue = detectIssue(
                        record: record,
                        runningApp: runningApp
                    )

                    return TrackedAppItem(
                        bundleID: record.key,
                        name: displayName,
                        appURL: appURL,
                        isAllowed: record.isAllowed,
                        isRunning: runningApp != nil,
                        pid: runningApp?.processIdentifier,
                        issue: issue
                    )
                }
                .sorted { lhs, rhs in
                    if lhs.isRunning != rhs.isRunning {
                        return lhs.isRunning && !rhs.isRunning
                    }
                    return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
                }

                self.items = mapped
            } catch let error as AllowListError {
                if case .fullDiskAccessRequired = error {
                    self.hasFullDiskAccess = false
                    self.items = []
                }
                self.errorMessage = error.localizedDescription
            } catch {
                self.errorMessage = error.localizedDescription
            }
        }
    }

    // MARK: - Clean Mode

    func toggleCleanMode() {
        if isCleanMode || pendingRestoreSnapshotCount > 0 {
            exitCleanMode()
        } else {
            enterCleanMode()
        }
    }

    func enterCleanMode() {
        guard !isCleanMode else { return }
        Task {
            do {
                try await enterCleanModeAsync()
            } catch {
                self.errorMessage = error.localizedDescription
            }
        }
    }

    func enterCleanModeAsync() async throws {
        guard !isCleanMode else { return }
        errorMessage = nil

        for id in Array(temporarilyShownBundleIDs) {
            cancelRehide(for: id)
        }
        let tempShown = temporarilyShownBundleIDs
        temporarilyShownBundleIDs.removeAll()

        // 先显式关闭所有可见弹窗窗口并解除激活态，避免 MenuBarExtra 状态错位导致恢复后首击无响应
        for window in NSApp.windows where window.isVisible {
            window.orderOut(nil)
        }
        NSApp.deactivate()

        let selfBundleID = Bundle.main.bundleIdentifier
        let pinned = self.pinnedBundleIDs
        let records = try await Task.detached(priority: .userInitiated) {
            try ControlCenterAllowList.readTrackedRecords()
        }.value

        // 排除 ClearBar 自身与用户「钉住（始终显示）」的应用
        let snapshotIDs = records
            .filter { $0.isAllowed && $0.bundleID != selfBundleID && !tempShown.contains($0.key) && !pinned.contains($0.key) }
            .map(\.key)

        var batchChanges: [String: Bool] = [:]
        for record in records where record.isAllowed && record.bundleID != selfBundleID && !pinned.contains(record.key) {
            batchChanges[record.key] = false
        }

        UserDefaults.standard.set(snapshotIDs, forKey: Self.cleanModeSnapshotKey)
        self.pendingRestoreSnapshotCount = snapshotIDs.count

        if !batchChanges.isEmpty {
            try await Task.detached(priority: .userInitiated) {
                try ControlCenterAllowList.setAllowedBatch(batchChanges)
            }.value
        }

        // 稍等 SwiftUI 完成弹窗 dismiss 同步，再摘除自身图标
        try? await Task.sleep(for: .milliseconds(80))
        self.isCleanMode = true
        self.isMenuBarIconVisible = false
    }

    func exitCleanMode() {
        Task {
            do {
                try await exitCleanModeAsync()
            } catch {
                self.errorMessage = error.localizedDescription
            }
        }
    }

    func exitCleanModeAsync() async throws {
        let snapshotIDs = UserDefaults.standard.stringArray(forKey: Self.cleanModeSnapshotKey) ?? []

        // 清理任何残留弹窗窗口并重置激活态，确保菜单栏图标重新出现后首次点击立刻打开
        for window in NSApp.windows where window.isVisible {
            window.orderOut(nil)
        }
        NSApp.deactivate()

        self.isCleanMode = false
        if !isEphemeralIntentLaunch {
            self.isMenuBarIconVisible = true
        }
        self.errorMessage = nil

        guard !snapshotIDs.isEmpty else {
            UserDefaults.standard.removeObject(forKey: Self.cleanModeSnapshotKey)
            self.pendingRestoreSnapshotCount = 0
            refresh()
            return
        }

        let batchChanges = Dictionary(uniqueKeysWithValues: snapshotIDs.map { ($0, true) })

        try await Task.detached(priority: .userInitiated) {
            try ControlCenterAllowList.setAllowedBatch(batchChanges)
        }.value
        UserDefaults.standard.removeObject(forKey: Self.cleanModeSnapshotKey)
        self.pendingRestoreSnapshotCount = 0
        refresh()
    }

    // MARK: - App Intents Entry Points

    private var ephemeralIdleExitTask: Task<Void, Never>?

    func beginIntentSession() {
        ephemeralIdleExitTask?.cancel()
        ephemeralIdleExitTask = nil
        if !hasEverOpenedPopover && Date().timeIntervalSince(launchDate) < 3.0 {
            isEphemeralIntentLaunch = true
            isMenuBarIconVisible = false
        }
    }

    func markEntityQueryInvocation() {
        beginIntentSession()
        guard isEphemeralIntentLaunch else { return }
        // 如果用户在 Spotlight 选参数时按 Esc 取消了操作，45 秒无后续动作后自动安静退出
        ephemeralIdleExitTask?.cancel()
        ephemeralIdleExitTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(45))
            guard !Task.isCancelled, let self, self.isEphemeralIntentLaunch, self.rehideTasks.isEmpty else { return }
            self.skipRestoreOnQuit = true
            NSApplication.shared.terminate(nil)
        }
    }

    func finishIntentSessionIfEphemeral(keepAliveForTimer: Bool = false) {
        ephemeralIdleExitTask?.cancel()
        ephemeralIdleExitTask = nil
        guard isEphemeralIntentLaunch else { return }
        isMenuBarIconVisible = false
        guard !keepAliveForTimer else { return }
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(450))
            guard let self, self.isEphemeralIntentLaunch, self.rehideTasks.isEmpty else { return }
            self.skipRestoreOnQuit = true
            NSApplication.shared.terminate(nil)
        }
    }

    func peekAppFromIntent(bundleID: String, seconds: Int) async throws {
        try await Task.detached(priority: .userInitiated) {
            try ControlCenterAllowList.setAllowed(true, for: bundleID)
        }.value

        temporarilyShownBundleIDs.insert(bundleID)
        if seconds > 0 {
            scheduleAutoRehide(for: bundleID, seconds: seconds)
        } else {
            cancelRehide(for: bundleID)
        }
        refresh()
    }

    func setVisibilityFromIntent(bundleID: String, show: Bool) async throws {
        if !show {
            cancelRehide(for: bundleID)
            temporarilyShownBundleIDs.remove(bundleID)
        }
        try await Task.detached(priority: .userInitiated) {
            try ControlCenterAllowList.setAllowed(show, for: bundleID)
        }.value
        refresh()
    }

    // MARK: - Single App Toggle & Repair

    func toggleVisibility(for item: TrackedAppItem) {
        let isCurrentlyShown = item.isAllowed || temporarilyShownBundleIDs.contains(item.bundleID)
        if isCurrentlyShown {
            setVisibility(false, for: item)
        } else {
            setVisibility(true, for: item, temporary: filterMode == .hidden)
        }
    }

    func setVisibility(_ show: Bool, for item: TrackedAppItem, temporary: Bool = true) {
        errorMessage = nil

        // 乐观更新：不转圈 loading，点击即刻切入「临时显示中」并开始倒计时
        let previousTemp = temporarilyShownBundleIDs
        if show {
            if temporary {
                temporarilyShownBundleIDs.insert(item.bundleID)
                scheduleAutoRehideIfNeeded(for: item.bundleID)
            }
        } else {
            cancelRehide(for: item.bundleID)
            temporarilyShownBundleIDs.remove(item.bundleID)
        }

        if let idx = items.firstIndex(where: { $0.bundleID == item.bundleID }) {
            let old = items[idx]
            items[idx] = TrackedAppItem(
                bundleID: old.bundleID,
                name: old.name,
                appURL: old.appURL,
                isAllowed: show,
                isRunning: old.isRunning,
                pid: old.pid,
                issue: old.issue
            )
        }

        let bundleID = item.bundleID
        Task {
            do {
                try await Task.detached(priority: .userInitiated) {
                    try ControlCenterAllowList.setAllowed(show, for: bundleID)
                }.value
                refresh()
            } catch {
                // 失败时自动回滚状态
                self.temporarilyShownBundleIDs = previousTemp
                self.errorMessage = error.localizedDescription
                self.refresh()
            }
        }
    }

    func hideAllTemporarilyShown() {
        let bundleIDs = Array(temporarilyShownBundleIDs)
        guard !bundleIDs.isEmpty else { return }

        for id in bundleIDs {
            cancelRehide(for: id)
        }

        let changes = Dictionary(uniqueKeysWithValues: bundleIDs.map { ($0, false) })
        Task {
            try? await Task.detached(priority: .userInitiated) {
                try ControlCenterAllowList.setAllowedBatch(changes)
            }.value
            temporarilyShownBundleIDs.removeAll()
            refresh()
        }
    }

    /// 修复会强制退出并重开目标应用，运行中的应用先弹确认，避免用户丢失未保存内容
    func confirmAndFix(_ item: TrackedAppItem) {
        guard item.isRunning else {
            fixAndRelaunch(item)
            return
        }

        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = L10n.string("Fix and relaunch \(item.name)?")
        alert.informativeText = L10n.string("ClearBar will quit \(item.name), reset its Menu Bar record and reopen it. Save any unsaved work in \(item.name) first.")
        alert.addButton(withTitle: L10n.string("Fix & Relaunch"))
        alert.addButton(withTitle: L10n.string("Cancel"))

        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        fixAndRelaunch(item)
    }

    /// 一键修复路径错绑：退出目标应用 -> 清除旧系统记录并重载菜单栏 -> 重新打开目标应用完成新路径注册
    func fixAndRelaunch(_ item: TrackedAppItem) {
        guard busyBundleID == nil else { return }
        busyBundleID = item.bundleID
        errorMessage = nil

        let appURL = item.appURL
        let pid = item.pid
        let key = item.bundleID

        Task {
            defer { self.busyBundleID = nil }
            do {
                if let pid, let runningApp = NSRunningApplication(processIdentifier: pid) {
                    runningApp.terminate()
                    for _ in 0..<15 {
                        if runningApp.isTerminated { break }
                        try? await Task.sleep(for: .milliseconds(100))
                    }
                }

                try await Task.detached(priority: .userInitiated) {
                    try ControlCenterAllowList.removeEntry(for: key)
                }.value

                var reloadError: String?
                do {
                    try await reloadSystemMenuBar()
                } catch {
                    reloadError = error.localizedDescription
                }

                cancelRehide(for: key)
                temporarilyShownBundleIDs.remove(key)

                if let appURL, FileManager.default.fileExists(atPath: appURL.path) {
                    try? await Task.sleep(for: .milliseconds(350))
                    let config = NSWorkspace.OpenConfiguration()
                    config.activates = false
                    _ = try? await NSWorkspace.shared.openApplication(at: appURL, configuration: config)
                }

                try? await Task.sleep(for: .milliseconds(600))
                refresh()
                if let reloadError {
                    errorMessage = reloadError
                }
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    func restoreAllSynchronouslyOnQuit() {
        if skipRestoreOnQuit { return }
        var changes: [String: Bool] = [:]

        for id in temporarilyShownBundleIDs {
            changes[id] = false
        }
        temporarilyShownBundleIDs.removeAll()
        rehideDeadlines.removeAll()

        if isCleanMode,
           let snapshotIDs = UserDefaults.standard.stringArray(forKey: Self.cleanModeSnapshotKey) {
            for id in snapshotIDs {
                changes[id] = true
            }
            UserDefaults.standard.removeObject(forKey: Self.cleanModeSnapshotKey)
            isCleanMode = false
            pendingRestoreSnapshotCount = 0
        }

        if !changes.isEmpty {
            try? ControlCenterAllowList.setAllowedBatch(changes)
        }
    }

    func relaunchSelf() {
        restoreAllSynchronouslyOnQuit()
        let appURL = Bundle.main.bundleURL
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = ["-c", "sleep 0.4; /usr/bin/open \"$1\"", "_", appURL.path]
        try? task.run()
        NSApplication.shared.terminate(nil)
    }

    func reloadMenuBar() {
        menuBarReloadError = nil
        Task {
            do {
                try await reloadSystemMenuBar()
            } catch {
                menuBarReloadError = error.localizedDescription
            }
        }
    }

    private func reloadSystemMenuBar() async throws {
        try await Task.detached(priority: .userInitiated) {
            try ControlCenterAllowList.reloadMenuBar()
        }.value
    }

    // MARK: - Settings Shortcuts

    func openFullDiskAccessSettings() {
        // 仅探测自身需要访问的 Control Center 配置路径，不触碰 TCC.db
        _ = try? Data(contentsOf: URL(fileURLWithPath: ControlCenterAllowList.plistFilePath))

        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: - Update Check

    enum UpdateState: Equatable {
        case idle
        case checking
        case upToDate
        case available(UpdateChecker.Release)
        case failed(String)
    }

    var updateState: UpdateState = .idle

    func checkForUpdates() {
        guard updateState != .checking else { return }
        updateState = .checking
        let current = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
        Task {
            do {
                switch try await UpdateChecker.check(currentVersion: current) {
                case .upToDate: updateState = .upToDate
                case .available(let release): updateState = .available(release)
                }
            } catch {
                updateState = .failed(error.localizedDescription)
            }
        }
    }

    func openReleasePage(_ release: UpdateChecker.Release) {
        NSWorkspace.shared.open(release.pageURL)
    }

    func openMenuBarSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.ControlCenter-Settings.extension?MenuBar") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: - Private Issue Detection & Observers

    private func detectIssue(
        record: TrackedRecord,
        runningApp: NSRunningApplication?
    ) -> TrackedAppIssue? {
        // 运行中应用的 adhocBinary / 路径错绑检测（例如绑定在旧 dist/ 路径，但运行的是 /Applications/ 下的正式版）
        if let runningApp, !record.menuItemPaths.isEmpty {
            let runningExecPath = runningApp.executableURL?.standardizedFileURL.path
            let runningBundlePath = runningApp.bundleURL?.standardizedFileURL.path

            let matchesRunning = record.menuItemPaths.contains { recorded in
                let stdRecorded = URL(fileURLWithPath: recorded).standardizedFileURL.path
                if let runningExecPath, stdRecorded == runningExecPath { return true }
                if let runningBundlePath, stdRecorded.hasPrefix(runningBundlePath + "/") || stdRecorded == runningBundlePath {
                    return true
                }
                return false
            }

            if !matchesRunning, let firstPath = record.menuItemPaths.first {
                // 判断记录路径是不是指向了另一个完全不同的 .app 名称（跨应用错绑）
                if let foreignAppName = extractAppName(fromPath: firstPath),
                   let ownAppName = runningApp.bundleURL?.deletingPathExtension().lastPathComponent,
                   foreignAppName.caseInsensitiveCompare(ownAppName) != .orderedSame {
                    return .crossAppBinding(foreignTarget: foreignAppName)
                }
                return .pathMismatch(recordedPath: firstPath)
            }
        }

        return nil
    }

    private func extractAppName(fromPath path: String) -> String? {
        for component in URL(fileURLWithPath: path).pathComponents {
            if component.hasSuffix(".app") {
                return String(component.dropLast(4))
            }
        }
        return nil
    }

    private func setupWorkspaceObservers() {
        let nc = NSWorkspace.shared.notificationCenter
        let launchObserver = nc.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.hasFullDiskAccess else { return }
                self.refresh()
            }
        }
        let terminateObserver = nc.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.hasFullDiskAccess else { return }
                self.refresh()
            }
        }
        workspaceObservers = [launchObserver, terminateObserver]
    }

    private func cancelRehide(for bundleID: String) {
        rehideTasks[bundleID]?.cancel()
        rehideTasks[bundleID] = nil
        rehideDeadlines[bundleID] = nil
    }

    private func scheduleAutoRehideIfNeeded(for bundleID: String) {
        cancelRehide(for: bundleID)

        guard autoRehide != .manual else { return }
        scheduleAutoRehide(for: bundleID, seconds: autoRehide.rawValue)
    }

    private func scheduleAutoRehide(for bundleID: String, seconds: Int) {
        cancelRehide(for: bundleID)
        guard seconds > 0 else { return }
        rehideDeadlines[bundleID] = Date().addingTimeInterval(TimeInterval(seconds))

        rehideTasks[bundleID] = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self else { return }
            try? await Task.detached(priority: .userInitiated) {
                try ControlCenterAllowList.setAllowed(false, for: bundleID)
            }.value
            self.temporarilyShownBundleIDs.remove(bundleID)
            self.rehideDeadlines[bundleID] = nil
            self.rehideTasks[bundleID] = nil
            if self.isEphemeralIntentLaunch && self.rehideTasks.isEmpty {
                self.skipRestoreOnQuit = true
                NSApplication.shared.terminate(nil)
            } else {
                self.refresh()
            }
        }
    }
}
