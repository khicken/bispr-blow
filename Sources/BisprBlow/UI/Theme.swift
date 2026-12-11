import SwiftUI

// A whole look, in one value. Every colour the app draws comes from here, so a theme is a table
// rather than a set of conditionals sprinkled through the views.
struct Palette {
    let cream, surface, surfaceActive, tableHeader, border: Color
    let ink, inkSecondary, inkTertiary, inkSubtle: Color
    let blue, blueDeep, red, green: Color
    // Behind a text field. Its own token rather than `.white`, which is what it used to be —
    // a literal that is invisible in a light theme and a flashbang in a dark one.
    let field: Color
    let pillBackground, pillWave: Color
    // Ink for text on an accent fill, where white fails 4.5:1. Accent as text is its own darker
    // `accentText`, checked against the surfaces it sits on.
    let onAccent, accentText: Color
    // The Dictionary intro panel's gradient, dark in every theme under white text.
    let heroFrom, heroTo: Color
    // The picture behind the sidebar's foot and the Dictionary panel, or nil for flat surfaces.
    var wallpaper: Wallpaper? = nil
    // Type face, first installed wins, empty means the system face. A theme owning the font is
    // what lets one of them be a joke without every view knowing about it.
    var fontNames: [String] = []
}

// Which look is in use. Add a case, add a palette, and it appears in Settings. A custom theme carries
// its whole definition rather than an id, so editing the one in force makes `Appearance.current`
// compare unequal and every view storing `themeID` redraws.
enum Appearance: Hashable, Identifiable, RawRepresentable {
    case system, light, dark, aurora, tide, dune, unhinged
    case custom(CustomTheme)

    static let builtIns: [Appearance] = [.system, .light, .dark, .aurora, .tide, .dune, .unhinged]

    // Built-ins first, then the user's own in the order they were made.
    static var all: [Appearance] { builtIns + CustomThemeStore.shared.themes.map(Appearance.custom) }

    var id: String { rawValue }

    var name: String {
        switch self {
        case .system: "System"
        case .light: "Light"
        case .dark: "Dark"
        case .aurora: "Aurora"
        case .tide: "Tide"
        case .dune: "Dune"
        case .unhinged: "Unhinged"
        case .custom(let theme): theme.name
        }
    }

    // What is stored in defaults. Built-ins by name, custom themes by id so a rename keeps them.
    var rawValue: String {
        if case .custom(let theme) = self { return CustomTheme.rawPrefix + theme.id.uuidString }
        return name
    }

    // nil for a custom theme that has since been deleted; the caller picks the fallback.
    init?(rawValue: String) {
        if rawValue.hasPrefix(CustomTheme.rawPrefix) {
            let id = UUID(uuidString: String(rawValue.dropFirst(CustomTheme.rawPrefix.count)))
            guard let theme = CustomThemeStore.shared.themes.first(where: { $0.id == id }) else { return nil }
            self = .custom(theme)
            return
        }
        guard let hit = Self.builtIns.first(where: { $0.name == rawValue }) else { return nil }
        self = hit
    }

    var isCustom: Bool {
        if case .custom = self { return true }
        return false
    }

    // Whether this look wants dark native controls. Switches, menus, scrollbars and the traffic
    // lights are AppKit's to draw, so the palette alone would leave a dark window wearing light
    // buttons.
    var isDark: Bool {
        switch self {
        case .dark, .aurora, .tide: true
        case .system: AppSettings.shared.systemIsDark
        case .custom(let theme): theme.dark
        default: false
        }
    }

    var palette: Palette {
        switch self {
        case .system: AppSettings.shared.systemIsDark ? Self.dusk : Self.paper
        case .light: Self.paper
        case .dark: Self.dusk
        case .aurora: Self.auroraPalette
        case .tide: Self.tidePalette
        case .dune: Self.dunePalette
        case .unhinged: Self.carnival
        case .custom(let theme): theme.palette
        }
    }

