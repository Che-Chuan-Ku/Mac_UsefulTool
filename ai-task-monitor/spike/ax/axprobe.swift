import Cocoa
import ApplicationServices

// axprobe <seconds> <logpath>: poll Claude AX tree every 1s, signature for EVERY element, log set diffs.
// Privacy: AXStaticText / AXTextArea / AXTextField keep only role|subrole|region; no values are read for them.
guard CommandLine.arguments.count >= 3, let duration = Double(CommandLine.arguments[1]) else {
    print("usage: axprobe <seconds> <logpath>"); exit(2)
}
let logPath = CommandLine.arguments[2]
guard AXIsProcessTrusted() else { print("AXIsProcessTrusted=false"); exit(1) }

let appName = "Claude"
let maxDepth = 60, maxNodes = 20000, maxScanSeconds = 2.0
let textRoles: Set<String> = ["AXStaticText", "AXTextArea", "AXTextField"]
let valueRoles: Set<String> = ["AXProgressIndicator", "AXBusyIndicator", "AXImage"]
let attrNames: [String] = ["AXRole", "AXSubrole", "AXTitle", "AXDescription", "AXElementBusy",
                             "AXDOMClassList", "AXRoleDescription", "AXSelected", "AXDOMIdentifier"]

func clip(_ s: String, _ n: Int) -> String {
    String(s.prefix(n)).replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "|", with: "/")
}
func asStr(_ v: Any?) -> String { (v as? String) ?? "" }
func asBool(_ v: Any?) -> Bool? {
    if let b = v as? Bool { return b }
    if let n = v as? NSNumber { return n.boolValue }
    return nil
}

func scan(_ root: AXUIElement) -> (sigs: Set<String>, nodes: Int, truncated: Bool) {
    var sigs = Set<String>(); var n = 0; var trunc = false
    let t0 = Date()
    func walk(_ e: AXUIElement, _ d: Int, _ region: String) {
        if d > maxDepth || n >= maxNodes || Date().timeIntervalSince(t0) > maxScanSeconds { trunc = true; return }
        n += 1
        var raw: CFArray?
        var vals = [Any?](repeating: nil, count: attrNames.count)
        if AXUIElementCopyMultipleAttributeValues(e, attrNames as CFArray, AXCopyMultipleAttributeOptions(rawValue: 0), &raw) == .success,
           let arr = raw as? [Any] {
            for (i, x) in arr.enumerated() where i < vals.count {
                // AXValueRef of kAXValueAXErrorType means "unreadable": treat as nil.
                if CFGetTypeID(x as CFTypeRef) == AXValueGetTypeID() { continue }
                vals[i] = x
            }
        }
        let role = asStr(vals[0]), sub = asStr(vals[1])
        let title = asStr(vals[2]), desc = asStr(vals[3])
        let domId = asStr(vals[8])
        let isText = textRoles.contains(role)
        if isText {
            sigs.insert("\(role)|\(sub)|||\(clip(region, 20))")
        } else {
            var flags: [String] = []
            if let b = asBool(vals[4]), b { flags.append("busy=1") }
            if valueRoles.contains(role) {
                var v: CFTypeRef?
                if AXUIElementCopyAttributeValue(e, "AXValue" as CFString, &v) == .success, let vv = v,
                   CFGetTypeID(vv) != AXValueGetTypeID() {
                    flags.append("val=\(clip("\(vv)", 20))")
                }
            }
            if let cl = vals[5] as? [String], !cl.isEmpty { flags.append("cls=" + cl.prefix(5).map { clip($0, 24) }.joined(separator: "/")) }
            let rd = asStr(vals[6]); if !rd.isEmpty { flags.append("rd=\(clip(rd, 24))") }
            if let s = asBool(vals[7]), s { flags.append("sel=1") }
            sigs.insert("\(role)|\(sub)|\(clip(title, 30))|\(clip(desc, 30))|\(flags.joined(separator: ","))|\(clip(region, 20))")
        }
        // Region hint for descendants: nearest named ancestor (never derived from text elements).
        var next = region
        if !isText {
            if (role == "AXGroup" || role == "AXList"), !title.isEmpty { next = title }
            else if (role == "AXGroup" || role == "AXList"), !desc.isEmpty { next = desc }
            else if !domId.isEmpty { next = domId }
            else if sub.hasPrefix("AXLandmark") { next = sub }
        }
        var c: CFTypeRef?
        if AXUIElementCopyAttributeValue(e, kAXChildrenAttribute as CFString, &c) == .success, let kids = c as? [AXUIElement] {
            for x in kids { walk(x, d + 1, next) }
        }
    }
    walk(root, 0, "")
    return (sigs, n, trunc)
}

let df = DateFormatter(); df.dateFormat = "yyyy-MM-dd HH:mm:ss"
func ts() -> String { df.string(from: Date()) }
FileManager.default.createFile(atPath: logPath, contents: nil)
let fh = FileHandle(forWritingAtPath: logPath)!
func log(_ s: String) { fh.write((s + "\n").data(using: .utf8)!); print(s) }

var prev: Set<String>? = nil
var prepared = Set<pid_t>()
let start = Date(); var maxScan = 0.0; var first = true
while Date().timeIntervalSince(start) < duration {
    let tick = Date()
    guard let app = NSWorkspace.shared.runningApplications.first(where: { $0.localizedName == appName && $0.activationPolicy == .regular }) else {
        if first { log("\(ts()) BASELINE \(appName)=not-running"); first = false }
        else if prev != nil { log("\(ts()) +[] / -[app gone]"); prev = nil }
        Thread.sleep(forTimeInterval: 1.0); continue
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
    if first {
        log("\(ts()) BASELINE \(appName)=\(r.sigs.count) sigs/\(r.nodes) nodes/\(String(format: "%.2f", dt))s\(r.truncated ? " TRUNC" : "")"); first = false
        // Optional: AXPROBE_DUMP=1 writes the full baseline signature set (for discovering which flags exist).
        if ProcessInfo.processInfo.environment["AXPROBE_DUMP"] != nil { for s in r.sigs.sorted() { log("  = \(s)") } }
    } else if let p = prev, p != r.sigs {
        let add = r.sigs.subtracting(p).sorted().joined(separator: "; ")
        let rem = p.subtracting(r.sigs).sorted().joined(separator: "; ")
        log("\(ts()) +[\(add)] / -[\(rem)]")
    }
    prev = r.sigs
    let rest = 1.0 - Date().timeIntervalSince(tick)
    if rest > 0 { Thread.sleep(forTimeInterval: rest) }
}
log("\(ts()) END maxScan=\(String(format: "%.2f", maxScan))s")
