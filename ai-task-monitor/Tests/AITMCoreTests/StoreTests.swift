import XCTest
@testable import AITMCore

final class StoreTests: XCTestCase {
    let t0 = 1_000_000.0
    func ev(_ name: String, _ dt: Double, sid: String = "s1", nt: String? = nil, cwd: String? = "/a/proj", agent: String? = nil) -> HookEvent {
        HookEvent(ts: t0 + dt, event: name, sessionId: sid, cwd: cwd, notificationType: nt, agentId: agent)
    }
    func d(_ dt: Double) -> Date { Date(timeIntervalSince1970: t0 + dt) }

    func testTransitions() {
        var s = SessionStore()
        s.apply(ev("SessionStart", 0)); XCTAssertEqual(s.sessions["s1"]?.status, .idle)
        s.apply(ev("UserPromptSubmit", 1)); XCTAssertEqual(s.sessions["s1"]?.status, .working)
        XCTAssertEqual(s.sessions["s1"]?.turnStartedAt, d(1))
        s.apply(ev("Stop", 30)); XCTAssertEqual(s.sessions["s1"]?.status, .done)
        s.apply(ev("UserPromptSubmit", 31)); s.apply(ev("StopFailure", 32))
        XCTAssertEqual(s.sessions["s1"]?.status, .error)
        s.apply(ev("UserPromptSubmit", 33)); s.apply(ev("PermissionRequest", 34))
        XCTAssertEqual(s.sessions["s1"]?.status, .needsPermission)
        s.apply(ev("Notification", 35, nt: "idle_prompt")); XCTAssertEqual(s.sessions["s1"]?.status, .idle)
        s.apply(ev("Notification", 36, nt: "permission_prompt")); XCTAssertEqual(s.sessions["s1"]?.status, .needsPermission)
        s.apply(ev("SessionEnd", 37)); XCTAssertNil(s.sessions["s1"])
        XCTAssertEqual(SessionStore().sessions.count, 0)
    }

    func testDoneNoticeThreshold() {
        var s = SessionStore()
        s.apply(ev("UserPromptSubmit", 0))
        XCTAssertTrue(s.apply(ev("Stop", 9.9)).isEmpty, "short turn must not notify")
        s.apply(ev("UserPromptSubmit", 20))
        let n = s.apply(ev("Stop", 31))
        XCTAssertEqual(n.count, 1); XCTAssertEqual(n[0].kind, .done)
        XCTAssertEqual(n[0].name, "proj"); XCTAssertEqual(n[0].duration ?? 0, 11, accuracy: 0.01)
    }

    func testPermissionAndErrorAlwaysNotifyButPermissionNotDuplicated() {
        var s = SessionStore()
        s.apply(ev("UserPromptSubmit", 0))
        XCTAssertEqual(s.apply(ev("PermissionRequest", 1)).map(\.kind), [.needsPermission])
        XCTAssertTrue(s.apply(ev("Notification", 1.1, nt: "permission_prompt")).isEmpty)
        XCTAssertEqual(s.apply(ev("StopFailure", 2)).map(\.kind), [.error])
    }

    func testReplayProducesNoNotices() {
        var s = SessionStore()
        var all: [Notice] = []
        for e in [ev("UserPromptSubmit", 0), ev("PermissionRequest", 1), ev("Stop", 60),
                  ev("UserPromptSubmit", 61), ev("StopFailure", 90)] { all += s.apply(e, replay: true) }
        XCTAssertTrue(all.isEmpty)
        XCTAssertEqual(s.sessions["s1"]?.status, .error)
    }

    func testInterruptCorrectionIsSilent() {
        var s = SessionStore()
        s.apply(ev("UserPromptSubmit", 0))
        let f = ClaudeSessionFile(sessionId: "s1", pid: 1, status: "idle", statusUpdatedAt: d(3))
        s.reconcile(files: [f], now: d(6), pidAlive: { _ in true })
        XCTAssertEqual(s.sessions["s1"]?.status, .working, "within grace")
        s.reconcile(files: [f], now: d(9), pidAlive: { _ in true })
        XCTAssertEqual(s.sessions["s1"]?.status, .idle)
        // stale idle file from before the turn must not interrupt
        var s2 = SessionStore()
        s2.apply(ev("UserPromptSubmit", 100))
        s2.reconcile(files: [ClaudeSessionFile(sessionId: "s1", pid: 1, status: "idle", statusUpdatedAt: d(10))],
                     now: d(120), pidAlive: { _ in true })
        XCTAssertEqual(s2.sessions["s1"]?.status, .working)
    }

