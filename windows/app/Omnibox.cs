using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Windows.System;

namespace Lun;

internal enum FieldKind
{
    /// Ctrl+T over a page: no tab until Return.
    Launch,
    /// An empty tab's own.
    Blank,
    /// The address field in the column, being edited.
    Line,
    /// Ctrl+K: the open tabs.
    Tabs,
}

/// A field with a list under it (Sources/Search/Omnibox.swift): the new tab's
/// card, the address being edited, and the search among open tabs.
internal sealed partial class Omnibox : Grid
{
    private sealed record Line(string Key, string Title, string Sub, string Label, string? Url, string? Symbol, Action<bool> Take);

    private readonly MainWindow window;
    private readonly Theme theme;
    private readonly FieldKind kind;
    private readonly Border glyph = new() { Width = 20 };
    private readonly RowDefinition top = new();
    private readonly StackPanel list = new();
    private readonly ScrollViewer scroll;
    private readonly Border rule;
    private List<Line> lines = [];
    private List<Suggestion> offers = [];
    private int picked = -1;
    private string typed = "", shown = "";
    private (string Ending, string Url)? ending;

    public TextBox Box { get; }
    public IEnumerable<string> Lines => lines.Select((l, i) => (i == picked ? "> " : "") + $"{l.Title} {l.Sub} {l.Label}".Trim());
    private bool Small => kind == FieldKind.Line;

    public Omnibox(MainWindow window, FieldKind kind, string text = "")
    {
        (this.window, theme, this.kind) = (window, window.Theme, kind);
        Background = theme.Raised;
        BorderBrush = theme.EdgeFloat;
        BorderThickness = new(1);
        CornerRadius = new(Small ? 10 : 20);
        RowDefinitions.Add(top);
        RowDefinitions.Add(new() { Height = GridLength.Auto });
        RowDefinitions.Add(new() { Height = GridLength.Auto });

        Box = new TextBox
        {
            Style = (Style)Application.Current.Resources["PlainField"], Foreground = theme.Ink, PlaceholderForeground = theme.Muted, VerticalAlignment = VerticalAlignment.Center,
            PlaceholderText = kind switch { FieldKind.Launch => "New tab: search or enter address", FieldKind.Tabs => "Switch to an open tab", _ => "Search or enter address" },
            SelectionHighlightColor = theme.Selection,
        };
        AutomationProperties.SetName(Box, kind switch { FieldKind.Launch => "Address, new tab", FieldKind.Tabs => "Switch to an open tab", _ => "Address" });
        glyph.Child = Icons.Make("magnifyingglass", Small ? 11 : 16, theme.Muted);
        var row = new Grid { Padding = Small ? new(12, 0, 12, 0) : new(20, 0, 20, 0), ColumnSpacing = Small ? 6 : 12 };
        row.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        row.ColumnDefinitions.Add(new());
        SetColumn(Box, 1);
        row.Children.Add(glyph);
        row.Children.Add(Box);
        rule = new() { Height = 1, Background = theme.Rule, Margin = Small ? new(0) : new(20, 0, 20, 0), Visibility = Visibility.Collapsed };
        scroll = new() { Content = list, Padding = new(Small ? 6 : 8), Visibility = Visibility.Collapsed, VerticalScrollBarVisibility = ScrollBarVisibility.Auto, MaxHeight = kind == FieldKind.Tabs ? 346 : 460 };
        SetRow(rule, 1);
        SetRow(scroll, 2);
        Children.Add(row);
        Children.Add(rule);
        Children.Add(scroll);

        typed = shown = Box.Text = text;
        Box.TextChanged += (_, _) => Typed();
        Box.PreviewKeyDown += (_, e) => e.Handled = Press(e.Key, Keys.Down(VirtualKey.Control), Keys.Down(VirtualKey.Shift));
        Loaded += (_, _) => { Box.Focus(FocusState.Programmatic); Box.SelectAll(); };
        if (Small && text.Length > 0) Size(); else Refresh();
    }

