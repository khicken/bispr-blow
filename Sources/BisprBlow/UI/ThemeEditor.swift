import AppKit
import SwiftUI
import UniformTypeIdentifiers

// Settings > Appearance: every theme as a swatch, the user's own after the built-ins, then a tile
// that makes a new one.
struct AppearancePicker: View {
    var themeID = Appearance.current
    @ObservedObject var settings: AppSettings
    @ObservedObject private var store = CustomThemeStore.shared
    @State private var editing: Editing?

    private struct Editing: Identifiable {
        let theme: CustomTheme
        let isNew: Bool
        var id: UUID { theme.id }
    }

    var body: some View {
        // Swatches rather than a menu: a theme is the one setting whose value you can only judge by
        // looking at it. A grid rather than a row, because they no longer fit across the content
        // pane and the window resizes down to 760.
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 168, maximum: 200),
                                     spacing: 10, alignment: .leading)],
                  alignment: .leading, spacing: 10) {
            ForEach(Appearance.all) { appearance in
                swatch(appearance)
            }
            AddThemeTile {
                var theme = CustomTheme.starter
                theme.dark = settings.appearance.isDark
                editing = Editing(theme: theme, isNew: true)
            }
        }
        .sheet(item: $editing) { target in
            ThemeEditor(theme: target.theme, isNew: target.isNew,
                        save: { draft, photo in save(draft, photo: photo, isNew: target.isNew) },
                        close: { editing = nil })
        }
    }

    private func swatch(_ appearance: Appearance) -> some View {
        var edit: (() -> Void)?
        var delete: (() -> Void)?
        if case .custom(let theme) = appearance {
            edit = { editing = Editing(theme: theme, isNew: false) }
            delete = { remove(theme) }
        }
        return ThemeSwatch(appearance: appearance,
                           selected: settings.appearance.id == appearance.id,
                           onEdit: edit, onDelete: delete) {
            withAnimation(.bjSoft) { settings.appearance = appearance }
        }
    }

    // A new theme is put on straight away: you made it to use it. An edit to the theme in force is
    // re-assigned so the new value reaches every view storing `themeID`.
    private func save(_ draft: CustomTheme, photo: URL?, isNew: Bool) {
        let stored = store.save(draft, photo: photo)
        if isNew || settings.appearance.id == Appearance.custom(stored).id {
            withAnimation(.bjSoft) { settings.appearance = .custom(stored) }
        }
        editing = nil
    }

    // Deleting the theme in force lands on its base, the nearest look to what was on screen.
    private func remove(_ theme: CustomTheme) {
        if settings.appearance.id == Appearance.custom(theme).id {
            withAnimation(.bjSoft) { settings.appearance = theme.dark ? .dark : .light }
        }
        withAnimation(.bjSnap) { store.delete(theme) }
    }
}

// Same footprint as a swatch, so the grid stays even.
private struct AddThemeTile: View {
    var themeID = Appearance.current
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 0) {
                Image(systemName: "plus")
                    .font(.bj(TypeSize.headline, weight: .medium))
                    .foregroundStyle(hovering ? Theme.ink : Theme.inkTertiary)
                    .frame(maxWidth: .infinity)
                    .frame(height: 96)
                    .background(Theme.surface)
                HStack {
                    Text("Add theme")
                        .font(.bj(TypeSize.caption, weight: .medium))
                        .foregroundStyle(Theme.ink)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 9)
            }
            .background(RoundedRectangle(cornerRadius: Metric.radius, style: .continuous).fill(Theme.cream))
            .clipShape(RoundedRectangle(cornerRadius: Metric.radius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Metric.radius, style: .continuous)
                    .strokeBorder(Theme.border, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
            )
            .contentShape(RoundedRectangle(cornerRadius: Metric.radius, style: .continuous))
        }
        .buttonStyle(.plain)
        .handCursor()
        .scaleEffect(hovering ? 1.015 : 1)
        .onHover { hovering = $0 }
        .animation(.bjHover, value: hovering)
    }
}

// Making or changing a custom theme. The preview on the right is the real miniature window and the
// real Dictionary panel, drawn from the palette being built, so what you see is what you get.
struct ThemeEditor: View {
    var themeID = Appearance.current
    let original: CustomTheme
    let isNew: Bool
    let save: (CustomTheme, URL?) -> Void
    let close: () -> Void

    @State private var name: String
    @State private var dark: Bool
    @State private var accent: Color
    @State private var pillBackground: Color
    @State private var pillWave: Color
    @State private var wallpaper: String?
    // A picked file not yet copied in. Copied on Save, so Cancel leaves nothing behind.
    @State private var picked: URL?

    init(theme: CustomTheme, isNew: Bool,
         save: @escaping (CustomTheme, URL?) -> Void, close: @escaping () -> Void) {
        original = theme
        self.isNew = isNew
        self.save = save
        self.close = close
        _name = State(initialValue: theme.name)
        _dark = State(initialValue: theme.dark)
        _accent = State(initialValue: Color(hex: theme.accent))
        _pillBackground = State(initialValue: Color(hex: theme.pillBackground))
        _pillWave = State(initialValue: Color(hex: theme.pillWave))
        _wallpaper = State(initialValue: theme.wallpaper)
    }

    private var draft: CustomTheme {
        var theme = original
        theme.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        theme.dark = dark
        theme.accent = accent.hex
        theme.pillBackground = pillBackground.hex
        theme.pillWave = pillWave.hex
        theme.wallpaper = wallpaper
        return theme
    }