    private static let paper = Palette(
        cream: Color(hex: 0xFDFDFB),          // bg-cream
        surface: Color(hex: 0xF9FAF8),        // bg-sidebar / bg-content
        surfaceActive: Color(hex: 0xECEEE9),  // nav-bg-active
        tableHeader: Color(hex: 0xF4F5F1),
        border: Color(hex: 0xD7DCDA),
        ink: Color(hex: 0x2D2D2D),            // text-primary
        inkSecondary: Color(hex: 0x404040),
        inkTertiary: Color(hex: 0x5C5C5C),
        inkSubtle: Color(hex: 0x8C8C8C),
        blue: Color(hex: 0x1FA2FF),           // accent
        blueDeep: Color(hex: 0x0B2A45),       // app-icon gradient end
        red: Color(hex: 0xEF4444),
        green: Color(hex: 0x15803D),
        field: .white,
        // Dark over any wallpaper and translucent enough to read as glass. The wave and the glyphs
        // are white, so the floor is contrast against a light wallpaper rather than taste, and 0.70
        // IS that floor — below it the bars start disappearing into a bright desktop.
        pillBackground: Color(hex: 0x1C1D1F).opacity(0.70),
        pillWave: .white,
        onAccent: Color(hex: 0x10131A),       // 6.79:1 on blue
        accentText: Color(hex: 0x0A6CB0),     // 4.75:1 on surfaceActive
        heroFrom: Color(hex: 0x0B2A45),
        heroTo: Color(hex: 0x123A5C)
    )

    // The light palette turned over, not inverted, and deliberately charcoal rather than black:
    // black gives the steps between page, rail and card nowhere to go (0x141517 / 0x191A1D /
    // 0x1F2124 read as one flat void). Starting the page at 0x1D1F22 buys every surface a visible
    // step and keeps the light theme's faint blue-grey cast.
    //
    // Surfaces climb from the page up to the card, the reverse of paper, because lighter reads as
    // nearer on a dark field. The accent lifts to 0x3DB2FF because 0x1FA2FF goes muddy against dark;
    // the pill is unchanged, since it draws over the user's wallpaper.
    private static let dusk = Palette(
        cream: Color(hex: 0x1D1F22),
        surface: Color(hex: 0x24272B),
        surfaceActive: Color(hex: 0x353A40),
        tableHeader: Color(hex: 0x282C30),
        border: Color(hex: 0x3D4249),
        ink: Color(hex: 0xECEEF1),
        inkSecondary: Color(hex: 0xCED2D7),
        inkTertiary: Color(hex: 0x9CA3AB),
        inkSubtle: Color(hex: 0x7A818A),
        blue: Color(hex: 0x3DB2FF),
        blueDeep: Color(hex: 0x0B2A45),
        red: Color(hex: 0xF87171),
        green: Color(hex: 0x4ADE80),
        field: Color(hex: 0x2E3238),
        pillBackground: Color(hex: 0x1C1D1F).opacity(0.70),
        pillWave: .white,
        onAccent: Color(hex: 0x10131A),       // 7.97:1 on blue
        accentText: Color(hex: 0x5CBEFF),     // 5.61:1 on surfaceActive
        heroFrom: Color(hex: 0x0F3350),
        heroTo: Color(hex: 0x1B4E7A)
    )

    // Dusk with the northern lights up: indigo night, teal and violet curtains, a rose edge where the
    // sun went down. Ink is lavender-white, and the accent is the aurora's green-teal, which holds
    // 8:1 on every surface.
    private static let auroraPalette = Palette(
        cream: Color(hex: 0x16132A),
        surface: Color(hex: 0x1C1833),
        surfaceActive: Color(hex: 0x2E2852),
        tableHeader: Color(hex: 0x221E3C),
        border: Color(hex: 0x3A3360),
        ink: Color(hex: 0xEEEBFA),            // 11.6:1 on surfaceActive
        inkSecondary: Color(hex: 0xD0CBE8),
        inkTertiary: Color(hex: 0xA9A2CC),    // 5.66:1
        inkSubtle: Color(hex: 0x8C85B2),
        blue: Color(hex: 0x4FE0C4),
        blueDeep: Color(hex: 0x1B1240),
        red: Color(hex: 0xFF7A9A),
        green: Color(hex: 0x5EE6A8),
        field: Color(hex: 0x27223F),
        pillBackground: Color(hex: 0x1A1430).opacity(0.74),
        pillWave: Color(hex: 0x7CF5D9),
        onAccent: Color(hex: 0x10131A),       // 11.3:1 on blue
        accentText: Color(hex: 0x6FE8D0),     // 9.17:1 on surfaceActive
        heroFrom: Color(hex: 0x1B1240),
        heroTo: Color(hex: 0x2C1F63),
        wallpaper: .mesh(Mesh(
            name: "aurora", center: UnitPoint(x: 0.62, y: 0.44),
            sidebar: [0x1B1640, 0x2A1F5C, 0x1E2A5A,
                      0x5B3FB8, 0x2FB8A6, 0x3A6FD0,
                      0xB04A9E, 0x6A3BC0, 0x1FA58F],
            panel: [0x120E2C, 0x1E1650, 0x0F2340,
                    0x3A2A8A, 0x1D7F78, 0x2A2F7A,
                    0x5E2A78, 0x2A1D66, 0x0F5A55]))
    )