    private void Size()
    {
        var grown = !Small || lines.Count > 0;
        top.Height = new(Small ? grown ? 48 : 30 : 60);
        Box.FontSize = Small ? grown ? 15 : 13 : 19;
        if (Small) CornerRadius = new(grown ? 16 : 10);
        rule.Visibility = scroll.Visibility = lines.Count > 0 ? Visibility.Visible : Visibility.Collapsed;
        if (Small) window.Widen(grown);
    }

    private void Typed()
    {
        var text = Box.Text;
        if (text == shown) return;
        // The selected ending taken away, or letters: what was deleted isn't
        // put back.
        var deleting = text.Length < typed.Length || ending is not null && text == typed;
        typed = shown = text;
        if (kind == FieldKind.Blank && window.Browser.Active is { IsBlank: true } tab) tab.Draft = text;
        Refresh();
        if (kind == FieldKind.Tabs || deleting || Box.SelectionStart != text.Length || offers.FirstOrDefault()?.Kind == PlaceKind.Command) return;
        ending = History.Completion(text, offers);
        if (ending is not { } found) return;
        shown = text + found.Ending;
        Box.Text = shown;
        Box.Select(text.Length, found.Ending.Length);
    }

    private void Refresh()
    {
        ending = null;
        picked = -1;
        var browser = window.Browser;
        if (kind == FieldKind.Tabs)
        {
            lines = [.. Field.Tabs(browser, typed).Select(t => new Line(t.Shown, t.Shown, Address.Key(t.Url), "", t.Url, null, _ => { window.Dismiss(); browser.Select(t); }))];
            picked = lines.Count > 0 ? 0 : -1;
        }
        else
        {
            offers = typed.Trim().Length > 0 ? Field.Offers(browser.World, typed, window.Region) : [];
            if (typed.Trim().Length == 0 && kind != FieldKind.Line)
            {
                if (kind == FieldKind.Launch) { offers.Add(Field.NewTab); picked = 0; }
                if (browser.World.Prefs.RecentPlaces) offers.AddRange(browser.World.History.Recent(5, browser.Row.Tabs.Select(t => Address.Identity(t.Url)).ToHashSet()));
            }
            lines = [.. offers.Select(Make)];
        }
        Draw();
        Size();
    }

    private Line Make(Suggestion s) => s.Kind switch
    {
        PlaceKind.Command => new(s.Key, s.Title, "", window.Commands.KeysOf(s.Url), null, s.Url == "view.fold" ? "sidebar.left" : "plus", _ => { window.Dismiss(); if (s.Url == "file.newTab") window.Browser.Open(""); else window.Commands.Run(s.Url); }),
        PlaceKind.Search => new(s.Key, s.Title, "", "Search the Web", null, "magnifyingglass", behind => window.Go(s.Url, kind, behind)),
        PlaceKind.Searched => new(s.Key, s.Title, "", "Searched Before", null, "magnifyingglass", behind => window.Go(s.Url, kind, behind)),
        _ => new(s.Key, s.Title.Length > 0 ? s.Title : s.Key, s.Title.Length > 0 ? s.Key : "", "", s.Url, null, behind => window.Go(s.Url, kind, behind)),
    };

    private void Draw()
    {
        list.Children.Clear();
        for (var i = 0; i < lines.Count; i++)
        {
            var (line, at) = (lines[i], i);
            var size = Small ? 16.0 : 18;
            var title = Ui.Text(line.Title, Small ? 13 : 15, theme.Ink);
            title.TextTrimming = TextTrimming.CharacterEllipsis;
            var sub = Ui.Text(line.Sub, Small ? 11 : 13, theme.Muted);
            sub.TextTrimming = TextTrimming.CharacterEllipsis;
            var icon = line.Symbol is { } symbol ? Icons.Make(symbol, Small ? 11 : 12, theme.Muted) : window.Icons.Mark(theme, line.Url!, size);
            var row = new Grid
            {
                Height = Small ? 36 : 44, Padding = new(Small ? 8 : 12, 0, Small ? 8 : 12, 0), ColumnSpacing = Small ? 8 : 12, CornerRadius = new(Small ? 10 : 12),
                Background = i == picked ? theme.Fill : Ui.Clear,
                ColumnDefinitions = { new() { Width = new(20) }, new() { Width = GridLength.Auto, MaxWidth = Small ? 220 : 330 }, new(), new() { Width = GridLength.Auto } },
            };
            AutomationProperties.SetName(row, $"{line.Title} {line.Sub} {line.Label}".Trim());
            icon.HorizontalAlignment = HorizontalAlignment.Center;
            row.Children.Add(icon);
            foreach (var (element, column) in new (FrameworkElement, int)[] { (title, 1), (sub, 2), (Ui.Text(line.Label, Small ? 11 : 13, theme.Muted), 3) })
            {
                SetColumn(element, column);
                row.Children.Add(element);
            }
            row.PointerEntered += (_, _) => { if (at != picked) row.Background = theme.Chip; };
            row.PointerExited += (_, _) => { if (at != picked) row.Background = Ui.Clear; };
            row.Tapped += (_, _) => line.Take(Keys.Down(VirtualKey.Control));
            list.Children.Add(row);
        }
    }

