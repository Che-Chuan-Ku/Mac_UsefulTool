import Foundation

/// Per-session state machine. Pure logic: time and pid liveness are injected.
public struct SessionStore {
    public static let doneNoticeThreshold: TimeInterval = 10
    public static let interruptGrace: TimeInterval = 5
    /// A session with no sessions file and no events for this long is dropped.
    public static let noFileTTL: TimeInterval = 6 * 3600

    public private(set) var sessions: [String: Session] = [:]
    public var doneThreshold: TimeInterval
    public var interruptGrace: TimeInterval

    public init(doneThreshold: TimeInterval = SessionStore.doneNoticeThreshold,
                interruptGrace: TimeInterval = SessionStore.interruptGrace) {
        self.doneThreshold = doneThreshold
        self.interruptGrace = interruptGrace
    }

    /// Sessions sorted for display: attention first, then working, then by name.
    public func sorted() -> [Session] {
        func rank(_ s: SessionStatus) -> Int {
            switch s {
            case .needsPermission: return 0
            case .error: return 1
            case .working: return 2
            case .done: return 3
            case .idle: return 4
            }
        }
        return sessions.values.sorted {
            let a = rank($0.status), b = rank($1.status)
            return a != b ? a < b : $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending
        }
    }

    // MARK: Hook events

    /// Applies one event. When `replay` is true no notices are produced.
    @discardableResult
    public mutating func apply(_ e: HookEvent, replay: Bool = false) -> [Notice] {
        let t = e.date
        // Lifecycle events carrying agent_id come from a subagent, not the main session: ignore.
        if e.agentId != nil, ["Stop", "UserPromptSubmit", "StopFailure", "SessionStart", "SessionEnd"].contains(e.event) {
            return []
        }
        if e.event == "SessionEnd" { sessions[e.sessionId] = nil; return [] }
        if e.event == "PostToolUse" {
            // Very frequent. Only meaningful as "the user answered the permission prompt".
            guard var s = sessions[e.sessionId] else { return [] }
            s.lastEventAt = t
            if s.status == .needsPermission { s.status = .working; s.statusSince = t }
            sessions[e.sessionId] = s
            return []
        }

        var s = sessions[e.sessionId] ?? Session(id: e.sessionId, source: .cli, cwd: nil, fileName: nil, pid: nil,
                                                 status: .idle, turnStartedAt: nil, endedAt: nil,
                                                 statusSince: t, hasFile: false)
        if let c = e.cwd, !c.isEmpty { s.cwd = c }
        var notice: Notice?
        let old = s.status

        func set(_ st: SessionStatus) { if s.status != st { s.status = st; s.statusSince = t } }

        switch e.event {
        case "UserPromptSubmit":
            s.turnStartedAt = t; s.endedAt = nil; set(.working)
        case "Stop":
            let wasActive = old == .working || old == .needsPermission
            s.endedAt = t
            set(.done)
            if wasActive, let st = s.turnStartedAt {
                let d = t.timeIntervalSince(st)
                if d >= doneThreshold { notice = Notice(kind: .done, sessionId: s.id, name: s.displayName, duration: d, source: s.source) }
            }
        case "StopFailure":
            s.endedAt = t
            set(.error)
            notice = Notice(kind: .error, sessionId: s.id, name: s.displayName, duration: s.turnStartedAt.map { t.timeIntervalSince($0) }, source: s.source)
        case "PermissionRequest":
            set(.needsPermission)
            if old != .needsPermission { notice = permissionNotice(s, t) }
        case "Notification":
            switch e.notificationType {
            case "permission_prompt":
                set(.needsPermission)
                if old != .needsPermission { notice = permissionNotice(s, t) }
            case "idle_prompt":
                set(.idle)
            default: break
            }
        case "SessionStart":
            set(.idle)
        default:
            break
        }
        s.lastEventAt = t
        sessions[e.sessionId] = s
        if replay { return [] }
        return notice.map { [$0] } ?? []
    }

    private func permissionNotice(_ s: Session, _ t: Date) -> Notice {
        Notice(kind: .needsPermission, sessionId: s.id, name: s.displayName, duration: s.turnStartedAt.map { t.timeIntervalSince($0) }, source: s.source)
    }

    // MARK: Reconciliation with ~/.claude/sessions

    /// `files == nil` means the directory was unreadable: nothing is changed.
    /// `initial` drops sessions that were rebuilt from the log but have no live file.
    /// Produces no notices: interrupted turns are silent.
    public mutating func reconcile(files: [ClaudeSessionFile]?, now: Date,
                                   pidAlive: (Int) -> Bool, initial: Bool = false) {
        guard let files = files else { return }
        var seen = Set<String>()

        for f in files {
            if let pid = f.pid, !pidAlive(pid) {
                sessions[f.sessionId] = nil
                continue
            }
            seen.insert(f.sessionId)
            if var s = sessions[f.sessionId] {
                s.hasFile = true
                if let p = f.pid { s.pid = p }
                if let n = f.name, !n.isEmpty { s.fileName = n }
                if s.cwd == nil { s.cwd = f.cwd }
                s.source = SessionSource.fromEntrypoint(f.entrypoint)
                // Esc interrupt: Claude is idle in the file but we never saw a Stop.
                // Covers a turn blocked on a permission prompt too. Only the exact value "idle"
                // counts: "waiting" (seen locally, semantics unconfirmed) and any other
                // unknown value must NOT be treated as idle.
                if s.status == .working || s.status == .needsPermission, f.status == "idle", let su = f.statusUpdatedAt,
                   let st = s.turnStartedAt, su >= st.addingTimeInterval(-2),
                   now.timeIntervalSince(su) > interruptGrace {
                    s.status = .idle
                    s.statusSince = now
                }
                sessions[f.sessionId] = s
            } else {
                // Unknown status values (e.g. "waiting", semantics unconfirmed) are not busy;
                // no new notification is derived from them.
                let busy = f.status == "busy"
                let since = f.statusUpdatedAt ?? now
                sessions[f.sessionId] = Session(
                    id: f.sessionId, source: SessionSource.fromEntrypoint(f.entrypoint), cwd: f.cwd,
                    fileName: f.name, pid: f.pid, status: busy ? .working : .idle,
                    turnStartedAt: busy ? since : nil, endedAt: nil, statusSince: since, hasFile: true)
            }
        }

        for (id, s) in sessions where !seen.contains(id) {
            if s.hasFile || initial { sessions[id] = nil; continue }
            // No file and no SessionEnd seen: expire after the TTL.
            if now.timeIntervalSince(s.lastEventAt ?? s.statusSince) > SessionStore.noFileTTL { sessions[id] = nil }
        }
    }
}
