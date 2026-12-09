import AppKit
import Foundation
import AITMCore

@MainActor
final class Monitor: ObservableObject {
    static let shared = Monitor()

    @Published private(set) var sessions: [Session] = []
    private var store = SessionStore()
    private var offset: UInt64 = 0
    private var inode: UInt64?
    private let notifier = Notifier()
    private let eventsURL = AITMPaths.eventsFile()
    private let sessionsDir = AITMPaths.claudeSessionsDir()
    private var started = false
    private var ax = AXWatcher()
    private var scanner: AXScanner?
    @Published private(set) var axTrusted = true

    var workingCount: Int { sessions.filter { $0.status == .working }.count }
    var needsAttention: Bool { sessions.contains { $0.status == .needsPermission || $0.status == .error } }

    func start() {
        guard !started else { return }
        started = true
        // Optional user override of Accessibility signal strings; must precede the scanner.
        AXSignals.loadOverrides()
        notifier.start()
        SettingsModel.shared.refresh()
        try? FileManager.default.createDirectory(at: AITMPaths.home(), withIntermediateDirectories: true)
        EventLog.truncateIfNeeded(eventsURL)

        // Rebuild state from the log; replayed events never notify.
        let replay = EventLog.readNew(from: eventsURL, offset: 0)
        for e in replay.events { store.apply(e, replay: true) }
        offset = replay.offset; inode = replay.inode
        reconcile(initial: true)

        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.pollEvents() }
        }
        // Periodic truncation. Drain pending events first so none are lost to the rewrite.
        Timer.scheduledTimer(withTimeInterval: 600, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.pollEvents()
                EventLog.truncateIfNeeded(self.eventsURL)
            }
        }
        Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.reconcile(initial: false)
                SettingsModel.shared.refresh()
            }
        }
        let sc = AXScanner { [weak self] r in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.handleAX(r) } }
        }
        scanner = sc
        sc.start()
    }

    private func pollEvents() {
        let r = EventLog.readNew(from: eventsURL, offset: offset, inode: inode)
        offset = r.offset; inode = r.inode
        guard !r.events.isEmpty else { return }
        // File shrank or was replaced: everything re-read is old, apply silently.
        for e in r.events { for n in store.apply(e, replay: r.reset) { notifier.post(n) } }
        publish()
    }

    private func reconcile(initial: Bool) {
        store.reconcile(files: ClaudeSessionFile.readAll(in: sessionsDir), now: Date(),
                        pidAlive: isProcessAlive, initial: initial)
        publish()
    }

    private func handleAX(_ r: AXScanResult) {
        if r.trusted != axTrusted { axTrusted = r.trusted }
        let now = Date()
        // Frontmost is read at completion time: a user who is looking at the app needs no notice.
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let claudeFront = r.claudePID != nil && front == r.claudePID
        let grokFront = r.grokPID != nil && front == r.grokPID
        let hookNames = Set(store.sessions.values.filter { $0.source == .claudeDesktop }.map(\.displayName))
        let chat = AXClassifier.claudeChat(buttons: r.claudeButtons, links: r.claudeLinks, complete: r.claudeComplete,
                                           hooksDesktopNames: hookNames)
        var notices = ax.update(source: .claudeChat, items: chat.items, frontmost: claudeFront, now: now,
                                retire: chat.retire).map { var n = $0; n.source = .claudeChat; return n }
        notices += ax.update(source: .grokBot, items: AXClassifier.grokItems(working: r.grokWorking, idle: r.grokIdle),
                             frontmost: grokFront, now: now).map { var n = $0; n.source = .grokBot; return n }
        for n in notices { notifier.post(n) }
        publish()
    }

    private func publish() {
        let s = store.sorted() + ax.sessions
        if s != sessions { sessions = s }
    }
}
