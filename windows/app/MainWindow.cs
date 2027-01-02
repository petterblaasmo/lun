using System.Globalization;
using System.Runtime.InteropServices;
using Microsoft.UI.Input;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Microsoft.Web.WebView2.Core;
using Windows.Foundation;
using Windows.System;
using Windows.UI.ViewManagement;

namespace Lun;

/// One window: the column, the pages beside it, and what lies over them.
internal sealed partial class MainWindow : Window
{
    private const double Inset = 8, Least = 120, Most = 440, Usual = 248;

    private readonly Grid root = new();
    private readonly GrainLayer grain = new(), columnGrain = new();
    private readonly Grid column = new() { HorizontalAlignment = HorizontalAlignment.Left };
    private readonly Canvas columnShadow;
    private readonly Handle handle = new() { Width = 10, HorizontalAlignment = HorizontalAlignment.Left, Background = Ui.Clear };
    private readonly Grid edge = new() { Width = 6, HorizontalAlignment = HorizontalAlignment.Left, Background = Ui.Clear };
    private readonly SoftButton unfold;
    /// What lies over the page: the new tab's card, or the search among tabs.
    private readonly Grid veil = new() { Visibility = Visibility.Collapsed, Background = Ui.Clear };
    private readonly Border cover = new() { BorderThickness = new(1) };
    private readonly Border drop = new() { IsHitTestVisible = false, Visibility = Visibility.Collapsed, CornerRadius = new(8), BorderThickness = new(1), HorizontalAlignment = HorizontalAlignment.Left, VerticalAlignment = VerticalAlignment.Top };
    /// The tab in the hand while it is over the page.
    private readonly Border ghost = new() { IsHitTestVisible = false, Visibility = Visibility.Collapsed, Height = 32, CornerRadius = new(10), BorderThickness = new(1), Padding = new(10, 0, 12, 0), HorizontalAlignment = HorizontalAlignment.Left, VerticalAlignment = VerticalAlignment.Top };
    private readonly UISettings system = new();
    private readonly DispatcherTimer leaving = new() { Interval = TimeSpan.FromMilliseconds(65) };
    private Omnibox? field;
    private FieldKind fieldKind;
    private bool wide, peeking, full, asked, wasFolded;
    private Tab? front;

    public Browser Browser { get; }
    public Theme Theme { get; } = new();
    public IconStore Icons => App.Icons;
    public Commands Commands { get; }
    public Menus Menus { get; }
    public Stage Stage { get; }
    public Sidebar Side { get; }
    public Switcher Switcher { get; }
    public string Region { get; } = RegionInfo.CurrentRegion.TwoLetterISORegionName.ToLowerInvariant();
    /// Windows' own buttons, when they are in its own corner, lie in a strip
    /// above the page.
    private bool InColumn => Browser.World.Prefs.ButtonsInColumn;
    private double Strip => InColumn ? Browser.Folded ? 0 : Inset : 32;
    public bool Edge => Browser.Folded || full;
    public double SideWidth => Math.Clamp(Browser.World.Prefs.SideWidth, Least, Most);
    public double Width => root.ActualWidth;
    public CoreWebView2? Web => Stage.Web(Browser.Active);
    public FrameworkElement Root => root;
    public FieldKind? OpenField => this.field is null ? null : fieldKind;
    public Omnibox? Field => this.field ?? Stage.BlankField;

