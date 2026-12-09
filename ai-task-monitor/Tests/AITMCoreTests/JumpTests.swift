import XCTest
@testable import AITMCore

final class JumpTests: XCTestCase {
    struct Table: ProcessInfoProviding {
        var procs: [Int: ProcInfo]
        func info(pid: Int) -> ProcInfo? { procs[pid] }
    }
    // claude(100) <- zsh(90) <- login(80) <- Terminal(70) <- launchd(1)
    let chain = Table(procs: [
        100: ProcInfo(ppid: 90, name: "claude", tty: "/dev/ttys003"),
        90: ProcInfo(ppid: 80, name: "-zsh", tty: "/dev/ttys003"),
        80: ProcInfo(ppid: 70, name: "login", tty: "/dev/ttys003"),
        70: ProcInfo(ppid: 1, name: "Terminal", tty: nil),
    ])

    func testNormalChainFindsTerminalAndTTY() {
        let r = Jump.findGUIAncestor(of: 100, provider: chain) { $0 == 70 ? GUIApp(pid: 70, bundleID: "com.apple.Terminal") : nil }
        XCTAssertEqual(r, .found(app: GUIApp(pid: 70, bundleID: "com.apple.Terminal"), tty: "/dev/ttys003"))
    }

    func testNoGUIAncestor() {
        XCTAssertEqual(Jump.findGUIAncestor(of: 100, provider: chain) { _ in nil }, .noGUIAncestor)
    }

    func testMissingPid() {
        XCTAssertEqual(Jump.findGUIAncestor(of: 555, provider: chain) { _ in nil }, .noSuchProcess)
    }

    func testBrokenChainStopsCleanly() {
        let t = Table(procs: [100: ProcInfo(ppid: 90, name: "claude", tty: nil)])
        XCTAssertEqual(Jump.findGUIAncestor(of: 100, provider: t) { _ in nil }, .noGUIAncestor)
    }

    func testCycleGuard() {
        let t = Table(procs: [1000: ProcInfo(ppid: 2000, name: "a", tty: nil), 2000: ProcInfo(ppid: 1000, name: "b", tty: nil)])
        XCTAssertEqual(Jump.findGUIAncestor(of: 1000, provider: t) { _ in nil }, .noGUIAncestor)
    }

    func testDepthLimit() {
        var procs: [Int: ProcInfo] = [:]
        for i in 10..<200 { procs[i] = ProcInfo(ppid: i + 1, name: "p", tty: nil) }
        let t = Table(procs: procs)
        // GUI app exists at pid 150 but is deeper than the limit.
        XCTAssertEqual(Jump.findGUIAncestor(of: 10, provider: t, guiApp: { $0 == 150 ? GUIApp(pid: 150, bundleID: nil) : nil }, maxDepth: 8), .noGUIAncestor)
        XCTAssertNotEqual(Jump.findGUIAncestor(of: 10, provider: t, guiApp: { $0 == 150 ? GUIApp(pid: 150, bundleID: nil) : nil }, maxDepth: 200), .noGUIAncestor)
    }

    func testTerminalKind() {
        XCTAssertEqual(TerminalKind.from(bundleID: "com.apple.Terminal"), .terminalApp)
        XCTAssertEqual(TerminalKind.from(bundleID: "com.googlecode.iterm2"), .iTerm2)
        XCTAssertEqual(TerminalKind.from(bundleID: "dev.warp.Warp-Stable"), .other)
        XCTAssertEqual(TerminalKind.from(bundleID: nil), .other)
    }

    func testActionForSource() {
        XCTAssertEqual(Jump.action(for: .grokBot), .app(bundleID: "com.anysphere.sand"))
        XCTAssertEqual(Jump.action(for: .claudeChat), .app(bundleID: "com.anthropic.claudefordesktop"))
        XCTAssertEqual(Jump.action(for: .claudeDesktop), .app(bundleID: "com.anthropic.claudefordesktop"))
        XCTAssertEqual(Jump.action(for: .cli), .cliWindow)
        XCTAssertNil(Jump.action(for: SessionSource(rawValue: "other")))
    }

    func testTTYValidation() {
        XCTAssertTrue(Jump.isValidTTY("/dev/ttys003"))
        for bad in ["", "/dev/ttys", "/dev/ttys00x", "/dev/tty003", "/dev/ttys003\"", "/dev/ttys003\" & (do shell script \"x\") & \"", "ttys003", "/dev/ttys0 03", "/dev/ttys１２"] {
            XCTAssertFalse(Jump.isValidTTY(bad), bad)
            XCTAssertNil(Jump.terminalAppScript(tty: bad))
            XCTAssertNil(Jump.iTermScript(tty: bad))
        }
    }

    func testScriptsEmbedTTY() {
        let t = Jump.terminalAppScript(tty: "/dev/ttys003")!
        XCTAssertTrue(t.contains("tty of t is \"/dev/ttys003\""))
        XCTAssertTrue(t.contains("set selected of t to true"))
        XCTAssertTrue(t.contains("set index of w to 1"))
        XCTAssertTrue(Jump.iTermScript(tty: "/dev/ttys003")!.contains("tty of s is \"/dev/ttys003\""))
        XCTAssertNil(Jump.script(for: .other, tty: "/dev/ttys003"))
    }
}
