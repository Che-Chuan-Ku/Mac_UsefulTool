import Foundation

/// One line of events.jsonl. Deliberately holds no conversation content.
public struct HookEvent: Codable, Equatable, Sendable {
    public var ts: Double          // epoch seconds
    public var event: String
    public var sessionId: String
    public var cwd: String?
    public var notificationType: String?
    /// Present only when the hook fired inside a subagent (value is the subagent id).
    public var agentId: String?

    enum CodingKeys: String, CodingKey {
        case ts, event, cwd
        case sessionId = "session_id"
        case agentId = "agent_id"
        case notificationType = "notification_type"
    }

    public init(ts: Double, event: String, sessionId: String, cwd: String? = nil, notificationType: String? = nil, agentId: String? = nil) {
        self.ts = ts; self.event = event; self.sessionId = sessionId
        self.cwd = cwd; self.notificationType = notificationType; self.agentId = agentId
    }

    public var date: Date { Date(timeIntervalSince1970: ts) }

    /// Builds an event from raw hook stdin. Only whitelisted fields are read;
    /// everything else (prompt, last_assistant_message, message, ...) is dropped.
    public static func fromHookInput(_ data: Data, now: Date = Date()) -> HookEvent? {
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let name = obj["hook_event_name"] as? String, !name.isEmpty,
              let sid = obj["session_id"] as? String, !sid.isEmpty
        else { return nil }
        return HookEvent(ts: now.timeIntervalSince1970, event: name, sessionId: sid,
                         cwd: obj["cwd"] as? String,
                         notificationType: obj["notification_type"] as? String,
                         agentId: (obj["agent_id"] as? String).flatMap { $0.isEmpty ? nil : $0 })
    }

    /// Single JSON line terminated by newline.
    public func encodedLine() -> Data? {
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard var d = try? enc.encode(self) else { return nil }
        d.append(0x0A)
        return d
    }

    public static func parseLine(_ line: Data) -> HookEvent? {
        try? JSONDecoder().decode(HookEvent.self, from: line)
    }
}
