using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Automation.Peers;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Animation;
using Windows.System;

namespace Lun;

/// What every line in the column does alike: pressed, carried, right-clicked.
internal abstract partial class ColumnItem : Grid
{
    protected readonly Sidebar Side;
    protected Theme Theme => Side.Window.Theme;
    protected Browser Browser => Side.Window.Browser;
    public bool Over { get; private set; }

    protected ColumnItem(Sidebar side)
    {
        Side = side;
        Background = Ui.Clear;
        AutomationProperties.SetAutomationControlType(this, AutomationControlType.ListItem);
        PointerEntered += (_, _) => { Over = true; Paint(); };
        PointerExited += (_, _) => { Over = false; Paint(); };
        PointerPressed += (_, e) =>
        {
            var point = e.GetCurrentPoint(this).Properties;
            if (point.IsMiddleButtonPressed) { Middle(); e.Handled = true; }
            if (!point.IsLeftButtonPressed) return;
            Down();
            Side.Hold(this, e.GetCurrentPoint(Side).Position);
            Side.CapturePointer(e.Pointer);
        };
        RightTapped += (_, e) => { if (Menu() is { } menu) { e.Handled = true; menu.ShowAt(this, e.GetPosition(this)); } };
    }

    public abstract void Paint();
    protected virtual void Down() { }
    protected virtual void Middle() { }
    /// Let go where it was pressed, without having been carried anywhere.
    public virtual void Clicked() { }
    protected abstract MenuFlyout? Menu();

    /// A field over the name, with the name selected.
    protected void EditName(Grid into, int column, string name, Action<string> done)
    {
        var box = new TextBox { Style = (Style)Application.Current.Resources["PlainField"], Text = name, FontSize = 13, Foreground = Theme.Ink, VerticalAlignment = VerticalAlignment.Center };
        var title = into.Children.OfType<FrameworkElement>().First(c => GetColumn(c) == column);
        title.Opacity = 0;
        SetColumn(box, column);
        into.Children.Add(box);
        var ended = false;
        void End(bool keep)
        {
            if (ended) return;
            ended = true;
            into.Children.Remove(box);
            title.Opacity = 1;
            if (keep) done(box.Text);
        }
        box.PreviewKeyDown += (_, e) => { if (e.Key is VirtualKey.Enter or VirtualKey.Escape) { e.Handled = true; End(e.Key == VirtualKey.Enter); } };
        box.LostFocus += (_, _) => End(true);
        box.Loaded += (_, _) => { box.Focus(FocusState.Programmatic); box.SelectAll(); };
    }
}

/// A tab, or a pinned row: its icon, its title, and a cross under the pointer.
internal sealed partial class TabRow : ColumnItem
{
    private readonly Border shadow = new() { CornerRadius = new(10), Margin = new(0, 1, 0, -1), IsHitTestVisible = false };
    private readonly Border face = new() { CornerRadius = new(10), BorderThickness = new(1), IsHitTestVisible = false };
    private readonly Grid line = new() { Padding = new(10, 0, 3, 0), ColumnDefinitions = { new() { Width = new(24) }, new(), new() { Width = GridLength.Auto }, new() { Width = GridLength.Auto } } };
    private readonly Border mark = new() { Width = 16, Height = 16, HorizontalAlignment = HorizontalAlignment.Left };
    private readonly TextBlock title;
    private readonly SoftButton close, sound;
    private readonly ProgressRing ring;
    private string? drawn;
    private bool wasLive;

    public Tab Tab { get; }
    public int Depth { set => line.Padding = new(10 + Folder.Indent(value), 0, 3, 0); }
    public bool InSplit { get; set; }

    public TabRow(Sidebar side, Tab tab) : base(side)
    {
        Tab = tab;
        Height = 32;
        title = Ui.Text("", 13, Theme.Title);
        ring = new() { Width = 12, Height = 12, MinWidth = 0, MinHeight = 0, Foreground = Theme.Muted, Margin = new(0, 0, 8, 0), IsHitTestVisible = false };
        sound = new(Theme, "speaker.wave.2.fill", 9, "Mute Tab", () => side.Window.Mute(tab), 20);
        close = new(Theme, "xmark", 10, "Close Tab", () => { if (tab.IsPinned && !tab.Awake) Browser.DeletePin(tab); else Browser.Close(tab); }) { CornerRadius = new(7) };
        foreach (var (element, column) in new (FrameworkElement, int)[] { (mark, 0), (title, 1), (sound, 2), (close, 3), (ring, 3) }) { SetColumn(element, column); line.Children.Add(element); }
        Children.Add(shadow);
        Children.Add(face);
        Children.Add(line);
        Paint();
    }

