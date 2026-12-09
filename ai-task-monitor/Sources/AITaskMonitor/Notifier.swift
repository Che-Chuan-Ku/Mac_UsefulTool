import Foundation
import UserNotifications
import AITMCore

/// What the panel shows about notification permission.
enum NotifState: Equatable {
    case allowed, alertsOff, denied, notDetermined, unavailable

    var label: String {
        switch self {
        case .allowed: return "已允許"
        case .alertsOff: return "已允許，但未顯示橫幅"
        case .denied: return "未允許"
        case .notDetermined: return "尚未決定"
        case .unavailable: return "無法使用（請從 .app 執行）"
        }
    }
    /// True when task-complete notices will not reach the user.
    var needsAction: Bool { self != .allowed && self != .unavailable }
}

/// Thin wrapper over UNUserNotificationCenter. Disabled when not running from an .app bundle.
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    static let enabled = Bundle.main.bundleURL.pathExtension == "app"

    // MARK: Diagnostics (status and error codes only; never session names or content)

    private static let logQueue = DispatchQueue(label: "aitm.notifier.log")
    private static let logLimit = 200_000
    private static let logKeep = 100_000

    static func diag(_ line: String) {
        logQueue.async {
            let dir = AITMPaths.home()
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let url = dir.appendingPathComponent("notifier.log")
            let data = Data("\(Date()) \(line)\n".utf8)
            if let h = try? FileHandle(forWritingTo: url) { h.seekToEndOfFile(); h.write(data); try? h.close() }
            else { try? data.write(to: url) }
            trimLog(url)
        }
    }

    /// Drops the oldest lines once the file passes the limit.
    private static func trimLog(_ url: URL) {
        guard let size = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? Int,
              size > logLimit, let all = try? Data(contentsOf: url) else { return }
        var tail = all.suffix(logKeep)
        if let nl = tail.firstIndex(of: 0x0A) { tail = tail[tail.index(after: nl)...] }
        try? Data(tail).write(to: url, options: .atomic)
    }

    /// Error as "domain/code" only, so no free text lands in the log.
    private static func errCode(_ e: Error?) -> String {
        guard let e else { return "nil" }
        let n = e as NSError
        return "\(n.domain)/\(n.code)"
    }

    // MARK: Permission

    static func fetchState(_ done: @escaping @Sendable (NotifState) -> Void) {
        guard enabled else { done(.unavailable); return }
        UNUserNotificationCenter.current().getNotificationSettings { s in
            switch s.authorizationStatus {
            case .denied: done(.denied)
            case .notDetermined: done(.notDetermined)
            default: done(s.alertSetting == .disabled ? .alertsOff : .allowed)
            }
        }
    }

    static func requestAuthorization(_ done: @escaping @Sendable (Bool, String?) -> Void) {
        guard enabled else { done(false, "請從 .app 執行"); return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { granted, err in
            diag("requestAuthorization granted=\(granted) err=\(errCode(err))")
            done(granted, err == nil ? nil : "要求通知權限失敗")
        }
    }

    /// Sends one notification now. `done` gets nil on success, else a short reason.
    static func sendTest(_ done: @escaping @Sendable (String?) -> Void) {
        guard enabled else { done("請從 .app 執行才能發送通知"); return }
        let c = UNUserNotificationCenter.current()
        c.getNotificationSettings { s in
            switch s.authorizationStatus {
            case .denied: diag("test blocked: denied"); done("通知權限被拒絕，請到系統設定開啟"); return
            case .notDetermined: diag("test blocked: notDetermined"); done("尚未取得通知權限，請先按「要求權限」"); return
            default: break
            }
            let content = UNMutableNotificationContent()
            content.title = "測試通知"
            content.body = "看到這則，代表任務完成時也會正常提醒你"
            content.sound = .default
            c.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)) { err in
                diag("test post err=\(errCode(err))")
                done(err == nil ? nil : "發送失敗（\(errCode(err))）")
            }
        }
    }

    // MARK: Instance (delegate + task notices)

    func start() {
        guard Self.enabled else { return }
        let c = UNUserNotificationCenter.current()
        c.delegate = self
        c.requestAuthorization(options: [.alert, .sound]) { granted, err in
            Self.diag("requestAuthorization granted=\(granted) err=\(Self.errCode(err))")
            c.getNotificationSettings { Self.diag("authorizationStatus=\($0.authorizationStatus.rawValue) alert=\($0.alertSetting.rawValue)") }
        }
    }

    func post(_ n: Notice) {
        guard Self.enabled else { return }
        let content = UNMutableNotificationContent()
        let dur = n.duration.map { " (\(Format.duration($0)))" } ?? ""
        switch n.kind {
        case .done: content.title = "任務完成"; content.body = "\(n.name)\(dur)"
        case .needsPermission: content.title = "需要你的授權"; content.body = "\(n.name)\(dur)"
        case .error: content.title = "任務出錯"; content.body = "\(n.name)\(dur)"
        }
        content.sound = .default
        // Routing info only. Accessibility-source ids embed conversation names, so they are omitted;
        // those sources jump to the app, which needs no id.
        var info: [String: String] = ["source": n.source.rawValue]
        if n.source == .cli || n.source == .claudeDesktop { info["sessionId"] = n.sessionId }
        content.userInfo = info
        let kind = "\(n.kind)"
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)) { err in
            Self.diag("post kind=\(kind) err=\(Self.errCode(err))")
        }
    }

    func userNotificationCenter(_ c: UNUserNotificationCenter, willPresent n: UNNotification,
                                withCompletionHandler h: @escaping (UNNotificationPresentationOptions) -> Void) {
        h([.banner, .sound])
    }

    func userNotificationCenter(_ c: UNUserNotificationCenter, didReceive r: UNNotificationResponse,
                                withCompletionHandler h: @escaping () -> Void) {
        let info = r.notification.request.content.userInfo
        let source = (info["source"] as? String).map { SessionSource(rawValue: $0) }
        let sid = info["sessionId"] as? String
        if r.actionIdentifier == UNNotificationDefaultActionIdentifier, let source {
            Task { @MainActor in Jumper.shared.jump(source: source, sessionId: sid) }
        }
        h()
    }
}
