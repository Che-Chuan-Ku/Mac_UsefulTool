import Foundation

/// Chinese (Traditional) time formatting and per-status row text for the dropdown panel.
public enum StatusText {
    /// "45 秒", "3 分 12 秒", "1 小時 5 分".
    public static func duration(_ t: TimeInterval) -> String {
        let s = max(0, Int(t))
        if s < 60 { return "\(s) 秒" }
        if s < 3600 { return "\(s / 60) 分 \(s % 60) 秒" }
        return "\(s / 3600) 小時 \((s % 3600) / 60) 分"
    }

    /// "剛剛", "5 分鐘前", "2 小時前".
    public static func ago(_ t: TimeInterval) -> String {
        let s = max(0, Int(t))
        if s < 60 { return "剛剛" }
        if s < 3600 { return "\(s / 60) 分鐘前" }
        return "\(s / 3600) 小時前"
    }

    /// The status text shown on a row, e.g. "進行中 · 已執行 3 分 12 秒".
    public static func text(for s: Session, now: Date) -> String {
        switch s.status {
        case .working:
            if s.statusUnclear {
                guard let e = s.elapsed(now: now) else { return "進行中 · 狀態不明" }
                return "進行中 · 狀態不明 · 已執行 \(duration(e))"
            }
            guard let e = s.elapsed(now: now) else { return "進行中" }
            return "進行中 · 已執行 \(duration(e))"
        case .done:
            var t = "完成 · \(ago(now.timeIntervalSince(MenuLayout.doneAt(s))))"
            if let e = s.elapsed(now: now) { t += " · 耗時 \(duration(e))" }
            return t
        case .needsPermission: return "等你允許"
        case .error: return "出錯"
        case .idle: return "閒置"
        }
    }
}
