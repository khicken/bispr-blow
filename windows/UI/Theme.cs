using System.Globalization;
using System.IO;
using System.Windows;
using System.Windows.Media;
using System.Windows.Media.Imaging;

namespace BisprBlow;

// Which look is in use. Add a case, add a palette, and it appears in Settings. Custom is the user's own
// theme: which one is AppSettings.CustomThemeId.
public enum Appearance { System, Light, Dark, Aurora, Tide, Dune, Unhinged, Custom }

// A soft glow inside a wash, in 0..1 of the area it paints. Colour carries its own alpha.
public sealed record Glow(Color Color, double X, double Y, double Radius);

// A backdrop drawn from gradients alone (or a wallpaper under a scrim): the sidebar's and the page's
// background on themes that have one. It stretches to whatever it is painted on.
public sealed record Wash(Color From, Color To, double Angle = 90, Glow[]? Glows = null, string? Image = null, Color? Scrim = null,
    Motif Art = Motif.None, double Aspect = 1)
{
    const double Size = 100;

    public Brush Build()
    {
        var group = new DrawingGroup();
        // Aspect is width over height of what the wash will paint, so a circle drawn here stays round there.
        var frame = new Rect(0, 0, Size * Aspect, Size);
        if (Image is { } path && Wallpaper.Load(path) is { } bitmap)
        {
            // Cover the frame the way UniformToFill would, then lay the scrim over it so text stays readable.
            var scale = Math.Max(frame.Width / bitmap.PixelWidth, frame.Height / bitmap.PixelHeight);
            var (w, h) = (bitmap.PixelWidth * scale, bitmap.PixelHeight * scale);
            group.Children.Add(new ImageDrawing(bitmap, new Rect((frame.Width - w) / 2, (Size - h) / 2, w, h)));
            group.ClipGeometry = new RectangleGeometry(frame);
            if (Scrim is { } scrim) group.Children.Add(new GeometryDrawing(new SolidColorBrush(scrim), null, new RectangleGeometry(frame)));
        }
        else
        {
            var rad = Angle * Math.PI / 180;
            var (dx, dy) = (Math.Cos(rad) / 2, Math.Sin(rad) / 2);
            var linear = new LinearGradientBrush(From, To, new Point(0.5 - dx, 0.5 - dy), new Point(0.5 + dx, 0.5 + dy));
            group.Children.Add(new GeometryDrawing(linear, null, new RectangleGeometry(frame)));
            foreach (var glow in Glows ?? [])
            {
                var clear = Color.FromArgb(0, glow.Color.R, glow.Color.G, glow.Color.B);
                var radial = new RadialGradientBrush(glow.Color, clear)
                {
                    Center = new Point(glow.X, glow.Y), GradientOrigin = new Point(glow.X, glow.Y),
                    RadiusX = glow.Radius, RadiusY = glow.Radius,
                };
                group.Children.Add(new GeometryDrawing(radial, null, new RectangleGeometry(frame)));
            }
            Motifs.Draw(group, Art, frame);
        }
        var brush = new DrawingBrush(group) { Stretch = Stretch.Fill, Viewbox = frame, ViewboxUnits = BrushMappingMode.Absolute };
        brush.Freeze();
        return brush;
    }
}

// Wallpapers for custom themes, decoded small: a backdrop never needs more than a screen of pixels.
public static class Wallpaper
{
    public static readonly string Folder = Path.Combine(AppPaths.Support, "themes");

    // Swatches and the live theme ask for the same picture over and over; it is decoded once per file version.
    static readonly Dictionary<(string Path, DateTime Stamp), BitmapSource> Cache = [];

