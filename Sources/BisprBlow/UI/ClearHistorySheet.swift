import SwiftUI

// Custom modal for clearing history by range. Replaces the stock alert.
struct ClearHistorySheet: View {
    var themeID = Appearance.current
    @ObservedObject var history: HistoryStore
    let close: () -> Void
    @State private var range = Range.day

    enum Range: CaseIterable {
        case day, week, all

        var title: String {
            switch self {
            case .day: return "Past 24 hours"
            case .week: return "Past 7 days"
            case .all: return "All time"
            }
        }

        var since: Date? {
            switch self {
            case .day: return Date().addingTimeInterval(-86_400)
            case .week: return Date().addingTimeInterval(-7 * 86_400)
            case .all: return nil
            }
        }
    }

    private var count: Int { history.count(since: range.since) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Clear history")
                .font(.bj(TypeSize.headline, weight: .semibold))
                .foregroundStyle(Theme.ink)
            VStack(spacing: 6) {
                ForEach(Range.allCases, id: \.self) { option in
                    OptionRow(title: option.title,
                              count: history.count(since: option.since),
                              selected: range == option) {
                        withAnimation(.bjSnap) { range = option }
                    }
                }
            }
            HStack(spacing: 8) {
                Spacer()
                Button("Cancel", action: close)
                    .buttonStyle(CapsuleButtonStyle(filled: false))
                    .keyboardShortcut(.cancelAction)
                Button("Clear") {
                    history.clear(since: range.since)
                    close()
                }
                .buttonStyle(CapsuleButtonStyle(tint: Theme.red))
                .disabled(count == 0)
            }
        }
        .padding(20)
        .frame(width: 360)
        .background(Theme.cream)
    }

    private struct OptionRow: View {
        var themeID = Appearance.current
        let title: String
        let count: Int
        let selected: Bool
        let action: () -> Void
        @State private var hovering = false

        var body: some View {
            Button(action: action) {
                HStack(spacing: 10) {
                    ZStack {
                        Circle().stroke(selected ? Theme.red : Theme.border, lineWidth: 1.5)
                            .frame(width: 16, height: 16)
                        Circle().fill(Theme.red)
                            .frame(width: 8, height: 8)
                            .scaleEffect(selected ? 1 : 0.2)
                            .opacity(selected ? 1 : 0)
                    }
                    Text(title)
                        .font(.bj(TypeSize.body, weight: .medium))
                        .foregroundStyle(Theme.ink)
                    Spacer()
                    Text(count == 1 ? "1 dictation" : "\(count) dictations")
                        .font(.bj(TypeSize.caption))
                        .foregroundStyle(Theme.inkTertiary)
                }
                .padding(Metric.rowPad)
                .frame(maxWidth: .infinity)
                .background(
                    RoundedRectangle(cornerRadius: Metric.radius, style: .continuous)
                        .fill(selected ? Theme.surfaceActive : Theme.surface.opacity(hovering ? 0.6 : 0))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: Metric.radius, style: .continuous)
                        .stroke(selected ? Theme.red.opacity(0.5) : Theme.border, lineWidth: 1)
                )
                .contentShape(RoundedRectangle(cornerRadius: Metric.radius, style: .continuous))
            }
            .buttonStyle(.plain)
            .handCursor()
            .onHover { hovering = $0 }
            .animation(.bjHover, value: hovering)
        }
    }
}
