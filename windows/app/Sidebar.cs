using System.Numerics;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Hosting;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Windows.Foundation;

namespace Lun;

/// The column: buttons, the address, pins, tabs and the row of spaces
/// (Sources/Search/Side.swift).
internal sealed partial class Sidebar : Grid
{
    private readonly Grid address = new() { Height = 32, CornerRadius = new(10), Padding = new(12, 0, 12, 0) };
    private readonly TextBlock site = new() { FontSize = 13, TextWrapping = TextWrapping.NoWrap, VerticalAlignment = VerticalAlignment.Center };
    private readonly TextBlock rest;
    private readonly SquaresPanel squares = new();
    private readonly StackPanel list = new() { Spacing = 2, Padding = new(0, 1, 0, 2), Background = Ui.Clear };
    private readonly ScrollViewer scroll;
    private readonly Grid foot = new() { Height = 36 };
    private readonly SoftButton back, forward, reload;
    private readonly Grid newTab;
    private readonly Grid clear;
    private readonly Border drop;
    private readonly Dictionary<Tab, TabRow> rows = [];
    private readonly Dictionary<Tab, PinSquare> pins = [];
    private readonly Dictionary<Guid, Folder> folders = [];
    private readonly Dictionary<TabSplit, Grid> splits = [];
    private readonly Dictionary<Guid, GroupBlock> groups = [];
    private readonly Lights lights;
    private readonly SoftButton fold;
    private bool overAddress;
    private Space? shown;
    private Tab? seen;

    public MainWindow Window { get; }
    private Theme Theme => Window.Theme;
    private Browser Browser => Window.Browser;
    public FrameworkElement AddressPlace => address;
    public FrameworkElement Foot => foot;
    /// The empty part of the top row, which the window is dragged by.
    public Grid Top { get; }

