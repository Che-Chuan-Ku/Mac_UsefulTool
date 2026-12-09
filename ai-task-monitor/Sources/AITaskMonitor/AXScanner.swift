import AppKit
import ApplicationServices
import AITMCore

/// One scan tick's worth of observations. Holds conversation names in memory only.
struct AXScanResult: Sendable {
    var trusted: Bool
    var claudeButtons: [ButtonLabel] = []
    var claudeLinks: [ButtonLabel] = []
    var claudeComplete = false
    var grokWorking: Set<String> = []
    var grokIdle: Set<String> = []
    var claudePID: pid_t?
    var grokPID: pid_t?
}

/// Polls the target apps' Accessibility trees on a private background queue.
/// Reads only AXButton title/description (plus AXLink for Claude's sidebar). The only write to a target app is AXManualAccessibility.
/// Never clicks, focuses or types; nothing read is logged or persisted.
final class AXScanner: @unchecked Sendable {
    private let queue = DispatchQueue(label: "aitm.ax.scan", qos: .utility)
    private var timer: DispatchSourceTimer?
    private var preparedAt: [pid_t: Date] = [:]   // queue-confined
    private var prompted = false                   // queue-confined
    private let onResult: @Sendable (AXScanResult) -> Void

    init(onResult: @escaping @Sendable (AXScanResult) -> Void) { self.onResult = onResult }

    func start() {
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + 0.5, repeating: AXSignals.scanInterval, leeway: .milliseconds(200))
        t.setEventHandler { [weak self] in self?.tick() }
        timer = t
        t.resume()
    }

    private func tick() {
        // Prompt only on the first check; later checks are silent re-checks so granting
        // access takes effect without a restart.
        let trusted: Bool
        if !prompted {
            prompted = true
            trusted = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        } else {
            trusted = AXIsProcessTrusted()
        }
        var r = AXScanResult(trusted: trusted)
        guard trusted else { onResult(r); return }

        if let app = NSRunningApplication.runningApplications(withBundleIdentifier: AXSignals.claudeBundleID).first {
            r.claudePID = app.processIdentifier
            if let s = scan(app, links: true) {
                r.claudeButtons = s.buttons; r.claudeLinks = s.links; r.claudeComplete = s.complete
            }
        }
        if let app = NSRunningApplication.runningApplications(withBundleIdentifier: AXSignals.grokBundleID).first {
            r.grokPID = app.processIdentifier
            if let s = scan(app) {
                let g = AXClassifier.grok(s.buttons, complete: s.complete)
                r.grokWorking = g.working; r.grokIdle = g.idle
            }
        }
        // Forget pids that are gone so a relaunch gets AXManualAccessibility again.
        let live = Set([r.claudePID, r.grokPID].compactMap { $0 })
        preparedAt = preparedAt.filter { live.contains($0.key) }
        onResult(r)
    }

    /// nil while the tree is still growing after AXManualAccessibility was just set.
    private func scan(_ app: NSRunningApplication, links wantLinks: Bool = false)
        -> (buttons: [ButtonLabel], links: [ButtonLabel], complete: Bool)? {
        let pid = app.processIdentifier
        let root = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(root, AXSignals.messagingTimeout)
        if preparedAt[pid] == nil {
            _ = AXUIElementSetAttributeValue(root, "AXManualAccessibility" as CFString, kCFBooleanTrue)
            preparedAt[pid] = Date()
            return nil
        }
        if Date().timeIntervalSince(preparedAt[pid]!) < 2 { return nil }

        var buttons: [ButtonLabel] = []
        var links: [ButtonLabel] = []
        var nodes = 0, complete = true
        let t0 = Date()
        func str(_ e: AXUIElement, _ a: String) -> String {
            var v: CFTypeRef?
            return AXUIElementCopyAttributeValue(e, a as CFString, &v) == .success ? (v as? String ?? "") : ""
        }
        func walk(_ e: AXUIElement, _ depth: Int) {
            if depth > AXSignals.maxDepth || nodes >= AXSignals.maxNodes
                || Date().timeIntervalSince(t0) > AXSignals.maxScanSeconds { complete = false; return }
            nodes += 1
            let role = str(e, "AXRole")
            if role == "AXButton" {
                buttons.append(ButtonLabel(title: str(e, "AXTitle"), description: str(e, "AXDescription")))
            } else if wantLinks && role == "AXLink" {
                links.append(ButtonLabel(title: str(e, "AXTitle"), description: str(e, "AXDescription")))
            }
            var c: CFTypeRef?
            if AXUIElementCopyAttributeValue(e, kAXChildrenAttribute as CFString, &c) == .success,
               let kids = c as? [AXUIElement] {
                for k in kids { walk(k, depth + 1) }
            }
        }
        walk(root, 0)
        return (buttons, links, complete)
    }
}