    public static BitmapSource? Load(string path)
    {
        try
        {
            var full = Path.IsPathRooted(path) ? path : Path.Combine(Folder, path);
            if (!File.Exists(full)) return null;
            var key = (full, File.GetLastWriteTimeUtc(full));
            lock (Cache) if (Cache.TryGetValue(key, out var cached)) return cached;
            var bitmap = new BitmapImage();
            bitmap.BeginInit();
            bitmap.CacheOption = BitmapCacheOption.OnLoad;
            bitmap.DecodePixelWidth = 1600;
            bitmap.UriSource = new Uri(full);
            bitmap.EndInit();
            bitmap.Freeze();
            lock (Cache) Cache[key] = bitmap;
            return bitmap;
        }
        catch (Exception e) when (e is IOException or NotSupportedException or InvalidOperationException or UnauthorizedAccessException)
        {
            Log.Line($"wallpaper load failed: {e.Message}");
            return null;
        }
    }
}

// A theme the user made: name, whether it sits on a light or dark base, three colours, and an optional
// wallpaper (a file name inside Wallpaper.Folder). Colours are "#RRGGBB".
public sealed record CustomTheme(Guid Id, string Name, bool Dark, string Accent, string Pill, string Wave, string? Wallpaper = null)
{
    public Palette ToPalette()
    {
        var baseline = Dark ? Theme.Dusk : Theme.Paper;
        var accent = Theme.Parse(Accent, baseline.Blue);
        var pill = Theme.Parse(Pill, Color.FromRgb(0x1C, 0x1D, 0x1F));
        var wave = Theme.Parse(Wave, Colors.White);
        var palette = baseline with
        {
            Blue = accent,
            OnAccent = Theme.Contrast(accent, Color.FromRgb(0x10, 0x13, 0x1A)) >= 4.5 ? Color.FromRgb(0x10, 0x13, 0x1A) : Colors.White,
            AccentText = Theme.Readable(accent, baseline.TableHeader),
            HeroFrom = Theme.Mix(accent, Colors.Black, 0.78),
            HeroTo = Theme.Mix(accent, Colors.Black, 0.55),
            PillBackground = Color.FromArgb(184, pill.R, pill.G, pill.B),
            PillWave = wave,
        };
        if (string.IsNullOrEmpty(Wallpaper)) return palette;
        var scrim = Color.FromArgb(Dark ? (byte)214 : (byte)222, baseline.Cream.R, baseline.Cream.G, baseline.Cream.B);
        var rail = Color.FromArgb(235, baseline.Surface.R, baseline.Surface.G, baseline.Surface.B);
        return palette with
        {
            Panel = new Wash(baseline.Cream, baseline.Cream, Image: Wallpaper, Scrim: scrim),
            Sidebar = new Wash(baseline.Surface, baseline.Surface, Image: Wallpaper, Scrim: rail),
        };
    }
}

// A whole look, in one value. Every colour, image and type face the app draws comes from here.
public sealed record Palette(
    Color Cream, Color Surface, Color SurfaceActive, Color TableHeader, Color Border,
    Color Ink, Color InkSecondary, Color InkTertiary, Color InkSubtle,
    Color Blue, Color Red, Color Green,
    Color Field, Color PillBackground, Color PillWave,
    Color OnAccent, Color AccentText, Color HeroFrom, Color HeroTo,
    Wash? Sidebar = null, Wash? Panel = null, string[]? FontNames = null, bool Dark = false);

// The colours in play right now, published as `Bj.*` resources on the Application. Views read them with
// {DynamicResource Bj.Ink}, so switching appearance repaints everything with no per-view bookkeeping —
// the job `themeID` does on the Mac. Keys are `Bj.` plus the palette field name, plus `Bj.BlueSoft`,
// `Bj.OnHero`, `Bj.HeroGradient`, `Bj.SidebarWash`, `Bj.PanelWash`, and `Bj.Font` (a FontFamily). Nothing draws a literal colour or font.
public static class Theme
{
    static Color Hex(uint rgb, double alpha = 1) =>
        Color.FromArgb((byte)Math.Round(alpha * 255), (byte)(rgb >> 16), (byte)(rgb >> 8), (byte)rgb);

    public static bool IsDark(this Appearance a) => a.PaletteFor().Dark;

