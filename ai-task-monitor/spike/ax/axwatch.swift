import Cocoa
import ApplicationServices

// axwatch <seconds> <logpath>: poll Claude / Grok Bot AX trees every 1s, log signature-set diffs.
// Privacy: only role/title/description of button-like elements are read; never AXStaticText or values.
guard CommandLine.arguments.count >= 3, let duration = Double(CommandLine.arguments[1]) else {
    print("usage: axwatch <seconds> <logpath>"); exit(2)
}
let logPath = CommandLine.arguments[2]
guard AXIsProcessTrusted() else { print("AXIsProcessTrusted=false"); exit(1) }

let apps = ["Claude", "Grok Bot"]
let kinds: Set<String> = ["AXButton", "AXProgressIndicator", "AXBusyIndicator"]
let maxDepth = 60, maxNodes = 20000, maxScanSeconds = 2.0

func str(_ e: AXUIElement, _ a: String) -> String {
    var v: CFTypeRef?
    return AXUIElementCopyAttributeValue(e, a as CFString, &v) == .success ? (v as? String ?? "") : ""
}
func isBusy(_ e: AXUIElement) -> Bool {
    for a in ["AXElementBusy", "AXARIABusy"] {
        var v: CFTypeRef?
        if AXUIElementCopyAttributeValue(e, a as CFString, &v) == .success, let b = v as? Bool, b { return true }
    }
    return false
}
func clip(_ s: String) -> String { String(s.prefix(40)).replacingOccurrences(of: "\n", with: " ") }

func scan(_ root: AXUIElement) -> (sigs: Set<String>, nodes: Int, truncated: Bool) {
    var sigs = Set<String>(); var n = 0; var trunc = false
    let t0 = Date()
    func walk(_ e: AXUIElement, _ d: Int) {
        if d > maxDepth || n >= maxNodes || Date().timeIntervalSince(t0) > maxScanSeconds { trunc = true; return }
        n += 1
        let role = str(e, "AXRole"); let b = isBusy(e)
        if kinds.contains(role) {
            sigs.insert("\(role)|\(clip(str(e, "AXTitle")))|\(clip(str(e, "AXDescription")))\(b ? "|BUSY" : "")")
        } else if b { sigs.insert("\(role)|BUSY") }
        var c: CFTypeRef?
        if AXUIElementCopyAttributeValue(e, kAXChildrenAttribute as CFString, &c) == .success, let arr = c as? [AXUIElement] {
            for x in arr { walk(x, d + 1) }
        }
    }
    walk(root, 0)
    return (sigs, n, trunc)
}

let df = DateFormatter(); df.dateFormat = "yyyy-MM-dd HH:mm:ss"
func ts() -> String { df.string(from: Date()) }
FileManager.default.createFile(atPath: logPath, contents: nil)
let fh = FileHandle(forWritingAtPath: logPath)!
func log(_ s: String) { fh.write((s + "\n").data(using: .utf8)!); print(s) }

var prev: [String: Set<String>] = [:]
var prepared = Set<pid_t>()
let start = Date(); var maxScan = 0.0; var first = true
while Date().timeIntervalSince(start) < duration {
    let tick = Date()
    var baseline: [String] = []
    for name in apps {
        guard let app = NSWorkspace.shared.runningApplications.first(where: { $0.localizedName == name && $0.activationPolicy == .regular }) else {
            if first { baseline.append("\(name)=not-running") }
            if prev[name] != nil { log("\(ts()) \(name) +[] / -[app gone]"); prev[name] = nil }
            continue
        }
        let el = AXUIElementCreateApplication(app.processIdentifier)
        if !prepared.contains(app.processIdentifier) {
            _ = AXUIElementSetAttributeValue(el, "AXManualAccessibility" as CFString, kCFBooleanTrue)
            prepared.insert(app.processIdentifier)
            Thread.sleep(forTimeInterval: 1.5)
        }
        let t0 = Date()
        let r = scan(el)
        let dt = Date().timeIntervalSince(t0); maxScan = max(maxScan, dt)
        if first { baseline.append("\(name)=\(r.sigs.count) sigs/\(r.nodes) nodes/\(String(format: "%.2f", dt))s\(r.truncated ? " TRUNC" : "")") }
        else if let p = prev[name], p != r.sigs {
            let add = r.sigs.subtracting(p).sorted().joined(separator: "; ")
            let rem = p.subtracting(r.sigs).sorted().joined(separator: "; ")
            log("\(ts()) \(name) +[\(add)] / -[\(rem)]")
        }
        prev[name] = r.sigs
    }
    if first { log("\(ts()) BASELINE " + baseline.joined(separator: " ")); first = false }
    let rest = 1.0 - Date().timeIntervalSince(tick)
    if rest > 0 { Thread.sleep(forTimeInterval: rest) }
}
log("\(ts()) END maxScan=\(String(format: "%.2f", maxScan))s")