    // The deep sea: navy water going to black below, a band of cyan light where the surface is.
    // Surfaces carry the water's blue-green cast; the accent is the bioluminescent cyan.
    private static let tidePalette = Palette(
        cream: Color(hex: 0x0E1A24),
        surface: Color(hex: 0x12212D),
        surfaceActive: Color(hex: 0x1E3444),
        tableHeader: Color(hex: 0x162836),
        border: Color(hex: 0x27404F),
        ink: Color(hex: 0xE6F1F5),            // 11.2:1 on surfaceActive
        inkSecondary: Color(hex: 0xC4D6DE),
        inkTertiary: Color(hex: 0x93ADB9),    // 5.47:1
        inkSubtle: Color(hex: 0x718D9A),
        blue: Color(hex: 0x38D2F0),
        blueDeep: Color(hex: 0x06202E),
        red: Color(hex: 0xFF7B72),
        green: Color(hex: 0x4FD8A0),
        field: Color(hex: 0x1A2C39),
        pillBackground: Color(hex: 0x08202C).opacity(0.74),
        pillWave: Color(hex: 0x8BEBFF),
        onAccent: Color(hex: 0x061820),       // 10.0:1 on blue
        accentText: Color(hex: 0x5CDCF5),     // 7.98:1 on surfaceActive
        heroFrom: Color(hex: 0x06202E),
        heroTo: Color(hex: 0x0D3B52),
        wallpaper: .mesh(Mesh(
            name: "tide", center: UnitPoint(x: 0.44, y: 0.58),
            sidebar: [0x0A1C2A, 0x0D2A3D, 0x0A2233,
                      0x0F4C6B, 0x1C8DB0, 0x0E5E7E,
                      0x0B3A5A, 0x26B5C9, 0x123F6E],
            panel: [0x05121C, 0x08202F, 0x061A26,
                    0x0A3550, 0x0F6283, 0x093A55,
                    0x07263D, 0x137E96, 0x0A2C4E]))
    )

    // Warm sand at the end of the day: cream and biscuit surfaces, terracotta for the accent, and a
    // sunset of apricot and clay behind the rail. Ink is a brown-black so it sits in the warmth
    // rather than on top of it. Terracotta takes dark ink: white on it is 3.5:1.
    private static let dunePalette = Palette(
        cream: Color(hex: 0xFBF6EE),
        surface: Color(hex: 0xF6EEE2),
        surfaceActive: Color(hex: 0xEEDFCB),
        tableHeader: Color(hex: 0xF3E9DA),
        border: Color(hex: 0xE0CFB8),
        ink: Color(hex: 0x2E1F17),            // 12.1:1 on surfaceActive
        inkSecondary: Color(hex: 0x45322A),
        inkTertiary: Color(hex: 0x6B5244),    // 5.51:1
        inkSubtle: Color(hex: 0x8A705F),
        blue: Color(hex: 0xCF6E44),
        blueDeep: Color(hex: 0x4A2216),
        red: Color(hex: 0xAA3026),            // 5.08:1
        green: Color(hex: 0x2F6B2B),          // 4.93:1
        field: Color(hex: 0xFFFCF6),
        pillBackground: Color(hex: 0x3A1E14).opacity(0.72),
        pillWave: Color(hex: 0xFFD9B0),
        onAccent: Color(hex: 0x1E120C),       // 5.20:1 on blue
        accentText: Color(hex: 0x93391C),     // 5.65:1 on surfaceActive
        heroFrom: Color(hex: 0x4A2216),
        heroTo: Color(hex: 0x7A3A22),
        wallpaper: .mesh(Mesh(
            name: "dune", center: UnitPoint(x: 0.38, y: 0.52),
            sidebar: [0xF6E7D2, 0xF2D9BC, 0xF4E2CC,
                      0xE9B48A, 0xD9825A, 0xEFC9A0,
                      0xC9673F, 0xE8A27A, 0xB8543A],
            panel: [0x5A2618, 0x7A3A22, 0x4A2216,
                    0x9A4A2A, 0xB8653C, 0x6E2E1C,
                    0x3E1A12, 0x8A4026, 0x5C2A1A]))
    )

