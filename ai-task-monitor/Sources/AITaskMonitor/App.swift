import SwiftUI
import AppKit
import AITMCore

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated { Monitor.shared.start() }
    }
}

@main
struct AITaskMonitorApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var monitor = Monitor.shared

    var body: some Scene {
        MenuBarExtra {
            PanelView(monitor: monitor)
        } label: {
            HStack(spacing: 2) {
                Image(systemName: monitor.needsAttention ? "exclamationmark.triangle.fill" : "checklist")
                if monitor.workingCount > 0 { Text("\(monitor.workingCount)") }
            }
        }
        .menuBarExtraStyle(.window)
    }
}

/// Single source of truth for status -> color. System semantic colors adapt to light/dark.
/// (Status -> text lives in AITMCore `StatusText.text(for:now:)`.)
enum StatusStyle {
    static func color(_ status: SessionStatus) -> Color {
        switch status {
        case .working: return .blue
        case .done: return .green
        case .needsPermission: return .orange
        case .error: return .red
        case .idle: return .secondary
        }
    }
}

struct PanelView: View {
    @ObservedObject var monitor: Monitor
    @ObservedObject var settings = SettingsModel.shared
    @ObservedObject var jumper = Jumper.shared
    @State private var idleExpanded = false
    @State private var settingsExpanded = false
    @State private var contentHeight: CGFloat = 36