    private var photoURL: URL? { picked ?? draft.wallpaperURL }
    private var palette: Palette { draft.palette(wallpaper: photoURL) }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(isNew ? "New theme" : "Edit theme")
                .font(.bj(TypeSize.headline, weight: .semibold))
                .foregroundStyle(Theme.ink)
            HStack(alignment: .top, spacing: 22) {
                form.frame(width: 250)
                preview
            }
            HStack(spacing: 8) {
                Spacer()
                Button("Cancel", action: close)
                    .buttonStyle(CapsuleButtonStyle(filled: false))
                    .keyboardShortcut(.cancelAction)
                Button("Save") { save(draft, picked) }
                    .buttonStyle(CapsuleButtonStyle())
                    .keyboardShortcut(.defaultAction)
                    .disabled(draft.name.isEmpty)
            }
        }
        .padding(22)
        .frame(width: 580)
        .background(Theme.cream)
    }

    // MARK: Form

    private var form: some View {
        VStack(alignment: .leading, spacing: 16) {
            field("Name") {
                TextField("", text: $name, prompt: Text("My theme").foregroundStyle(Theme.inkSubtle))
                    .textFieldStyle(.plain)
                    .font(.bj(TypeSize.body))
                    .foregroundStyle(Theme.ink)
                    .padding(.horizontal, 10)
                    .frame(height: Metric.controlHeight)
                    .background(RoundedRectangle(cornerRadius: Metric.radiusSmall, style: .continuous)
                        .fill(Theme.field))
                    .overlay(RoundedRectangle(cornerRadius: Metric.radiusSmall, style: .continuous)
                        .strokeBorder(Theme.border, lineWidth: 1))
            }
            field("Base") {
                SegmentedControl(options: [false, true], selection: $dark) { $0 ? "Dark" : "Light" }
            }
            field("Accent") {
                well($accent)
            }
            field("Recording pill") {
                HStack(spacing: 14) {
                    labelled("Background") { well($pillBackground) }
                    labelled("Wave") { well($pillWave) }
                }
            }
            field("Wallpaper") {
                HStack(spacing: 10) {
                    thumbnail
                    VStack(alignment: .leading, spacing: 2) {
                        Button(photoURL == nil ? "Choose image" : "Replace", action: choosePhoto)
                            .buttonStyle(QuietButtonStyle())
                        if photoURL != nil {
                            Button("Remove") {
                                withAnimation(.bjSnap) { picked = nil; wallpaper = nil }
                            }
                            .buttonStyle(QuietButtonStyle())
                        }
                    }
                }
            }
        }
    }

    private func field(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionLabel(title)
            content()
        }
    }

    private func labelled(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        HStack(spacing: 6) {
            content()
            Text(title)
                .font(.bj(TypeSize.caption))
                .foregroundStyle(Theme.inkSecondary)
        }
    }

    // The system colour well: it brings the full picker and eyedropper for free.
    private func well(_ color: Binding<Color>) -> some View {
        ColorPicker("", selection: color, supportsOpacity: false)
            .labelsHidden()
            .handCursor()
    }

    @ViewBuilder
    private var thumbnail: some View {
        let shape = RoundedRectangle(cornerRadius: Metric.radiusSmall, style: .continuous)
        Group {
            if let url = photoURL, let image = Theme.photo(at: url) {
                Image(nsImage: image).resizable().scaledToFill()
            } else {
                Image(systemName: "photo")
                    .font(.bj(TypeSize.body))
                    .foregroundStyle(Theme.inkSubtle)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Theme.surface)
            }
        }
        .frame(width: 64, height: 42)
        .clipShape(shape)
        .overlay(shape.strokeBorder(Theme.border, lineWidth: 1))
        .contentShape(shape)
        .onTapGesture(perform: choosePhoto)
        .handCursor()
    }

    private func choosePhoto() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.jpeg, .png, .heic]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url, NSImage(contentsOf: url) != nil else { return }
        withAnimation(.bjSnap) { picked = url }
    }

    // MARK: Preview

    private var preview: some View {
        let shape = RoundedRectangle(cornerRadius: Metric.radius, style: .continuous)
        return VStack(alignment: .leading, spacing: 10) {
            MiniWindow(palette: palette)
                .frame(height: 170)
                .clipShape(shape)
                .overlay(shape.strokeBorder(Theme.border, lineWidth: 1))
            hero
                .frame(height: 64)
                .clipShape(shape)
                .overlay(shape.strokeBorder(Theme.border, lineWidth: 1))
        }
        .frame(maxWidth: .infinity)
        .animation(.bjSoft, value: draft)
        .animation(.bjSoft, value: picked)
    }

    // The Dictionary panel, where the wallpaper shows widest, with the same scrim the real one uses.
    private var hero: some View {
        ZStack(alignment: .leading) {
            if let image = palette.panelImage {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFill()
                    .overlay(LinearGradient(colors: [.black.opacity(0.62), .black.opacity(0.22)],
                                            startPoint: .leading, endPoint: .trailing))
            } else {
                LinearGradient(colors: [palette.heroFrom, palette.heroTo],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("Teach it your words")
                    .font(.bj(TypeSize.headline, weight: .semibold))
                Text("Add the names, tools, and jargon you say often.")
                    .font(.bj(TypeSize.micro))
                    .opacity(0.85)
            }
            .foregroundStyle(Theme.onHero)
            .padding(.horizontal, 14)
        }
        .frame(maxWidth: .infinity)
    }
}