    // The joke. Bubblegum page, lime rail, hot pink accent, slime green for anything that went right,
    // and Comic Sans where the machine has it (Chalkboard SE is what macOS ships instead). Contrast
    // is the one thing it does not joke about: ink is near-black violet on every surface, so it stays
    // as readable as Light. Someone will leave this on.
    private static let carnival = Palette(
        cream: Color(hex: 0xFFF0FA),
        surface: Color(hex: 0xDDFB9E),
        surfaceActive: Color(hex: 0xFDE047),
        tableHeader: Color(hex: 0xCBF7FF),
        border: Color(hex: 0x8B27C9),
        ink: Color(hex: 0x1B0033),
        inkSecondary: Color(hex: 0x4A0D7A),
        inkTertiary: Color(hex: 0x7C1FBF),
        inkSubtle: Color(hex: 0x9B2FA8),
        blue: Color(hex: 0xFF00A8),
        blueDeep: Color(hex: 0x3D0066),
        red: Color(hex: 0xFF0054),
        green: Color(hex: 0x2FBF14),
        field: Color(hex: 0xFFFBD6),
        pillBackground: Color(hex: 0x7C1FBF).opacity(0.74),
        pillWave: Color(hex: 0xC6FF3D),
        onAccent: Color(hex: 0x1B0033),       // 5.32:1 on blue
        accentText: Color(hex: 0xB80078),     // 4.81:1 on surfaceActive
        heroFrom: Color(hex: 0x3D0066),
        heroTo: Color(hex: 0x7C1FBF),
        // An acid field, warped off-centre: chartreuse into a sickly flesh pink and a cold violet.
        // The panel is the same field at night, dark so the white text over it still reads.
        wallpaper: .mesh(Mesh(
            name: "unhinged", center: UnitPoint(x: 0.78, y: 0.22),
            sidebar: [0xDDFB9E, 0xE9FF5C, 0xF4D7E0,
                      0xC8F07A, 0xF2B5C9, 0xD8C9FF,
                      0xB9E86A, 0xEFE3F2, 0xCDB8FF],
            panel: [0x1B0033, 0x2A0050, 0x3D0066,
                    0x14002A, 0x3A0A4F, 0x5A00A0,
                    0x0E001F, 0x2D1A00, 0x1B0033])),
        fontNames: ["Comic Sans MS", "Chalkboard SE", "Marker Felt"]
    )
}

// The colours in play right now. Static so every call site stays a plain `Theme.ink`, computed so
// switching appearance repaints instead of needing a relaunch. Anything that draws one of these must
// store `var themeID = Appearance.current` — see the note on `Appearance.current`.
enum Theme {
    static var palette: Palette { AppSettings.shared.appearance.palette }

    static var cream: Color { palette.cream }
    static var surface: Color { palette.surface }
    static var surfaceActive: Color { palette.surfaceActive }
    static var tableHeader: Color { palette.tableHeader }
    static var border: Color { palette.border }
    static var ink: Color { palette.ink }
    static var inkSecondary: Color { palette.inkSecondary }
    static var inkTertiary: Color { palette.inkTertiary }
    static var inkSubtle: Color { palette.inkSubtle }
    static var blue: Color { palette.blue }
    static var blueDeep: Color { palette.blueDeep }
    static var onAccent: Color { palette.onAccent }
    static var accentText: Color { palette.accentText }
    // Text on the hero gradient: white, over a gradient that is dark in every theme.
    static var onHero: Color { .white }
    static var heroFrom: Color { palette.heroFrom }
    static var heroTo: Color { palette.heroTo }
    static var blueSoft: Color { palette.blue.opacity(0.12) }
    static var red: Color { palette.red }
    static var green: Color { palette.green }
    static var field: Color { palette.field }
    static var pillBackground: Color { palette.pillBackground }
    static var pillWave: Color { palette.pillWave }

    // The face this theme asks for, or nil for the system one. Resolved against what is actually
    // installed: `Font.custom` falls back silently, so an uninstalled face would look like a theme
    // that forgot to change the font.
    static var fontName: String? {
        let wanted = palette.fontNames
        if let hit = resolvedFont, hit.wanted == wanted { return hit.name }
        let name = wanted.first { NSFont(name: $0, size: 12) != nil }
        resolvedFont = (wanted, name)
        return name
    }