    public MainWindow(Browser browser)
    {
        Browser = browser;
        Wear();
        Commands = new(this);
        Menus = new(this);
        Stage = new(this);
        Side = new(this);
        Switcher = new(this);
        columnShadow = Ui.Float(column, 10, Theme.Dark);
        columnShadow.Visibility = Visibility.Collapsed;
        columnShadow.HorizontalAlignment = HorizontalAlignment.Left;
        unfold = new(Theme, "sidebar.left", 12.5, "Show Sidebar (Ctrl+S)", () => Commands.Run("view.fold")) { HorizontalAlignment = HorizontalAlignment.Left, VerticalAlignment = VerticalAlignment.Top, Margin = new(8, 3, 0, 0) };
        column.Children.Add(columnGrain);
        column.Children.Add(Side);
        cover.Background = Theme.Cover;
        drop.Background = Theme.AccentWash;
        drop.BorderBrush = Theme.Accent;
        ghost.Background = Theme.Raised;
        ghost.BorderBrush = Theme.EdgeFloat;
        foreach (var layer in new UIElement[] { grain, unfold, Stage, edge, columnShadow, column, handle, drop, ghost, veil, Switcher }) root.Children.Add(layer);
        Content = root;

        Stand();
        Title = "Lun";
        AppWindow.TitleBar.ExtendsContentIntoTitleBar = true;
        if (AppWindow.Presenter is OverlappedPresenter presenter) (presenter.PreferredMinimumWidth, presenter.PreferredMinimumHeight) = (Real(640), Real(420));

        Browser.Changed += Lay;
        Browser.Told += tab => { Side.Told(tab); if (tab == Browser.Active) Title = tab.Shown; };
        Browser.Closes += Close;
        Browser.World.Changed += Worldly;
        system.ColorValuesChanged += Recoloured;
        root.SizeChanged += (_, _) => { Wear(); Lay(); };
        root.Loaded += (_, _) => { root.XamlRoot.Changed += (_, _) => Regions(); Lay(); FocusPage(); };
        root.PreviewKeyDown += (_, e) => e.Handled = Press(new(e.Key, Keys.Down(VirtualKey.Control), Keys.Down(VirtualKey.Shift), Keys.Down(VirtualKey.Menu)));
        root.PointerPressed += (_, e) =>
        {
            // The two buttons on the side of a mouse.
            var point = e.GetCurrentPoint(root).Properties;
            if (point.IsXButton1Pressed) Commands.Run("tabs.back"); else if (point.IsXButton2Pressed) Commands.Run("tabs.forward");
        };
        veil.PointerPressed += (_, e) => { if (ReferenceEquals(e.OriginalSource, veil) || ReferenceEquals(e.OriginalSource, cover)) Dismiss(); };
        AppWindow.Changed += (_, e) => { if (e.DidPositionChange || e.DidSizeChange) Remember(); };
        Resizes();
        Peeks();
    }

    // MARK: place on the screen

    private double Scale => root.XamlRoot?.RasterizationScale ?? GetDpiForWindow(WinRT.Interop.WindowNative.GetWindowHandle(this)) / 96.0;
    private int Real(double size) => (int)Math.Round(size * Scale);

    private void Stand()
    {
        var numbers = (Browser.Frame ?? "").Split(['{', '}', ',', ' '], StringSplitOptions.RemoveEmptyEntries);
        if (numbers.Length == 4 && numbers.Select(n => int.TryParse(n, out var v) ? v : -99999).ToArray() is [var x, var y, >= 200 and var w, >= 200 and var h] && x > -99999 && y > -99999)
        {
            // Back where it was, if that is still on a screen.
            var area = DisplayArea.GetFromRect(new(x, y, w, h), DisplayAreaFallback.Nearest).WorkArea;
            (w, h) = (Math.Min(w, area.Width), Math.Min(h, area.Height));
            AppWindow.MoveAndResize(new(Math.Clamp(x, area.X, area.X + area.Width - w), Math.Clamp(y, area.Y, area.Y + area.Height - h), w, h));
        }
        else
        {
            var area = DisplayArea.GetFromWindowId(AppWindow.Id, DisplayAreaFallback.Primary).WorkArea;
            var (width, height) = (Math.Min(Real(1180), area.Width), Math.Min(Real(780), area.Height));
            var step = App.Windows.Count % 6 * Real(24);
            AppWindow.MoveAndResize(new(area.X + Math.Min((area.Width - width) / 2 + step, area.Width - width), area.Y + Math.Min((area.Height - height) / 2 + step, area.Height - height), width, height));
        }
    }

    private void Remember()
    {
        if (full || AppWindow.Presenter is OverlappedPresenter { State: not OverlappedPresenterState.Restored }) return;
        var (at, size) = (AppWindow.Position, AppWindow.Size);
        Browser.Frame = $"{{{{{at.X}, {at.Y}}}, {{{size.Width}, {size.Height}}}}}";
        Browser.World.Soon();
    }

