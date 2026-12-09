import AppKit
import UserNotifications

// Log file lives next to the .app bundle (spike dir).
let logURL = URL(fileURLWithPath: Bundle.main.bundlePath).deletingLastPathComponent().appendingPathComponent("result.log")

func log(_ s: String) {
    let line = "\(Date()) \(s)\n"
    if let h = try? FileHandle(forWritingTo: logURL) {
        h.seekToEndOfFile(); h.write(line.data(using: .utf8)!); try? h.close()
    } else {
        try? line.write(to: logURL, atomically: true, encoding: .utf8)
    }
}

final class Delegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    func userNotificationCenter(_ c: UNUserNotificationCenter, willPresent n: UNNotification,
                                withCompletionHandler h: @escaping (UNNotificationPresentationOptions) -> Void) {
        log("willPresent called")
        h([.banner, .sound])
    }

    func applicationDidFinishLaunching(_ note: Notification) {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.requestAuthorization(options: [.alert, .sound]) { granted, error in
            log("requestAuthorization granted=\(granted) error=\(String(describing: error))")
            center.getNotificationSettings { s in
                log("authorizationStatus rawValue=\(s.authorizationStatus.rawValue) (0=notDetermined 1=denied 2=authorized 3=provisional)")
                let content = UNMutableNotificationContent()
                content.title = "AI Task Monitor spike"
                content.body = "ad-hoc signed notification test"
                let req = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
                center.add(req) { err in
                    log(err.map { "add error: \($0)" } ?? "add succeeded (no error)")
                }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { log("exiting"); NSApp.terminate(nil) }
    }
}

let app = NSApplication.shared
let delegate = Delegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
