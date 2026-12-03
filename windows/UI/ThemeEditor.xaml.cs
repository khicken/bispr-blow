using System.IO;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using Microsoft.Win32;

namespace BisprBlow;

// Makes or edits a custom theme: a name, a light or dark base, an accent, the pill's colours and an
// optional wallpaper, with the theme drawn live above the fields. Saving stores it; a new theme is
// also switched to, an edited one keeps whatever was selected.
public partial class ThemeEditor : UserControl
{
    static readonly string[] AccentPresets = ["#1FA2FF", "#2DD4BF", "#22C55E", "#F59E0B", "#F97316", "#EF4444", "#EC4899", "#8B5CF6"];
    static readonly string[] PillPresets = ["#1C1D1F", "#0F172A", "#1E1B4B", "#14312B", "#3B1A12", "#2B1E3F"];
    static readonly string[] WavePresets = ["#FFFFFF", "#7DF9E6", "#7DE8FA", "#FFD9A8", "#F9A8D4", "#C6FF3D"];

    readonly CustomTheme? existing;
    readonly ModalWindow window;
    readonly List<Action> refreshers = [];
    readonly List<string> copied = [];
    string accent, pill, wave;
    string? wallpaper;
    bool building = true, saved;

    ThemeEditor(Window? owner, CustomTheme? existing)
    {
        InitializeComponent();
        this.existing = existing;
        accent = existing?.Accent ?? "#2DD4BF";
        pill = existing?.Pill ?? "#1C1D1F";
        wave = existing?.Wave ?? "#FFFFFF";
        wallpaper = existing?.Wallpaper;
        Heading.Text = existing is null ? "New theme" : "Edit theme";
        NameField.Text = existing?.Name ?? "";
        Base.Items = new[] { "Light", "Dark" };
        Base.SelectedIndex = existing?.Dark == true ? 1 : 0;
        ColorRows.Children.Add(ColorRow("Accent", AccentPresets, () => accent, v => accent = v));
        ColorRows.Children.Add(ColorRow("Pill background", PillPresets, () => pill, v => pill = v));
        ColorRows.Children.Add(ColorRow("Pill wave", WavePresets, () => wave, v => wave = v));
        window = new ModalWindow(owner, this, 440);
        // Cancel, Esc, or anything else that closes it unsaved: the pictures copied in for it go too.
        window.Closed += (_, _) => { if (!saved) Discard(keep: existing?.Wallpaper); };
        building = false;
        Render();
    }

    // Opens the editor over `owner`. A null `existing` makes a new theme.
    public static void Open(Window? owner, CustomTheme? existing = null)
    {
        var editor = new ThemeEditor(owner, existing);
        editor.window.ShowDialog();
    }

    CustomTheme Current => new(existing?.Id ?? Guid.NewGuid(), NameField.Text.Trim(), Base.SelectedIndex == 1, accent, pill, wave, wallpaper);

    // A row of preset dots and a hex field, both writing the same value.
    UIElement ColorRow(string label, string[] presets, Func<string> get, Action<string> set)
    {
        var row = new Grid { Margin = new Thickness(0, 0, 0, 6) };
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(132) });
        row.ColumnDefinitions.Add(new ColumnDefinition());
        var name = new TextBlock { Text = label, VerticalAlignment = VerticalAlignment.Center };
        name.SetResourceReference(StyleProperty, "Bj.Body");
        row.Children.Add(name);

        var right = new DockPanel();
        Grid.SetColumn(right, 1);
        var hex = new TextBox { Width = 82, Margin = new Thickness(8, 0, 0, 0), MaxLength = 7, Text = get() };
        hex.SetResourceReference(StyleProperty, "Bj.TextField");
        DockPanel.SetDock(hex, Dock.Right);
        right.Children.Add(hex);
        var dots = new WrapPanel { VerticalAlignment = VerticalAlignment.Center };
        var buttons = new List<(Button Dot, string Value)>();
        foreach (var value in presets)
        {
            var dot = new Button { Background = new SolidColorBrush(Theme.Parse(value, Colors.Gray)), ToolTip = value };
            dot.SetResourceReference(StyleProperty, "Bj.ColorDot");
            dot.Click += (_, _) => { set(value); hex.Text = value; Update(); Render(); };
            buttons.Add((dot, value));
            dots.Children.Add(dot);
        }
        right.Children.Add(dots);
        row.Children.Add(right);

        void Update()
        {
            foreach (var (dot, value) in buttons) dot.Tag = string.Equals(value, get(), StringComparison.OrdinalIgnoreCase) ? "True" : "False";
        }
        hex.TextChanged += (_, _) =>
        {
            var text = hex.Text.Trim();
            if (!text.StartsWith('#')) text = "#" + text;
            if (text.Length != 7 || Theme.Parse(text, Colors.Transparent) is { A: 0 }) return;
            set(Theme.ToHex(Theme.Parse(text, Colors.Black)));
            Update();
            Render();
        };
        refreshers.Add(Update);
        Update();
        return row;
    }

    void Render()
    {
        if (building) return;
        foreach (var refresh in refreshers) refresh();
        Preview.Children.Clear();
        Preview.Children.Add(ThemeSwatch.MiniWindow(Current.ToPalette()));
        WallpaperName.Text = wallpaper is null ? "None" : "Chosen";
        RemoveWallpaper.Visibility = wallpaper is null ? Visibility.Collapsed : Visibility.Visible;
        Pick.Content = wallpaper is null ? "Choose image…" : "Change…";
        Save.IsEnabled = NameField.Text.Trim().Length > 0;
    }

    void OnNameChanged(object sender, TextChangedEventArgs e) => Render();
    void OnChanged(object? sender, EventArgs e) => Render();

    void OnPick(object sender, RoutedEventArgs e)
    {
        var dialog = new OpenFileDialog { Title = "Choose a wallpaper", Filter = "Images (*.jpg;*.jpeg;*.png)|*.jpg;*.jpeg;*.png" };
        if (dialog.ShowDialog(window) != true) return;
        try
        {
            Directory.CreateDirectory(Wallpaper.Folder);
            var file = $"{Guid.NewGuid():N}{Path.GetExtension(dialog.FileName).ToLowerInvariant()}";
            File.Copy(dialog.FileName, Path.Combine(Wallpaper.Folder, file));
            copied.Add(file);
            wallpaper = file;
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        {
            Log.Line($"wallpaper copy failed: {ex.Message}");
            WallpaperName.Text = "Couldn't read that file";
            return;
        }
        Render();
    }

    void OnRemoveWallpaper(object sender, RoutedEventArgs e)
    {
        wallpaper = null;
        Render();
    }

    void OnCancel(object sender, RoutedEventArgs e) => window.DialogResult = false;

    void OnSave(object sender, RoutedEventArgs e)
    {
        var theme = Current;
        saved = true;
        Discard(keep: theme.Wallpaper);
        var settings = AppSettings.Shared;
        settings.SaveCustomTheme(theme);
        if (existing is null) settings.SelectCustom(theme);
        window.DialogResult = true;
    }

    // Images copied in while editing that the theme does not end up using.
    void Discard(string? keep)
    {
        foreach (var file in copied.Where(f => f != keep))
        {
            try { File.Delete(Path.Combine(Wallpaper.Folder, file)); }
            catch (Exception ex) when (ex is IOException or UnauthorizedAccessException) { }
        }
    }
}
