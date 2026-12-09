import Foundation

/// What one process looks like to the ancestor walk. `tty` is a device path such as `/dev/ttys003`.
public struct ProcInfo: Equatable, Sendable {
    public var ppid: Int
    public var name: String
    public var tty: String?
    public init(ppid: Int, name: String, tty: String?) { self.ppid = ppid; self.name = name; self.tty = tty }
}

/// Injectable process lookup (the app uses sysctl; tests use a fixed table).
public protocol ProcessInfoProviding {
    /// nil when the process does not exist.
    func info(pid: Int) -> ProcInfo?
}

/// A regular (Dock-visible) GUI application that owns a process.
public struct GUIApp: Equatable, Sendable {
    public var pid: Int
    public var bundleID: String?
    public init(pid: Int, bundleID: String?) { self.pid = pid; self.bundleID = bundleID }
}

public enum AncestorResult: Equatable, Sendable {
    case found(app: GUIApp, tty: String?)
    case noSuchProcess
    case noGUIAncestor
}

public enum TerminalKind: Equatable, Sendable {
    case terminalApp, iTerm2, other

    public static let terminalBundleID = "com.apple.Terminal"
    public static let iTermBundleID = "com.googlecode.iterm2"

    public static func from(bundleID: String?) -> TerminalKind {
        switch bundleID {
        case terminalBundleID: return .terminalApp
        case iTermBundleID: return .iTerm2
        default: return .other
        }
    }
}

/// Where a click on a session should take the user.
public enum JumpAction: Equatable, Sendable {
    /// Launch (if needed) and bring this app to the front.
    case app(bundleID: String)
    /// Find the terminal hosting this CLI process.
    case cliWindow
}

public enum Jump {
    public static let maxAncestorDepth = 32

    /// Source -> action. Claude chat and Claude-desktop Code sessions both live in the Claude app.
    public static func action(for source: SessionSource) -> JumpAction? {
        switch source {
        case .grokBot: return .app(bundleID: AXSignals.grokBundleID)
        case .claudeChat, .claudeDesktop: return .app(bundleID: AXSignals.claudeBundleID)
        case .cli: return .cliWindow
        default: return nil
        }
    }

    /// Walks parents of `pid` until `guiApp` recognises one. tty comes from `pid` itself.
    /// Cycle-safe and bounded by `maxDepth`.
    public static func findGUIAncestor(of pid: Int, provider: ProcessInfoProviding,
                                       guiApp: (Int) -> GUIApp?,
                                       maxDepth: Int = maxAncestorDepth) -> AncestorResult {
        guard let start = provider.info(pid: pid) else { return .noSuchProcess }
        var visited: Set<Int> = [pid]
        var cur = start.ppid
        var depth = 0
        while cur > 1, depth < maxDepth, !visited.contains(cur) {
            visited.insert(cur)
            if let app = guiApp(cur) { return .found(app: app, tty: start.tty) }
            guard let info = provider.info(pid: cur) else { return .noGUIAncestor }
            cur = info.ppid
            depth += 1
        }
        return .noGUIAncestor
    }

    /// Accepts only `/dev/ttys` followed by digits, so the value is safe to embed in a script.
    public static func isValidTTY(_ tty: String) -> Bool {
        let prefix = "/dev/ttys"
        guard tty.hasPrefix(prefix) else { return false }
        let digits = tty.dropFirst(prefix.count)
        return !digits.isEmpty && digits.count <= 6 && digits.allSatisfy { $0 >= "0" && $0 <= "9" }
    }

    /// Terminal.app: select the tab with this tty, raise its window, activate.
    /// Returns "ok" or "notfound" (app still activated). nil for an invalid tty.
    public static func terminalAppScript(tty: String) -> String? {
        guard isValidTTY(tty) else { return nil }
        return """
        tell application id "com.apple.Terminal"
            repeat with w in windows
                repeat with t in tabs of w
                    if tty of t is "\(tty)" then
                        if miniaturized of w then set miniaturized of w to false
                        set selected of t to true
                        set index of w to 1
                        activate
                        return "ok"
                    end if
                end repeat
            end repeat
            activate
            return "notfound"
        end tell
        """
    }

    /// iTerm2 (per iterm2.com/documentation-scripting.html; not run on this machine):
    /// select window, tab, session whose tty matches. Returns "ok" or "notfound".
    public static func iTermScript(tty: String) -> String? {
        guard isValidTTY(tty) else { return nil }
        return """
        tell application id "com.googlecode.iterm2"
            repeat with w in windows
                repeat with t in tabs of w
                    repeat with s in sessions of t
                        if tty of s is "\(tty)" then
                            tell w to select
                            tell t to select
                            tell s to select
                            return "ok"
                        end if
                    end repeat
                end repeat
            end repeat
            return "notfound"
        end tell
        """
    }

    public static func script(for kind: TerminalKind, tty: String) -> String? {
        switch kind {
        case .terminalApp: return terminalAppScript(tty: tty)
        case .iTerm2: return iTermScript(tty: tty)
        case .other: return nil
        }
    }

    /// Apple Event "not authorized" error number.
    public static let automationDeniedCode = -1743
}
