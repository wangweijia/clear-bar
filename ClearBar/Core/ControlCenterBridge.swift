import AppKit
import Darwin
import Foundation
import os

enum AllowListError: LocalizedError, Sendable {
    case fullDiskAccessRequired(String)
    case commandFailed(String)
    case reloadFailed(String)
    case invalidPlistFormat(String)
    case bundleNotFound(String)

    var errorDescription: String? {
        switch self {
        case .fullDiskAccessRequired(let detail):
            return L10n.string("Could not read Menu Bar settings (\(detail)). Grant Full Disk Access and relaunch ClearBar.")
        case .commandFailed(let detail):
            return L10n.string("Failed to update settings: \(detail)")
        case .reloadFailed(let detail):
            return L10n.string("Could not reload the menu bar: \(detail)")
        case .invalidPlistFormat(let detail):
            return L10n.string("Invalid Control Center settings format: \(detail)")
        case .bundleNotFound(let bundleID):
            return L10n.string("App not found in Menu Bar settings: \(bundleID)")
        }
    }
}

struct TrackedRecord: Sendable {
    /// 唯一标识（普通应用为 bundleID；非 bundle 类型的 location 使用 "loc:<type>:<value>"）
    let key: String
    let bundleID: String?
    let filePath: String?
    let isAllowed: Bool
    /// menuItemLocations 中记录的可执行文件或应用路径（如 adhocBinary）
    let menuItemPaths: [String]
}