    public Sidebar(MainWindow window)
    {
        Window = window;
        Padding = new(8, 0, 8, 0);
        foreach (var height in new[] { new GridLength(48), new(32), new(12), GridLength.Auto, GridLength.Auto, new(1, GridUnitType.Star), new(36) }) RowDefinitions.Add(new() { Height = height });

        back = new(Theme, "chevron.left", 14, "Back", () => window.Commands.Run("tabs.back"));
        forward = new(Theme, "chevron.right", 14, "Forward", () => window.Commands.Run("tabs.forward"));
        reload = new(Theme, "arrow.clockwise", 12.5, "Reload", () => { if (Browser.Active?.Loading == true) window.Stage.Web(Browser.Active)?.Stop(); else window.Commands.Run("view.reload"); });
        SoftButton? menu = null;
        menu = new(Theme, "line.3.horizontal", 12.5, "Menu", () => window.Menus.Main().ShowAt(menu));
        lights = new(window);
        fold = new(Theme, "sidebar.left", 12.5, "Hide Sidebar (Ctrl+S)", () => window.Commands.Run("view.fold"));
        var left = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 4, VerticalAlignment = VerticalAlignment.Center, HorizontalAlignment = HorizontalAlignment.Left, Children = { lights, menu, fold } };
        var right = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 4, VerticalAlignment = VerticalAlignment.Center, HorizontalAlignment = HorizontalAlignment.Right, Children = { back, forward, reload } };
        Top = new() { Children = { left, right } };
        Children.Add(Top);

        address.Background = Theme.Tile;
        address.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        address.ColumnDefinitions.Add(new());
        address.Children.Add(site);
        rest = Ui.Text("", 13, Theme.Title);
        SetColumn(rest, 1);
        address.Children.Add(rest);
        AutomationProperties.SetName(address, "Address");
        address.PointerEntered += (_, _) => { overAddress = true; Address_(); };
        address.PointerExited += (_, _) => { overAddress = false; Address_(); };
        address.Tapped += (_, _) => EditAddress();
        SetRow(address, 1);
        Children.Add(address);
        SetRow(squares, 3);
        Children.Add(squares);

        newTab = Line("plus", "New Tab", () => window.Commands.Run("file.newTab"));
        clear = new() { Height = 18, Background = Ui.Clear, Children = { new Border { Height = 1, Background = Theme.Wash, Margin = new(10, 0, 10, 0), VerticalAlignment = VerticalAlignment.Center } } };
        scroll = new() { Content = list, VerticalScrollBarVisibility = ScrollBarVisibility.Hidden, Margin = new(-2, 0, -2, 0), Padding = new(2, 0, 2, 0) };
        scroll.DoubleTapped += (_, e) => { if (ReferenceEquals(e.OriginalSource, list) || e.OriginalSource is ScrollViewer or ScrollContentPresenter) window.Commands.Run("file.newTab"); };
        scroll.RightTapped += (_, e) => window.Menus.Column().ShowAt(scroll, e.GetPosition(scroll));
        SetRow(scroll, 5);
        Children.Add(scroll);
        SetRow(foot, 6);
        Children.Add(foot);
        drop = new() { Height = 2, CornerRadius = new(1), Background = Theme.Accent, IsHitTestVisible = false, Visibility = Visibility.Collapsed, VerticalAlignment = VerticalAlignment.Top, Margin = new(6, 0, 6, 0) };
        SetRowSpan(drop, 7);
        Children.Add(drop);

        PointerMoved += (_, e) => Carry(e.GetCurrentPoint(this).Position);
        PointerReleased += (_, e) => { if (held is null) return; LetGo(); ReleasePointerCapture(e.Pointer); };
        PointerCaptureLost += (_, _) => { if (held is not null) Settle(); };
        Theme.Changed += () => { foreach (var item in Items()) item.Paint(); Spaces(); Address_(); };
    }

    private IEnumerable<ColumnItem> Items() => rows.Values.Concat<ColumnItem>(pins.Values).Concat(folders.Values).Concat(groups.Values.Select(g => g.Head));

    /// A line that does something: New Tab.
    private Grid Line(string symbol, string text, Action act)
    {
        var icon = Icons.Make(symbol, 11.5, Theme.Title);
        var title = Ui.Text(text, 13, Theme.Title);
        var line = new Grid { Height = 32, CornerRadius = new(10), Background = Ui.Clear, Padding = new(10, 0, 10, 0), ColumnDefinitions = { new() { Width = new(24) }, new() } };
        icon.HorizontalAlignment = HorizontalAlignment.Left;
        SetColumn(title, 1);
        line.Children.Add(icon);
        line.Children.Add(title);
        AutomationProperties.SetName(line, text);
        line.PointerEntered += (_, _) => { line.Background = Theme.Hover; title.Foreground = Theme.Ink; Icons.Colour(icon, Theme.Ink); };
        line.PointerExited += (_, _) => { line.Background = Ui.Clear; title.Foreground = Theme.Title; Icons.Colour(icon, Theme.Title); };
        line.Tapped += (_, _) => act();
        return line;
    }

    // MARK: what is shown

    public void Told(Tab tab)
    {
        if (rows.TryGetValue(tab, out var row)) row.Paint();
        if (pins.TryGetValue(tab, out var pin)) pin.Paint();
        if (tab == Browser.Active) Address_();
    }

    public void Lay()
    {
        var row = Browser.Row;
        var world = Browser.World;
        // As on the Mac there is no button for the column itself beside them.
        lights.Visibility = world.Prefs.ButtonsInColumn ? Visibility.Visible : Visibility.Collapsed;
        fold.Visibility = world.Prefs.ButtonsInColumn ? Visibility.Collapsed : Visibility.Visible;
        var moved = shown is not null && shown != Browser.Space;
        if (moved) { rows.Clear(); pins.Clear(); folders.Clear(); splits.Clear(); groups.Clear(); list.Children.Clear(); squares.Children.Clear(); }

        foreach (var gone in rows.Keys.Where(t => !row.Tabs.Contains(t) || t.Pin is { } p && !world.IsRow(p)).ToList()) { (rows[gone].Parent as Panel)?.Children.Remove(rows[gone]); rows.Remove(gone); }
        foreach (var gone in pins.Keys.Where(t => !row.Tabs.Contains(t) || t.Pin is null || world.IsRow(t.Pin)).ToList()) pins.Remove(gone);
        foreach (var gone in splits.Keys.Where(s => !row.Splits.Contains(s)).ToList()) { splits[gone].Children.Clear(); splits.Remove(gone); }

        Fill(squares, [.. row.Tabs.Where(t => t.Pin is { } p && !world.IsRow(p)).Select(t => pins.TryGetValue(t, out var s) ? s : pins[t] = new(this, t))]);
        // The gap under the squares, which a tab is dropped in to be the first.
        RowDefinitions[4].Height = new(squares.Children.Count > 0 ? 16 : 0);

        List<UIElement> wanted = [];
        var byPin = row.Tabs.Where(t => t.IsPinned).ToDictionary(t => t.Pin!.Id);
        var lines = Browser.PinLines();
        var all = world.PinFolders(Browser.Space.Id);
        foreach (var line in lines)
        {
            if (line.IsFolder)
            {
                var model = all.First(f => f.Id == line.Id);
                if (!folders.TryGetValue(line.Id, out var folder)) folders[line.Id] = folder = new(this, model);
                folder.Take(model, line.Depth);
                wanted.Add(folder);
            }
            else if (byPin.TryGetValue(line.Id, out var tab)) wanted.Add(Loose(tab, line.Depth));
        }
        foreach (var gone in folders.Keys.Where(id => !lines.Exists(l => l.Id == id)).ToList()) folders.Remove(gone);
        foreach (var group in row.Groups)
        {
            var depth = Groups.Around(group.Id, row.Groups).Count;
            if (Groups.Around(group.Id, row.Groups).Exists(g => g.Collapsed)) continue;
            if (!groups.TryGetValue(group.Id, out var block)) groups[group.Id] = block = new(this, group);
            var inside = Tabs(row.Shown(group));
            block.Take(group, depth, inside.Count > 0);
            foreach (var one in inside) one.Margin = new(14, 0, GroupBlock.Colour(group) is null ? 0 : 4, 0);
            Fill(block.Lines, [block.Head, .. inside]);
            wanted.Add(block);
        }
        foreach (var gone in groups.Keys.Where(id => !wanted.Contains(groups[id])).ToList()) { groups[gone].Lines.Children.Clear(); groups.Remove(gone); }
        var loose = Tabs(row.Tabs.Where(t => !t.IsPinned && t.GroupID is null));
        foreach (var one in loose) one.Margin = new(0);
        if (world.Prefs.ListsPins && (lines.Count > 0 || row.Groups.Count > 0 && loose.Count > 0)) wanted.Add(clear);
        wanted.AddRange(loose);

        List<FrameworkElement> Tabs(IEnumerable<Tab> tabs)
        {
            List<FrameworkElement> made = [];
            foreach (var tab in tabs) if (row.SplitOf(tab) is not { } split) made.Add(Loose(tab, 0)); else if (split.Tabs[0] == tab) made.Add(Split(split));
            return made;
        }
        // The empty tab in front is the new one already.
        newTab.Visibility = Browser.Active is { IsBlank: true } && Browser.ActiveSplit is null ? Visibility.Collapsed : Visibility.Visible;
        wanted.Add(newTab);
        Fill(list, wanted);
        foreach (var item in Items()) item.Paint();
        Spaces();
        Address_();
        if (moved && Ui.Motion)
        {
            var side = world.Spaces.IndexOf(Browser.Space) > world.Spaces.IndexOf(shown!) ? 1 : -1;
            foreach (var part in new UIElement[] { scroll, squares }) Ui.SlideFrom(part, side * ActualWidth, 0, 220);
        }
        shown = Browser.Space;
        if (Browser.Active is not { } active || active == seen && !moved) return;
        seen = active;
        // A row just made has no place until the column is laid out.
        DispatcherQueue.TryEnqueue(Microsoft.UI.Dispatching.DispatcherQueuePriority.Low, () =>
        {
            if (active != Browser.Active || !rows.TryGetValue(active, out var front) || front.Parent is null) return;
            scroll.UpdateLayout();
            // Measured in the list, which a scroll under way doesn't move.
            var (top, bottom) = Span(front, list);
            var (from, room) = (scroll.VerticalOffset, scroll.ViewportHeight);
            if (top < from || bottom > from + room) scroll.ChangeView(null, top < from ? top : Math.Max(0, bottom - room), null, disableAnimation: !Ui.Motion);
        });
    }

    private TabRow Row(Tab tab) => rows.TryGetValue(tab, out var row) ? row : rows[tab] = new(this, tab);

    private TabRow Loose(Tab tab, int depth)
    {
        var row = Row(tab);
        row.Depth = depth;
        row.InSplit = false;
        return row;
    }

    /// A split is one tile with a line for each of its pages.
    private Grid Split(TabSplit split)
    {
        if (!splits.TryGetValue(split, out var tile))
            splits[split] = tile = new() { CornerRadius = new(10), Background = Theme.Tile };
        var wanted = split.Tabs.Select(Row).ToList();
        if (!tile.Children.OfType<TabRow>().SequenceEqual(wanted))
        {
            tile.Children.Clear();
            tile.RowDefinitions.Clear();
            for (var i = 0; i < wanted.Count; i++)
            {
                (wanted[i].Parent as Panel)?.Children.Remove(wanted[i]);
                tile.RowDefinitions.Add(new() { Height = new(32) });
                SetRow(wanted[i], i);
                wanted[i].InSplit = true;
                wanted[i].Depth = 0;
                wanted[i].Margin = new(0);
                Ui.Slides(wanted[i], false);
                tile.Children.Add(wanted[i]);
            }
            for (var i = 1; i < wanted.Count; i++)
            {
                var between = new Border { Height = 1, Margin = new(10, 0, 10, 0), VerticalAlignment = VerticalAlignment.Top, Background = Theme.TileLine, IsHitTestVisible = false };
                SetRow(between, i);
                tile.Children.Add(between);
            }
            var around = new Border { CornerRadius = new(10), BorderThickness = new(1), BorderBrush = Theme.TileLine, IsHitTestVisible = false };
            SetRowSpan(around, wanted.Count);
            tile.Children.Add(around);
        }
        return tile;
    }

    /// No line beside a page that is picked out.
    public void PaintSplit(TabRow row)
    {
        if (!row.InSplit || row.Parent is not Grid tile) return;
        var pages = tile.Children.OfType<TabRow>().ToList();
        foreach (var line in tile.Children.OfType<Border>()) if (GetRow(line) is var at and > 0) line.Opacity = pages[at - 1].Lit || pages[at].Lit ? 0 : 1;
    }

    /// Puts a panel's children right with as little moved as possible, so each
    /// slides from where it was.
    private static void Fill(Panel panel, IReadOnlyList<UIElement> wanted)
    {
        var first = panel.Children.Count == 0;
        for (var i = panel.Children.Count - 1; i >= 0; i--) if (!wanted.Contains(panel.Children[i])) panel.Children.RemoveAt(i);
        for (var i = 0; i < wanted.Count; i++)
        {
            var element = wanted[i];
            var at = panel.Children.IndexOf(element);
            if (at == i) continue;
            if (at >= 0) { panel.Children.Move((uint)at, (uint)i); continue; }
            SetRow((FrameworkElement)element, 0);
            (((FrameworkElement)element).Parent as Panel)?.Children.Remove(element);
            panel.Children.Insert(i, element);
            if (element is not FrameworkElement made) continue;
            void Loaded(object s, RoutedEventArgs e)
            {
                made.Loaded -= Loaded;
                if (!first) Ui.Arrive(made, 0.94f, 220, new(0, 0.5f));
                made.DispatcherQueue.TryEnqueue(Microsoft.UI.Dispatching.DispatcherQueuePriority.Low, () => { if (made.Parent == panel) Ui.Slides(made); });
            }
            made.Loaded += Loaded;
        }
    }

    public void Moves(bool canBack, bool canForward)
    {
        back.IsEnabled = canBack;
        forward.IsEnabled = canForward;
    }

    private void Address_()
    {
        var tab = Browser.Active;
        reload.Show(tab?.Loading == true ? "xmark" : "arrow.clockwise");
        reload.Called(tab?.Loading == true ? "Stop" : "Reload");
        reload.IsEnabled = tab is { IsBlank: false };
        address.Background = overAddress ? Theme.PinLive : Theme.Tile;
        site.Inlines.Clear();
        void Say(string text, Brush brush) => site.Inlines.Add(new Microsoft.UI.Xaml.Documents.Run { Text = text, Foreground = brush });
        rest.Text = "";
        if (tab is null || tab.IsBlank || AtRest.Of(tab.Url) is not { } at) { Say("Search or enter address", Theme.Title); return; }
        if (at.Insecure) Say("Not secure  ", Theme.Unsafe);
        Say(at.Lead, Theme.Title);
        Say(at.Name, Theme.Ink);
        rest.Text = overAddress ? at.Path : at.Beside(tab.Title) is { } title ? " · " + title : "";
        Ui.Fade(rest, Theme.Title);
    }

    public void EditAddress()
    {
        if (Browser.Active is { IsBlank: true }) { Window.Stage.BlankField?.Box.Focus(FocusState.Programmatic); return; }
        Window.EditAddress();
    }

    public void Rename(Tab tab) { if (rows.TryGetValue(tab, out var row)) row.Rename(); }
    public void Rename(Guid id) { if (folders.TryGetValue(id, out var row)) row.Rename(); else if (groups.TryGetValue(id, out var block)) block.Head.Rename(); }

    // MARK: the row of spaces

    private void Spaces()
    {
        foot.Children.Clear();
        var world = Browser.World;
        SoftButton? plus = null;
        plus = new(Theme, "plus", 11.5, "New", () => Window.Menus.Plus().ShowAt(plus)) { HorizontalAlignment = HorizontalAlignment.Right, VerticalAlignment = VerticalAlignment.Top };
        foot.Children.Add(plus);
        if (!world.Prefs.Spaces) return;
        var row = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 2, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Top };
        // Every space if there is room beside the plus, else the one in front.
        var fits = world.Spaces.Count * 28 < Window.SideWidth - 16 - 60;
        foreach (var space in fits ? world.Spaces : [Browser.Space])
        {
            var current = space == Browser.Space;
            var brush = space.Accent is not { } accent ? current ? Theme.Ink : Theme.Muted : Theme.Brush(current ? accent : Space.Resting(accent, Theme.Dark));
            var button = new Grid { Width = 26, Height = 26, CornerRadius = new(8), Background = current ? Theme.AccentWash : Ui.Clear, Children = { Icons.Make(space.Symbol(space == world.Spaces[0]), 12, brush) } };
            AutomationProperties.SetName(button, space.Name);
            ToolTipService.SetToolTip(button, space.Name);
            button.PointerEntered += (_, _) => { if (!current) button.Background = Theme.Hover; };
            button.PointerExited += (_, _) => { if (!current) button.Background = Ui.Clear; };
            button.Tapped += (_, _) => { if (current) Window.Menus.For(space).ShowAt(button); else Browser.Switch(space); };
            button.RightTapped += (_, e) => { e.Handled = true; if (!current) Browser.Switch(space); Window.Menus.For(space).ShowAt(foot, new Point(foot.ActualWidth / 2, 0)); };
            row.Children.Add(button);
        }
        foot.Children.Add(row);
    }

    /// The card for a new space, at the foot of the column.
    public void AskForSpace()
    {
        var card = new SpaceCard(Window);
        card.Closed += AtFoot(card);
    }

    public void ShowSync()
    {
        var card = new SyncCard(Window);
        card.Closed += AtFoot(card);
    }

    private Action? shutCard;

    /// One card at a time, in place of the tabs. What it gives takes it away.
    private Action AtFoot(Grid card)
    {
        shutCard?.Invoke();
        SetRow(card, 3);
        SetRowSpan(card, 3);
        shutCard = () => { shutCard = null; Children.Remove(card); scroll.Visibility = squares.Visibility = Visibility.Visible; };
        scroll.Visibility = squares.Visibility = Visibility.Collapsed;
        Children.Add(card);
        Ui.SlideFrom(card, ActualWidth);
        var mine = shutCard;
        return () => { if (shutCard == mine) mine(); };
    }

    // MARK: carrying

    private sealed class Held
    {
        public required ColumnItem Item;
        public required Point From;
        /// A group goes whole by its heading.
        public FrameworkElement Moving => Item is GroupHead { Parent: StackPanel { Parent: GroupBlock block } } ? block : Item;
        public bool Carried;
        public Action? Drop;
    }

    private Held? held;

    public bool Carrying => held is { Carried: true };

    public void Hold(ColumnItem item, Point at) => held = new() { Item = item, From = at };

    private static (double Top, double Bottom) Span(FrameworkElement element, UIElement of)
    {
        var top = element.TransformToVisual(of).TransformPoint(new(0, 0)).Y;
        return (top, top + element.ActualHeight);
    }

    public void Carry(Point point)
    {
        if (held is null) return;
        if (!held.Carried)
        {
            if (Math.Abs(point.X - held.From.X) + Math.Abs(point.Y - held.From.Y) < 5) return;
            held.Carried = true;
            // Over what it passes, the block it is in too.
            Canvas.SetZIndex(held.Moving, 10);
            if (held.Item.Parent is StackPanel { Parent: GroupBlock block }) Canvas.SetZIndex(block, 10);
            ElementCompositionPreview.SetIsTranslationEnabled(held.Moving, true);
        }
        drop.Visibility = Visibility.Collapsed;
        held.Drop = null;
        Window.ShowDrop(null);
        var away = held.Item is not (Folder or GroupHead) && point.X > ActualWidth + 8;
        held.Moving.Opacity = away ? 0.35 : 0.75;
        Visual(held.Moving).Properties.InsertVector3("Translation", away ? Vector3.Zero : new((float)(point.X - held.From.X) * 0.15f, (float)(point.Y - held.From.Y), 0));

        var tab = (held.Item as TabRow)?.Tab ?? (held.Item as PinSquare)?.Tab;
        Window.ShowGhost(away ? tab : null, TransformToVisual(Window.Root).TransformPoint(point));
        if (tab is not null && away) { held.Drop = Window.DropOnPage(tab, TransformToVisual(Window.Stage).TransformPoint(point)); return; }

        // Among the squares, or in the space where the first one would be.
        var squaresEnd = Span(squares, this).Top + Math.Max(squares.ActualHeight, squares.Children.Count == 0 ? 0 : 32) + 6;
        if (tab is not null && squares.Children.Count > 0 && point.Y < squaresEnd)
        {
            var before = squares.Children.OfType<PinSquare>().FirstOrDefault(s =>
            {
                var at = s.TransformToVisual(this).TransformPoint(new(0, 0));
                return s != held.Item && point.Y < at.Y + s.ActualHeight && point.X < at.X + s.ActualWidth / 2;
            });
            held.Drop = () =>
            {
                if (tab.Pin is { } pin) { if (Browser.World.IsRow(pin)) Browser.ShowAsRow(tab, false); Browser.MoveSquare(pin.Id, before?.Tab.Pin?.Id); }
                else Browser.Pin(tab, asRow: false, beforeSquare: before?.Tab.Pin?.Id);
            };
            return;
        }

        bool Mine(FrameworkElement c) => c == held.Item || splits.Values.Contains(c) && ((Grid)c).Children.Contains(held.Item);
        var blocks = list.Children.OfType<GroupBlock>().ToList();
        if (held.Item is GroupHead head)
        {
            var after = blocks.Find(b => !Groups.Within(head.Model.Id, Browser.Row.Groups).Contains(b.Head.Model.Id) && Span(b, this) is var s && point.Y < (s.Top + s.Bottom) / 2);
            held.Drop = () => Browser.MoveGroup(head.Model, after?.Head.Model);
            Mark(after is not null ? Span(after, this).Top - 2 : Span(blocks[^1], this).Bottom, 6 + (after?.Margin.Left ?? 0));
            return;
        }
        if (tab is not null && blocks.Find(b => Span(b, this) is var s && point.Y >= s.Top && point.Y <= s.Bottom) is { } into)
        {
            // On its heading, or under its last tab: last in it. Else before
            // the tab whose middle is under the pointer.
            var group = into.Head.Model;
            var members = into.Lines.Children.OfType<FrameworkElement>().Where(c => c != into.Head && !Mine(c)).ToList();
            var onHead = group.Collapsed || point.Y < Span(into.Head, this).Bottom;
            var ahead = onHead ? null : members.Find(c => Span(c, this) is var s && point.Y < (s.Top + s.Bottom) / 2);
            held.Drop = () => Browser.Move(tab, First(ahead), group.Id);
            Mark(ahead is not null ? Span(ahead, this).Top - 2 : Span(into, this).Bottom - 1, into.Margin.Left + 20);
            return;
        }

        // In the list: before the first line whose middle is under the pointer.
        var items = list.Children.OfType<FrameworkElement>().Where(c => c != newTab && c is not GroupBlock && !Mine(c)).ToList();
        var next = items.Find(c => Span(c, this) is var s && point.Y < (s.Top + s.Bottom) / 2);
        // The groups lie between the pinned rows and the line over the tabs.
        var above = blocks.Count > 0 && point.Y < Span(blocks[0], this).Top;
        if (blocks.Count > 0 && !above && next == clear) next = items.ElementAtOrDefault(items.IndexOf(clear) + 1);
        var line = clear.Parent is null ? -1 : items.IndexOf(clear);
        var at = next is null ? items.Count : items.IndexOf(next);
        var y = above && next == clear ? Span(blocks[0], this).Top - 2 : next is not null ? Span(next, this).Top - 2 : Span(newTab, this).Top - 2;
        var inPins = line >= 0 && at <= line && (blocks.Count == 0 || above);
        if (held.Item is Folder folder) { if (!inPins) return; Aim(folder.Model.Id); }
        else if (tab is not null && inPins)
        {
            // On a folder's middle: into it.
            var onto = items.Find(c => c is Folder && Span(c, this) is var s && point.Y > s.Top + 9 && point.Y < s.Bottom - 9) as Folder;
            if (tab.Pin is { } pin && Browser.World.IsRow(pin)) Aim(pin.Id, onto);
            else held.Drop = () => { if (tab.Pin is not null) Browser.ShowAsRow(tab, true); Place(onto, out var to); if (tab.Pin is { } p) Browser.MovePin(p.Id, to); else Browser.Pin(tab, asRow: true, place: to); };
        }
        else if (tab is not null)
        {
            held.Drop = () => Browser.Move(tab, First(next));
        }
        if (held.Drop is not null) Mark(y, 6);

        Tab? First(FrameworkElement? c) => c switch { TabRow r => r.Tab, Grid g when splits.Values.Contains(g) => splits.First(s => s.Value == g).Key.Tabs[0], _ => null };
        void Mark(double top, double left)
        {
            drop.Visibility = Visibility.Visible;
            drop.Margin = new(left, Math.Max(0, top), 6, 0);
        }

        void Aim(Guid id, Folder? onto = null) { Place(onto, out var to); held!.Drop = () => Browser.MovePin(id, to); }
        void Place(Folder? onto, out PinPlace to)
        {
            to = onto is not null ? new(onto.Model.Id) : next switch
            {
                Folder f => new(f.Model.Parent, f.Model.Id),
                TabRow { Tab.Pin: { } p } => new(p.Folder, p.Id),
                _ => new(null),
            };
        }
    }

    private static Microsoft.UI.Composition.Visual Visual(UIElement element) => ElementCompositionPreview.GetElementVisual(element);

    public void LetGo()
    {
        if (held is not { } done) return;
        var act = done.Carried ? done.Drop : null;
        var clicked = !done.Carried;
        Settle();
        act?.Invoke();
        if (clicked) done.Item.Clicked();
    }

    /// For a check: a tab carried to a place and let go there.
    public object Act(Tab tab, Point to, bool drop)
    {
        ColumnItem item = rows.TryGetValue(tab, out var row) ? row : pins[tab];
        var from = item.TransformToVisual(this).TransformPoint(new(20, 16));
        Hold(item, from);
        Carry(to);
        var aims = held?.Drop is not null;
        if (drop) LetGo();
        return new { aims };
    }

    /// For a check: what is drawn where.
    public object Where() => Items().Where(i => i.Parent is not null).Select(i => (Item: i, At: i.TransformToVisual(this).TransformPoint(new(0, 0)))).OrderBy(i => i.At.Y).ThenBy(i => i.At.X)
        .Select(i => new { name = AutomationProperties.GetName(i.Item), kind = i.Item.GetType().Name, x = i.At.X, y = i.At.Y, width = i.Item.ActualWidth, height = i.Item.ActualHeight });

    /// For a check: the part of the column its rows are seen in.
    public object Room() { var (top, bottom) = Span(scroll, this); return new { top, bottom }; }

    private void Settle()
    {
        if (held is not { } done) return;
        held = null;
        drop.Visibility = Visibility.Collapsed;
        Window.ShowDrop(null);
        Window.ShowGhost(null);
        done.Moving.Opacity = 1;
        Canvas.SetZIndex(done.Moving, 0);
        if (done.Item.Parent is StackPanel { Parent: GroupBlock block }) Canvas.SetZIndex(block, 0);
        if (done.Carried) Visual(done.Moving).Properties.InsertVector3("Translation", Vector3.Zero);
    }
}
