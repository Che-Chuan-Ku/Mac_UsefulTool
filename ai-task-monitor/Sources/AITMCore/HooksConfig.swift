import Foundation

public enum HooksConfigError: Error, Equatable, LocalizedError {
    case invalidJSON
    case topLevelNotObject
    case hooksNotObject
    case eventNotArray(String)
    case io(String)

    public var errorDescription: String? {
        switch self {
        case .invalidJSON: return "settings.json 不是合法的 JSON，已停止，未做任何修改"
        case .topLevelNotObject: return "settings.json 最上層不是物件，已停止，未做任何修改"
        case .hooksNotObject: return "settings.json 的 hooks 不是物件，已停止，未做任何修改"
        case .eventNotArray(let e): return "settings.json 的 hooks.\(e) 不是陣列，已停止，未做任何修改"
        case .io(let m): return "檔案操作失敗：\(m)"
        }
    }
}

public enum HooksStatus: Equatable, Sendable {
    case notInstalled
    case installed
    /// Ours are present, but with a different path or only for some events.
    case pathMismatch
    case unreadable(String)
}

/// Pure merge/remove of this app's Claude Code hooks in a settings.json document.
/// Our entries are recognised by the last path component of the command being `aitm-hook`.
public enum HooksConfig {
    public static let executableName = "aitm-hook"
    public static let timeout = 5
    /// Event -> matcher (nil = none). Mirrors hooks/settings-snippet.json.
    public static let events: [(name: String, matcher: String?)] = [
        ("SessionStart", nil), ("UserPromptSubmit", nil), ("Stop", nil), ("StopFailure", nil),
        ("PermissionRequest", nil), ("PostToolUse", nil),
        ("Notification", "permission_prompt|idle_prompt"), ("SessionEnd", nil),
    ]

    // MARK: Command helpers

