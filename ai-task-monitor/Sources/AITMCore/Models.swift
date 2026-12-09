import Foundation

public enum SessionStatus: String, Codable, Sendable {
    case working, done, needsPermission, error, idle
}

/// Where a session comes from. A string wrapper so later phases can add sources
/// (e.g. accessibility-watched chat apps) without touching the state machine.
public struct SessionSource: RawRepresentable, Codable, Hashable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let cli = SessionSource(rawValue: "cli")
    public static let claudeDesktop = SessionSource(rawValue: "claude-desktop")
    /// Accessibility-watched desktop chat apps (P2).
    public static let claudeChat = SessionSource(rawValue: "claude-chat")
    public static let grokBot = SessionSource(rawValue: "grok-bot")

    /// Maps the `entrypoint` field of a Claude Code sessions file.
    public static func fromEntrypoint(_ e: String?) -> SessionSource {
        guard let e = e, !e.isEmpty, e != "cli" else { return .cli }
        return .claudeDesktop
    }
}

public struct Session: Equatable, Identifiable, Sendable {
    public var id: String
    public var source: SessionSource
    public var cwd: String?
    public var fileName: String?
    public var pid: Int?
    public var status: SessionStatus
    /// Start of the current turn (set by UserPromptSubmit or discovery of a busy session).
    public var turnStartedAt: Date?
    /// End of the last turn (done/error).
    public var endedAt: Date?
    /// When `status` last changed.
    public var statusSince: Date
    /// True once a sessions file has been matched to this session.
    public var hasFile: Bool
    /// Time of the last hook event applied to this session (used for the no-file TTL).
    public var lastEventAt: Date? = nil
    /// Accessibility sources only: still shown as working, but the signal is currently not visible.
    public var statusUnclear: Bool = false

    public var displayName: String {
        if let n = fileName, !n.isEmpty { return n }
        if let c = cwd, !c.isEmpty {
            let last = (c as NSString).lastPathComponent
            if !last.isEmpty { return last }
        }
        return String(id.prefix(8))
    }

    /// Seconds to show next to the status, or nil when meaningless.
    public func elapsed(now: Date) -> TimeInterval? {
        switch status {
        case .working, .needsPermission:
            return turnStartedAt.map { max(0, now.timeIntervalSince($0)) }
        case .done, .error:
            if let s = turnStartedAt, let e = endedAt { return max(0, e.timeIntervalSince(s)) }
            return nil
        case .idle:
            return max(0, now.timeIntervalSince(statusSince))
        }
    }
}

public struct Notice: Equatable, Sendable {
    public enum Kind: Sendable { case done, needsPermission, error }
    public var kind: Kind
    public var sessionId: String
    public var name: String
    public var duration: TimeInterval?
    /// Where the session came from (used to route a notification click).
    public var source: SessionSource = .cli
}

public enum Format {
    public static func duration(_ t: TimeInterval) -> String {
        let s = Int(t)
        if s < 60 { return "\(s)s" }
        if s < 3600 { return "\(s / 60)m \(s % 60)s" }
        return "\(s / 3600)h \((s % 3600) / 60)m"
    }
}
