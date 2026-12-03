import SwiftUI

// A palette-drawn segmented control: one capsule slides under the selected label. Replaces the
// stock picker, which ignores the theme's surfaces, type face and motion.
struct SegmentedControl<Option: Hashable>: View {
    var themeID = Appearance.current
    let options: [Option]
    @Binding var selection: Option
    let label: (Option) -> String
    @Namespace private var pill
    @State private var hovered: Option?

    init(options: [Option], selection: Binding<Option>, label: @escaping (Option) -> String) {
        self.options = options
        self._selection = selection
        self.label = label
    }

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.self) { option in
                let selected = option == selection
                Text(label(option))
                    .font(.bj(TypeSize.caption, weight: .medium))
                    .foregroundStyle(selected ? Theme.accentText : (hovered == option ? Theme.ink : Theme.inkSubtle))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background {
                        if selected {
                            Capsule()
                                .fill(Theme.cream)
                                .overlay(Capsule().strokeBorder(Theme.border.opacity(0.6), lineWidth: 1))
                                .matchedGeometryEffect(id: "selected", in: pill)
                        }
                    }
                    .contentShape(Capsule())
                    .onTapGesture { withAnimation(.bjSnap) { selection = option } }
                    .onHover { inside in
                        if inside { hovered = option } else if hovered == option { hovered = nil }
                    }
                    .handCursor()
                    .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
            }
        }
        .padding(2)
        .background(Capsule().fill(Theme.tableHeader))
        .animation(.bjHover, value: hovered)
        .fixedSize()
    }
}
