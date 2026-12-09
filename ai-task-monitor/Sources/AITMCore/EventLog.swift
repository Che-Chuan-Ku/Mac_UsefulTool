import Foundation

public enum EventLog {
    public static let maxBytes = 1_000_000
    public static let keepBytes = 500_000

    /// Appends one line with a single O_APPEND write(2). Throws on failure.
    public static func append(line: Data, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let fd = open(url.path, O_WRONLY | O_APPEND | O_CREAT, 0o600)
        guard fd >= 0 else { throw CocoaError(.fileWriteUnknown) }
        defer { close(fd) }
        let n = line.withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
        guard n == line.count else { throw CocoaError(.fileWriteUnknown) }
    }

    /// Reads complete lines starting at `offset`. Returns the events and the new offset
    /// (just after the last newline, so a half-written line is retried next time).
    /// If the file shrank or was replaced (inode changed vs `inode`), restarts from 0 and
    /// sets `reset`: the caller must treat those events as a replay (no notices).
    public static func readNew(from url: URL, offset: UInt64, inode: UInt64? = nil)
        -> (events: [HookEvent], offset: UInt64, inode: UInt64?, reset: Bool) {
        guard let h = try? FileHandle(forReadingFrom: url) else { return ([], offset, inode, false) }
        defer { try? h.close() }
        var st = stat()
        let ino: UInt64? = fstat(h.fileDescriptor, &st) == 0 ? UInt64(st.st_ino) : nil
        guard let size = try? h.seekToEnd() else { return ([], offset, inode, false) }
        var start = offset
        var reset = false
        if size < start || (inode != nil && ino != nil && ino != inode) { start = 0; reset = true }
        if size == start { return ([], start, ino, reset) }
        do { try h.seek(toOffset: start) } catch { return ([], offset, inode, false) }
        guard let data = try? h.readToEnd(), let lastNL = data.lastIndex(of: 0x0A) else { return ([], start, ino, reset) }
        let complete = data[data.startIndex...lastNL]
        var events: [HookEvent] = []
        for line in complete.split(separator: 0x0A) {
            // A malformed line (e.g. a cut line after truncation) is skipped, never fatal.
            if let e = HookEvent.parseLine(Data(line)) { events.append(e) }
        }
        return (events, start + UInt64(complete.count), ino, reset)
    }

    /// If the file is larger than maxBytes, keep roughly the newest keepBytes (cut at a line boundary).
    @discardableResult
    public static func truncateIfNeeded(_ url: URL, maxBytes: Int = EventLog.maxBytes, keepBytes: Int = EventLog.keepBytes) -> Bool {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attrs[.size] as? Int, size > maxBytes,
              let data = try? Data(contentsOf: url) else { return false }
        var tail = data.suffix(keepBytes)
        if let nl = tail.firstIndex(of: 0x0A) { tail = tail[tail.index(after: nl)...] }
        do { try Data(tail).write(to: url, options: .atomic); return true } catch { return false }
    }
}