    private void Pick(int to)
    {
        picked = to;
        for (var i = 0; i < list.Children.Count; i++) ((Grid)list.Children[i]).Background = i == picked ? theme.Fill : Ui.Clear;
        ending = null;
        if (picked >= 0) ((FrameworkElement)list.Children[picked]).StartBringIntoView(new() { AnimationDesired = false });
        if (kind == FieldKind.Tabs) return;
        shown = picked >= 0 && lines[picked].Url is not null ? lines[picked].Key : typed;
        Box.Text = shown;
        Box.Select(shown.Length, 0);
    }

    /// Whether the key was the field's own.
    public bool Press(VirtualKey key, bool control, bool shift)
    {
        // The box tells of a letter a moment after it is there.
        if (Box.Text != shown) Typed();
        switch (key)
        {
            case VirtualKey.Down or VirtualKey.Up or VirtualKey.Tab when lines.Count > 0:
                var back = key == VirtualKey.Up || key == VirtualKey.Tab && shift;
                Pick(back ? picked < 0 ? lines.Count - 1 : picked - 1 : picked == lines.Count - 1 ? -1 : picked + 1);
                return true;
            case VirtualKey.Tab:
                return true;
            case VirtualKey.Escape:
                if (picked >= 0 && kind is not FieldKind.Tabs && !(kind == FieldKind.Launch && typed.Length == 0 && picked == 0)) Pick(-1);
                else if (kind == FieldKind.Blank && Box.Text.Length > 0) Box.Text = "";
                else window.Dismiss(kind);
                return true;
            case VirtualKey.Enter:
                Send(behind: control && !shift);
                return true;
        }
        return false;
    }

    private void Send(bool behind)
    {
        if (picked >= 0) { lines[picked].Take(behind); return; }
        if (kind == FieldKind.Tabs) { Shake(); return; }
        if (offers.FirstOrDefault() is { Kind: PlaceKind.Command }) { lines[0].Take(behind); return; }
        if ((ending?.Url ?? Field.Destination(window.Browser.World, typed)) is { } url) window.Go(url, kind, behind); else Shake();
    }

    private void Shake()
    {
        if (!Ui.Motion) return;
        Microsoft.UI.Xaml.Hosting.ElementCompositionPreview.SetIsTranslationEnabled(this, true);
        var visual = Microsoft.UI.Xaml.Hosting.ElementCompositionPreview.GetElementVisual(this);
        var shake = visual.Compositor.CreateVector3KeyFrameAnimation();
        for (var i = 0; i <= 24; i++) shake.InsertKeyFrame(i / 24f, new((float)(Math.Sin(i / 24.0 * Math.PI * 6) * 7 * (1 - i / 24.0)), 0, 0));
        shake.Duration = TimeSpan.FromMilliseconds(500);
        visual.StartAnimation("Translation", shake);
    }
}

internal static partial class Keys
{
    /// Held right now, whichever program the key went to.
    public static bool Held(VirtualKey key) => GetAsyncKeyState((int)key) < 0;

    [System.Runtime.InteropServices.LibraryImport("user32")]
    private static partial short GetAsyncKeyState(int key);

    public static bool Down(VirtualKey key) => Microsoft.UI.Input.InputKeyboardSource.GetKeyStateForCurrentThread(key).HasFlag(Windows.UI.Core.CoreVirtualKeyStates.Down);
}
