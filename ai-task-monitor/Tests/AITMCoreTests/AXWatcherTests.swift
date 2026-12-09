import XCTest
@testable import AITMCore

final class AXWatcherTests: XCTestCase {
    let t0 = Date(timeIntervalSince1970: 3_000_000)
    func t(_ dt: Double) -> Date { t0.addingTimeInterval(dt) }
    func btn(_ title: String = "", _ desc: String = "") -> ButtonLabel { ButtonLabel(title: title, description: desc) }
    func claude(_ o: Observation) -> [AXItem] { AXClassifier.claudeItems(o) }

    // MARK: Classification

    func testClaudeObservations() {
        XCTAssertEqual(AXClassifier.claude([btn("Stop response", "Stop response"), btn("Send message")]), .working)
        XCTAssertEqual(AXClassifier.claude([btn("Send message", "Send message")]), .notWorking)
        XCTAssertEqual(AXClassifier.claude([btn("", "Use voice mode")]), .notWorking)
        XCTAssertEqual(AXClassifier.claude([btn("File"), btn("Edit")]), .unknown)
        XCTAssertEqual(AXClassifier.claude([]), .unknown)
        XCTAssertEqual(AXClassifier.claude([btn("Send message")], complete: false), .unknown, "truncated scan proves nothing")
        XCTAssertEqual(AXClassifier.claude([btn("Stop response")], complete: false), .working)
    }

    func testClaudeCodeTabStopIsNotWorking() {
        XCTAssertEqual(AXClassifier.claude([btn("Stop", "Stop")]), .unknown)
        XCTAssertEqual(AXClassifier.claude([btn("Stop", "Stop"), btn("Send", "Send")]), .unknown)
    }

    func testGrokMultipleWorkingConversations() {
        let r = AXClassifier.grok([btn("", "寫週報, 工作中"), btn("", "整理檔案, 工作中"), btn("", "閒聊"),
                                   btn("設定", "Gear"), btn("", "")])
        XCTAssertEqual(r.working, ["寫週報", "整理檔案"])
        XCTAssertEqual(r.idle, ["閒聊"])
        let items = AXClassifier.grokItems(working: r.working, idle: r.idle)
        XCTAssertEqual(items.filter { $0.observation == .working }.count, 2)
        XCTAssertEqual(items.first { $0.name == "閒聊" }?.observation, .notWorking)
    }

    func testGrokAllSuffixCandidatesRecognised() {
        AXSignals.current = AXSignalSet(claudeWorkingLabels: ["x"], claudeIdleLabels: ["y"],
                                        grokWorkingSuffixes: [", 工作中", " (running)"])
        defer { AXSignals.current = AXSignals.builtin }
        let r = AXClassifier.grok([btn("", "A, 工作中"), btn("", "B (running)"), btn("", "C")])
        XCTAssertEqual(r.working, ["A", "B"])
        XCTAssertEqual(r.idle, ["C"])
    }

    func testGrokTruncatedHasNoIdleEvidence() {
        let r = AXClassifier.grok([btn("", "A, 工作中"), btn("", "B")], complete: false)
        XCTAssertEqual(r.working, ["A"]); XCTAssertTrue(r.idle.isEmpty)
    }

    // MARK: Transitions and notices

    func testNeverWorkedCreatesNoEntry() {
        var w = AXWatcher()
        w.update(source: .claudeChat, items: claude(.notWorking), frontmost: false, now: t(0))
        w.update(source: .claudeChat, items: claude(.unknown), frontmost: false, now: t(2))
        XCTAssertTrue(w.sessions.isEmpty)
    }

    func testDoneNeedsTwoConsecutiveScans() {
        var w = AXWatcher()
        w.update(source: .claudeChat, items: claude(.working), frontmost: false, now: t(0))
        XCTAssertTrue(w.update(source: .claudeChat, items: claude(.notWorking), frontmost: false, now: t(30)).isEmpty)
        XCTAssertEqual(w.sessions[0].status, .working)
        // A blip back to working resets the streak.
        w.update(source: .claudeChat, items: claude(.working), frontmost: false, now: t(32))
        XCTAssertTrue(w.update(source: .claudeChat, items: claude(.notWorking), frontmost: false, now: t(34)).isEmpty)
        XCTAssertEqual(w.sessions[0].status, .working)
        let n = w.update(source: .claudeChat, items: claude(.notWorking), frontmost: false, now: t(36))
        XCTAssertEqual(w.sessions[0].status, .done)
        XCTAssertEqual(n.map(\.kind), [.done]); XCTAssertEqual(n[0].name, "Claude 聊天")
        XCTAssertEqual(n[0].duration ?? 0, 36, accuracy: 0.01)
    }

    func testUnknownBreaksTheStreak() {
        var w = AXWatcher()
        w.update(source: .claudeChat, items: claude(.working), frontmost: false, now: t(0))
        w.update(source: .claudeChat, items: claude(.notWorking), frontmost: false, now: t(20))
        w.update(source: .claudeChat, items: claude(.unknown), frontmost: false, now: t(22))
        w.update(source: .claudeChat, items: claude(.notWorking), frontmost: false, now: t(24))
        XCTAssertEqual(w.sessions[0].status, .working)
    }