    private bool Live => Browser.Active == Tab;
    public bool Lit => Live || Over;

    public override void Paint()
    {
        if (Children.Count == 0) return;
        var live = Live;
        face.Background = live ? Theme.Live : Over ? InSplit ? Theme.HoverOnTile : Theme.Hover : Ui.Clear;
        face.BorderBrush = live ? Theme.EdgeLift : Ui.Clear;
        shadow.Background = live ? Theme.LiftShadow : null;
        // The one before fades; the new one is there at once.
        if (wasLive && !live && Ui.Motion)
        {
            var board = new Storyboard { Children = { new DoubleAnimation { From = 0.5, To = 1, Duration = TimeSpan.FromMilliseconds(140) } } };
            Storyboard.SetTarget(board.Children[0], face);
            Storyboard.SetTargetProperty(board.Children[0], "Opacity");
            board.Begin();
        }
        wasLive = live;
        title.Text = Tab.Shown;
        title.FontWeight = live ? Microsoft.UI.Text.FontWeights.Medium : Microsoft.UI.Text.FontWeights.Normal;
        Ui.Fade(title, live || Over ? Theme.Ink : Theme.Title);
        AutomationProperties.SetName(this, Tab.Shown);
        ToolTipService.SetToolTip(this, title.IsTextTrimmed ? Tab.Shown : null);

        var icon = Tab.IsBlank ? "blank" : $"{Tab.Icon ?? App.Icons.For(Tab.Url)} {Address.Host(Tab.Url)} {Theme.Dark}";
        if (drawn != icon)
        {
            drawn = icon;
            mark.Child = Tab.IsBlank ? Icons.Make("globe", 12, Theme.Muted) : App.Icons.Mark(Theme, Tab.Url, 16, Tab.Icon, Tab.Pin?.Letter);
        }
        // A group's tab with no page yet.
        mark.Opacity = Tab.GroupID is not null && !Tab.Awake && !Tab.IsBlank && !live && !Over ? 0.45 : 1;
        Side.PaintSplit(this);
        close.Visibility = Over ? Visibility.Visible : Visibility.Collapsed;
        close.Show(Tab.IsPinned && Tab.Awake ? "minus" : "xmark");
        close.Called(!Tab.IsPinned ? "Close Tab" : Tab.Awake ? "Put to Sleep" : "Remove Pin");
        ring.IsActive = Tab.Loading;
        ring.Visibility = Tab.Loading && !Over ? Visibility.Visible : Visibility.Collapsed;
        sound.Visibility = Tab.Playing || Tab.Muted ? Visibility.Visible : Visibility.Collapsed;
        sound.Show(Tab.Muted ? "speaker.slash.fill" : "speaker.wave.2.fill");
        sound.Called(Tab.Muted ? "Unmute Tab" : "Mute Tab");
    }

    private bool again;
    protected override void Down()
    {
        again = Live;
        if (Keys.Down(VirtualKey.Menu) && Browser.Active is { } front && front != Tab)
        {
            if (Browser.ActiveSplit?.Tabs.Contains(Tab) == true) Browser.TakeOut(Tab); else Browser.SplitWith(Tab, front, Edge.Right);
        }
        else if (!Live) Browser.Select(Tab);
    }

    public override void Clicked() { if (again && Live && !Tab.IsBlank) Side.EditAddress(); }
    protected override void Middle() => Browser.Close(Tab);
    public void Rename() => EditName(line, 1, Tab.Shown, name => Browser.Rename(Tab, name == Tab.Title ? "" : name));
    protected override MenuFlyout Menu() => Side.Window.Menus.For(Tab, Rename);
}

/// A pin as a square with its icon.
internal sealed partial class PinSquare : ColumnItem
{
    private readonly Border shadow = new() { CornerRadius = new(10), Margin = new(0, 1, 0, -1), IsHitTestVisible = false };
    private readonly Border face = new() { CornerRadius = new(10), BorderThickness = new(1), IsHitTestVisible = false };
    private readonly Border mark = new() { HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };
    private string? drawn;

    public Tab Tab { get; }

    public PinSquare(Sidebar side, Tab tab) : base(side)
    {
        Tab = tab;
        Children.Add(shadow);
        Children.Add(face);
        Children.Add(mark);
        Paint();
    }