    public static Palette PaletteFor(this Appearance a) => a switch
    {
        Appearance.System => AppSettings.Shared.SystemIsDark ? Dusk : Paper,
        Appearance.Light => Paper,
        Appearance.Dark => Dusk,
        Appearance.Aurora => AuroraPalette,
        Appearance.Tide => TidePalette,
        Appearance.Dune => DunePalette,
        Appearance.Custom => AppSettings.Shared.ActiveCustom?.ToPalette() ?? Paper,
        _ => Carnival,
    };

    public static Palette Current => AppSettings.Shared.Appearance.PaletteFor();

    // The pill is dark glass over any wallpaper, and 0.70 is the floor where its white bars stop
    // disappearing into a bright desktop.
    internal static readonly Palette Paper = new(
        Hex(0xFDFDFB), Hex(0xF9FAF8), Hex(0xECEEE9), Hex(0xF4F5F1), Hex(0xD7DCDA),
        Hex(0x2D2D2D), Hex(0x404040), Hex(0x5C5C5C), Hex(0x8C8C8C),
        Hex(0x1FA2FF), Hex(0xEF4444), Hex(0x15803D),
        Colors.White, Hex(0x1C1D1F, 0.70), Colors.White,
        Hex(0x10131A), Hex(0x0A6CB0), Hex(0x0B2A45), Hex(0x123A5C));

    // The light palette turned over, charcoal rather than black so every surface gets a visible step.
    internal static readonly Palette Dusk = new(
        Hex(0x1D1F22), Hex(0x24272B), Hex(0x353A40), Hex(0x282C30), Hex(0x3D4249),
        Hex(0xECEEF1), Hex(0xCED2D7), Hex(0x9CA3AB), Hex(0x7A818A),
        Hex(0x3DB2FF), Hex(0xF87171), Hex(0x4ADE80),
        Hex(0x2E3238), Hex(0x1C1D1F, 0.70), Colors.White,
        Hex(0x10131A), Hex(0x5CBEFF), Hex(0x0F3350), Hex(0x1B4E7A),
        Dark: true);

    // The window's sidebar and page are about 250x640 and 670x640: the shapes are drawn to those proportions.
    const double SidebarAspect = 0.4, PanelAspect = 1.05;

    // The three gradient themes draw their whole backdrop from gradients: no image files. The solid
    // colours are the floor under each wash, so text contrast is judged against them; the glows only
    // add light, they never get lighter than the ink can handle.

    // Dusk violet into deep teal, with a teal glow rising at the foot of the rail.
    static readonly Palette AuroraPalette = new(
        Hex(0x15122B), Hex(0x1B1736), Hex(0x2E2858), Hex(0x221D45), Hex(0x3B3470),
        Hex(0xF1EEFF), Hex(0xD3CDF0), Hex(0xA8A0D0), Hex(0x8E86B8),
        Hex(0x2DD4BF), Hex(0xFB7185), Hex(0x4ADE80),
        Hex(0x2A2452), Hex(0x120F26, 0.72), Hex(0x7DF9E6),
        Hex(0x08201C), Hex(0x5EEAD4), Hex(0x3B1D7A), Hex(0x0F766E),
        Sidebar: new Wash(Hex(0x2A1B5E), Hex(0x0E3A44), 90,
            [new Glow(Hex(0x2DD4BF, 0.38), 0.15, 1.0, 0.95), new Glow(Hex(0x8B5CF6, 0.34), 0.95, 0.0, 0.8)], Art: Motif.Aurora, Aspect: SidebarAspect),
        Panel: new Wash(Hex(0x17122F), Hex(0x112437), 35,
            [new Glow(Hex(0x8B5CF6, 0.26), 1.0, 0.0, 0.75), new Glow(Hex(0x2DD4BF, 0.16), 0.0, 1.0, 0.85)], Art: Motif.Aurora, Aspect: PanelAspect),
        Dark: true);

