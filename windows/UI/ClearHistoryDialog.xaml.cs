using System.Windows;
using System.Windows.Controls;

namespace BisprBlow;

// "Clear history": how far back to delete, with how many dictations each choice takes. Past 24 hours
// is the default; Clear is off when the choice would remove nothing.
public partial class ClearHistoryDialog : UserControl
{
    readonly HistoryStore history = HistoryStore.Shared;
    readonly (RadioButton Row, TimeSpan? Span)[] options;
    readonly ModalWindow window;

    ClearHistoryDialog(Window? owner)
    {
        InitializeComponent();
        options = [(Day, TimeSpan.FromHours(24)), (Week, TimeSpan.FromDays(7)), (All, null)];
        foreach (var (row, span) in options)
            row.Tag = Counted(history.CountSince(Since(span)));
        window = new ModalWindow(owner, this);
        Update();
    }

    // Shows the dialog over `owner`; true when the user cleared something.
    public static bool Ask(Window? owner)
    {
        var dialog = new ClearHistoryDialog(owner);
        return dialog.window.ShowDialog() == true;
    }

    static DateTime? Since(TimeSpan? span) => span is { } s ? DateTime.UtcNow - s : null;

    static string Counted(int n) => n == 1 ? "1 dictation" : $"{n:N0} dictations";

    TimeSpan? Chosen => options.First(o => o.Row.IsChecked == true).Span;

    void Update() => Confirm.IsEnabled = history.CountSince(Since(Chosen)) > 0;

    void OnChoice(object sender, RoutedEventArgs e)
    {
        if (Confirm != null) Update();
    }

    void OnCancel(object sender, RoutedEventArgs e) => window.DialogResult = false;

    void OnConfirm(object sender, RoutedEventArgs e)
    {
        history.ClearSince(Since(Chosen));
        window.DialogResult = true;
    }
}
