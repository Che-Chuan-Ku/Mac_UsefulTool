import Foundation

public enum AITMPaths {
    public static func home(env: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        if let h = env["AITM_HOME"], !h.isEmpty { return URL(fileURLWithPath: h, isDirectory: true) }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/AITaskMonitor", isDirectory: true)
    }

    public static func eventsFile(env: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        home(env: env).appendingPathComponent("events.jsonl")
    }

    public static func claudeSessionsDir(env: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        let base: URL
        if let h = env["AITM_CLAUDE_HOME"], !h.isEmpty { base = URL(fileURLWithPath: h, isDirectory: true) }
        else { base = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude", isDirectory: true) }
        return base.appendingPathComponent("sessions", isDirectory: true)
    }

    /// Optional user override for Accessibility signal strings.
    public static func signalsFile(env: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        home(env: env).appendingPathComponent("signals.json")
    }

    /// Claude Code user settings (AITM_CLAUDE_HOME overrides the ~/.claude directory).
    public static func claudeSettingsFile(env: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        claudeHome(env: env).appendingPathComponent("settings.json")
    }

    static func claudeHome(env: [String: String]) -> URL {
        if let h = env["AITM_CLAUDE_HOME"], !h.isEmpty { return URL(fileURLWithPath: h, isDirectory: true) }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude", isDirectory: true)
    }
}
