import XCTest
@testable import AITMCore

final class HooksConfigTests: XCTestCase {
    let path = "/Applications/AITaskMonitor.app/Contents/MacOS/aitm-hook"
    var tmp: URL!

    override func setUpWithError() throws {
        tmp = FileManager.default.temporaryDirectory.appendingPathComponent("aitm-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: tmp) }

    func obj(_ d: Data) -> [String: Any] { try! JSONSerialization.jsonObject(with: d) as! [String: Any] }
    func data(_ s: String) -> Data { Data(s.utf8) }
    func ourCount(_ o: [String: Any]) -> Int {
        let h = o["hooks"] as? [String: Any] ?? [:]
        return h.values.compactMap { $0 as? [[String: Any]] }.flatMap { $0 }
            .compactMap { $0["hooks"] as? [[String: Any]] }.flatMap { $0 }.filter { HooksConfig.isOurs($0) }.count
    }

    // MARK: Pure merge

    func testMergeIntoMissingFile() throws {
        let o = obj(try HooksConfig.merge(existing: nil, hookPath: path))
        let h = o["hooks"] as! [String: Any]
        XCTAssertEqual(Set(h.keys), Set(HooksConfig.events.map { $0.name }))
        XCTAssertEqual(h.count, 8)
        let n = (h["Notification"] as! [[String: Any]])[0]
        XCTAssertEqual(n["matcher"] as? String, "permission_prompt|idle_prompt")
        let hook = (n["hooks"] as! [[String: Any]])[0]
        XCTAssertEqual(hook["timeout"] as? Int, 5)
        XCTAssertEqual(hook["command"] as? String, path)
        XCTAssertEqual(hook["type"] as? String, "command")
        XCTAssertNil(((h["Stop"] as! [[String: Any]])[0])["matcher"])
        XCTAssertEqual(HooksConfig.status(existing: try HooksConfig.merge(existing: nil, hookPath: path), hookPath: path), .installed)
    }

    func testMergePreservesOthersExactly() throws {
        let src = """
        {"model":"opus","env":{"A":"1"},"permissions":{"allow":["Bash(ls)"]},"flag":true,"n":3,
         "hooks":{"Stop":[{"hooks":[{"type":"command","command":"/usr/local/bin/mine","timeout":9}]}],
                  "PreToolUse":[{"matcher":"Bash","hooks":[{"type":"command","command":"echo hi"}]}]}}
        """
        let o = obj(try HooksConfig.merge(existing: data(src), hookPath: path))
        XCTAssertEqual(o["model"] as? String, "opus")
        XCTAssertEqual((o["env"] as? [String: String]), ["A": "1"])
        XCTAssertEqual(o["flag"] as? Bool, true)
        XCTAssertEqual(o["n"] as? Int, 3)
        XCTAssertEqual(((o["permissions"] as! [String: Any])["allow"] as! [String]), ["Bash(ls)"])
        let h = o["hooks"] as! [String: Any]
        let stop = h["Stop"] as! [[String: Any]]
        XCTAssertEqual(stop.count, 2)
        XCTAssertEqual(((stop[0]["hooks"] as! [[String: Any]])[0])["command"] as? String, "/usr/local/bin/mine")
        XCTAssertEqual(((stop[0]["hooks"] as! [[String: Any]])[0])["timeout"] as? Int, 9)
        let pre = h["PreToolUse"] as! [[String: Any]]
        XCTAssertEqual(pre[0]["matcher"] as? String, "Bash")
        XCTAssertEqual(ourCount(o), 8)
    }

    func testMergeIsIdempotent() throws {
        let once = try HooksConfig.merge(existing: nil, hookPath: path)
        let twice = try HooksConfig.merge(existing: once, hookPath: path)
        XCTAssertEqual(once, twice)
        XCTAssertEqual(ourCount(obj(twice)), 8)
    }

    func testPathChangeUpdatesInPlaceWithoutDuplicates() throws {
        let old = try HooksConfig.merge(existing: nil, hookPath: path)
        let newPath = "/Users/x/Applications/AITaskMonitor.app/Contents/MacOS/aitm-hook"
        XCTAssertEqual(HooksConfig.status(existing: old, hookPath: newPath), .pathMismatch)
        let o = obj(try HooksConfig.merge(existing: old, hookPath: newPath))
        XCTAssertEqual(ourCount(o), 8)
        let cmds = (o["hooks"] as! [String: Any]).values.flatMap { ($0 as! [[String: Any]]).flatMap { $0["hooks"] as! [[String: Any]] } }
            .map { $0["command"] as! String }
        XCTAssertEqual(Set(cmds), [newPath])
    }

    func testPathWithSpacesIsQuotedAndRecognised() throws {
        let p = "/Users/a b/it's/AITaskMonitor.app/Contents/MacOS/aitm-hook"
        let d = try HooksConfig.merge(existing: nil, hookPath: p)
        XCTAssertEqual(HooksConfig.status(existing: d, hookPath: p), .installed)
        XCTAssertEqual(ourCount(obj(try HooksConfig.merge(existing: d, hookPath: path))), 8)
    }

    func testPartialInstallReportsMismatch() throws {
        let src = #"{"hooks":{"Stop":[{"hooks":[{"type":"command","command":"/x/aitm-hook"}]}]}}"#
        XCTAssertEqual(HooksConfig.status(existing: data(src), hookPath: path), .pathMismatch)
        XCTAssertEqual(HooksConfig.status(existing: data("{}"), hookPath: path), .notInstalled)
        XCTAssertEqual(HooksConfig.status(existing: nil, hookPath: path), .notInstalled)
    }

    func testRemoveLeavesNoShell() throws {
        let installed = try HooksConfig.merge(existing: nil, hookPath: path)
        let o = obj(try HooksConfig.remove(existing: installed)!)
        XCTAssertNil(o["hooks"], "hooks key must be dropped when empty")
        XCTAssertEqual(o.count, 0)
    }

    func testRemoveKeepsOthers() throws {
        let src = """
        {"theme":"dark","hooks":{"Stop":[{"hooks":[{"type":"command","command":"/usr/local/bin/mine"}]}],
         "Empty":[]}}
        """
        let merged = try HooksConfig.merge(existing: data(src), hookPath: path)
        let o = obj(try HooksConfig.remove(existing: merged)!)
        XCTAssertEqual(o["theme"] as? String, "dark")
        let h = o["hooks"] as! [String: Any]
        XCTAssertEqual(Set(h.keys), ["Stop", "Empty"], "only events we emptied are pruned")
        XCTAssertEqual((h["Stop"] as! [[String: Any]]).count, 1)
        XCTAssertEqual(ourCount(o), 0)
    }

    func testRemoveFromGroupSharedWithOthers() throws {
        let src = """
        {"hooks":{"Stop":[{"hooks":[{"type":"command","command":"/a/mine"},{"type":"command","command":"/b/aitm-hook"}]}]}}
        """
        let o = obj(try HooksConfig.remove(existing: data(src))!)
        let g = ((o["hooks"] as! [String: Any])["Stop"] as! [[String: Any]])[0]
        XCTAssertEqual((g["hooks"] as! [[String: Any]]).count, 1)
    }

    func testRemoveWithoutOursReturnsInputUntouched() throws {
        let src = data(#"{ "hooks": {"Stop": []}  }"#)
        XCTAssertEqual(try HooksConfig.remove(existing: src), src)
        XCTAssertNil(try HooksConfig.remove(existing: nil))
    }

    func testInvalidInputsThrow() {
        XCTAssertThrowsError(try HooksConfig.merge(existing: data("{not json"), hookPath: path)) {
            XCTAssertEqual($0 as? HooksConfigError, .invalidJSON) }
        XCTAssertThrowsError(try HooksConfig.merge(existing: data("[1,2]"), hookPath: path)) {
            XCTAssertEqual($0 as? HooksConfigError, .topLevelNotObject) }
        XCTAssertThrowsError(try HooksConfig.merge(existing: data(#"{"hooks":[]}"#), hookPath: path)) {
            XCTAssertEqual($0 as? HooksConfigError, .hooksNotObject) }
        XCTAssertThrowsError(try HooksConfig.merge(existing: data(#"{"hooks":{"Stop":"x"}}"#), hookPath: path)) {
            XCTAssertEqual($0 as? HooksConfigError, .eventNotArray("Stop")) }
        XCTAssertThrowsError(try HooksConfig.remove(existing: data("oops")))
        if case .unreadable = HooksConfig.status(existing: data("oops"), hookPath: path) {} else { XCTFail() }
    }

    // MARK: File side (temp dirs only; never the real ~/.claude)

    func installer(_ name: String = "claude", at date: Date = Date(timeIntervalSince1970: 1_800_000_000)) -> HooksInstaller {
        HooksInstaller(settingsURL: tmp.appendingPathComponent(name).appendingPathComponent("settings.json"), now: { date })
    }

    func testInstallCreatesMissingFileAndDirectory() throws {
        let i = installer()
        try i.install(hookPath: path)
        XCTAssertEqual(i.status(hookPath: path), .installed)
        let files = try FileManager.default.contentsOfDirectory(atPath: i.settingsURL.deletingLastPathComponent().path)
        XCTAssertEqual(files, ["settings.json"], "no backup and no temp file when nothing existed")
    }

    func testInstallBacksUpOriginalByteForByte() throws {
        let i = installer()
        let dir = i.settingsURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let original = data(#"{"model":"opus"}"#)
        try original.write(to: i.settingsURL)
        try i.install(hookPath: path)
        let baks = try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { $0.hasPrefix("settings.json.bak-aitm-") }
        XCTAssertEqual(baks.count, 1)
        XCTAssertTrue(baks[0].range(of: #"^settings\.json\.bak-aitm-\d{8}-\d{6}$"#, options: .regularExpression) != nil, baks[0])
        XCTAssertEqual(try Data(contentsOf: dir.appendingPathComponent(baks[0])), original)
        XCTAssertEqual(obj(try Data(contentsOf: i.settingsURL))["model"] as? String, "opus")
        XCTAssertFalse(try FileManager.default.contentsOfDirectory(atPath: dir.path).contains { $0.contains("aitm-tmp") })
    }

    func testInstallTwiceDoesNotRewriteOrBackupAgain() throws {
        let i = installer()
        try i.install(hookPath: path)
        let before = try Data(contentsOf: i.settingsURL)
        try i.install(hookPath: path)
        XCTAssertEqual(try Data(contentsOf: i.settingsURL), before)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: i.settingsURL.deletingLastPathComponent().path).count, 1)
    }

    func testInvalidFileIsNeverWrittenNorBackedUp() throws {
        let i = installer()
        let dir = i.settingsURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let bad = data("{ broken")
        try bad.write(to: i.settingsURL)
        XCTAssertThrowsError(try i.install(hookPath: path))
        XCTAssertThrowsError(try i.remove())
        XCTAssertEqual(try Data(contentsOf: i.settingsURL), bad)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path), ["settings.json"])
    }

    func testRemoveFlowAndMissingFile() throws {
        let i = installer()
        XCTAssertEqual(try i.remove(), "沒有可移除的 hooks")
        XCTAssertFalse(FileManager.default.fileExists(atPath: i.settingsURL.path))
        try i.install(hookPath: path)
        try i.remove()
        XCTAssertEqual(i.status(hookPath: path), .notInstalled)
        XCTAssertNil(obj(try Data(contentsOf: i.settingsURL))["hooks"])
    }

    func testSymlinkedSettingsIsFollowedNotReplaced() throws {
        let real = tmp.appendingPathComponent("dotfiles/settings.json")
        try FileManager.default.createDirectory(at: real.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data("{}").write(to: real)
        let linkDir = tmp.appendingPathComponent("claude2")
        try FileManager.default.createDirectory(at: linkDir, withIntermediateDirectories: true)
        let link = linkDir.appendingPathComponent("settings.json")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        try HooksInstaller(settingsURL: link).install(hookPath: path)
        XCTAssertNotNil(try? FileManager.default.destinationOfSymbolicLink(atPath: link.path))
        XCTAssertEqual(ourCount(obj(try Data(contentsOf: real))), 8)
    }

    func testClaudeSettingsPathHonoursEnv() {
        XCTAssertEqual(AITMPaths.claudeSettingsFile(env: ["AITM_CLAUDE_HOME": "/tmp/zz"]).path, "/tmp/zz/settings.json")
        XCTAssertTrue(AITMPaths.claudeSettingsFile(env: [:]).path.hasSuffix("/.claude/settings.json"))
    }

    func testInstallThroughEnvOverrideWritesOnlyToTempHome() throws {
        let home = tmp.appendingPathComponent("envhome")
        let url = AITMPaths.claudeSettingsFile(env: ["AITM_CLAUDE_HOME": home.path])
        let i = HooksInstaller(settingsURL: url)
        try i.install(hookPath: path)
        XCTAssertTrue(FileManager.default.fileExists(atPath: home.appendingPathComponent("settings.json").path))
        try i.remove()
        XCTAssertEqual(i.status(hookPath: path), .notInstalled)
    }
}
