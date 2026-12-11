import SwiftUI

// How a dictation is written, chosen per kind of app. The samples are drawn by the same post-pass
// that runs at the cursor.
struct StylesView: View {
    @ObservedObject var settings: AppSettings
    @State private var context: StyleContext = .messages

    var body: some View {
        Page(title: "Styles", subtitle: "How your words are written in each kind of app.") {
            VStack(alignment: .leading, spacing: 14) {
                SegmentedControl(options: StyleContext.allCases, selection: $context) { $0.title }
                HStack(alignment: .top, spacing: 10) {
                    ForEach(WritingStyle.allCases) { style in
                        StyleCard(style: style, selected: settings.styles[context] == style) {
                            withAnimation(.bjSnap) { settings.styles[context] = style }
                        }
                    }
                }
                Text("Code editors and terminals are left as written.")
                    .font(.bj(TypeSize.caption))
                    .foregroundStyle(Theme.inkSubtle)
            }
        }
    }
}

private struct StyleCard: View {
    var themeID = Appearance.current
    let style: WritingStyle
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                Text(style.title)
                    .font(.bj(TypeSize.headline, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                Text(style.sample)
                    .font(.bj(TypeSize.body))
                    .foregroundStyle(Theme.inkTertiary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 104, alignment: .topLeading)
            .background(
                RoundedRectangle(cornerRadius: Metric.radius, style: .continuous)
                    .fill(selected || hovering ? Theme.surfaceActive : Theme.tableHeader)
            )
            .overlay(
                RoundedRectangle(cornerRadius: Metric.radius, style: .continuous)
                    .strokeBorder(Theme.blue, lineWidth: selected ? 1.5 : 0)
            )
            .contentShape(RoundedRectangle(cornerRadius: Metric.radius, style: .continuous))
        }
        .buttonStyle(.plain)
        .handCursor()
        .onHover { hovering = $0 }
        .animation(.bjHover, value: hovering)
    }
}