    /// What the window is dragged by: the strip, and the top of the column
    /// between its buttons. Over a page with no strip, its topmost edge.
    private void Regions()
    {
        if (root.XamlRoot is null) return;
        List<Windows.Graphics.RectInt32> rects = [];
        void Add(double x, double y, double w, double h) { if (w > 0) rects.Add(new(Real(x), Real(y), Real(w), Real(h))); }
        var buttons = AppWindow.TitleBar.RightInset / Scale;
        if (!full)
        {
            var from = Browser.Folded ? peeking ? SideWidth + 8 : InColumn ? 0 : 42 : SideWidth;
            Add(from, 0, Width - from - buttons, Math.Max(Strip, 10));
            var taken = (InColumn ? 88 + 26 : 64) + 8;
            if (!Browser.Folded || peeking) Add(taken + (peeking ? 8 : 0), 0, SideWidth - taken - 100, 46);
        }
        InputNonClientPointerSource.GetForWindowId(AppWindow.Id).SetRegionRects(NonClientRegionKind.Caption, [.. rects]);
    }

    // MARK: colours

    private bool SystemDark => system.GetColorValue(UIColorType.Background).R < 128;
    private void Recoloured(UISettings from, object e) => DispatcherQueue.TryEnqueue(Wear);

    public void Wear()
    {
        var dark = (Browser.Space.Appearance ?? "auto") switch { "light" => false, "dark" => true, _ => Browser.World.Prefs.Look switch { "light" => false, "dark" => true, _ => SystemDark } };
        root.RequestedTheme = dark ? ElementTheme.Dark : ElementTheme.Light;
        Theme.Wear(Browser.Space, dark, new(root.ActualWidth, root.ActualHeight));
        root.Background = Theme.Frame;
        if (peeking) column.Background = Theme.Frame;
        grain.Lay(Browser.Space, dark, root.ActualWidth, root.ActualHeight, Scale);
        columnGrain.Lay(Browser.Space, dark, SideWidth, root.ActualHeight, Scale);
        var bar = AppWindow.TitleBar;
        // No height is no buttons of Windows' own.
        var high = InColumn ? TitleBarHeightOption.Collapsed : TitleBarHeightOption.Standard;
        if (bar.ExtendsContentIntoTitleBar && bar.PreferredHeightOption != high) bar.PreferredHeightOption = high;
        bar.ButtonBackgroundColor = bar.ButtonInactiveBackgroundColor = Microsoft.UI.Colors.Transparent;
        bar.ButtonForegroundColor = bar.ButtonHoverForegroundColor = bar.ButtonPressedForegroundColor = Theme.Ink.Color;
        bar.ButtonInactiveForegroundColor = Theme.Muted.Color;
        bar.ButtonHoverBackgroundColor = Theme.Wash.Color;
        bar.ButtonPressedBackgroundColor = Theme.Tile.Color;
    }

    private void Worldly() { Wear(); Lay(); }

    // MARK: layout

    public void Lay()
    {
        if (root.XamlRoot is null) return;
        var folded = Browser.Folded;
        if (folded != wasFolded) Swing(folded);
        wasFolded = folded;
        if (!folded) peeking = false;
        var shown = !full && (!folded || peeking);
        Stage.Margin = full ? new(0) : folded ? new(0, Strip, 0, 0) : new(SideWidth, Strip, Inset, Inset);
        column.Width = SideWidth;
        column.Visibility = shown ? Visibility.Visible : Visibility.Collapsed;
        column.Margin = peeking ? new(8) : new(0);
        column.Background = peeking ? Theme.Frame : null;
        column.CornerRadius = new(peeking ? 10 : 0);
        column.BorderThickness = new(peeking ? 1 : 0);
        column.BorderBrush = Theme.EdgeFloat;
        columnShadow.Visibility = peeking ? Visibility.Visible : Visibility.Collapsed;
        columnShadow.Margin = column.Margin;
        columnShadow.Width = SideWidth;
        edge.Visibility = folded && !full && !peeking ? Visibility.Visible : Visibility.Collapsed;
        columnGrain.Visibility = columnShadow.Visibility;
        unfold.Visibility = folded && !full && !InColumn ? Visibility.Visible : Visibility.Collapsed;
        handle.Visibility = !folded && !full ? Visibility.Visible : Visibility.Collapsed;
        handle.Margin = new(SideWidth - 5, 48, 0, 0);
        Side.Lay();
        Stage.Lay();
        PlaceField();
        Regions();
        if (Browser.Active is not { } tab) return;
        Title = tab.Shown;
        Moved(tab);
        if (front == tab) return;
        // Another tab in front: what lay over the one before goes, and the
        // keys are the page's.
        var first = front is null;
        front = tab;
        Wear();
        if (field is not null) { Close(field: true); }
        if (!first) DispatcherQueue.TryEnqueue(FocusPage);
    }

