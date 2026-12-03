import AppKit
import SwiftUI

// MARK: - Home

struct HomeView: View {
    @ObservedObject var history: HistoryStore
    @StateObject private var settings = AppSettings.shared

    private var greeting: String {
        let hour = Calendar.current.component(.hour, from: Date())
        switch hour {
        case 5..<12: return "Good morning"
        case 12..<17: return "Good afternoon"
        default: return "Good evening"
        }
    }

    private var averageWPM: Int {
        let timed = history.entries.filter { $0.durationSeconds > 1 }
        guard !timed.isEmpty else { return 0 }
        let rates = timed.map { Double($0.cleaned.split(separator: " ").count) / ($0.durationSeconds / 60) }
        return Int(rates.reduce(0, +) / Double(rates.count))
    }

    private var streakDays: Int {
        let days = Set(history.entries.map { Calendar.current.startOfDay(for: $0.date) })
        var streak = 0
        var day = Calendar.current.startOfDay(for: Date())
        while days.contains(day) {
            streak += 1
            day = Calendar.current.date(byAdding: .day, value: -1, to: day)!
        }
        return streak
    }

    // Names the user's own binding: "fn" stops being the answer the moment they rebind it.
    private var subtitle: String {
        guard let key = settings.dictationShortcutName else {
            return "Set a dictation shortcut in Settings to get started."
        }
        return settings.shortcuts(for: .pushToTalk).isEmpty
            ? "Press \(key) to dictate."
            : "Hold or double-tap \(key) to dictate."
    }

    var body: some View {
        Page(title: greeting, subtitle: subtitle) {
            PermissionChecklist()

            // One strip with hairlines between the figures: three tiles read as three buttons.
            HStack(spacing: 0) {
                StatCard(value: history.totalWords.formatted(), label: "Words")
                StatDivider()
                StatCard(value: averageWPM.formatted(), label: "Words per minute")
                StatDivider()
                StatCard(value: streakDays.formatted(), label: "Day streak")
            }
            .card(padding: Metric.cardPad)

            LeaderboardSection(cloud: CloudClient.shared)

            VStack(alignment: .leading, spacing: 10) {
                SectionLabel("Recent")
                if history.entries.isEmpty {
                    EmptyHint(text: settings.holdPhrase.map { "\($0) and say something." }
                        ?? "Set a dictation shortcut in Settings.")
                } else {
                    VStack(spacing: 6) {
                        ForEach(history.entries.prefix(8)) { entry in
                            HistoryRow(entry: entry)
                                .transition(.asymmetric(
                                    insertion: .move(edge: .top).combined(with: .opacity),
                                    removal: .scale(scale: 0.96).combined(with: .opacity)
                                ))
                        }
                    }
                    .animation(.bjSnap, value: history.entries.map(\.id))
                }
            }
        }
    }
}

struct StatCard: View {
    var themeID = Appearance.current
    let value: String
    let label: String

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(value)
                .font(.bj(TypeSize.title, weight: .bold))
                .monospacedDigit()
                .tracking(-0.8)
                .foregroundStyle(Theme.ink)
                .contentTransition(.numericText())   // digits roll as stats update
                .animation(.bjSoft, value: value)
            Text(label)
                .font(.bj(TypeSize.caption))
                .foregroundStyle(Theme.inkSubtle)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct StatDivider: View {
    var themeID = Appearance.current

    var body: some View {
        Rectangle()
            .fill(Theme.border.opacity(0.6))
            .frame(width: 1, height: 40)
            .padding(.trailing, 18)
    }
}

struct EmptyHint: View {
    var themeID = Appearance.current
    let text: String
    var retry: (() -> Void)? = nil
    var retryDisabled = false

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "waveform")
                .font(.bj(TypeSize.body, weight: .medium))
                .foregroundStyle(Theme.blue)
                .frame(width: 30, height: 30)
                .background(Circle().fill(Theme.blueSoft))
            Text(text)
                .font(.bj(TypeSize.body))
                .foregroundStyle(Theme.inkTertiary)
            if let retry {
                Spacer(minLength: 8)
                RetryButton(action: retry).disabled(retryDisabled)
            }
        }
        .card(padding: Metric.cardPad)
    }
}

// A quiet accent text button that sits inside the card it belongs to.
struct RetryButton: View {
    var themeID = Appearance.current
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text("Try again")
                .font(.bj(TypeSize.caption, weight: .medium))
                .foregroundStyle(Theme.accentText)
                .opacity(hovering && isEnabled ? 0.7 : 1)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(Capsule().fill(hovering && isEnabled ? Theme.blueSoft : .clear))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .handCursor(isEnabled)
        .opacity(isEnabled ? 1 : 0.4)
        .onHover { hovering = $0 }
        .animation(.bjHover, value: hovering)
    }
}

// First-run checklist. Hidden once every permission is granted; re-checks when the app is
// reactivated (the user comes back from System Settings) and on a slow timer.
struct PermissionChecklist: View {
    @State private var granted: [Permission: Bool] = Permission.statuses()
    private let refresh = Timer.publish(every: 2, on: .main, in: .common).autoconnect()

    var body: some View {
        Group {
            if !granted.values.allSatisfy({ $0 }) {
                VStack(alignment: .leading, spacing: 10) {
                    SectionLabel("Allow access to get started")
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(Permission.allCases) { permission in
                            row(permission)
                        }
                    }
                    .card(padding: 16)
                }
            }
        }
        .onReceive(refresh) { _ in granted = Permission.statuses() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            granted = Permission.statuses()
        }
    }

    private func row(_ permission: Permission) -> some View {
        let done = granted[permission] ?? false
        return HStack(spacing: 10) {
            Image(systemName: done ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(done ? Theme.blue : Theme.inkSubtle)
            VStack(alignment: .leading, spacing: 2) {
                Text(permission.title)
                    .font(.bj(TypeSize.body, weight: .medium))
                    .foregroundStyle(Theme.ink)
                Text(permission.reason)
                    .font(.bj(TypeSize.caption))
                    .foregroundStyle(Theme.inkSubtle)
            }
            Spacer(minLength: 8)
            if !done {
                Button(permission.needsSettings ? "Open Settings" : "Allow") {
                    permission.request()
                    granted = Permission.statuses()
                }
                .buttonStyle(CapsuleButtonStyle(filled: false))
            }
        }
    }
}