    private nonisolated(unsafe) static var resolvedFont: (wanted: [String], name: String?)?

    // AppKit draws the switches, menus, scrollbars and traffic lights and takes no notice of
    // `Palette`. Called at launch and on every change; nil hands the decision back to macOS, which is
    // what System means.
    static func applyToNativeControls() {
        let appearance = AppSettings.shared.appearance
        NSApp?.appearance = appearance == .system
            ? nil
            : NSAppearance(named: appearance.isDark ? .darkAqua : .aqua)
    }

    // A copy of the cached logo: the menu bar sets `isTemplate` and `size` on the one it gets.
    static func logo(_ name: String) -> NSImage? {
        cached(name, extension: "svg")?.copy() as? NSImage
    }

    // A wallpaper photo on disk. Cached: these are photographs, and a SwiftUI body can run many
    // times a second. Keyed by path, and a replaced wallpaper gets a new file name, so nothing stale
    // is ever served.
    static func photo(at url: URL) -> NSImage? {
        let key = url.path
        if let hit = imageCache[key] { return hit }
        let loaded = NSImage(contentsOf: url)
        imageCache[key] = loaded
        return loaded
    }

    private static func cached(_ name: String, extension ext: String) -> NSImage? {
        let key = "\(name).\(ext)"
        if let hit = imageCache[key] { return hit }
        let loaded = asset(name, extension: ext)
        imageCache[key] = loaded
        return loaded
    }

    private nonisolated(unsafe) static var imageCache: [String: NSImage?] = [:]

    // Not `Bundle.module`: SwiftPM's accessor looks only beside the .app and at the absolute build
    // path, and traps when neither exists. build.sh puts the bundle in Contents/Resources.
    private static let resources: Bundle? = Bundle.main
        .url(forResource: "BisprBlow_BisprBlow", withExtension: "bundle")
        .flatMap(Bundle.init(url:))

    private static func asset(_ name: String, extension ext: String) -> NSImage? {
        guard let url = resources?.url(forResource: name, withExtension: ext, subdirectory: "Resources")
        else { return nil }
        return NSImage(contentsOf: url)
    }
}

// Spacing and shape shared by cards, rows and controls.
enum Metric {
    static let cardPad: CGFloat = 16
    static let rowPad: CGFloat = 12
    static let radius: CGFloat = 12
    static let radiusSmall: CGFloat = 8
    static let controlHeight: CGFloat = 34
}

// The type scale. Every `.bj` call takes one of these; no half points.
enum TypeSize {
    static let title: CGFloat = 28
    static let headline: CGFloat = 15
    static let body: CGFloat = 13
    static let caption: CGFloat = 12
    static let micro: CGFloat = 11
}

extension Font {
    // Every piece of type in the app goes through here instead of `.system(size:)`, so a theme can
    // own the face as well as the colours. It is the only place that knows a custom face has to carry
    // its weight separately.
    static func bj(_ size: CGFloat, weight: Font.Weight = .regular,
                   design: Font.Design = .default) -> Font {
        guard let name = Theme.fontName else {
            return .system(size: size, weight: weight, design: design)
        }
        return .custom(name, fixedSize: size).weight(weight)
    }
}

extension Appearance {
    // Store this in any view, modifier or button style that draws a palette colour:
    //
    //     var themeID = Appearance.current
    //
    // `Theme` is a table of statics, so such a view holds nothing that depends on the theme, and
    // SwiftUI skips redrawing a view whose stored properties compare equal — which left cream cards
    // carrying white text on a black page. A plain stored property and not `@ObservedObject`:
    // `ViewModifier` and `ButtonStyle` cannot observe anything.
    static var current: Appearance { AppSettings.shared.appearance }
}

// Section header, in sentence case.
struct SectionLabel: View {
    var themeID = Appearance.current
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.bj(TypeSize.caption, weight: .semibold))
            .foregroundStyle(Theme.inkTertiary)
    }
}

// Flat card: soft fill, no border.
struct Card: ViewModifier {
    var themeID = Appearance.current
    var padding: CGFloat = Metric.cardPad

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Metric.radius, style: .continuous).fill(Theme.tableHeader))
    }
}

extension View {
    func card(padding: CGFloat = Metric.cardPad) -> some View { modifier(Card(padding: padding)) }