    func testDeadPidRemovesAndFileDisappearance() {
        var s = SessionStore()
        s.apply(ev("UserPromptSubmit", 0))
        s.reconcile(files: [ClaudeSessionFile(sessionId: "s1", pid: 42, status: "busy")], now: d(1), pidAlive: { _ in true })
        XCTAssertNotNil(s.sessions["s1"])
        s.reconcile(files: [ClaudeSessionFile(sessionId: "s1", pid: 42, status: "busy")], now: d(2), pidAlive: { _ in false })
        XCTAssertNil(s.sessions["s1"])
        s.apply(ev("UserPromptSubmit", 3, sid: "s2"))
        s.reconcile(files: [ClaudeSessionFile(sessionId: "s2", pid: 7)], now: d(4), pidAlive: { _ in true })
        s.reconcile(files: [], now: d(5), pidAlive: { _ in true })
        XCTAssertNil(s.sessions["s2"])
    }

    func testDiscoveryAndInitialPrune() {
        var s = SessionStore()
        s.apply(ev("UserPromptSubmit", 0, sid: "ghost"), replay: true)
        let f = ClaudeSessionFile(sessionId: "n1", pid: 5, cwd: "/x/y", status: "busy", name: "my-name",
                                  entrypoint: "claude-desktop", statusUpdatedAt: d(10))
        s.reconcile(files: [f], now: d(11), pidAlive: { _ in true }, initial: true)
        XCTAssertNil(s.sessions["ghost"])
        XCTAssertEqual(s.sessions["n1"]?.status, .working)
        XCTAssertEqual(s.sessions["n1"]?.displayName, "my-name")
        XCTAssertEqual(s.sessions["n1"]?.source, .claudeDesktop)
        s.reconcile(files: nil, now: d(12), pidAlive: { _ in false })
        XCTAssertNotNil(s.sessions["n1"], "unreadable dir changes nothing")
    }

    func testMalformedSessionFiles() throws {
        XCTAssertNil(ClaudeSessionFile.parse(Data("not json".utf8)))
        XCTAssertNil(ClaudeSessionFile.parse(Data("[1,2]".utf8)))
        XCTAssertNil(ClaudeSessionFile.parse(Data("{\"pid\":1}".utf8)))
        let f = ClaudeSessionFile.parse(Data("{\"sessionId\":\"a\",\"pid\":\"x\",\"status\":5}".utf8))
        XCTAssertEqual(f?.sessionId, "a"); XCTAssertNil(f?.pid); XCTAssertNil(f?.status)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("garbage".utf8).write(to: dir.appendingPathComponent("1.json"))
        try Data("{\"sessionId\":\"ok\"}".utf8).write(to: dir.appendingPathComponent("2.json"))
        XCTAssertEqual(ClaudeSessionFile.readAll(in: dir)?.map(\.sessionId), ["ok"])
        var s = SessionStore()
        s.reconcile(files: [ClaudeSessionFile(sessionId: "ok")], now: Date(), pidAlive: { _ in true })
        XCTAssertEqual(s.sessions["ok"]?.status, .idle)
        XCTAssertEqual(s.sessions["ok"]?.displayName, "ok")
    }