    func testWorkingToUnknownIsSilentAndRemovedAfterTenMinutes() {
        var w = AXWatcher()
        w.update(source: .claudeChat, items: claude(.working), frontmost: false, now: t(0))
        var all: [Notice] = []
        all += w.update(source: .claudeChat, items: claude(.unknown), frontmost: false, now: t(10))
        XCTAssertEqual(w.sessions[0].status, .working)
        XCTAssertTrue(w.sessions[0].statusUnclear)
        XCTAssertTrue(StatusText.text(for: w.sessions[0], now: t(11)).contains("狀態不明"))
        all += w.update(source: .claudeChat, items: claude(.unknown), frontmost: false, now: t(10 + 600))
        XCTAssertEqual(w.sessions.count, 1, "exactly 10 minutes is not yet over")
        all += w.update(source: .claudeChat, items: claude(.unknown), frontmost: false, now: t(10 + 601))
        XCTAssertTrue(w.sessions.isEmpty)
        XCTAssertTrue(all.isEmpty)
    }

    func testRecoveryFromUnknownClearsUnclear() {
        var w = AXWatcher()
        w.update(source: .claudeChat, items: claude(.working), frontmost: false, now: t(0))
        w.update(source: .claudeChat, items: claude(.unknown), frontmost: false, now: t(10))
        w.update(source: .claudeChat, items: claude(.working), frontmost: false, now: t(12))
        XCTAssertFalse(w.sessions[0].statusUnclear)
    }

    func testFrontmostSuppressesNoticeButStillDone() {
        var w = AXWatcher()
        w.update(source: .claudeChat, items: claude(.working), frontmost: true, now: t(0))
        w.update(source: .claudeChat, items: claude(.notWorking), frontmost: true, now: t(40))
        let n = w.update(source: .claudeChat, items: claude(.notWorking), frontmost: true, now: t(42))
        XCTAssertTrue(n.isEmpty)
        XCTAssertEqual(w.sessions[0].status, .done)
    }

    func testShortTurnDoesNotNotify() {
        var w = AXWatcher()
        w.update(source: .claudeChat, items: claude(.working), frontmost: false, now: t(0))
        w.update(source: .claudeChat, items: claude(.notWorking), frontmost: false, now: t(4))
        let n = w.update(source: .claudeChat, items: claude(.notWorking), frontmost: false, now: t(6))
        XCTAssertTrue(n.isEmpty)
        XCTAssertEqual(w.sessions[0].status, .done)
    }

    func testGrokPerConversationEntries() {
        var w = AXWatcher()
        let two = AXClassifier.grokItems(working: ["A", "B"], idle: [])
        w.update(source: .grokBot, items: two, frontmost: false, now: t(0))
        XCTAssertEqual(Set(w.sessions.map(\.displayName)), ["A", "B"])
        // A finishes (visible idle), B keeps working.
        let step = AXClassifier.grokItems(working: ["B"], idle: ["A"])
        w.update(source: .grokBot, items: step, frontmost: false, now: t(20))
        let n = w.update(source: .grokBot, items: step, frontmost: false, now: t(22))
        XCTAssertEqual(n.map(\.name), ["A"])
        XCTAssertEqual(w.sessions.first { $0.displayName == "B" }?.status, .working)
        XCTAssertEqual(w.sessions.first { $0.displayName == "A" }?.source, .grokBot)
    }

    func testSourcesAreIndependent() {
        var w = AXWatcher()
        w.update(source: .claudeChat, items: claude(.working), frontmost: false, now: t(0))
        // A Grok update must not treat the Claude entry as unknown.
        w.update(source: .grokBot, items: [], frontmost: false, now: t(5))
        XCTAssertFalse(w.sessions[0].statusUnclear)
    }

    func testNewTurnAfterDone() {
        var w = AXWatcher()
        w.update(source: .claudeChat, items: claude(.working), frontmost: false, now: t(0))
        w.update(source: .claudeChat, items: claude(.notWorking), frontmost: false, now: t(20))
        w.update(source: .claudeChat, items: claude(.notWorking), frontmost: false, now: t(22))
        w.update(source: .claudeChat, items: claude(.working), frontmost: false, now: t(100))
        XCTAssertEqual(w.sessions[0].status, .working)
        XCTAssertEqual(w.sessions[0].turnStartedAt, t(100))
    }

    // MARK: Claude per-conversation (sidebar AXLink)

    func link(_ name: String, running: Bool = false) -> ButtonLabel {
        let t = running ? name + " Running" : name
        return ButtonLabel(title: t, description: t)
    }
    func chat(_ links: [ButtonLabel], _ buttons: [ButtonLabel] = [], hooks: Set<String> = [], complete: Bool = true) -> AXClassifier.ClaudeChatScan {
        AXClassifier.claudeChat(buttons: buttons, links: links, complete: complete, hooksDesktopNames: hooks)
    }
    func feed(_ w: inout AXWatcher, _ c: AXClassifier.ClaudeChatScan, _ at: Double, front: Bool = false) -> [Notice] {
        w.update(source: .claudeChat, items: c.items, frontmost: front, now: t(at), retire: c.retire)
    }

