import Foundation

/// Every string and limit the Accessibility watcher depends on lives here, so an app update
/// or a different UI language only needs a change in this one place.
public enum AXSignals {
    public static let claudeBundleID = "com.anthropic.claudefordesktop"
    public static let grokBundleID = "com.anysphere.sand"

    /// Built-in values, as observed on real apps. Each signal is a set of candidate strings.
    public static let builtin = AXSignalSet(
        // Claude chat tab: present only while a response is being generated.
        // (The Code tab shows "Stop"/"Send" instead; deliberately not matched, hooks cover it.)
        claudeWorkingLabels: ["Stop response"],
        // Claude chat tab: composer buttons that prove the chat view is on screen.
        claudeIdleLabels: ["Send message", "Use voice mode"],
        // Grok Bot: a conversation button's description gets this suffix while its task runs.
        grokWorkingSuffixes: [", 工作中"],
        // Claude chat sidebar: each conversation is an AXLink whose title/description gets this
        // suffix while that conversation is generating. Known limit: a conversation whose real
        // title ends in "Running" cannot be told apart from a single scan.
        claudeLinkWorkingSuffixes: [" Running"])

    /// Active values: built-ins, optionally merged with signals.json. Set once at launch,
    /// before the scanner starts; read-only afterwards.
    public static var current: AXSignalSet = builtin

    public static var claudeWorkingLabels: Set<String> { Set(current.claudeWorkingLabels) }
    public static var claudeIdleLabels: Set<String> { Set(current.claudeIdleLabels) }
    public static var grokWorkingSuffixes: [String] { current.grokWorkingSuffixes }
    public static var claudeLinkWorkingSuffixes: [String] { current.claudeLinkWorkingSuffixes }
    /// The primary (first) suffix. The classifier matches all candidates in `grokWorkingSuffixes`.
    public static var grokWorkingSuffix: String { current.grokWorkingSuffixes.first ?? builtin.grokWorkingSuffixes[0] }

    /// Loads signals.json (if present and valid) over the built-ins. Invalid file: built-ins stay.
    /// Returns true when an override was applied.
    @discardableResult
    public static func loadOverrides(from url: URL = AITMPaths.signalsFile()) -> Bool {
        guard let data = try? Data(contentsOf: url),
              let merged = AXSignalSet.merged(builtin: builtin, overrideJSON: data) else { return false }
        current = merged
        return true
    }

    public static let claudeChatName = "Claude 聊天"
    public static let claudeChatID = "ax:claude-chat"
    /// Per-conversation Claude entries; the legacy single entry above is only a fallback.
    public static let claudeConvIDPrefix = "ax:claude-chat:"
    public static let grokIDPrefix = "ax:grok:"

    // Scan limits.
    public static let scanInterval: TimeInterval = 2
    public static let maxDepth = 60
    public static let maxNodes = 6000
    public static let maxScanSeconds: TimeInterval = 1.0
    /// Per-call AX messaging timeout, so an unresponsive app cannot stall a scan.
    public static let messagingTimeout: Float = 0.5

    /// Consecutive notWorking scans needed to call a turn finished.
    public static let confirmScans = 2
    /// working + unknown for longer than this: drop the entry silently.
    public static let unknownGrace: TimeInterval = 600
    /// Finished entries are forgotten after this long (memory hygiene only).
    public static let doneRetention: TimeInterval = 6 * 3600
}

/// One set of candidate strings per signal.
public struct AXSignalSet: Equatable, Sendable {
    public var claudeWorkingLabels: [String]
    public var claudeIdleLabels: [String]
    public var grokWorkingSuffixes: [String]
    public var claudeLinkWorkingSuffixes: [String]

    public init(claudeWorkingLabels: [String], claudeIdleLabels: [String], grokWorkingSuffixes: [String],
                claudeLinkWorkingSuffixes: [String] = [" Running"]) {
        self.claudeLinkWorkingSuffixes = claudeLinkWorkingSuffixes
        self.claudeWorkingLabels = claudeWorkingLabels
        self.claudeIdleLabels = claudeIdleLabels
        self.grokWorkingSuffixes = grokWorkingSuffixes
    }

    /// signals.json: {"mode": "append" (default) | "replace", "<signal>": ["candidate", ...], ...}.
    /// Unknown keys are ignored. Any type error, or non-JSON input, returns nil (caller keeps built-ins).
    /// An empty or all-blank list never replaces a built-in set, so a typo cannot disable a signal.
    public static func merged(builtin: AXSignalSet, overrideJSON data: Data) -> AXSignalSet? {
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        var replace = false
        if let m = obj["mode"] {
            guard let ms = m as? String, ms == "append" || ms == "replace" else { return nil }
            replace = ms == "replace"
        }
        var out = builtin
        func apply(_ key: String, _ base: [String]) -> [String]? {
            guard let raw = obj[key] else { return base }
            guard let arr = raw as? [String] else { return nil }
            // Blank check only; entries keep their exact text because suffixes carry a leading space.
            let extra = arr.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            if extra.isEmpty { return base }
            var list = replace ? [] : base
            for e in extra where !list.contains(e) { list.append(e) }
            return list
        }
        guard let a = apply("claudeWorkingLabels", builtin.claudeWorkingLabels),
              let b = apply("claudeIdleLabels", builtin.claudeIdleLabels),
              let c = apply("grokWorkingSuffixes", builtin.grokWorkingSuffixes),
              let d = apply("claudeLinkWorkingSuffixes", builtin.claudeLinkWorkingSuffixes) else { return nil }
        out.claudeWorkingLabels = a; out.claudeIdleLabels = b; out.grokWorkingSuffixes = c
        out.claudeLinkWorkingSuffixes = d
        return out
    }
}