    func testPostToolUseClearsPermission() {
        var s = SessionStore()
        s.apply(ev("UserPromptSubmit", 0)); s.apply(ev("PermissionRequest", 5))
        XCTAssertTrue(s.apply(ev("PostToolUse", 6)).isEmpty)
        XCTAssertEqual(s.sessions["s1"]?.status, .working)
        XCTAssertEqual(s.sessions["s1"]?.turnStartedAt, d(0), "start time unchanged")
        // second permission request in the same turn notifies again
        XCTAssertEqual(s.apply(ev("PermissionRequest", 8)).map(\.kind), [.needsPermission])
        // PostToolUse in other states is a no-op, and never creates sessions
        var s2 = SessionStore()
        s2.apply(ev("PostToolUse", 0, sid: "x")); XCTAssertNil(s2.sessions["x"])
        s2.apply(ev("Stop", 1)); s2.apply(ev("PostToolUse", 2)); XCTAssertEqual(s2.sessions["s1"]?.status, .done)
        s2.apply(ev("Notification", 3, nt: "idle_prompt")); s2.apply(ev("PostToolUse", 4)); XCTAssertEqual(s2.sessions["s1"]?.status, .idle)
    }

    func testInterruptCoversPermissionState() {
        var s = SessionStore()
        s.apply(ev("UserPromptSubmit", 0)); s.apply(ev("PermissionRequest", 1))
        let f = ClaudeSessionFile(sessionId: "s1", pid: 1, status: "idle", statusUpdatedAt: d(3))
        s.reconcile(files: [f], now: d(20), pidAlive: { _ in true })
        XCTAssertEqual(s.sessions["s1"]?.status, .idle)
    }

    func testWaitingAndUnknownStatusNeverInterrupt() {
        for st in ["waiting", "weird", "busy"] {
            var s = SessionStore()
            s.apply(ev("UserPromptSubmit", 0))
            s.reconcile(files: [ClaudeSessionFile(sessionId: "s1", pid: 1, status: st, statusUpdatedAt: d(3))],
                        now: d(60), pidAlive: { _ in true })
            XCTAssertEqual(s.sessions["s1"]?.status, .working, st)
        }
        // discovery of a "waiting" session creates no notice and no working state
        var s = SessionStore()
        s.reconcile(files: [ClaudeSessionFile(sessionId: "w", pid: 1, status: "waiting")], now: d(1), pidAlive: { _ in true })
        XCTAssertNotEqual(s.sessions["w"]?.status, .working)
    }

    func testSubagentLifecycleEventsIgnored() {
        var s = SessionStore()
        s.apply(ev("UserPromptSubmit", 0))
        for name in ["Stop", "UserPromptSubmit", "StopFailure", "SessionStart", "SessionEnd"] {
            XCTAssertTrue(s.apply(ev(name, 50, agent: "a1")).isEmpty, name)
            XCTAssertEqual(s.sessions["s1"]?.status, .working, name)
            XCTAssertEqual(s.sessions["s1"]?.turnStartedAt, d(0), name)
        }
        XCTAssertEqual(s.apply(ev("PermissionRequest", 51, agent: "a1")).map(\.kind), [.needsPermission])
        s.apply(ev("PostToolUse", 52, agent: "a1"))
        XCTAssertEqual(s.sessions["s1"]?.status, .working)
    }

    func testAgentIdWhitelisted() throws {
        let json = "{\"hook_event_name\":\"Stop\",\"session_id\":\"abc\",\"agent_id\":\"ag9\",\"agent_type\":\"X\"}"
        let e = try XCTUnwrap(HookEvent.fromHookInput(Data(json.utf8)))
        XCTAssertEqual(e.agentId, "ag9")
        let line = String(decoding: try XCTUnwrap(e.encodedLine()), as: UTF8.self)
        XCTAssertTrue(line.contains("ag9")); XCTAssertFalse(line.contains("agent_type"))
        XCTAssertNil(HookEvent.fromHookInput(Data("{\"hook_event_name\":\"Stop\",\"session_id\":\"a\"}".utf8))?.agentId)
        // old log lines without agent_id still decode
        XCTAssertNotNil(HookEvent.parseLine(Data("{\"ts\":1,\"event\":\"Stop\",\"session_id\":\"a\"}".utf8)))
    }

