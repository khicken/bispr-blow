import AppKit
import Combine
import SwiftUI

// A theme the user made: a base (which decides every ink and surface token), three colours and an
// optional photo. Everything else in its `Palette` is derived, so nothing the user picks can make
// text unreadable.
struct CustomTheme: Codable, Hashable, Identifiable {
    var id = UUID()
    var name: String
    var dark: Bool
    var accent: UInt32
    var pillBackground: UInt32
    var pillWave: UInt32
    // File name inside the themes folder, not a path: the folder can move with the user's home.
    var wallpaper: String?

    static let rawPrefix = "custom:"

    static let starter = CustomTheme(name: "", dark: false, accent: 0x1FA2FF,
                                     pillBackground: 0x1C1D1F, pillWave: 0xFFFFFF)

    var wallpaperURL: URL? { wallpaper.map { CustomThemeStore.folder.appendingPathComponent($0) } }

    var palette: Palette { palette(wallpaper: wallpaperURL) }

    // Cached per value: `Theme.palette` is read for every colour of every view on every redraw, and
    // deriving one resolves a dozen colours.
    private nonisolated(unsafe) static var cache: [CustomTheme: Palette] = [:]

    // `wallpaper` is separate so the editor can preview a photo it has not copied in yet.
    func palette(wallpaper url: URL?) -> Palette {
        if url == wallpaperURL, let hit = Self.cache[self] { return hit }
        let base = dark ? Appearance.dark.palette : Appearance.light.palette
        let accent = Color(hex: accent)
        let toward: Color = dark ? .white : .black
        // A touch of the accent in every surface, so the theme reads as one colour rather than
        // Light with a blue swapped out. Small enough that ink contrast does not move.
        func tint(_ c: Color) -> Color { c.mix(with: accent, by: dark ? 0.06 : 0.035) }
        let cream = tint(base.cream), active = tint(base.surfaceActive)
        // Pushed toward the ink until it holds against the surfaces it sits on: 3:1 as a fill or a
        // glyph, 4.5:1 as text.
        func holding(_ ratio: Double) -> Color {
            var t = 0.0
            while t < 0.95 {
                let c = accent.mix(with: toward, by: t)
                if c.contrast(with: cream) >= ratio && c.contrast(with: active) >= ratio { return c }
                t += 0.05
            }
            return toward
        }
        let blue = holding(3)
        let darkInk = Color(hex: 0x10131A)
        let palette = Palette(
            cream: cream,
            surface: tint(base.surface),
            surfaceActive: active,
            tableHeader: tint(base.tableHeader),
            border: tint(base.border),
            ink: base.ink,
            inkSecondary: base.inkSecondary,
            inkTertiary: base.inkTertiary,
            inkSubtle: base.inkSubtle,
            blue: blue,
            blueDeep: accent.mix(with: .black, by: 0.72),
            red: base.red,
            green: base.green,
            field: base.field,
            pillBackground: Color(hex: pillBackground).opacity(0.74),
            pillWave: Color(hex: pillWave),
            onAccent: blue.contrast(with: darkInk) >= blue.contrast(with: .white) ? darkInk : .white,
            accentText: holding(4.6),
            heroFrom: accent.mix(with: .black, by: 0.80),
            heroTo: accent.mix(with: .black, by: 0.62),
            wallpaper: url.map(Wallpaper.photo)
        )
        if url == wallpaperURL { Self.cache[self] = palette }
        return palette
    }
}

// The user's themes, as JSON beside their wallpapers in Application Support/BisprBlow/themes. Read
// synchronously on first use, because `Appearance(rawValue:)` needs it while settings load.
final class CustomThemeStore: ObservableObject {
    static let shared = CustomThemeStore()

    static let folder = Snapshot.active ? Snapshot.state.appendingPathComponent("themes", isDirectory: true)
        : FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("BisprBlow/themes", isDirectory: true)
    private static let file = folder.appendingPathComponent("themes.json")

    @Published private(set) var themes: [CustomTheme]

    private init() {
        themes = (try? Data(contentsOf: Self.file))
            .flatMap { try? JSONDecoder().decode([CustomTheme].self, from: $0) } ?? []
    }

    // Adds or replaces by id. `photo` is a picked file to copy in; the copy gets a fresh name each
    // time so a cached image of the old one is never served. Returns the theme as stored.
    @discardableResult
    func save(_ theme: CustomTheme, photo: URL?) -> CustomTheme {
        var theme = theme
        let old = themes.first { $0.id == theme.id }
        if let photo, photo.deletingLastPathComponent().standardizedFileURL != Self.folder.standardizedFileURL {
            try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
            let ext = photo.pathExtension.isEmpty ? "jpg" : photo.pathExtension.lowercased()
            let name = "\(theme.id.uuidString)-\(UUID().uuidString.prefix(8)).\(ext)"
            do {
                try FileManager.default.copyItem(at: photo, to: Self.folder.appendingPathComponent(name))
                theme.wallpaper = name
            } catch {
                theme.wallpaper = old?.wallpaper
            }
        }
        if let stale = old?.wallpaper, stale != theme.wallpaper { removeFile(stale) }
        if let index = themes.firstIndex(where: { $0.id == theme.id }) {
            themes[index] = theme
        } else {
            themes.append(theme)
        }
        write()
        return theme
    }

    func delete(_ theme: CustomTheme) {
        if let name = theme.wallpaper { removeFile(name) }
        themes.removeAll { $0.id == theme.id }
        write()
    }

    private func removeFile(_ name: String) {
        try? FileManager.default.removeItem(at: Self.folder.appendingPathComponent(name))
    }

    private func write() {
        try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(themes) else { return }
        try? data.write(to: Self.file, options: .atomic)
    }
}

extension Color {
    // WCAG contrast ratio. `resolve` hands back linear components, which is what luminance wants.
    func contrast(with other: Color) -> Double {
        func luminance(_ c: Color) -> Double {
            let r = c.resolve(in: EnvironmentValues())
            return 0.2126 * Double(r.linearRed) + 0.7152 * Double(r.linearGreen) + 0.0722 * Double(r.linearBlue)
        }
        let a = luminance(self), b = luminance(other)
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    // Back to 0xRRGGBB for storage, from whatever space the colour well handed over.
    var hex: UInt32 {
        let c = NSColor(self).usingColorSpace(.sRGB) ?? .black
        func byte(_ v: CGFloat) -> UInt32 { UInt32((min(max(v, 0), 1) * 255).rounded()) }
        return byte(c.redComponent) << 16 | byte(c.greenComponent) << 8 | byte(c.blueComponent)
    }
}
