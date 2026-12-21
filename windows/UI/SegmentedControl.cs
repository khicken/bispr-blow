using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Animation;

namespace BisprBlow;

// A row of exclusive choices on one track, with a pill that slides to the chosen one. Used wherever a
// stock tab strip or button row would show: the leaderboard period, the theme editor's light/dark.
// Set Items, then SelectedIndex; SelectionChanged fires only when the user picks a segment. The pill
// settles in place until the first layout, then slides. The frame is in Styles.xaml; the segments are built here.
public class SegmentedControl : Control
{
    public static readonly DependencyProperty ItemsProperty = DependencyProperty.Register(
        nameof(Items), typeof(IReadOnlyList<string>), typeof(SegmentedControl), new((d, _) => ((SegmentedControl)d).Rebuild()));
    public static readonly DependencyProperty SelectedIndexProperty = DependencyProperty.Register(
        nameof(SelectedIndex), typeof(int), typeof(SegmentedControl), new(0, (d, _) => ((SegmentedControl)d).Select(animated: true)));
    public static readonly DependencyProperty IsKeyFocusProperty = DependencyProperty.Register(
        nameof(IsKeyFocus), typeof(bool), typeof(SegmentedControl), new(false));

    public event EventHandler? SelectionChanged;

    static SegmentedControl() =>
        DefaultStyleKeyProperty.OverrideMetadata(typeof(SegmentedControl), new FrameworkPropertyMetadata(typeof(SegmentedControl)));

    public IReadOnlyList<string>? Items { get => (IReadOnlyList<string>?)GetValue(ItemsProperty); set => SetValue(ItemsProperty, value); }
    public int SelectedIndex { get => (int)GetValue(SelectedIndexProperty); set => SetValue(SelectedIndexProperty, value); }
    public bool IsKeyFocus { get => (bool)GetValue(IsKeyFocusProperty); private set => SetValue(IsKeyFocusProperty, value); }

    UniformGrid? host;
    Border? pill;
    FrameworkElement? area;
    readonly List<(Border Hit, Border Hover, TextBlock Label)> segments = [];
    bool laidOut;

    public override void OnApplyTemplate()
    {
        base.OnApplyTemplate();
        host = GetTemplateChild("PART_Items") as UniformGrid;
        pill = GetTemplateChild("PART_Pill") as Border;
        // Its own, because WPF froze the template's and the first layout then threw, so the window never opened.
        if (pill != null) pill.RenderTransform = new TranslateTransform();
        area = GetTemplateChild("PART_Host") as FrameworkElement;
        if (area != null) area.SizeChanged += (_, _) => { laidOut = true; Select(animated: false); };
        Rebuild();
    }

    void Rebuild()
    {
        if (host == null) return;
        host.Children.Clear();
        segments.Clear();
        var items = Items ?? [];
        host.Columns = Math.Max(1, items.Count);
        for (var i = 0; i < items.Count; i++)
        {
            var index = i;
            var hover = new Border { CornerRadius = new CornerRadius(7), Opacity = 0, IsHitTestVisible = false };
            hover.SetResourceReference(Border.BackgroundProperty, "Bj.SurfaceActive");
            var label = new TextBlock
            {
                Text = items[i], Margin = new Thickness(12, 6, 12, 6), TextAlignment = TextAlignment.Center,
                VerticalAlignment = VerticalAlignment.Center, FontWeight = FontWeights.Medium,
            };
            var hit = new Border { Background = Brushes.Transparent, Cursor = Cursors.Hand, Child = new Grid { Children = { hover, label } } };
            hit.MouseEnter += (_, _) => { if (index != SelectedIndex) Fade(hover, 0.7); };
            hit.MouseLeave += (_, _) => Fade(hover, 0);
            hit.MouseLeftButtonUp += (_, _) => Choose(index);
            segments.Add((hit, hover, label));
            host.Children.Add(hit);
        }
        Select(animated: false);
    }

    void Choose(int index)
    {
        if (index == SelectedIndex) return;
        SelectedIndex = index;
        SelectionChanged?.Invoke(this, EventArgs.Empty);
    }

    static void Fade(UIElement element, double to)
    {
        if (!SystemParameters.ClientAreaAnimation) { element.Opacity = to; return; }
        element.BeginAnimation(OpacityProperty, new DoubleAnimation(to, (Duration)Application.Current.FindResource("Bj.Snap"))
            { EasingFunction = (IEasingFunction)Application.Current.FindResource("Bj.Ease") });
    }

    void Select(bool animated)
    {
        if (pill == null || area == null || segments.Count == 0) return;
        for (var i = 0; i < segments.Count; i++)
        {
            var on = i == SelectedIndex;
            var (_, hover, label) = segments[i];
            label.SetResourceReference(TextBlock.ForegroundProperty, on ? "Bj.Ink" : "Bj.InkTertiary");
            label.FontWeight = on ? FontWeights.SemiBold : FontWeights.Medium;
            if (on) { hover.BeginAnimation(OpacityProperty, null); hover.Opacity = 0; }
        }
        if (!laidOut || SelectedIndex < 0 || SelectedIndex >= segments.Count)
        {
            pill.Visibility = SelectedIndex < 0 ? Visibility.Collapsed : Visibility.Visible;
            return;
        }
        pill.Visibility = Visibility.Visible;
        var width = area.ActualWidth / segments.Count;
        pill.Width = width;
        var move = (TranslateTransform)pill.RenderTransform;
        var to = width * SelectedIndex;
        if (!animated || !SystemParameters.ClientAreaAnimation) { move.BeginAnimation(TranslateTransform.XProperty, null); move.X = to; return; }
        // Soft rather than Snap: the pill travels across segments, and a state change that long wants a
        // little more time to read as one movement.
        move.BeginAnimation(TranslateTransform.XProperty, new DoubleAnimation(to, (Duration)Application.Current.FindResource("Bj.Soft"))
            { EasingFunction = (IEasingFunction)Application.Current.FindResource("Bj.Ease") });
    }

    protected override void OnGotKeyboardFocus(KeyboardFocusChangedEventArgs e)
    {
        base.OnGotKeyboardFocus(e);
        IsKeyFocus = Mouse.LeftButton == MouseButtonState.Released;
    }

    protected override void OnLostKeyboardFocus(KeyboardFocusChangedEventArgs e)
    {
        base.OnLostKeyboardFocus(e);
        IsKeyFocus = false;
    }

    protected override void OnKeyDown(KeyEventArgs e)
    {
        base.OnKeyDown(e);
        var step = e.Key == Key.Right ? 1 : e.Key == Key.Left ? -1 : 0;
        if (step == 0 || segments.Count == 0) return;
        Choose(Math.Clamp(SelectedIndex + step, 0, segments.Count - 1));
        e.Handled = true;
    }
}