    var body: some View {
        // Re-evaluated every second so durations and the 30-minute done -> idle move stay live.
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let now = ctx.date
            let layout = MenuLayout.partition(monitor.sessions, now: now)
            VStack(alignment: .leading, spacing: 0) {
                if !settings.hooksOK, let label = hooksBannerText {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                        Text(label).font(.caption).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        Button(settings.hooksStatus == .pathMismatch ? "修復" : "安裝") { settings.installHooks() }
                    }
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    Divider()
                }
                if settings.notifState.needsAction {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                        Text("通知未開啟，任務完成時不會提醒")
                            .font(.caption).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        Button(settings.notifState == .notDetermined ? "要求權限" : "開啟設定") { settings.fixNotifications() }
                    }
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    Divider()
                }
                if let m = jumper.message {
                    Text(m).font(.caption).foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 12).padding(.vertical, 6)
                    Divider()
                }
                if !monitor.axTrusted {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                        Text("需要輔助使用權限才能監看 Claude 聊天與 Grok Bot")
                            .font(.caption).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        Button("開啟設定") { openAccessibilitySettings() }
                    }
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    Divider()
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        if layout.main.isEmpty {
                            Text("目前沒有執行中的任務")
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 12).padding(.vertical, 8)
                        } else {
                            ForEach(layout.main) { SessionRow(session: $0, now: now) }
                        }
                        if !layout.idle.isEmpty { idleSection(layout.idle, now: now) }
                    }
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
                }
                // A ScrollView has no intrinsic height, so a bare maxHeight collapses it to zero
                // inside the self-sizing MenuBarExtra window. Size it to the measured content.
                .frame(height: min(max(contentHeight, 36), 420))
                Divider()
                settingsSection
                Divider()
                Button("結束") { NSApplication.shared.terminate(nil) }
                    .buttonStyle(.plain)
                    .foregroundStyle(.primary)
                    .keyboardShortcut("q")
                    .padding(.horizontal, 12).padding(.vertical, 8)
            }
            .frame(width: 320)
        }
    }

    private var hooksBannerText: String? {
        switch settings.hooksStatus {
        case .notInstalled: return "尚未安裝 Claude Code hooks，無法監看 Claude Code"
        case .pathMismatch: return "hooks 路徑與目前的 app 位置不符（app 可能被搬移過）"
        case .unreadable, .installed: return nil
        }
    }

    private var hooksStatusText: String {
        switch settings.hooksStatus {
        case .installed: return "已安裝"
        case .notInstalled: return "未安裝"
        case .pathMismatch: return "路徑不符"
        case .unreadable(let m): return "無法讀取（\(m)）"
        }
    }

    @ViewBuilder
    private var settingsSection: some View {
        Button {
            settingsExpanded.toggle()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: settingsExpanded ? "chevron.down" : "chevron.right")
                    .font(.caption.weight(.semibold)).frame(width: 10)
                Text("設定")
                Spacer()
            }
            .foregroundStyle(.secondary)
            .contentShape(Rectangle())
            .padding(.horizontal, 12).padding(.vertical, 8)
        }
        .buttonStyle(.plain)
        if settingsExpanded {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Claude Code hooks：\(hooksStatusText)").font(.caption)
                    Spacer(minLength: 0)
                    Button(settings.hooksStatus == .pathMismatch ? "修復" : "安裝") { settings.installHooks() }
                        .disabled(settings.hooksStatus == .installed)
                    Button("移除") { settings.removeHooks() }
                        .disabled(settings.hooksStatus == .notInstalled)
                }
                HStack {
                    Text("輔助使用權限：\(monitor.axTrusted ? "已授權" : "未授權")").font(.caption)
                    Spacer(minLength: 0)
                    if !monitor.axTrusted { Button("開啟設定") { openAccessibilitySettings() } }
                }
                HStack {
                    Text("通知：\(settings.notifState.label)").font(.caption)
                    Spacer(minLength: 0)
                    if settings.notifState.needsAction {
                        Button(settings.notifState == .notDetermined ? "要求權限" : "開啟設定") { settings.fixNotifications() }
                    }
                    Button("發送測試通知") { settings.sendTestNotification() }
                }
                Toggle("登入時啟動", isOn: Binding(get: { settings.loginEnabled }, set: { settings.setLogin($0) }))
                    .font(.caption).toggleStyle(.switch).controlSize(.small)
                if settings.loginNeedsApproval {
                    Button("開啟登入項目設定") { settings.openLoginItems() }.font(.caption)
                }
                if let m = settings.message {
                    Text(m).font(.caption)
                        .foregroundStyle(settings.messageIsError ? Color.red : Color.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 12).padding(.bottom, 8)
        }
    }

    private func openAccessibilitySettings() {
        if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(u)
        }
    }

    @ViewBuilder
    private func idleSection(_ idle: [Session], now: Date) -> some View {
        Divider().padding(.vertical, 4)
        Button {
            idleExpanded.toggle()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: idleExpanded ? "chevron.down" : "chevron.right")
                    .font(.caption.weight(.semibold)).frame(width: 10)
                Text("閒置 (\(idle.count))")
                Spacer()
            }
            .foregroundStyle(.secondary)
            .contentShape(Rectangle())
            .padding(.horizontal, 12).padding(.vertical, 4)
        }
        .buttonStyle(.plain)
        if idleExpanded {
            let known: [SessionSource] = [.cli, .claudeDesktop, .claudeChat, .grokBot]
            ForEach(known, id: \.rawValue) { src in
                group(MenuLayout.sourceLabel(src), idle.filter { $0.source == src }, now: now)
            }
            group("其他", idle.filter { !known.contains($0.source) }, now: now)
        }
    }

    @ViewBuilder
    private func group(_ title: String, _ items: [Session], now: Date) -> some View {
        if !items.isEmpty {
            Text(title).font(.caption).foregroundStyle(.secondary)
                .padding(.horizontal, 12).padding(.top, 4)
            ForEach(items) { SessionRow(session: $0, now: now) }
        }
    }
}

struct SessionRow: View {
    let session: Session
    let now: Date

    @State private var hovering = false

    var body: some View {
        Button { Jumper.shared.jump(session) } label: { content }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
    }

    private var content: some View {
        let color = StatusStyle.color(session.status)
        return HStack(alignment: .top, spacing: 8) {
            Circle().fill(color).frame(width: 9, height: 9).padding(.top, 5)
            VStack(alignment: .leading, spacing: 1) {
                Text(session.displayName).foregroundStyle(.primary).lineLimit(1)
                Text(StatusText.text(for: session, now: now))
                    .font(.caption).foregroundStyle(color).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12).padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(hovering ? Color.primary.opacity(0.1) : Color.clear)
        .contentShape(Rectangle())
    }
}