    /// The column going or coming, the page moving over with it.
    private void Swing(bool folded)
    {
        if (full) return;
        Ui.SlideFrom(Stage, folded ? SideWidth : -SideWidth, 0, 160);
        if (!folded && !peeking) Ui.SlideFrom(column, -SideWidth, 0, 160);
    }

    public void Fold() { peeking = false; Browser.Fold(); }

    public void Moved(Tab tab) { if (tab == Browser.Active) Side.Moves(Web?.CanGoBack == true, Web?.CanGoForward == true); }

    public void ToggleFullScreen() { asked = !full; FullScreen(!full); }

    /// Asked for by the page or by F11. A page that lets go of it leaves it
    /// on if it was on before.
    public void FullScreen(bool on)
    {
        if (!on && asked) return;
        if (full == on) return;
        full = on;
        AppWindow.SetPresenter(on ? AppWindowPresenterKind.FullScreen : AppWindowPresenterKind.Default);
        Lay();
    }

    private void Resizes()
    {
        double? from = null;
        double width = 0;
        handle.PointerPressed += (_, e) => { if (e.GetCurrentPoint(root).Properties.IsLeftButtonPressed && handle.CapturePointer(e.Pointer)) (from, width) = (e.GetCurrentPoint(root).Position.X, SideWidth); };
        handle.PointerMoved += (_, e) =>
        {
            if (from is not { } start) return;
            var now = Math.Clamp(width + e.GetCurrentPoint(root).Position.X - start, Least, Most);
            Browser.World.Prefs.SideWidth = Math.Round(Math.Abs(now - Usual) <= 5 ? Usual : now);
        };
        handle.PointerReleased += (_, e) => { from = null; handle.ReleasePointerCapture(e.Pointer); };
        handle.PointerCaptureLost += (_, _) => from = null;
        handle.DoubleTapped += (_, _) => Browser.World.Prefs.SideWidth = Usual;
    }

    private void Peeks()
    {
        var inside = false;
        edge.PointerEntered += (_, _) => Peek(true);
        column.PointerEntered += (_, _) => { inside = true; leaving.Stop(); };
        column.PointerExited += (_, _) => { inside = false; if (peeking) leaving.Start(); };
        leaving.Tick += (_, _) =>
        {
            // A menu from the column, a name being written or a tab being
            // carried keeps it out.
            if (inside || Side.Carrying || field is not null || VisualTreeHelper.GetOpenPopupsForXamlRoot(root.XamlRoot).Count > 0) { if (inside) leaving.Stop(); return; }
            leaving.Stop();
            Peek(false);
        };
    }

    public void Peek(bool on)
    {
        if (!Browser.Folded || peeking == on) return;
        peeking = on;
        Lay();
        if (on) Ui.SlideFrom(column, -SideWidth - 16, 0, 160);
    }

    // MARK: fields over the page

    public void NewTab()
    {
        if (Browser.Active is { IsBlank: true }) { Stage.BlankField?.Box.Focus(FocusState.Programmatic); return; }
        if (!Browser.World.Prefs.FloatingNewTab) { Browser.OpenBlank(); return; }
        if (OpenField == FieldKind.Launch) Dismiss(); else Show(FieldKind.Launch);
    }

    public void SearchTabs() { if (OpenField == FieldKind.Tabs) Dismiss(); else Show(FieldKind.Tabs); }

    public void EditAddress()
    {
        if (Browser.Active is not { } tab) return;
        if (tab.IsBlank) { Stage.BlankField?.Box.Focus(FocusState.Programmatic); Stage.BlankField?.Box.SelectAll(); return; }
        // A page of results is edited as the words that were searched for.
        Show(FieldKind.Line, Engine.Words(tab.Url) ?? tab.Url);
    }