nonisolated struct ControlCenterAllowList: Sendable {
    static let domainPath: String = {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return "\(home)/Library/Group Containers/group.com.apple.controlcenter/Library/Preferences/group.com.apple.controlcenter"
    }()

    static var plistFilePath: String {
        domainPath + ".plist"
    }

    private static let logger = Logger(subsystem: "io.github.limingming66.ClearBar", category: "ControlCenter")

    static func log(_ message: String) {
        #if DEBUG
        logger.debug("\(message, privacy: .public)")
        #endif
    }

    /// 首次写入前将系统原始 Control Center 配置备份到 Application Support（仅备份一次）
    private static func backupOriginalPlistIfNeeded() {
        let fm = FileManager.default
        guard let appSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return }
        let backupDir = appSupport.appendingPathComponent("ClearBar", isDirectory: true)
        let backupURL = backupDir.appendingPathComponent("controlcenter-backup.plist")
        guard !fm.fileExists(atPath: backupURL.path) else { return }
        guard fm.fileExists(atPath: plistFilePath) else { return }

        try? fm.createDirectory(at: backupDir, withIntermediateDirectories: true)
        try? fm.copyItem(at: URL(fileURLWithPath: plistFilePath), to: backupURL)
    }

    static func readTrackedRecords() throws -> [TrackedRecord] {
        let outerDict: [String: Any]
        do {
            outerDict = try exportOuterPlist()
        } catch {
            if let fileData = try? Data(contentsOf: URL(fileURLWithPath: plistFilePath)),
               let plist = try? PropertyListSerialization.propertyList(from: fileData, options: [], format: nil),
               let dict = plist as? [String: Any] {
                outerDict = dict
            } else {
                throw AllowListError.fullDiskAccessRequired("Unable to read Control Center preferences")
            }
        }

        if outerDict.isEmpty {
            let canOpenFile = (try? Data(contentsOf: URL(fileURLWithPath: plistFilePath))) != nil
            if !canOpenFile {
                throw AllowListError.fullDiskAccessRequired("Empty preferences returned; Full Disk Access not granted")
            }
            return []
        }

        guard let rawTracked = outerDict["trackedApplications"] as? Data else {
            return []
        }

        let innerObj = try PropertyListSerialization.propertyList(
            from: rawTracked,
            options: [],
            format: nil
        )

        guard let entries = innerObj as? [Any] else {
            throw AllowListError.invalidPlistFormat("trackedApplications is not an array")
        }

        var seen = Set<String>()
        var records: [TrackedRecord] = []

        for entry in entries {
            guard let dict = entry as? [String: Any],
                  let isAllowed = dict["isAllowed"] as? Bool,
                  let identity = extractIdentity(from: dict)
            else {
                continue
            }

            if identity.bundleID == nil {
                log("non-bundle tracked entry: key=\(identity.key) isAllowed=\(isAllowed)")
            }

            if seen.insert(identity.key).inserted {
                let itemPaths = extractMenuItemPaths(from: dict)
                records.append(TrackedRecord(
                    key: identity.key,
                    bundleID: identity.bundleID,
                    filePath: identity.filePath,
                    isAllowed: isAllowed,
                    menuItemPaths: itemPaths
                ))
            }
        }

        return records
    }

    static func setAllowed(_ allowed: Bool, for key: String) throws {
        try setAllowedBatch([key: allowed])
    }

    /// 一次性批量修改多个应用的菜单栏显示开关（单次 export + 单次 binary import）
    static func setAllowedBatch(_ changes: [String: Bool]) throws {
        guard !changes.isEmpty else { return }

        backupOriginalPlistIfNeeded()

        var outerDict = try exportOuterPlist()
        if outerDict.isEmpty {
            throw AllowListError.fullDiskAccessRequired("Empty preferences before write")
        }

        guard let rawTracked = outerDict["trackedApplications"] as? Data else {
            throw AllowListError.invalidPlistFormat("Missing trackedApplications key")
        }

        var innerFormat: PropertyListSerialization.PropertyListFormat = .binary
        let innerObj = try PropertyListSerialization.propertyList(
            from: rawTracked,
            options: [],
            format: &innerFormat
        )

        guard var entries = innerObj as? [Any] else {
            throw AllowListError.invalidPlistFormat("trackedApplications is not an array")
        }

        var matchedCount = 0
        var changedCount = 0
        for index in entries.indices {
            guard var dict = entries[index] as? [String: Any],
                  let currentAllowed = dict["isAllowed"] as? Bool,
                  let identity = extractIdentity(from: dict),
                  let targetAllowed = changes[identity.key]
            else {
                continue
            }

            matchedCount += 1
            if currentAllowed != targetAllowed {
                dict["isAllowed"] = targetAllowed
                entries[index] = dict
                changedCount += 1
            }
        }

        if matchedCount == 0, changes.count == 1, let onlyID = changes.keys.first {
            throw AllowListError.bundleNotFound(onlyID)
        }

        guard changedCount > 0 else {
            log("setAllowedBatch(\(changes.count) items): already matches, skipped import")
            return
        }

        let reencodedTracked = try PropertyListSerialization.data(
            fromPropertyList: entries,
            format: innerFormat,
            options: 0
        )
        outerDict["trackedApplications"] = reencodedTracked

        let outerData = try PropertyListSerialization.data(
            fromPropertyList: outerDict,
            format: .binary,
            options: 0
        )

        log("setAllowedBatch(changed=\(changedCount)/\(changes.count)): importing binary plist (\(outerData.count) bytes)")
        try importOuterPlist(outerData)
        log("setAllowedBatch: defaults import exited 0")
    }

    /// 从 trackedApplications 中移除指定应用的整条记录（用于清理卸载残留或修复旧路径错绑）
    static func removeEntry(for key: String) throws {
        backupOriginalPlistIfNeeded()

        var outerDict = try exportOuterPlist()
        if outerDict.isEmpty {
            throw AllowListError.fullDiskAccessRequired("Empty preferences before write")
        }

        guard let rawTracked = outerDict["trackedApplications"] as? Data else {
            throw AllowListError.invalidPlistFormat("Missing trackedApplications key")
        }

        var innerFormat: PropertyListSerialization.PropertyListFormat = .binary
        let innerObj = try PropertyListSerialization.propertyList(
            from: rawTracked,
            options: [],
            format: &innerFormat
        )

        guard let entries = innerObj as? [Any] else {
            throw AllowListError.invalidPlistFormat("trackedApplications is not an array")
        }

        // trackedApplications 为交替的 [keyDict, valueDict] 数组
        var filtered: [Any] = []
        var index = 0
        var removedCount = 0

        while index < entries.count {
            if index + 1 < entries.count,
               let valueDict = entries[index + 1] as? [String: Any],
               valueDict["isAllowed"] != nil,
               let identity = extractIdentity(from: valueDict) {
                if identity.key == key {
                    removedCount += 1
                    index += 2
                    continue
                }
                filtered.append(entries[index])
                filtered.append(entries[index + 1])
                index += 2
            } else {
                filtered.append(entries[index])
                index += 1
            }
        }

        guard removedCount > 0 else {
            throw AllowListError.bundleNotFound(key)
        }

        let reencodedTracked = try PropertyListSerialization.data(
            fromPropertyList: filtered,
            format: innerFormat,
            options: 0
        )
        outerDict["trackedApplications"] = reencodedTracked

        let outerData = try PropertyListSerialization.data(
            fromPropertyList: outerDict,
            format: .binary,
            options: 0
        )

        log("removeEntry(\(key)): removed \(removedCount) pair(s), importing binary plist (\(outerData.count) bytes)")
        try importOuterPlist(outerData)
        log("removeEntry(\(key)): defaults import exited 0")
    }

    static func reloadMenuBar() throws {
        let agentName: String
        if #available(macOS 27, *) {
            agentName = "MenuBarAgent"
        } else {
            agentName = "ControlCenter"
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
        process.arguments = ["-x", "-u", String(geteuid()), agentName]
        let output = Pipe()
        process.standardOutput = output
        do {
            try process.run()
        } catch {
            throw AllowListError.reloadFailed(error.localizedDescription)
        }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        let matches = String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline)
        guard process.terminationStatus == 0, matches.count == 1,
              let pid = pid_t(matches[0]), pid > 0 else {
            throw AllowListError.reloadFailed(L10n.string("Could not identify a single running \(agentName) process."))
        }
        guard kill(pid, SIGTERM) == 0 else {
            let error = POSIXErrorCode(rawValue: errno).map { POSIXError($0).localizedDescription }
            throw AllowListError.reloadFailed(error ?? agentName)
        }
    }

    // MARK: - Private Helpers

    private struct EntryIdentity {
        let key: String
        let bundleID: String?
        let filePath: String?
    }

    private static func extractIdentity(from dict: [String: Any]) -> EntryIdentity? {
        guard let location = dict["location"] as? [String: Any] else {
            return nil
        }

        // 标准格式: location.bundle._0 = "com.example.app"
        if let bundle = location["bundle"] as? [String: Any],
           let id = bundle["_0"] as? String, !id.isEmpty {
            return EntryIdentity(key: id, bundleID: id, filePath: nil)
        }

        // 兜底兼容其他 location 枚举类型（如 path / url / file / executable / teamID 等）
        for (kind, rawValue) in location.sorted(by: { $0.key < $1.key }) {
            if let nested = rawValue as? [String: Any],
               let str = nested["_0"] as? String, !str.isEmpty {
                let path = str.hasPrefix("/") ? str : (URL(string: str)?.path)
                return EntryIdentity(key: "loc:\(kind):\(str)", bundleID: nil, filePath: path)
            }
            if let str = rawValue as? String, !str.isEmpty {
                let path = str.hasPrefix("/") ? str : (URL(string: str)?.path)
                return EntryIdentity(key: "loc:\(kind):\(str)", bundleID: nil, filePath: path)
            }
        }

        return nil
    }

    private static func extractMenuItemPaths(from dict: [String: Any]) -> [String] {
        guard let locations = dict["menuItemLocations"] as? [Any] else {
            return []
        }

        var paths: [String] = []

        for loc in locations {
            guard let locDict = loc as? [String: Any] else { continue }

            if let adhoc = locDict["adhocBinary"] as? [String: Any],
               let inner = adhoc["_0"] as? [String: Any],
               let relative = inner["relative"] as? String, !relative.isEmpty {
                let resolved = URL(string: relative)?.path ?? relative
                paths.append(resolved)
            }

            for key in ["path", "file", "url", "executable"] {
                if let sub = locDict[key] as? [String: Any],
                   let val = sub["_0"] as? String, !val.isEmpty {
                    let resolved = val.hasPrefix("/") ? val : (URL(string: val)?.path ?? val)
                    paths.append(resolved)
                } else if let val = locDict[key] as? String, !val.isEmpty {
                    let resolved = val.hasPrefix("/") ? val : (URL(string: val)?.path ?? val)
                    paths.append(resolved)
                }
            }
        }

        return paths
    }

    private static func exportOuterPlist() throws -> [String: Any] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/defaults")
        process.arguments = ["export", domainPath, "-"]

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        try process.run()
        let outData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
        let errData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        let errText = String(data: errData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !errText.isEmpty {
            log("defaults export stderr: \(errText)")
        }

        guard process.terminationStatus == 0 else {
            throw AllowListError.commandFailed(errText.isEmpty ? "exit \(process.terminationStatus)" : errText)
        }

        let plist = try PropertyListSerialization.propertyList(
            from: outData,
            options: [],
            format: nil
        )

        guard let dict = plist as? [String: Any] else {
            throw AllowListError.invalidPlistFormat("Top-level plist is not a dictionary")
        }

        return dict
    }

    private static func importOuterPlist(_ data: Data) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/defaults")
        process.arguments = ["import", domainPath, "-"]

        let stdinPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardInput = stdinPipe
        process.standardError = stderrPipe

        try process.run()

        let writeQueue = DispatchQueue(label: "clearbar.defaults.stdin")
        writeQueue.async {
            stdinPipe.fileHandleForWriting.write(data)
            try? stdinPipe.fileHandleForWriting.close()
        }

        let errData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        let errText = String(data: errData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !errText.isEmpty {
            log("defaults import stderr: \(errText)")
        }

        guard process.terminationStatus == 0 else {
            throw AllowListError.commandFailed(errText.isEmpty ? "exit \(process.terminationStatus)" : errText)
        }
    }
}
