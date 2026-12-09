import Foundation
import AITMCore

// Claude Code hook entry point. Must never block, print, or fail loudly:
// every error path ends in a silent exit(0).
signal(SIGPIPE, SIG_IGN)

let maxInputBytes = 16 * 1024 * 1024
let readTimeoutMs: Int64 = 1000

/// Bounded stdin read: poll() with an overall deadline, so a stdin that is never
/// closed cannot hang the hook. Returns nil if the input exceeds the size cap.
/// On timeout, returns whatever was read so far.
func readStdinBounded() -> Data? {
    var data = Data()
    var buf = [UInt8](repeating: 0, count: 65536)
    let start = DispatchTime.now().uptimeNanoseconds
    while true {
        let elapsedMs = Int64((DispatchTime.now().uptimeNanoseconds - start) / 1_000_000)
        let remaining = readTimeoutMs - elapsedMs
        if remaining <= 0 { break }
        var pfd = pollfd(fd: STDIN_FILENO, events: Int16(POLLIN), revents: 0)
        let r = poll(&pfd, 1, Int32(remaining))
        if r < 0 { if errno == EINTR { continue }; break }
        if r == 0 { break }  // timeout
        let n = read(STDIN_FILENO, &buf, buf.count)
        if n < 0 { if errno == EINTR || errno == EAGAIN { continue }; break }
        if n == 0 { break }  // EOF
        data.append(buf, count: n)
        if data.count > maxInputBytes { return nil }
    }
    return data
}

if let input = readStdinBounded(),
   let event = HookEvent.fromHookInput(input), let line = event.encodedLine() {
    try? EventLog.append(line: line, to: AITMPaths.eventsFile())
}
exit(0)