    // Deep sea: navy shading to cyan light near the surface.
    static readonly Palette TidePalette = new(
        Hex(0x07182B), Hex(0x0B2238), Hex(0x153A57), Hex(0x0E2A44), Hex(0x1E4A6B),
        Hex(0xEAF6FF), Hex(0xC5E2F5), Hex(0x93BCD6), Hex(0x7BA6C2),
        Hex(0x22D3EE), Hex(0xF87171), Hex(0x34D399),
        Hex(0x123350), Hex(0x061523, 0.72), Hex(0x7DE8FA),
        Hex(0x04222B), Hex(0x67E8F9), Hex(0x0B4A6F), Hex(0x0E7490),
        Sidebar: new Wash(Hex(0x0B2D4A), Hex(0x06182B), 90,
            [new Glow(Hex(0x22D3EE, 0.30), 0.8, 0.0, 0.9), new Glow(Hex(0x1D4ED8, 0.30), 0.0, 1.0, 0.9)], Art: Motif.Tide, Aspect: SidebarAspect),
        Panel: new Wash(Hex(0x08192D), Hex(0x0A2A42), 60,
            [new Glow(Hex(0x22D3EE, 0.20), 1.0, 0.0, 0.8), new Glow(Hex(0x1D4ED8, 0.18), 0.1, 1.0, 0.8)], Art: Motif.Tide, Aspect: PanelAspect),
        Dark: true);

    // Warm sand and terracotta on a light base.
    static readonly Palette DunePalette = new(
        Hex(0xFBF4EA), Hex(0xF6EBDC), Hex(0xEBD9C2), Hex(0xF3E6D3), Hex(0xDCC7AA),
        Hex(0x3A2418), Hex(0x54372A), Hex(0x76594A), Hex(0x866B5C),
        Hex(0xC2562B), Hex(0xDC2626), Hex(0x4D7C0F),
        Hex(0xFFFAF2), Hex(0x2B1A12, 0.74), Hex(0xFFD9A8),
        Hex(0xFFF8F0), Hex(0xA8441F), Hex(0x7A2E12), Hex(0xC2562B),
        Sidebar: new Wash(Hex(0xF8EAD2), Hex(0xEFC9A0), 90,
            [new Glow(Hex(0xC2562B, 0.30), 0.1, 1.0, 0.9), new Glow(Hex(0xF5B971, 0.45), 1.0, 0.0, 0.8)], Art: Motif.Dune, Aspect: SidebarAspect),
        Panel: new Wash(Hex(0xFBF4EA), Hex(0xF7E6CE), 60,
            [new Glow(Hex(0xF2B880, 0.38), 1.0, 0.0, 0.75), new Glow(Hex(0xC2562B, 0.10), 0.0, 1.0, 0.8)], Art: Motif.Dune, Aspect: PanelAspect));

    // The joke. Contrast is the one thing it does not joke about: near-black violet ink on every
    // surface, so it stays as readable as Light. Someone will leave this on.
    static readonly Palette Carnival = new(
        Hex(0xFFF0FA), Hex(0xDDFB9E), Hex(0xFDE047), Hex(0xCBF7FF), Hex(0x8B27C9),
        Hex(0x1B0033), Hex(0x4A0D7A), Hex(0x7C1FBF), Hex(0x9B2FA8),
        Hex(0xFF00A8), Hex(0xFF0054), Hex(0x2FBF14),
        Hex(0xFFFBD6), Hex(0x7C1FBF, 0.74), Hex(0xC6FF3D),
        Hex(0x1B0033), Hex(0xB80078), Hex(0x3D0066), Hex(0x7C1FBF),
        FontNames: ["Comic Sans MS", "Segoe Print"],
        // The macOS mesh as WPF can draw it: chartreuse into lavender, with flesh-pink and acid glows.
        Sidebar: new Wash(Hex(0xE9FF5C), Hex(0xD8C9FF), 110,
            [new Glow(Hex(0xF2B5C9, 0.70), 0.2, 0.45, 0.6), new Glow(Hex(0xC8F07A, 0.60), 0.0, 0.9, 0.7)], Art: Motif.Unhinged, Aspect: SidebarAspect),
        Panel: new Wash(Hex(0xF4FFD0), Hex(0xEFE3F2), 35,
            [new Glow(Hex(0xF2B5C9, 0.45), 0.2, 0.4, 0.7), new Glow(Hex(0xCDB8FF, 0.40), 0.9, 0.9, 0.7)],
            Art: Motif.Unhinged, Aspect: PanelAspect));

