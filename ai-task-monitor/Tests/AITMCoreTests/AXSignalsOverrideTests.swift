import XCTest
@testable import AITMCore

final class AXSignalsOverrideTests: XCTestCase {
    let b = AXSignals.builtin
    func merge(_ s: String) -> AXSignalSet? { AXSignalSet.merged(builtin: b, overrideJSON: Data(s.utf8)) }

    override func tearDown() { AXSignals.current = AXSignals.builtin }

    func testBuiltinValuesUnchanged() {
        XCTAssertEqual(b.claudeWorkingLabels, ["Stop response"])
        XCTAssertEqual(b.claudeIdleLabels, ["Send message", "Use voice mode"])
        XCTAssertEqual(AXSignals.grokWorkingSuffix, ", 工作中")
    }

    func testAppendIsDefaultAndDedupes() {
        let m = merge(#"{"claudeWorkingLabels":["停止回應","Stop response"]}"#)!
        XCTAssertEqual(m.claudeWorkingLabels, ["Stop response", "停止回應"])
        XCTAssertEqual(m.claudeIdleLabels, b.claudeIdleLabels)
    }

    func testReplaceMode() {
        let m = merge(#"{"mode":"replace","claudeIdleLabels":["傳送訊息"],"grokWorkingSuffixes":[" (running)"]}"#)!
        XCTAssertEqual(m.claudeIdleLabels, ["傳送訊息"])
        XCTAssertEqual(m.grokWorkingSuffixes, [" (running)"])
        XCTAssertEqual(m.claudeWorkingLabels, b.claudeWorkingLabels, "keys not mentioned keep built-ins")
    }

    func testEmptyListNeverDisablesASignal() {
        XCTAssertEqual(merge(#"{"mode":"replace","claudeWorkingLabels":["", "  "]}"#)!.claudeWorkingLabels, b.claudeWorkingLabels)
    }

    func testMalformedIsIgnored() {
        XCTAssertNil(merge("not json"))
        XCTAssertNil(merge("[]"))
        XCTAssertNil(merge(#"{"claudeWorkingLabels":"Stop"}"#))
        XCTAssertNil(merge(#"{"claudeWorkingLabels":[1,2]}"#))
        XCTAssertNil(merge(#"{"mode":"merge"}"#))
    }

    func testLoadFromFileAndFallback() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("aitm-sig-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let f = dir.appendingPathComponent("signals.json")
        XCTAssertFalse(AXSignals.loadOverrides(from: f), "missing file")
        try Data("{oops".utf8).write(to: f)
        XCTAssertFalse(AXSignals.loadOverrides(from: f))
        XCTAssertEqual(AXSignals.current, AXSignals.builtin)
        try Data(#"{"claudeWorkingLabels":["Stop generating"]}"#.utf8).write(to: f)
        XCTAssertTrue(AXSignals.loadOverrides(from: f))
        // Classifier picks up the added candidate.
        XCTAssertEqual(AXClassifier.claude([ButtonLabel(title: "Stop generating", description: "")]), .working)
        XCTAssertEqual(AXClassifier.claude([ButtonLabel(title: "Stop response", description: "")]), .working)
    }

    func testSignalsFilePathUsesHome() {
        XCTAssertEqual(AITMPaths.signalsFile(env: ["AITM_HOME": "/tmp/h"]).path, "/tmp/h/signals.json")
    }
}
