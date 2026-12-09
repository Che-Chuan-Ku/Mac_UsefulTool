import Foundation

/// Result of looking at one target's button labels.
public enum Observation: Equatable, Sendable {
    /// An in-progress signal is visible.
    case working
    /// No in-progress signal, but evidence that the relevant view is on screen.
    case notWorking
    /// Tree not exposed, window closed, or some other screen is showing.
    case unknown
}

/// Title/description of one AXButton (or, for Claude's sidebar, one AXLink). The only data ever taken from a target app.
public struct ButtonLabel: Equatable, Sendable {
    public var title: String
    public var description: String
    public init(title: String, description: String) { self.title = title; self.description = description }
}

public struct AXItem: Equatable, Sendable {
    public var id: String
    public var name: String
    public var observation: Observation
    public init(id: String, name: String, observation: Observation) {
        self.id = id; self.name = name; self.observation = observation
    }
}

public enum AXClassifier {
    /// `complete` is false when the scan hit a limit: absence of a signal then proves nothing.
    public static func claude(_ buttons: [ButtonLabel], complete: Bool = true) -> Observation {
        func has(_ set: Set<String>) -> Bool {
            buttons.contains { set.contains($0.title) || set.contains($0.description) }
        }
        if has(AXSignals.claudeWorkingLabels) { return .working }
        if complete && has(AXSignals.claudeIdleLabels) { return .notWorking }
        return .unknown
    }

    /// Grok Bot conversations: names currently working, and names seen idle.
    public static func grok(_ buttons: [ButtonLabel], complete: Bool = true) -> (working: Set<String>, idle: Set<String>) {
        var working = Set<String>(), idle = Set<String>()
        let suffixes = AXSignals.grokWorkingSuffixes
        for b in buttons where b.title.isEmpty && !b.description.isEmpty {
            if let suffix = suffixes.first(where: { b.description.hasSuffix($0) }) {
                let name = String(b.description.dropLast(suffix.count))
                if !name.isEmpty { working.insert(name) }
            } else {
                idle.insert(b.description)
            }
        }
        idle.subtract(working)
        return (working, complete ? idle : [])
    }

    /// Claude sidebar conversations (AXLink): names working (suffix stripped) and names seen idle.
    /// A conversation whose real title ends in the suffix is indistinguishable in one scan (known limit).
    public static func claudeLinks(_ links: [ButtonLabel], complete: Bool = true) -> (working: Set<String>, idle: Set<String>) {
        var working = Set<String>(), idle = Set<String>()
        let suffixes = AXSignals.claudeLinkWorkingSuffixes
        for l in links {
            var matched = false
            for text in [l.title, l.description] {
                if let suffix = suffixes.first(where: { text.hasSuffix($0) }) {
                    matched = true
                    let name = String(text.dropLast(suffix.count))
                    if !name.trimmingCharacters(in: .whitespaces).isEmpty { working.insert(name) }
                }
            }
            if !matched {
                let text = l.title.isEmpty ? l.description : l.title
                if !text.isEmpty { idle.insert(text) }
            }
        }
        idle.subtract(working)
        return (working, complete ? idle : [])
    }

    /// Everything the watcher needs for the Claude chat source from one scan.
    /// `retire` lists entry ids to drop silently (legacy fallback entry, hooks-covered names).
    public struct ClaudeChatScan: Equatable, Sendable {
        public var items: [AXItem]
        public var retire: Set<String>
    }

