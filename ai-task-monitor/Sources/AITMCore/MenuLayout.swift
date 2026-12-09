import Foundation

/// Splits sessions into the "needs a look" main list and the collapsed idle list.
public enum MenuLayout {
    /// A finished (done) session stays in the main list this long after completion.
    public static let recentDoneWindow: TimeInterval = 30 * 60

    public struct Result: Equatable, Sendable {
        public var main: [Session]
        public var idle: [Session]
    }

    public static func doneAt(_ s: Session) -> Date { s.endedAt ?? s.statusSince }

    /// Main: needsPermission/error first, then working (longest running first),
    /// then done within the window (most recent first). Everything else is idle,
    /// sorted by source (CLI first) then name.
    public static func partition(_ sessions: [Session], now: Date) -> Result {
        func isMain(_ s: Session) -> Bool {
            switch s.status {
            case .working, .needsPermission, .error: return true
            case .done: return now.timeIntervalSince(doneAt(s)) < recentDoneWindow
            case .idle: return false
            }
        }
        func rank(_ s: Session) -> Int {
            switch s.status {
            case .needsPermission, .error: return 0
            case .working: return 1
            default: return 2
            }
        }
        func started(_ s: Session) -> Date { s.turnStartedAt ?? s.statusSince }

        let main = sessions.filter(isMain).sorted { a, b in
            let ra = rank(a), rb = rank(b)
            if ra != rb { return ra < rb }
            switch ra {
            case 1:
                if started(a) != started(b) { return started(a) < started(b) }
            case 2:
                if doneAt(a) != doneAt(b) { return doneAt(a) > doneAt(b) }
            default:
                if a.statusSince != b.statusSince { return a.statusSince < b.statusSince }
            }
            return a.id < b.id
        }
        let idle = sessions.filter { !isMain($0) }.sorted { a, b in
            let sa = sourceOrder(a.source), sb = sourceOrder(b.source)
            if sa != sb { return sa < sb }
            let c = a.displayName.localizedCaseInsensitiveCompare(b.displayName)
            if c != .orderedSame { return c == .orderedAscending }
            return a.id < b.id
        }
        return Result(main: main, idle: idle)
    }

    static func sourceOrder(_ s: SessionSource) -> Int {
        switch s {
        case .cli: return 0
        case .claudeDesktop: return 1
        case .claudeChat: return 2
        case .grokBot: return 3
        default: return 4
        }
    }

    public static func sourceLabel(_ s: SessionSource) -> String {
        switch s {
        case .cli: return "CLI"
        case .claudeDesktop: return "Claude 桌面"
        case .claudeChat: return "Claude 聊天"
        case .grokBot: return "Grok Bot"
        default: return s.rawValue
        }
    }
}