    func testNoFileTTL() {
        var s = SessionStore()
        s.apply(ev("UserPromptSubmit", 0))
        s.reconcile(files: [], now: d(SessionStore.noFileTTL - 10), pidAlive: { _ in true })
        XCTAssertNotNil(s.sessions["s1"], "within TTL")
        s.apply(ev("PostToolUse", SessionStore.noFileTTL - 5))
        s.reconcile(files: [], now: d(SessionStore.noFileTTL + 100), pidAlive: { _ in true })
        XCTAssertNotNil(s.sessions["s1"], "recent event refreshes TTL")
        s.reconcile(files: [], now: d(2 * SessionStore.noFileTTL + 100), pidAlive: { _ in true })
        XCTAssertNil(s.sessions["s1"])
    }
}

final class HookAndLogTests: XCTestCase {
    func testHookInputDropsContent() throws {
        let json = "{\"hook_event_name\":\"Stop\",\"session_id\":\"abc\",\"cwd\":\"/p\",\"prompt\":\"SECRET\",\"last_assistant_message\":\"SECRET2\",\"message\":\"SECRET3\"}"
        let line = try XCTUnwrap(HookEvent.fromHookInput(Data(json.utf8))?.encodedLine())
        let s = String(decoding: line, as: UTF8.self)
        XCTAssertFalse(s.contains("SECRET")); XCTAssertTrue(s.hasSuffix("\n"))
        XCTAssertNil(HookEvent.fromHookInput(Data("nope".utf8)))
    }

    func testLogReadAndTruncate() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let url = dir.appendingPathComponent("events.jsonl")
        for i in 0..<200 {
            try EventLog.append(line: HookEvent(ts: Double(i), event: "Stop", sessionId: "s\(i)").encodedLine()!, to: url)
        }
        let r = EventLog.readNew(from: url, offset: 0)
        XCTAssertEqual(r.events.count, 200)
        let h = try FileHandle(forWritingTo: url); try h.seekToEnd(); h.write(Data("{\"ts\":1".utf8)); try h.close()
        XCTAssertEqual(EventLog.readNew(from: url, offset: r.offset).events.count, 0, "partial line deferred")
        XCTAssertTrue(EventLog.truncateIfNeeded(url, maxBytes: 1000, keepBytes: 500))
        let after = EventLog.readNew(from: url, offset: 0).events
        XCTAssertFalse(after.isEmpty); XCTAssertEqual(after.last?.sessionId, "s199")
    }

    func testReadNewDetectsShrinkAndReplacement() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let url = dir.appendingPathComponent("events.jsonl")
        for i in 0..<200 {
            try EventLog.append(line: HookEvent(ts: Double(i), event: "Stop", sessionId: "s\(i)").encodedLine()!, to: url)
        }
        let r1 = EventLog.readNew(from: url, offset: 0)
        XCTAssertFalse(r1.reset)
        let r2 = EventLog.readNew(from: url, offset: r1.offset, inode: r1.inode)
        XCTAssertTrue(r2.events.isEmpty); XCTAssertFalse(r2.reset)
        XCTAssertTrue(EventLog.truncateIfNeeded(url, maxBytes: 1000, keepBytes: 500))
        let r3 = EventLog.readNew(from: url, offset: r1.offset, inode: r1.inode)
        XCTAssertTrue(r3.reset, "shrunk/replaced file flagged")
        XCTAssertFalse(r3.events.isEmpty)
        // replaced by a file at least as large: inode change alone must flag reset
        let r4 = EventLog.readNew(from: url, offset: r3.offset, inode: r3.inode)
        XCTAssertFalse(r4.reset)
        let big = try Data(contentsOf: url) + Data(repeating: 0x0A, count: 5000)
        try big.write(to: url, options: .atomic)
        XCTAssertTrue(EventLog.readNew(from: url, offset: r4.offset, inode: r4.inode).reset)
    }

    func testTruncatedTailWithCutLineDoesNotStall() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let url = dir.appendingPathComponent("events.jsonl")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("garbage-half-line\n".utf8).write(to: url)
        try EventLog.append(line: HookEvent(ts: 1, event: "Stop", sessionId: "ok").encodedLine()!, to: url)
        let r = EventLog.readNew(from: url, offset: 0)
        XCTAssertEqual(r.events.map(\.sessionId), ["ok"])
        XCTAssertGreaterThan(r.offset, 0)
    }
}