    /// Per-conversation entries from sidebar links. With no AXLink at all (sidebar not visible) it falls
    /// back to the single legacy entry driven by the composer buttons. Conversations whose title equals
    /// (trimmed) a claude-desktop hooks entry are skipped: hooks already cover that task.
    public static func claudeChat(buttons: [ButtonLabel], links: [ButtonLabel], complete: Bool = true,
                                  hooksDesktopNames: Set<String> = []) -> ClaudeChatScan {
        if links.isEmpty {
            return ClaudeChatScan(items: claudeItems(claude(buttons, complete: complete)), retire: [])
        }
        let covered = Set(hooksDesktopNames.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) })
        let c = claudeLinks(links, complete: complete)
        var retire: Set<String> = [AXSignals.claudeChatID]
        var items: [AXItem] = []
        for (names, obs) in [(c.working, Observation.working), (c.idle, Observation.notWorking)] {
            for n in names {
                let id = AXSignals.claudeConvIDPrefix + n
                if covered.contains(n.trimmingCharacters(in: .whitespacesAndNewlines)) { retire.insert(id); continue }
                items.append(AXItem(id: id, name: n, observation: obs))
            }
        }
        return ClaudeChatScan(items: items, retire: retire)
    }

    public static func claudeItems(_ o: Observation) -> [AXItem] {
        [AXItem(id: AXSignals.claudeChatID, name: AXSignals.claudeChatName, observation: o)]
    }

    public static func grokItems(working: Set<String>, idle: Set<String>) -> [AXItem] {
        working.map { AXItem(id: AXSignals.grokIDPrefix + $0, name: $0, observation: .working) }
            + idle.map { AXItem(id: AXSignals.grokIDPrefix + $0, name: $0, observation: .notWorking) }
    }
}

/// State transitions for accessibility-watched sessions. Pure logic: time and the
/// foreground flag are injected.
public struct AXWatcher {
    struct Entry {
        var session: Session
        var notWorkingStreak = 0
        var unclearSince: Date?
    }

    private var entries: [String: Entry] = [:]
    public var doneThreshold: TimeInterval

    public init(doneThreshold: TimeInterval = SessionStore.doneNoticeThreshold) {
        self.doneThreshold = doneThreshold
    }

    public var sessions: [Session] { entries.values.map(\.session) }

    /// Feeds one scan of one source. Entries of `source` missing from `items` count as unknown.
    /// `frontmost`: the target app is the frontmost app right now; a completion then stays silent.
    @discardableResult
    /// `retire`: ids of this source dropped silently before processing (no notice, whatever their state).
    public mutating func update(source: SessionSource, items: [AXItem], frontmost: Bool, now: Date,
                                retire: Set<String> = []) -> [Notice] {
        var notices: [Notice] = []
        for id in retire where entries[id]?.session.source == source { entries[id] = nil }
        var byID: [String: AXItem] = [:]
        for i in items { byID[i.id] = i }

        for i in items where i.observation == .working && entries[i.id] == nil {
            let s = Session(id: i.id, source: source, cwd: nil, fileName: i.name, pid: nil, status: .working,
                            turnStartedAt: now, endedAt: nil, statusSince: now, hasFile: false)
            entries[i.id] = Entry(session: s)
        }

        for (id, var e) in entries where e.session.source == source {
            let obs = byID[id]?.observation ?? .unknown
            switch (e.session.status, obs) {
            case (.working, .working):
                e.notWorkingStreak = 0; e.unclearSince = nil; e.session.statusUnclear = false
            case (.working, .notWorking):
                e.unclearSince = nil; e.session.statusUnclear = false
                e.notWorkingStreak += 1
                if e.notWorkingStreak >= AXSignals.confirmScans {
                    e.session.status = .done; e.session.statusSince = now; e.session.endedAt = now
                    e.notWorkingStreak = 0
                    if let st = e.session.turnStartedAt, !frontmost {
                        let d = now.timeIntervalSince(st)
                        if d >= doneThreshold {
                            notices.append(Notice(kind: .done, sessionId: id, name: e.session.displayName, duration: d))
                        }
                    }
                }
            case (.working, .unknown):
                e.notWorkingStreak = 0
                let since = e.unclearSince ?? now
                e.unclearSince = since
                e.session.statusUnclear = true
                if now.timeIntervalSince(since) > AXSignals.unknownGrace { entries[id] = nil; continue }
            case (_, .working):
                // A new turn on an already-finished entry.
                e = Entry(session: Session(id: id, source: source, cwd: nil, fileName: e.session.fileName, pid: nil,
                                           status: .working, turnStartedAt: now, endedAt: nil, statusSince: now, hasFile: false))
            default:
                // done + notWorking/unknown: stay done until retention expires.
                if let end = e.session.endedAt, now.timeIntervalSince(end) > AXSignals.doneRetention { entries[id] = nil; continue }
            }
            entries[id] = e
        }
        return notices
    }
}
