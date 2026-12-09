import Foundation

/// Parsed `~/.claude/sessions/*.json`. Internal Claude Code format: every field may be missing.
public struct ClaudeSessionFile: Equatable, Sendable {
    public var sessionId: String
    public var pid: Int?
    public var cwd: String?
    public var status: String?
    public var name: String?
    public var kind: String?
    public var entrypoint: String?
    public var startedAt: Date?
    public var statusUpdatedAt: Date?

    public init(sessionId: String, pid: Int? = nil, cwd: String? = nil, status: String? = nil,
                name: String? = nil, kind: String? = nil, entrypoint: String? = nil,
                startedAt: Date? = nil, statusUpdatedAt: Date? = nil) {
        self.sessionId = sessionId; self.pid = pid; self.cwd = cwd; self.status = status
        self.name = name; self.kind = kind; self.entrypoint = entrypoint
        self.startedAt = startedAt; self.statusUpdatedAt = statusUpdatedAt
    }

    /// Returns nil when the data is unusable (not JSON, not an object, no sessionId).
    public static func parse(_ data: Data) -> ClaudeSessionFile? {
        guard let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let sid = o["sessionId"] as? String, !sid.isEmpty else { return nil }
        func int(_ v: Any?) -> Int? {
            if let i = v as? Int { return i }
            if let d = v as? Double, d.isFinite { return Int(d) }
            return nil
        }
        func date(_ v: Any?) -> Date? {
            guard let d = v as? Double ?? int(v).map(Double.init) else { return nil }
            return Date(timeIntervalSince1970: d / 1000)
        }
        return ClaudeSessionFile(sessionId: sid, pid: int(o["pid"]), cwd: o["cwd"] as? String,
                                 status: o["status"] as? String, name: o["name"] as? String,
                                 kind: o["kind"] as? String, entrypoint: o["entrypoint"] as? String,
                                 startedAt: date(o["startedAt"]), statusUpdatedAt: date(o["statusUpdatedAt"]))
    }

    /// Reads all *.json in dir. Returns nil if the directory cannot be listed.
    public static func readAll(in dir: URL) -> [ClaudeSessionFile]? {
        guard let items = try? FileManager.default.contentsOfDirectory(atPath: dir.path) else { return nil }
        var out: [ClaudeSessionFile] = []
        for n in items where n.hasSuffix(".json") {
            if let d = try? Data(contentsOf: dir.appendingPathComponent(n)), let f = parse(d) { out.append(f) }
        }
        return out
    }
}

public func isProcessAlive(_ pid: Int) -> Bool {
    guard pid > 0, pid <= Int(Int32.max) else { return false }
    if kill(pid_t(pid), 0) == 0 { return true }
    return errno == EPERM
}