    private void Show(FieldKind kind, string text = "")
    {
        Close(field: true);
        fieldKind = kind;
        wide = kind != FieldKind.Line;
        field = new Omnibox(this, kind, text) { HorizontalAlignment = HorizontalAlignment.Left, VerticalAlignment = VerticalAlignment.Top };
        var radius = kind == FieldKind.Line ? 16 : 20;
        var shadow = Ui.Float(field, radius, Theme.Dark);
        shadow.HorizontalAlignment = HorizontalAlignment.Left;
        shadow.VerticalAlignment = VerticalAlignment.Top;
        if (kind != FieldKind.Line) veil.Children.Add(cover);
        veil.Children.Add(shadow);
        veil.Children.Add(field);
        veil.Visibility = Visibility.Visible;
        PlaceField();
        if (kind != FieldKind.Line) field.Loaded += (s, _) => Ui.Arrive((UIElement)s);
    }

    private void PlaceField()
    {
        if (field is null) return;
        var page = Stage.Margin;
        Point at;
        double width;
        if (fieldKind == FieldKind.Line && column.Visibility == Visibility.Visible)
        {
            var line = Side.AddressPlace;
            at = line.TransformToVisual(root).TransformPoint(new(0, 0));
            width = wide ? Math.Min(Math.Clamp(1.5 * line.ActualWidth, 320, 560), Width - at.X - 8) : line.ActualWidth;
        }
        else
        {
            var (w, h) = (Width - page.Left - page.Right, root.ActualHeight - page.Top - page.Bottom);
            (width, var top) = Stage.CardPlace(w, h);
            at = new(page.Left + (w - width) / 2, page.Top + top);
        }
        field.Width = width;
        field.Margin = new(Math.Round(at.X), Math.Round(at.Y), 0, 0);
        if (veil.Children[^2] is Canvas shadow) shadow.Margin = field.Margin;
    }

    /// The address being edited has something to list, or nothing.
    public void Widen(bool on) { if (wide == on) return; wide = on; PlaceField(); }

    public void Dismiss(FieldKind kind) { if (kind != FieldKind.Blank) Dismiss(); else if (Browser.Row.Tabs.Exists(t => t.Awake)) Browser.Close(Browser.Active!); }
    public void Dismiss() { if (field is null) return; Close(field: true); FocusPage(); }

    private void Close(bool field)
    {
        this.field = null;
        veil.Children.Clear();
        veil.Visibility = Visibility.Collapsed;
    }

    public void Go(string url, FieldKind kind, bool behind)
    {
        var tab = Browser.Active;
        if (kind == FieldKind.Tabs) return;
        Dismiss();
        if (behind) { Browser.Open(url, Place.AfterCurrent, front: false); return; }
        if (kind == FieldKind.Launch && tab is { IsBlank: false }) Browser.Open(url); else if (tab is not null) Browser.Go(tab, url);
        FocusPage();
    }

    public void FocusPage()
    {
        if (field is not null || Browser.Active is not { } tab) return;
        if (tab.IsBlank) Stage.BlankField?.Box.Focus(FocusState.Programmatic); else Stage.Focus(tab);
    }

    // MARK: keys

    private static readonly Dictionary<VirtualKey, int> Moves = new() { [VirtualKey.Left] = -1, [VirtualKey.Right] = 1, [VirtualKey.Up] = -5, [VirtualKey.Down] = 5 };

    public bool Wants(Chord chord) => Commands.Has(chord) || Switcher.IsOpen && (chord.Key is VirtualKey.Escape or VirtualKey.Enter || Moves.ContainsKey(chord.Key));

    public bool Press(Chord chord)
    {
        if (!Switcher.IsOpen) return Commands.Take(chord);
        if (chord.Key is VirtualKey.Escape or VirtualKey.Enter) Switcher.End(chord.Key == VirtualKey.Enter);
        else if (Moves.TryGetValue(chord.Key, out var by)) Switcher.Move(by);
        else return Commands.Take(chord);
        return true;
    }

    public void Mute(Tab tab)
    {
        if (Stage.Web(tab) is { } web) web.IsMuted = !tab.Muted; else Browser.Look(tab, muted: !tab.Muted);
    }

    // MARK: a tab carried over the page

