import AppKit
import Darwin
import AITMCore

/// pid -> parent/name/tty via sysctl(KERN_PROC_PID); no subprocess.
struct SysctlProcessInfo: ProcessInfoProviding {
    func info(pid: Int) -> ProcInfo? {
        guard pid > 0, pid <= Int(Int32.max) else { return nil }
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, Int32(pid)]
        var kp = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        guard sysctl(&mib, 4, &kp, &size, nil, 0) == 0, size > 0, Int(kp.kp_proc.p_pid) == pid else { return nil }
        let name = withUnsafePointer(to: &kp.kp_proc.p_comm) {
            $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXCOMLEN) + 1) { String(cString: $0) }
        }
        var tty: String?
        let dev = kp.kp_eproc.e_tdev
        if dev != -1, let n = devname(dev, S_IFCHR) { tty = "/dev/" + String(cString: n) }
        return ProcInfo(ppid: Int(kp.kp_eproc.e_ppid), name: name, tty: tty)
    }
}

/// Click / notification-click handling: bring the session's window to the front.
/// Only ever activates apps and selects a Terminal/iTerm2 tab; sends no keys and closes nothing.
@MainActor
final class Jumper: ObservableObject {
    static let shared = Jumper()

    /// One-line result shown in the panel; clears itself.
    @Published private(set) var message: String?
    private var token = 0
    private let queue = DispatchQueue(label: "aitm.jump")

    func jump(_ s: Session) { run(source: s.source, pid: s.pid) }

    /// From a notification click. The session may be gone by now.
    func jump(source: SessionSource, sessionId: String?) {
        let s = sessionId.flatMap { id in Monitor.shared.sessions.first { $0.id == id } }
        run(source: s?.source ?? source, pid: s?.pid, silentIfMissing: true)
    }

    /// Closes the menu bar panel (unverified on all macOS versions; harmless if nothing matches).
    func closePanel() {
        if let w = NSApp.keyWindow, w is NSPanel { w.close() }
    }

    private func show(_ m: String) {
        message = m
        token += 1
        let mine = token
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            if self.token == mine { self.message = nil }
        }
    }

    private func run(source: SessionSource, pid: Int?, silentIfMissing: Bool = false) {
        closePanel()
        guard let action = Jump.action(for: source) else { show("不支援跳轉這個來源"); return }
        switch action {
        case .app(let bid):
            if !Self.activate(bundleID: bid) { show("找不到或無法開啟對應的 app") }
        case .cliWindow:
            guard let pid else { if !silentIfMissing { show("找不到這個 session 的視窗") }; return }
            queue.async { [weak self] in
                let r = Self.locate(pid: pid)
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.finish(r, silentIfMissing: silentIfMissing) } }
            }
        }
    }

    private struct Located { var app: GUIApp?; var tty: String?; var scriptNote: String? }

    /// Background: find the host app, and for Terminal/iTerm2 run the tab-selecting script.
    private nonisolated static func locate(pid: Int) -> Located {
        let r = Jump.findGUIAncestor(of: pid, provider: SysctlProcessInfo()) { p in
            guard let a = NSRunningApplication(processIdentifier: pid_t(p)), a.activationPolicy == .regular else { return nil }
            return GUIApp(pid: p, bundleID: a.bundleIdentifier)
        }
        guard case .found(let app, let tty) = r else { return Located() }
        let kind = TerminalKind.from(bundleID: app.bundleID)
        guard kind != .other, let tty, let src = Jump.script(for: kind, tty: tty) else {
            return Located(app: app, tty: tty)
        }
        var err: NSDictionary?
        let out = NSAppleScript(source: src)?.executeAndReturnError(&err)
        if let err {
            let code = (err[NSAppleScript.errorNumber] as? Int) ?? 0
            return Located(app: app, tty: tty, scriptNote: code == Jump.automationDeniedCode
                ? "未允許自動化，只能切到終端機。可到「系統設定 → 隱私權與安全性 → 自動化」開啟"
                : "切換分頁失敗（錯誤碼 \(code)），已切到終端機")
        }
        if out?.stringValue == "notfound" { return Located(app: app, tty: tty, scriptNote: "找不到對應的分頁，已切到終端機") }
        return Located(app: app, tty: tty, scriptNote: "ok")
    }

    private func finish(_ l: Located, silentIfMissing: Bool) {
        guard let app = l.app else { if !silentIfMissing { show("找不到這個 session 的視窗") }; return }
        if l.scriptNote == "ok" { return }   // script already activated the app
        if !Self.activate(pid: app.pid) { show("無法切換到終端機") }
        else if let n = l.scriptNote { show(n) }
    }

    @discardableResult
    private static func activate(bundleID: String) -> Bool {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return false }
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: cfg) { _, _ in }
        return true
    }

    @discardableResult
    private static func activate(pid: Int) -> Bool {
        guard let a = NSRunningApplication(processIdentifier: pid_t(pid)) else { return false }
        if let url = a.bundleURL {
            let cfg = NSWorkspace.OpenConfiguration()
            cfg.activates = true
            NSWorkspace.shared.openApplication(at: url, configuration: cfg) { _, _ in }
            return true
        }
        return a.activate()
    }
}
