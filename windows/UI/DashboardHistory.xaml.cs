using System.Collections.Specialized;
using System.Globalization;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Threading;

namespace BisprBlow;

// The last row of the history list: how many more a click shows.
public sealed record ShowMoreItem(int Next)
{
    public string Label => $"Show {Next} more";
}

public partial class HistoryView : UserControl
{
    // A hundred rows at a time: enough to scan, few enough that the page opens at once. The list
    // virtualizes on top of this, so only the rows in view are ever built.
    const int PageSize = 100;

    readonly HistoryStore history = HistoryStore.Shared;
    int shown = PageSize;

    public HistoryView()
    {
        InitializeComponent();
        Loaded += (_, _) => { history.Entries.CollectionChanged += OnHistory; Reload(); };
        Unloaded += (_, _) => history.Entries.CollectionChanged -= OnHistory;
        Reload();
    }

    ScrollViewer? Scroller => List.Template?.FindName("Scroller", List) as ScrollViewer;

    void Reload()
    {
        var n = history.Entries.Count;
        Empty.Visibility = n == 0 ? Visibility.Visible : Visibility.Collapsed;
        Header.Visibility = n == 0 ? Visibility.Collapsed : Visibility.Visible;
        Empty.Content = $"No dictations yet. {AppSettings.Shared.HoldHint}.";
        Count.Text = n == 1 ? "1 dictation" : $"{n:N0} dictations";

        var items = new List<object>(history.Entries.Take(shown));
        if (n > shown) items.Add(new ShowMoreItem(Math.Min(PageSize, n - shown)));
        // A new dictation lands while the page is open; the list keeps its place rather than jumping to the top.
        var offset = Scroller?.VerticalOffset ?? 0;
        List.ItemsSource = items;
        if (offset > 0) Dispatcher.BeginInvoke(() => Scroller?.ScrollToVerticalOffset(offset), DispatcherPriority.Loaded);
    }

    void OnHistory(object? s, NotifyCollectionChangedEventArgs e) => Dispatcher.BeginInvoke(Reload);

    void OnShowMore(object sender, RoutedEventArgs e)
    {
        shown += PageSize;
        Reload();
    }

    void OnClear(object sender, RoutedEventArgs e)
    {
        if (!ClearHistoryDialog.Ask(Window.GetWindow(this))) return;
        shown = PageSize;
        Reload();
    }
}

// One dictation as a card; the whole card copies on click. Fed by its DataContext (a DictationEntry).
// The template is in Styles.xaml.
public class HistoryRow : Control
{
    public static readonly DependencyProperty AppLabelProperty = Prop<string>(nameof(AppLabel), "");
    public static readonly DependencyProperty StampProperty = Prop<string>(nameof(Stamp), "");
    public static readonly DependencyProperty CleanedProperty = Prop<string>(nameof(Cleaned), "");
    public static readonly DependencyProperty RawProperty = Prop<string>(nameof(Raw), "");
    public static readonly DependencyProperty RawVisibilityProperty = Prop(nameof(RawVisibility), Visibility.Collapsed);
    public static readonly DependencyProperty ShowRawProperty = Prop(nameof(ShowRaw), false);
    public static readonly DependencyProperty IsCopiedProperty = Prop(nameof(IsCopied), false);

    static DependencyProperty Prop<T>(string name, T value) =>
        DependencyProperty.Register(name, typeof(T), typeof(HistoryRow), new(value, name == nameof(ShowRaw) ? (d, _) => ((HistoryRow)d).Apply() : null));

    static HistoryRow() =>
        DefaultStyleKeyProperty.OverrideMetadata(typeof(HistoryRow), new FrameworkPropertyMetadata(typeof(HistoryRow)));

    public HistoryRow() => DataContextChanged += (_, _) => Apply();

    public string AppLabel { get => (string)GetValue(AppLabelProperty); set => SetValue(AppLabelProperty, value); }
    public string Stamp { get => (string)GetValue(StampProperty); set => SetValue(StampProperty, value); }
    public string Cleaned { get => (string)GetValue(CleanedProperty); set => SetValue(CleanedProperty, value); }
    public string Raw { get => (string)GetValue(RawProperty); set => SetValue(RawProperty, value); }
    public Visibility RawVisibility { get => (Visibility)GetValue(RawVisibilityProperty); set => SetValue(RawVisibilityProperty, value); }
    public bool ShowRaw { get => (bool)GetValue(ShowRawProperty); set => SetValue(ShowRawProperty, value); }
    public bool IsCopied { get => (bool)GetValue(IsCopiedProperty); set => SetValue(IsCopiedProperty, value); }

    public static DateTime Local(DateTime date) => date.ToLocalTime();

    // Time today, "Yesterday", else a short date: short and steady, so the row does not reflow.
    static string StampFor(DateTime date)
    {
        var day = Local(date);
        if (day.Date == DateTime.Today) return day.ToString("t", CultureInfo.CurrentCulture);
        if (day.Date == DateTime.Today.AddDays(-1)) return "Yesterday";
        return day.ToString("MMM d", CultureInfo.CurrentCulture);
    }

    void Apply()
    {
        if (DataContext is not DictationEntry entry) return;
        IsCopied = false;  // the list recycles rows, so a "Copied" must not follow the row to another dictation
        AppLabel = entry.AppName.Length == 0 ? "Unknown app" : entry.AppName;
        Stamp = StampFor(entry.Date);
        Cleaned = entry.Cleaned;
        Raw = entry.Raw;
        RawVisibility = ShowRaw && entry.Raw != entry.Cleaned ? Visibility.Visible : Visibility.Collapsed;
    }

    protected override void OnMouseLeftButtonUp(System.Windows.Input.MouseButtonEventArgs e)
    {
        base.OnMouseLeftButtonUp(e);
        if (DataContext is not DictationEntry entry) return;
        try { Clipboard.SetText(entry.Cleaned); } catch { return; }  // the clipboard can be held by another app
        IsCopied = true;
        var timer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(1.2) };
        timer.Tick += (_, _) => { timer.Stop(); IsCopied = false; };
        timer.Start();
    }
}
