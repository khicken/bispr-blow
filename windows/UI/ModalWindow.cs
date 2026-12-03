using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Media.Effects;

namespace BisprBlow;

// The shell every dialog shares: a rounded card in the palette over the dashboard, no title bar, no
// stock buttons. Esc closes it as a cancel. The content is whatever the dialog builds; it closes the
// window itself with a result.
public sealed class ModalWindow : Window
{
    public ModalWindow(Window? owner, UIElement content, double width = 380)
    {
        Owner = owner;
        WindowStyle = WindowStyle.None;
        AllowsTransparency = true;
        Background = Brushes.Transparent;
        ResizeMode = ResizeMode.NoResize;
        ShowInTaskbar = false;
        SizeToContent = SizeToContent.Height;
        MaxHeight = SystemParameters.WorkArea.Height;
        Width = width + 48;
        WindowStartupLocation = owner is null ? WindowStartupLocation.CenterScreen : WindowStartupLocation.CenterOwner;
        UseLayoutRounding = true;
        TextOptions.SetTextFormattingMode(this, TextFormattingMode.Ideal);
        SetResourceReference(FontFamilyProperty, "Bj.Font");
        SetResourceReference(ForegroundProperty, "Bj.Ink");
        FontSize = 13;

        var card = new Border
        {
            Margin = new Thickness(24), CornerRadius = new CornerRadius(14), BorderThickness = new Thickness(1),
            Child = new ScrollViewer { Content = content, VerticalScrollBarVisibility = ScrollBarVisibility.Auto, Focusable = false },
            RenderTransformOrigin = new Point(0.5, 0.5), RenderTransform = new ScaleTransform(0.97, 0.97),
            Effect = new DropShadowEffect { BlurRadius = 28, ShadowDepth = 6, Direction = 270, Opacity = 0.35, Color = Colors.Black },
        };
        card.SetResourceReference(Border.BackgroundProperty, "Bj.Surface");
        card.SetResourceReference(Border.BorderBrushProperty, "Bj.Border");
        Content = card;

        KeyDown += (_, e) => { if (e.Key == Key.Escape) { DialogResult = false; e.Handled = true; } };
        Loaded += (_, _) =>
        {
            if (!SystemParameters.ClientAreaAnimation) { card.RenderTransform = Transform.Identity; return; }
            var time = (Duration)FindResource("Bj.Snap");
            var ease = (IEasingFunction)FindResource("Bj.Ease");
            card.BeginAnimation(OpacityProperty, new DoubleAnimation(0, 1, time) { EasingFunction = ease });
            var scale = (ScaleTransform)card.RenderTransform;
            scale.BeginAnimation(ScaleTransform.ScaleXProperty, new DoubleAnimation(0.97, 1, time) { EasingFunction = ease });
            scale.BeginAnimation(ScaleTransform.ScaleYProperty, new DoubleAnimation(0.97, 1, time) { EasingFunction = ease });
        };
    }
}
