import XCTest
@testable import AITMCore

final class MenuLayoutTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 2_000_000)
    func mk(_ id: String, _ st: SessionStatus, src: SessionSource = .cli, started: Double? = nil,
            ended: Double? = nil, since: Double = 0, name: String? = nil) -> Session {
        Session(id: id, source: src, cwd: nil, fileName: name ?? id, pid: nil, status: st,
                turnStartedAt: started.map { now.addingTimeInterval($0) },
                endedAt: ended.map { now.addingTimeInterval($0) },
                statusSince: now.addingTimeInterval(since), hasFile: true)
    }
    func ids(_ l: [Session]) -> [String] { l.map(\.id) }

    func testStatusClassification() {
        let r = MenuLayout.partition([mk("w", .working), mk("p", .needsPermission), mk("e", .error),
                                      mk("i", .idle), mk("d", .done, ended: -10)], now: now)
        XCTAssertEqual(Set(ids(r.main)), ["w", "p", "e", "d"])
        XCTAssertEqual(ids(r.idle), ["i"])
    }

    func testDoneThirtyMinuteBoundary() {
        let r = MenuLayout.partition([mk("in", .done, ended: -(30 * 60 - 1)), mk("edge", .done, ended: -30 * 60),
                                      mk("old", .done, ended: -3600)], now: now)
        XCTAssertEqual(ids(r.main), ["in"])
        XCTAssertEqual(Set(ids(r.idle)), ["edge", "old"])
    }

    func testMainOrdering() {
        let r = MenuLayout.partition([
            mk("d_old", .done, ended: -600), mk("d_new", .done, ended: -60),
            mk("w_new", .working, started: -10), mk("w_long", .working, started: -500),
            mk("perm", .needsPermission, started: -5), mk("err", .error, since: -100),
        ], now: now)
        XCTAssertEqual(ids(r.main), ["err", "perm", "w_long", "w_new", "d_new", "d_old"])
    }

    func testIdleGroupedBySourceThenName() {
        let r = MenuLayout.partition([
            mk("1", .idle, src: .claudeDesktop, name: "alpha"), mk("2", .idle, name: "zeta"),
            mk("3", .idle, name: "beta"), mk("4", .idle, src: .claudeDesktop, name: "Aaa"),
        ], now: now)
        XCTAssertEqual(ids(r.idle), ["3", "2", "4", "1"])
    }

    func testEmpty() {
        let r = MenuLayout.partition([], now: now)
        XCTAssertTrue(r.main.isEmpty && r.idle.isEmpty)
    }
}
