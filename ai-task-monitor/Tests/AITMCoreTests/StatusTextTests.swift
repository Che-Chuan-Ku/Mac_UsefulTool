import XCTest
@testable import AITMCore

final class StatusTextTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 2_000_000)

    func testDurationSeconds() { XCTAssertEqual(StatusText.duration(45), "45 秒") }
    func testDurationMinutes() { XCTAssertEqual(StatusText.duration(192), "3 分 12 秒") }
    func testDurationHours() { XCTAssertEqual(StatusText.duration(3900), "1 小時 5 分") }
    func testAgo() {
        XCTAssertEqual(StatusText.ago(10), "剛剛")
        XCTAssertEqual(StatusText.ago(300), "5 分鐘前")
        XCTAssertEqual(StatusText.ago(7300), "2 小時前")
    }
    func testWorkingText() {
        let s = Session(id: "a", source: .cli, cwd: nil, fileName: "a", pid: nil, status: .working,
                        turnStartedAt: now.addingTimeInterval(-192), endedAt: nil, statusSince: now, hasFile: true)
        XCTAssertEqual(StatusText.text(for: s, now: now), "進行中 · 已執行 3 分 12 秒")
    }
    func testDoneText() {
        let s = Session(id: "a", source: .cli, cwd: nil, fileName: "a", pid: nil, status: .done,
                        turnStartedAt: now.addingTimeInterval(-400), endedAt: now.addingTimeInterval(-300),
                        statusSince: now.addingTimeInterval(-300), hasFile: true)
        XCTAssertEqual(StatusText.text(for: s, now: now), "完成 · 5 分鐘前 · 耗時 1 分 40 秒")
    }
    func testFixedTexts() {
        func mk(_ st: SessionStatus) -> Session {
            Session(id: "a", source: .cli, cwd: nil, fileName: "a", pid: nil, status: st,
                    turnStartedAt: nil, endedAt: nil, statusSince: now, hasFile: true)
        }
        XCTAssertEqual(StatusText.text(for: mk(.needsPermission), now: now), "等你允許")
        XCTAssertEqual(StatusText.text(for: mk(.error), now: now), "出錯")
        XCTAssertEqual(StatusText.text(for: mk(.idle), now: now), "閒置")
    }
}