    // ---- Colour helpers for custom themes

    public static Color Parse(string? text, Color fallback)
    {
        var hex = text?.Trim().TrimStart('#') ?? "";
        if (hex.Length == 3) hex = string.Concat(hex.Select(c => $"{c}{c}"));
        return hex.Length == 6 && uint.TryParse(hex, NumberStyles.HexNumber, CultureInfo.InvariantCulture, out var rgb)
            ? Hex(rgb) : fallback;
    }

    public static string ToHex(Color c) => $"#{c.R:X2}{c.G:X2}{c.B:X2}";

    public static Color Mix(Color a, Color b, double t) => Color.FromRgb(
        (byte)Math.Round(a.R + (b.R - a.R) * t), (byte)Math.Round(a.G + (b.G - a.G) * t), (byte)Math.Round(a.B + (b.B - a.B) * t));

    static double Luminance(Color c)
    {
        static double Lin(byte v) { var s = v / 255.0; return s <= 0.03928 ? s / 12.92 : Math.Pow((s + 0.055) / 1.055, 2.4); }
        return 0.2126 * Lin(c.R) + 0.7152 * Lin(c.G) + 0.0722 * Lin(c.B);
    }

    // WCAG contrast ratio, 1 to 21.
    public static double Contrast(Color a, Color b)
    {
        var (x, y) = (Luminance(a), Luminance(b));
        return (Math.Max(x, y) + 0.05) / (Math.Min(x, y) + 0.05);
    }

    // The colour nudged away from the background until text in it reads (4.5:1), for accent-coloured
    // words on a card.
    public static Color Readable(Color c, Color background)
    {
        var toward = Luminance(background) > 0.4 ? Colors.Black : Colors.White;
        for (var step = 0; step <= 10 && Contrast(c, background) < 4.5; step++) c = Mix(c, toward, 0.1);
        return c;
    }

    // Writes the current palette into Application resources. Safe to call before the App exists
    // (the CLI paths), where it does nothing.
    public static void Apply()
    {
        if (Application.Current?.Resources is not { } res) return;
        var p = Current;
        foreach (var prop in typeof(Palette).GetProperties().Where(x => x.PropertyType == typeof(Color)))
            res["Bj." + prop.Name] = Frozen(new SolidColorBrush((Color)prop.GetValue(p)!));
        res["Bj.BlueSoft"] = Frozen(new SolidColorBrush(Color.FromArgb(31, p.Blue.R, p.Blue.G, p.Blue.B)));
        res["Bj.OnHero"] = Brushes.White;
        res["Bj.HeroGradient"] = Frozen(new LinearGradientBrush(p.HeroFrom, p.HeroTo, 45));
        res["Bj.Font"] = Font(p);
        // Always present, so a DynamicResource never has to guess: no wash is a clear brush.
        res["Bj.SidebarWash"] = p.Sidebar?.Build() ?? Brushes.Transparent;
        res["Bj.PanelWash"] = p.Panel?.Build() ?? Brushes.Transparent;
        ThemeChanged?.Invoke();
    }

    // For the few things that cannot take a resource (window chrome, the tray menu).
    public static event Action? ThemeChanged;

    // First installed face wins; none means Segoe UI, the system face.
    static FontFamily Font(Palette p)
    {
        var installed = Fonts.SystemFontFamilies.Select(f => f.Source).ToHashSet(StringComparer.OrdinalIgnoreCase);
        var name = p.FontNames?.FirstOrDefault(installed.Contains);
        return new FontFamily(name ?? "Segoe UI Variable Text, Segoe UI");
    }

    static T Frozen<T>(T f) where T : Freezable
    {
        f.Freeze();
        return f;
    }
}
