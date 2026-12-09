import AppKit
import ServiceManagement
import AITMCore

/// Hooks / login-item state shown in the panel's settings section.
@MainActor
final class SettingsModel: ObservableObject {
    static let shared = SettingsModel()

    @Published private(set) var hooksStatus: HooksStatus = .notInstalled
    @Published private(set) var loginEnabled = false
    @Published private(set) var loginNeedsApproval = false
    /// Last operation result or error; shown in the panel.
    @Published var message: String?
    @Published var messageIsError = false

    @Published private(set) var notifState: NotifState = .unavailable

    private let installer = HooksInstaller()

    /// Hook binary inside this app bundle; nil when not running from a bundle (e.g. `swift run`).
    var hookPath: String? {
        guard Bundle.main.bundleURL.pathExtension == "app" else { return nil }
        let u = Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/\(HooksConfig.executableName)")
        return FileManager.default.isExecutableFile(atPath: u.path) ? u.path : nil
    }

    var hooksOK: Bool { hooksStatus == .installed }

    func refresh() {
        if let p = hookPath { setIfChanged(installer.status(hookPath: p)) }
        else { setIfChanged(.unreadable("找不到 aitm-hook（請從 .app 執行）")) }
        let st = SMAppService.mainApp.status
        let on = st == .enabled, appr = st == .requiresApproval
        if on != loginEnabled { loginEnabled = on }
        if appr != loginNeedsApproval { loginNeedsApproval = appr }
        Notifier.fetchState { st in
            DispatchQueue.main.async { MainActor.assumeIsolated { if st != self.notifState { self.notifState = st } } }
        }
    }

    /// Not determined -> ask; otherwise open System Settings. The per-app deep link is not
    /// documented, so this opens the Notifications pane (com.apple.Notifications-Settings.extension).
    func fixNotifications() {
        if notifState == .notDetermined {
            Notifier.requestAuthorization { _, err in
                DispatchQueue.main.async { MainActor.assumeIsolated {
                    if let err { self.report(err, error: true) }
                    self.refresh()
                } }
            }
        } else if let u = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") {
            NSWorkspace.shared.open(u)
        }
    }

    func sendTestNotification() {
        Notifier.sendTest { reason in
            DispatchQueue.main.async { MainActor.assumeIsolated {
                if let reason { self.report(reason, error: true) } else { self.report("已發送測試通知", error: false) }
                self.refresh()
            } }
        }
    }

    private func setIfChanged(_ s: HooksStatus) { if s != hooksStatus { hooksStatus = s } }

    func installHooks() {
        guard let p = hookPath else { report("找不到 aitm-hook，請從 .app 執行", error: true); return }
        run { try installer.install(hookPath: p) }
    }

    func removeHooks() { run { try installer.remove() } }

    private func run(_ op: () throws -> String) {
        do { report(try op(), error: false) }
        catch { report((error as? LocalizedError)?.errorDescription ?? error.localizedDescription, error: true) }
        refresh()
    }

    func setLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            report(on ? "已設定登入時啟動" : "已取消登入時啟動", error: false)
        } catch {
            report("登入時啟動設定失敗：\(error.localizedDescription)", error: true)
        }
        refresh()
        if on && loginNeedsApproval {
            report("需要在「系統設定 → 一般 → 登入項目」允許 AI Task Monitor", error: true)
        }
    }

    func openLoginItems() { SMAppService.openSystemSettingsLoginItems() }

    private func report(_ m: String, error: Bool) { message = m; messageIsError = error }
}