    /// Shell-quotes the path only when it contains characters the shell would split or expand.
    static func command(for path: String) -> String {
        let safe = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789/._-+@%:,=~")
        if !path.isEmpty, path.unicodeScalars.allSatisfy({ safe.contains($0) }) { return path }
        return "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// Inverse of `command(for:)` for the forms we write (plain, 'single' or "double" quoted).
    static func unquote(_ cmd: String) -> String {
        let t = cmd.trimmingCharacters(in: .whitespaces)
        if t.count >= 2, let f = t.first, f == t.last, f == "'" || f == "\"" {
            var inner = String(t.dropFirst().dropLast())
            if f == "'" { inner = inner.replacingOccurrences(of: "'\\''", with: "'") }
            return inner
        }
        return t
    }

    static func isOurs(_ hook: Any) -> Bool {
        guard let h = hook as? [String: Any], let c = h["command"] as? String else { return false }
        return (unquote(c) as NSString).lastPathComponent == executableName
    }

    static func commandPath(_ hook: Any) -> String? {
        guard let h = hook as? [String: Any], let c = h["command"] as? String else { return nil }
        return unquote(c)
    }

    // MARK: Parsing / encoding

    private static func parse(_ existing: Data?) throws -> [String: Any] {
        guard let d = existing,
              !String(decoding: d, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return [:] }
        guard let any = try? JSONSerialization.jsonObject(with: d) else { throw HooksConfigError.invalidJSON }
        guard let obj = any as? [String: Any] else { throw HooksConfigError.topLevelNotObject }
        return obj
    }

    private static func encode(_ obj: [String: Any]) throws -> Data {
        do {
            return try JSONSerialization.data(withJSONObject: obj,
                                              options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        } catch { throw HooksConfigError.io("\(error)") }
    }

    private static func hooksObject(_ root: [String: Any]) throws -> [String: Any]? {
        guard let h = root["hooks"] else { return nil }
        guard let o = h as? [String: Any] else { throw HooksConfigError.hooksNotObject }
        return o
    }

    /// Removes our entries from one event's group array. Groups we emptied are dropped;
    /// groups we did not touch are kept verbatim. Returns nil if the event value is not an array.
    private static func stripped(_ value: Any, event: String) throws -> (groups: [Any], changed: Bool) {
        guard let groups = value as? [Any] else { throw HooksConfigError.eventNotArray(event) }
        var out: [Any] = [], changed = false
        for g in groups {
            guard var gd = g as? [String: Any], let hs = gd["hooks"] as? [Any], hs.contains(where: isOurs) else {
                out.append(g); continue
            }
            changed = true
            let rest = hs.filter { !isOurs($0) }
            if rest.isEmpty { continue }
            gd["hooks"] = rest
            out.append(gd)
        }
        return (out, changed)
    }

    // MARK: Public API

    /// Adds or updates our hooks. `existing` nil = file absent.
    public static func merge(existing: Data?, hookPath: String) throws -> Data {
        var root = try parse(existing)
        var hooks = try hooksObject(root) ?? [:]
        for (name, matcher) in events {
            var groups: [Any] = []
            if let v = hooks[name] { groups = try stripped(v, event: name).groups }
            var group: [String: Any] = [
                "hooks": [["type": "command", "command": command(for: hookPath), "timeout": timeout] as [String: Any]],
            ]
            if let m = matcher { group["matcher"] = m }
            groups.append(group)
            hooks[name] = groups
        }
        root["hooks"] = hooks
        return try encode(root)
    }

    /// Removes only our hooks; prunes event arrays and the hooks object that we leave empty.
    /// Returns nil when `existing` is nil (nothing to write).
    public static func remove(existing: Data?) throws -> Data? {
        guard existing != nil else { return nil }
        var root = try parse(existing)
        guard var hooks = try hooksObject(root) else { return existing }
        var changed = false
        for (name, value) in hooks {
            // Events we do not recognise as arrays are left alone on removal.
            guard value is [Any] else { continue }
            let r = try stripped(value, event: name)
            guard r.changed else { continue }
            changed = true
            if r.groups.isEmpty { hooks[name] = nil } else { hooks[name] = r.groups }
        }
        guard changed else { return existing }
        do {
            if hooks.isEmpty { root["hooks"] = nil } else { root["hooks"] = hooks }
        }
        return try encode(root)
    }

    public static func status(existing: Data?, hookPath: String) -> HooksStatus {
        let root: [String: Any]
        let hooks: [String: Any]?
        do { root = try parse(existing); hooks = try hooksObject(root) }
        catch { return .unreadable((error as? LocalizedError)?.errorDescription ?? "\(error)") }
        var matching = 0, anyOurs = false
        for (name, _) in events {
            let groups = (hooks?[name] as? [Any]) ?? []
            let ours = groups.compactMap { ($0 as? [String: Any])?["hooks"] as? [Any] }.flatMap { $0 }.filter(isOurs)
            if !ours.isEmpty { anyOurs = true }
            if ours.count == 1, commandPath(ours[0]) == hookPath { matching += 1 }
        }
        if matching == events.count { return .installed }
        // Entries for events outside our list also count as "ours present".
        if !anyOurs, let h = hooks {
            for (_, v) in h where ((v as? [Any]) ?? []).contains(where: {
                (($0 as? [String: Any])?["hooks"] as? [Any])?.contains(where: isOurs) == true }) { anyOurs = true }
        }
        return anyOurs ? .pathMismatch : .notInstalled
    }
}

/// File side of install/remove: backup, atomic replace.
public struct HooksInstaller {
    public let settingsURL: URL
    public var now: () -> Date

    public init(settingsURL: URL = AITMPaths.claudeSettingsFile(), now: @escaping () -> Date = Date.init) {
        self.settingsURL = settingsURL
        self.now = now
    }

    private var target: URL { settingsURL.resolvingSymlinksInPath() }

    private func readExisting() throws -> Data? {
        let fm = FileManager.default
        guard fm.fileExists(atPath: target.path) else { return nil }
        do { return try Data(contentsOf: target) } catch { throw HooksConfigError.io("\(error.localizedDescription)") }
    }

    public func status(hookPath: String) -> HooksStatus {
        do { return HooksConfig.status(existing: try readExisting(), hookPath: hookPath) }
        catch { return .unreadable((error as? LocalizedError)?.errorDescription ?? "\(error)") }
    }

    /// Returns a user-facing summary on success.
    @discardableResult
    public func install(hookPath: String) throws -> String {
        let existing = try readExisting()
        let out = try HooksConfig.merge(existing: existing, hookPath: hookPath)
        if let b = try write(out, replacing: existing) { return "已安裝 hooks（原設定備份於 \(b.lastPathComponent)）" }
        return "已安裝 hooks"
    }

    @discardableResult
    public func remove() throws -> String {
        let existing = try readExisting()
        guard let out = try HooksConfig.remove(existing: existing) else { return "沒有可移除的 hooks" }
        if let b = try write(out, replacing: existing) { return "已移除 hooks（原設定備份於 \(b.lastPathComponent)）" }
        return "已移除 hooks"
    }

    /// Writes only if content changed. Returns the backup URL when one was made.
    private func write(_ data: Data, replacing existing: Data?) throws -> URL? {
        if let e = existing, e == data { return nil }
        let fm = FileManager.default
        let dest = target
        let dir = dest.deletingLastPathComponent()
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            var backup: URL?
            var attrs: [FileAttributeKey: Any]?
            if existing != nil {
                let f = DateFormatter()
                f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyyMMdd-HHmmss"
                let base = dest.lastPathComponent + ".bak-aitm-" + f.string(from: now())
                var b = dir.appendingPathComponent(base), n = 1
                while fm.fileExists(atPath: b.path) { n += 1; b = dir.appendingPathComponent("\(base)-\(n)") }
                try fm.copyItem(at: dest, to: b)
                backup = b
                attrs = try? fm.attributesOfItem(atPath: dest.path)
            }
            let tmp = dir.appendingPathComponent(".\(dest.lastPathComponent).aitm-tmp-\(UUID().uuidString)")
            try data.write(to: tmp)
            if let p = attrs?[.posixPermissions] { try? fm.setAttributes([.posixPermissions: p], ofItemAtPath: tmp.path) }
            if rename(tmp.path, dest.path) != 0 {
                let err = String(cString: strerror(errno))
                try? fm.removeItem(at: tmp)
                throw HooksConfigError.io(err)
            }
            return backup
        } catch let e as HooksConfigError { throw e }
        catch { throw HooksConfigError.io(error.localizedDescription) }
    }
}