    public override void Paint()
    {
        if (Children.Count == 0) return;
        var live = Browser.Active == Tab;
        face.Background = live ? Theme.Live : Over ? Theme.TileHover : Theme.Tile;
        face.BorderBrush = live ? Theme.EdgeLift : Ui.Clear;
        shadow.Background = live ? Theme.LiftShadow : null;
        AutomationProperties.SetName(this, Tab.Shown);
        ToolTipService.SetToolTip(this, Tab.Shown);
        var icon = Tab.Loading ? "ring" : $"{Tab.Icon ?? App.Icons.For(Tab.Url)} {Tab.Pin?.Letter} {Theme.Dark}";
        if (drawn == icon) return;
        drawn = icon;
        mark.Child = Tab.Loading ? new ProgressRing { Width = 12, Height = 12, MinWidth = 0, MinHeight = 0, IsActive = true, Foreground = Theme.Muted }
            : App.Icons.Mark(Theme, Tab.Pin?.Home ?? Tab.Url, 16, Tab.Icon, Tab.Pin?.Letter);
    }

    protected override void Down() => Browser.Select(Tab);
    protected override void Middle() => Browser.Close(Tab);
    protected override MenuFlyout Menu() => Side.Window.Menus.For(Tab, () => _ = Side.Window.AskName("Rename Tab", Tab.Shown, name => Browser.Rename(Tab, name)));
}

/// A folder among the pinned rows.
internal sealed partial class Folder : ColumnItem
{
    private readonly Grid line = new() { ColumnDefinitions = { new() { Width = new(16) }, new() { Width = new(23) }, new() } };
    private readonly Border face = new() { CornerRadius = new(9), IsHitTestVisible = false };
    private readonly FrameworkElement chevron;
    private readonly Border symbol = new() { HorizontalAlignment = HorizontalAlignment.Left, Width = 15 };
    private readonly TextBlock title;

    public PinFolder Model { get; private set; }

    public static double Indent(int depth) => 14 * Math.Min(depth, 3) + 4 * Math.Clamp(depth - 3, 0, 3);

    public Folder(Sidebar side, PinFolder folder) : base(side)
    {
        Model = folder;
        Height = 32;
        chevron = Icons.Make("chevron.right", 8.5, Theme.Muted, 1.4);
        chevron.HorizontalAlignment = HorizontalAlignment.Left;
        chevron.RenderTransformOrigin = new(0.5, 0.5);
        title = Ui.Text("", 13, Theme.Title, medium: true);
        foreach (var (element, column) in new (FrameworkElement, int)[] { (chevron, 0), (symbol, 1), (title, 2) }) { SetColumn(element, column); line.Children.Add(element); }
        Children.Add(face);
        Children.Add(line);
    }

    public void Take(PinFolder folder, int depth)
    {
        Model = folder;
        line.Padding = new(10 + Indent(depth), 0, 10, 0);
        Paint();
    }

    public override void Paint()
    {
        if (Children.Count == 0) return;
        face.Background = Over ? Theme.Hover : Ui.Clear;
        title.Text = Model.Name;
        Ui.Fade(title, Over ? Theme.Ink : Theme.Title);
        chevron.RenderTransform = new RotateTransform { Angle = Model.Collapsed ? 0 : 90 };
        symbol.Child = Icons.Make("folder", 12, Theme.Muted, fill: !Model.Collapsed);
        AutomationProperties.SetName(this, Model.Name);
    }

    public override void Clicked() => Browser.EditFolder(Model with { Collapsed = !Model.Collapsed });
    public void Rename() => EditName(line, 2, Model.Name, name => Browser.RenameFolder(Model, name));
    protected override MenuFlyout Menu() => Side.Window.Menus.For(Model, Rename);
}

/// Squares in rows of up to four, as wide as there is room for.
internal sealed partial class SquaresPanel : Panel
{
    private const double Gap = 6, High = 32;

    private static (int Columns, int Rows) Shape(int count) { var rows = (count + 3) / 4; return (Math.Max(3, (count + rows - 1) / Math.Max(1, rows)), rows); }

    protected override Windows.Foundation.Size MeasureOverride(Windows.Foundation.Size room)
    {
        if (Children.Count == 0) return new(0, 0);
        var (columns, rows) = Shape(Children.Count);
        foreach (var child in Children) child.Measure(new((room.Width - Gap * (columns - 1)) / columns, High));
        return new(room.Width, rows * High + (rows - 1) * Gap);
    }

    protected override Windows.Foundation.Size ArrangeOverride(Windows.Foundation.Size size)
    {
        var (columns, _) = Shape(Children.Count);
        var width = (size.Width - Gap * (columns - 1)) / columns;
        for (var i = 0; i < Children.Count; i++) Children[i].Arrange(new(i % columns * (width + Gap), i / columns * (High + Gap), width, High));
        return size;
    }
}