    // Fade + rise on first appearance; `delay` staggers siblings.
    func appearIn(_ delay: Double = 0) -> some View { modifier(AppearIn(delay: delay)) }

    // Pointing-hand cursor over this view. Off for a disabled control.
    func handCursor(_ enabled: Bool = true) -> some View {
        overlay {
            if enabled { HandCursorRect().allowsHitTesting(false) }
        }
    }
}

// A cursor rect, not `NSCursor.set()` on hover: the window owns cursor updates, so setting
// the cursor directly flickers whenever a click causes a redraw. `pointerStyle` no-ops here.
private struct HandCursorRect: NSViewRepresentable {
    final class RectView: NSView {
        override func resetCursorRects() {
            addCursorRect(bounds, cursor: .pointingHand)
        }
    }

    func makeNSView(context: Context) -> RectView { RectView() }

    func updateNSView(_ view: RectView, context: Context) {
        view.window?.invalidateCursorRects(for: view)
    }
}

struct AppearIn: ViewModifier {
    let delay: Double
    @State private var shown = false

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown ? 0 : 9)
            .onAppear {
                withAnimation(.spring(response: 0.45, dampingFraction: 0.86).delay(delay)) { shown = true }
            }
    }
}

// Shared motion vocabulary so every surface eases the same way.
extension Animation {
    static let bjSnap = Animation.spring(response: 0.30, dampingFraction: 0.78)
    static let bjSoft = Animation.spring(response: 0.42, dampingFraction: 0.88)
    static let bjHover = Animation.easeOut(duration: 0.13)
}

// Standard pill button: full-capsule hit area + pressed feedback.
struct CapsuleButtonStyle: ButtonStyle {
    var themeID = Appearance.current
    var filled = true
    // Ink for a page's primary verb, blue for accents inside content. Blue is an accent, not a
    // surface (CLAUDE.md), and a page full of blue capsules leaves nothing for the accent to mean.
    var tint: Color = Theme.blue

    func makeBody(configuration: Configuration) -> some View {
        Styled(configuration: configuration, filled: filled, tint: tint)
    }

    // A View reads `isEnabled` reliably; a ButtonStyle property does not.
    private struct Styled: View {
        var themeID = Appearance.current
        let configuration: ButtonStyleConfiguration
        let filled: Bool
        let tint: Color
        @Environment(\.isEnabled) private var isEnabled

        // `onAccent` is measured against blue only. Dune's red is dark enough that the same ink
        // reads 2.7:1 on Clear, so a fill that is not blue takes whichever ink holds better.
        private var label: Color {
            Theme.onAccent.contrast(with: tint) >= Theme.cream.contrast(with: tint)
                ? Theme.onAccent : Theme.cream
        }

        var body: some View {
            configuration.label
                .font(.bj(TypeSize.body, weight: .medium))
                .foregroundStyle(filled ? label : Theme.ink)
                .padding(.horizontal, 16)
                .frame(minHeight: Metric.controlHeight)
                .background(Capsule().fill(filled ? tint : Theme.surfaceActive))
                .contentShape(Capsule())
                .handCursor(isEnabled)
                .opacity(isEnabled ? (configuration.isPressed ? 0.8 : 1) : 0.4)
                .scaleEffect(configuration.isPressed ? 0.95 : 1)
                .animation(.bjSnap, value: configuration.isPressed)
                .animation(.bjHover, value: isEnabled)
        }
    }
}

// Quiet text button with a real hit area (small actions like "Clear all").
struct QuietButtonStyle: ButtonStyle {
    var themeID = Appearance.current
    func makeBody(configuration: Configuration) -> some View {
        Styled(configuration: configuration)
    }

    private struct Styled: View {
        var themeID = Appearance.current
        let configuration: ButtonStyleConfiguration
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .font(.bj(TypeSize.caption))
                .foregroundStyle(Theme.inkSubtle)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: Metric.radiusSmall, style: .continuous)
                        .fill(configuration.isPressed ? Theme.surfaceActive : .clear)
                )
                .contentShape(RoundedRectangle(cornerRadius: Metric.radiusSmall, style: .continuous))
                .handCursor(isEnabled)
                .opacity(isEnabled ? 1 : 0.4)
                .scaleEffect(configuration.isPressed ? 0.94 : 1)
                .animation(.bjSnap, value: configuration.isPressed)
        }
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }
}
