using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Windows.Foundation;
using Windows.System;

namespace Lun;

/// Ctrl+Tab held: the tabs by when they were last seen, and the one chosen
/// comes when Ctrl is let go (Sources/Search/TabSwitcher.swift).
internal sealed partial class Switcher : Grid
{
    private readonly MainWindow window;
    private readonly DispatcherTimer watch = new() { Interval = TimeSpan.FromMilliseconds(30) };
    private List<Tab> tabs = [];
    private List<Grid> cards = [];
    private int at;
    private Point? pointer;

    public bool IsOpen => tabs.Count > 0;
    /// A check can't hold a key down, so it says when it lets go.
    public bool Held { get; set; }

    public Switcher(MainWindow window)
    {
        this.window = window;
        Visibility = Visibility.Collapsed;
        Background = window.Theme.Cover;
        Tapped += (_, _) => End(false);
        watch.Tick += (_, _) => { if (!Held && !Keys.Held(VirtualKey.Control)) End(true); };
    }

    public void Step(int by)
    {
        if (!IsOpen)
        {
            tabs = [.. window.Browser.Recent().Take(15)];
            if (tabs.Count < 2) { tabs = []; return; }
            window.Dismiss();
            at = by > 0 ? 1 : tabs.Count - 1;
            Build();
            Visibility = Visibility.Visible;
            watch.Start();
            return;
        }
        at = (at + by + tabs.Count) % tabs.Count;
        Paint();
    }

    public void Move(int by) { if (IsOpen) { at = Math.Clamp(at + by, 0, tabs.Count - 1); Paint(); } }

    private void Build()
    {
        var theme = window.Theme;
        Children.Clear();
        cards = [];
        pointer = null;
        var columns = Math.Min(5, tabs.Count);
        var width = Math.Min(176, (window.Width - 64 - (columns - 1) * 8 - 48) / columns);
        var high = (width - 16) * 0.62;
        var grid = new Grid { ColumnSpacing = 8, RowSpacing = 8, Padding = new(16) };
        for (var i = 0; i < columns; i++) grid.ColumnDefinitions.Add(new() { Width = new(width) });
        for (var i = 0; i < (tabs.Count + 4) / 5; i++) grid.RowDefinitions.Add(new() { Height = new(high + 39) });
        foreach (var (i, tab) in tabs.Index())
        {
            var picture = window.Stage.Picture(tab);
            var mark = window.Icons.Mark(theme, tab.Url, 26, tab.Icon);
            var view = new Border
            {
                Height = high, Margin = new(8, 8, 8, 0), CornerRadius = new(6), BorderThickness = new(1), BorderBrush = theme.EdgeFloat,
                Background = picture is null ? theme.Chip : new ImageBrush { ImageSource = picture, Stretch = Stretch.UniformToFill, AlignmentY = AlignmentY.Top, AlignmentX = AlignmentX.Left },
                Child = picture is null ? mark : null, VerticalAlignment = VerticalAlignment.Top,
            };
            var title = Ui.Text(tab.Shown, 12, theme.Ink);
            title.TextTrimming = TextTrimming.CharacterEllipsis;
            var line = new Grid { Height = 31, VerticalAlignment = VerticalAlignment.Bottom, Padding = new(9, 0, 9, 0), ColumnSpacing = 6, ColumnDefinitions = { new() { Width = GridLength.Auto }, new() } };
            line.Children.Add(window.Icons.Mark(theme, tab.Url, 14, tab.Icon));
            SetColumn(title, 1);
            line.Children.Add(title);
            var card = new Grid { CornerRadius = new(10), Background = Ui.Clear, Children = { view, line } };
            AutomationProperties.SetName(card, tab.Shown);
            var mine = i;
            // Only a pointer that moves chooses, not one that lay there.
            card.PointerMoved += (_, e) => { var now = e.GetCurrentPoint(this).Position; if (pointer is { } was && was != now) { at = mine; Paint(); } pointer = now; };
            card.Tapped += (_, e) => { e.Handled = true; at = mine; End(true); };
            SetColumn(card, i % 5);
            SetRow(card, i / 5);
            cards.Add(card);
            grid.Children.Add(card);
        }
        var panel = new Border { Background = theme.Raised, BorderBrush = theme.EdgeFloat, BorderThickness = new(1), CornerRadius = new(16), Child = grid };
        var shadow = Ui.Float(panel, 16, theme.Dark);
        Children.Add(new Grid { HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center, Children = { shadow, panel } });
        Paint();
    }

    private void Paint() { foreach (var (i, card) in cards.Index()) card.Background = i == at ? window.Theme.Fill : Ui.Clear; }

    public void End(bool choose)
    {
        if (!IsOpen) return;
        watch.Stop();
        var tab = tabs[at];
        tabs = [];
        Held = false;
        Visibility = Visibility.Collapsed;
        Children.Clear();
        if (choose) window.Browser.Select(tab); else window.FocusPage();
    }
}