    func testClaudeLinksClassification() {
        let r = AXClassifier.claudeLinks([link("A", running: true), link("B"), link("C", running: true)])
        XCTAssertEqual(r.working, ["A", "C"]); XCTAssertEqual(r.idle, ["B"])
        XCTAssertTrue(AXClassifier.claudeLinks([link("B")], complete: false).idle.isEmpty, "truncated scan: no idle evidence")
    }

    func testTwoConversationsTrackedAndOnlyFinishedOneNotifies() {
        var w = AXWatcher()
        _ = feed(&w, chat([link("A", running: true), link("B", running: true)]), 0)
        XCTAssertEqual(Set(w.sessions.map(\.displayName)), ["A", "B"])
        XCTAssertTrue(w.sessions.allSatisfy { $0.source == .claudeChat })
        let step = chat([link("A"), link("B", running: true)])
        _ = feed(&w, step, 20)
        let n = feed(&w, step, 22)
        XCTAssertEqual(n.map(\.name), ["A"])
        XCTAssertEqual(w.sessions.first { $0.displayName == "A" }?.status, .done)
        XCTAssertEqual(w.sessions.first { $0.displayName == "B" }?.status, .working)
    }

    func testOffscreenConversationTrackedWithoutStopButton() {
        var w = AXWatcher()
        let only = [link("A", running: true)]   // no Stop response / Send message buttons at all
        _ = feed(&w, chat(only), 0)
        XCTAssertEqual(w.sessions.count, 1)
        XCTAssertFalse(w.sessions[0].statusUnclear)
        let done = chat([link("A")])
        _ = feed(&w, done, 20)
        XCTAssertEqual(feed(&w, done, 22).map(\.name), ["A"])
    }

    func testNoLinksFallsBackToSingleEntryThenSwitchesSilently() {
        var w = AXWatcher()
        let stop = [btn("Stop response", "Stop response")]
        _ = feed(&w, chat([], stop), 0)
        XCTAssertEqual(w.sessions.map(\.displayName), ["Claude 聊天"])
        // Sidebar becomes visible: fallback entry is dropped without a notice, per-conversation takes over.
        let n = feed(&w, chat([link("A", running: true)], stop), 30)
        XCTAssertTrue(n.isEmpty)
        XCTAssertEqual(w.sessions.map(\.displayName), ["A"])
    }

    func testFallbackNotUsedWhenLinksVisible() {
        var w = AXWatcher()
        _ = feed(&w, chat([link("A")], [btn("Stop response")]), 0)
        XCTAssertTrue(w.sessions.isEmpty, "links visible: Stop response alone creates nothing")
    }

    func testHooksDesktopNameSuppressesAXEntryAndNotice() {
        var w = AXWatcher()
        let hooks: Set<String> = ["重構登入"]
        _ = feed(&w, chat([link(" 重構登入 ", running: true), link("閒聊", running: true)], hooks: hooks), 0)
        XCTAssertEqual(w.sessions.map(\.displayName), ["閒聊"])
        // An already-created AX entry is retired silently once the hooks entry appears.
        var w2 = AXWatcher()
        _ = feed(&w2, chat([link("重構登入", running: true)]), 0)
        XCTAssertEqual(w2.sessions.count, 1)
        let n = feed(&w2, chat([link("重構登入", running: true)], hooks: hooks), 20)
        XCTAssertTrue(n.isEmpty); XCTAssertTrue(w2.sessions.isEmpty)
    }

    func testLinkSuffixOverridable() {
        AXSignals.current = AXSignalSet(claudeWorkingLabels: ["x"], claudeIdleLabels: ["y"], grokWorkingSuffixes: [", z"],
                                        claudeLinkWorkingSuffixes: [" Running", " 執行中"])
        defer { AXSignals.current = AXSignals.builtin }
        let r = AXClassifier.claudeLinks([btn("A 執行中", "A 執行中"), btn("B Running", "B Running"), btn("C", "C")])
        XCTAssertEqual(r.working, ["A", "B"]); XCTAssertEqual(r.idle, ["C"])
        let m = AXSignalSet.merged(builtin: AXSignals.builtin, overrideJSON: Data(#"{"claudeLinkWorkingSuffixes":[" 執行中"]}"#.utf8))!
        XCTAssertEqual(m.claudeLinkWorkingSuffixes, [" Running", " 執行中"])
        let rep = AXSignalSet.merged(builtin: AXSignals.builtin, overrideJSON: Data(#"{"mode":"replace","claudeLinkWorkingSuffixes":[" 執行中"]}"#.utf8))!
        XCTAssertEqual(rep.claudeLinkWorkingSuffixes, [" 執行中"])
    }

    func testLayoutLabelsForNewSources() {
        XCTAssertEqual(MenuLayout.sourceLabel(.claudeChat), "Claude 聊天")
        XCTAssertEqual(MenuLayout.sourceLabel(.grokBot), "Grok Bot")
        XCTAssertLessThan(MenuLayout.sourceOrder(.claudeDesktop), MenuLayout.sourceOrder(.claudeChat))
    }
}