    /// Where a tab let go here would lie in a split, shown while it is held.
    public Action? DropOnPage(Tab tab, Point at)
    {
        if (Stage.PageAt(at) is not { } page || page.Tab == tab || tab.IsBlank) return null;
        var (w, h) = (page.At.Width, page.At.Height);
        var (x, y) = (at.X - page.At.X, at.Y - page.At.Y);
        var (side, end) = (Math.Min(w / 2, Math.Max(120, w * 0.24)), Math.Min(h / 2, Math.Max(64, h * 0.18)));
        if (Browser.Row.SplitOf(page.Tab) is { IsFull: true }) return null;
        Edge? edge = x < side ? Lun.Edge.Left : x > w - side ? Lun.Edge.Right : y < end ? Lun.Edge.Top : y > h - end ? Lun.Edge.Bottom : null;
        if (edge is not { } put) return null;
        var half = put switch
        {
            Lun.Edge.Left => new Rect(page.At.X, page.At.Y, w / 2, h),
            Lun.Edge.Right => new Rect(page.At.X + w / 2, page.At.Y, w / 2, h),
            Lun.Edge.Top => new Rect(page.At.X, page.At.Y, w, h / 2),
            _ => new Rect(page.At.X, page.At.Y + h / 2, w, h / 2),
        };
        ShowDrop(half);
        return () => Browser.SplitWith(tab, page.Tab, put);
    }

    public void ShowGhost(Tab? tab, Point at = default)
    {
        ghost.Visibility = tab is null ? Visibility.Collapsed : Visibility.Visible;
        if (tab is null) { ghost.Child = null; return; }
        if (ghost.Child is null)
        {
            var title = Ui.Text(tab.Shown, 13, Theme.Ink, medium: true);
            title.MaxWidth = 180;
            title.TextTrimming = TextTrimming.CharacterEllipsis;
            ghost.Child = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8, Children = { Icons.Mark(Theme, tab.Url, 16, tab.Icon), title } };
        }
        ghost.Margin = new(Math.Max(0, at.X - 16), Math.Max(0, at.Y - 16), 0, 0);
    }

    public void ShowDrop(Rect? at)
    {
        drop.Visibility = at is null ? Visibility.Collapsed : Visibility.Visible;
        if (at is not { } r) return;
        drop.Margin = new(Stage.Margin.Left + r.X + 8, Stage.Margin.Top + r.Y + 8, 0, 0);
        (drop.Width, drop.Height) = (Math.Max(0, r.Width - 16), Math.Max(0, r.Height - 16));
    }

    // MARK: questions

    public void ShowSync() { if (Browser.Folded && !peeking) Peek(true); Side.ShowSync(); }
    public void AskForSpace() { if (Browser.Folded && !peeking) Peek(true); Side.AskForSpace(); }

    public void ChooseColour()
    {
        var flyout = new Flyout { Content = new LookPicker(this, Browser.Space), Placement = Microsoft.UI.Xaml.Controls.Primitives.FlyoutPlacementMode.Top };
        flyout.ShowAt(Side.Foot);
    }

    private ContentDialog Question(string title, object content, string yes) => new()
    {
        Title = title, Content = content, PrimaryButtonText = yes, CloseButtonText = "Cancel", DefaultButton = ContentDialogButton.Primary, XamlRoot = root.XamlRoot, RequestedTheme = root.RequestedTheme,
    };

    public async Task AskName(string title, string name, Action<string> done)
    {
        var box = new TextBox { Text = name };
        AutomationProperties.SetName(box, title);
        box.Loaded += (_, _) => box.SelectAll();
        if (await Question(title, box, "Rename").ShowAsync() == ContentDialogResult.Primary) done(box.Text);
    }

    public async Task Sure(string title, string detail, string yes, Action done)
    {
        if (await Question(title, new TextBlock { Text = detail, TextWrapping = TextWrapping.Wrap }, yes).ShowAsync() == ContentDialogResult.Primary) done();
    }

    public void DeleteSpace(Space space)
    {
        Browser.World.DeleteSpace(space);
    }

    public void End()
    {
        Browser.World.Changed -= Worldly;
        system.ColorValuesChanged -= Recoloured;
        Stage.End();
    }

    /// The edge of the column, with the pointer that says it moves.
    private sealed partial class Handle : Grid { public Handle() => ProtectedCursor = InputSystemCursor.Create(InputSystemCursorShape.SizeWestEast); }

    [LibraryImport("user32")]
    private static partial uint GetDpiForWindow(nint window);
}
