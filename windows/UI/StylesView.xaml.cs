using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;

namespace BisprBlow;

// How a dictation is written, chosen once per place it lands. Each card shows a sample made by the same
// function that writes the real text, so the card cannot promise a look the app will not produce.
public partial class StylesView : UserControl
{
    static readonly (StyleContext Context, string Label)[] Places =
    [
        (StyleContext.Messages, "Messages"),
        (StyleContext.Email, "Email"),
        (StyleContext.Other, "Other"),
    ];

    readonly AppSettings settings = AppSettings.Shared;

    public StylesView()
    {
        InitializeComponent();
        Contexts.Items = Places.Select(p => p.Label).ToList();
        Contexts.SelectedIndex = 0;
        Build();
    }

    void OnContext(object? sender, EventArgs e) => Build();

    void Build()
    {
        var (context, _) = Places[Contexts.SelectedIndex];
        var chosen = settings.StyleFor(context);
        Cards.Children.Clear();
        foreach (var style in Enum.GetValues<WritingStyle>())
        {
            var on = style == chosen;
            var name = new TextBlock { Text = style.Label(), FontWeight = FontWeights.SemiBold, Style = (Style)FindResource("Bj.Body") };
            var text = new TextBlock
            {
                Text = LLMCleaner.ApplyStyle(WritingStyleInfo.SampleText, style, settings.Vocabulary), Margin = new Thickness(0, 4, 0, 0),
                TextWrapping = TextWrapping.Wrap, Style = (Style)FindResource("Bj.Caption"),
            };
            var tick = new TextBlock
            {
                Text = "", Style = (Style)FindResource("Bj.Icon"), VerticalAlignment = VerticalAlignment.Center,
                Margin = new Thickness(12, 0, 0, 0), Visibility = on ? Visibility.Visible : Visibility.Collapsed,
            };
            tick.SetResourceReference(TextBlock.ForegroundProperty, "Bj.Blue");
            DockPanel.SetDock(tick, Dock.Right);
            var card = new Border
            {
                Style = (Style)FindResource("Bj.Card"), Cursor = Cursors.Hand, Margin = new Thickness(0, 0, 0, 8),
                BorderThickness = new Thickness(1.5),
                Child = new DockPanel { Children = { tick, new StackPanel { Children = { name, text } } } },
            };
            card.SetResourceReference(Border.BorderBrushProperty, on ? "Bj.Blue" : "Bj.Border");
            if (on) card.SetResourceReference(Border.BackgroundProperty, "Bj.BlueSoft");
            card.MouseLeftButtonUp += (_, _) =>
            {
                settings.SetStyle(context, style);
                Build();
            };
            Cards.Children.Add(card);
        }
    }
}
