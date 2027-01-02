using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.Web.WebView2.Core;
using Windows.Foundation;
using Windows.Storage.Streams;
using Windows.System;

namespace Lun;

/// One tab's page in its card. The web view is made the first time the page
/// is needed and goes when the tab does.
internal sealed partial class PageCard : Grid
{
    private readonly Stage stage;
    private readonly Browser browser;
    private bool behindNext;
    private DateTime behindAt;

    public Tab Tab { get; }
    public WebView2 View { get; } = new();
    public Task Ready { get; }

    public PageCard(Stage stage, Tab tab)
    {
        (this.stage, Tab, browser) = (stage, tab, stage.Window.Browser);
        Background = stage.Window.Theme.Ground;
        BorderBrush = stage.Window.Theme.PaneEdge;
        BorderThickness = new(1);
        CornerRadius = new(8);
        Children.Add(View);
        Ready = Start();
        View.GotFocus += (_, _) => { if (browser.Active != tab && browser.ActiveSplit?.Tabs.Contains(tab) == true) browser.Select(tab); };
    }

    public static string Profile(Guid space) => "space-" + space.ToString("N");
    /// How it looked when it was last in front, for the switcher.
    public Microsoft.UI.Xaml.Media.Imaging.BitmapImage? Picture { get; private set; }

    public async Task Look()
    {
        if (View.CoreWebView2 is not { } web || Visibility != Visibility.Visible) return;
        try
        {
            using var stream = new InMemoryRandomAccessStream();
            await web.CapturePreviewAsync(CoreWebView2CapturePreviewImageFormat.Jpeg, stream);
            stream.Seek(0);
            var picture = new Microsoft.UI.Xaml.Media.Imaging.BitmapImage { DecodePixelWidth = 352 };
            await picture.SetSourceAsync(stream);
            Picture = picture;
        }
        catch (Exception e) { Log.Write($"picture: {e.Message}"); }
    }

    private async Task Start()
    {
        var window = stage.Window;
        var engine = await App.Engine();
        var options = engine.CreateCoreWebView2ControllerOptions();
        // A space with sign-ins of its own has a profile of its own.
        if (!browser.World.SharesSignIns(browser.Space)) options.ProfileName = Profile(browser.Space.Id);
        await View.EnsureCoreWebView2Async(engine, options);
        var web = View.CoreWebView2;
        web.Profile.PreferredColorScheme = window.Theme.Dark ? CoreWebView2PreferredColorScheme.Dark : CoreWebView2PreferredColorScheme.Light;
        web.DocumentTitleChanged += (_, _) => browser.Titled(Tab, web.DocumentTitle);
        web.SourceChanged += (_, _) => browser.Arrived(Tab, web.Source);
        web.HistoryChanged += (_, _) => window.Moved(Tab);
        web.NavigationStarting += (_, e) =>
        {
            if (!e.IsUserInitiated) visit = null; else Saw();
            if (App.Cloud?.Takes(Tab, e.Uri) == true) e.Cancel = true; else browser.Look(Tab, loading: true);
        };
        web.NavigationCompleted += (_, e) => { browser.Look(Tab, loading: false); if (e.IsSuccess) Seen(); stage.Soon(this); };
        web.IsDocumentPlayingAudioChanged += (_, _) => browser.Look(Tab, playing: web.IsDocumentPlayingAudio);
        web.IsMutedChanged += (_, _) => browser.Look(Tab, muted: web.IsMuted);
        web.FaviconChanged += async (_, _) => await TakeIcon(web);
        web.WindowCloseRequested += (_, _) => browser.ClosesItself(Tab);
        web.ProcessFailed += (_, e) =>
        {
            Log.Write($"page: {e.ProcessFailedKind} {e.Reason}");
            if (e.ProcessFailedKind == CoreWebView2ProcessFailedKind.RenderProcessExited) browser.Ended([Tab]);
        };
        web.ContainsFullScreenElementChanged += (_, _) => window.FullScreen(web.ContainsFullScreenElement);
        web.NewWindowRequested += NewWindow;
        web.WebMessageReceived += (_, e) => { if (e.TryGetWebMessageAsString() == Behind) { behindNext = true; behindAt = DateTime.UtcNow; } };
        // Which button or key a link was clicked with isn't said with the
        // window it asks for, so the page says it first.
        await web.AddScriptToExecuteOnDocumentCreatedAsync($$"""
            for (const kind of ["click", "auxclick"]) addEventListener(kind, (e) => {
              if (e.isTrusted && !e.shiftKey && (e.button === 1 || (kind === "click" && e.ctrlKey)) && e.composedPath().some((n) => n.href)) chrome.webview?.postMessage("{{Behind}}");
            }, true);
            """);
        if (Tab.Muted) web.IsMuted = true;
    }

    private sealed record Visit(string Url, string Title);
    private Visit? visit;

    /// Been to, unless it only sends the reader on, which it does at once.
    private async void Seen()
    {
        var mine = visit = new(Tab.Url, Tab.Title);
        await Task.Delay(1000);
        if (visit == mine) Saw();
    }

    private void Saw()
    {
        if (visit is not { } been) return;
        visit = null;
        browser.Finished(been.Url, Tab.Url == been.Url ? Tab.Title : been.Title);
    }

    private const string Behind = "lun:behind";

    private async void NewWindow(CoreWebView2 from, CoreWebView2NewWindowRequestedEventArgs e)
    {
        var wait = e.GetDeferral();
        try
        {
            var behind = behindNext && DateTime.UtcNow - behindAt < TimeSpan.FromSeconds(1);
            behindNext = false;
            var tab = browser.Open(e.Uri, e.IsUserInitiated ? Place.AfterSource : Place.End, front: !behind, Tab, adopted: true);
            var card = stage.Card(tab);
            await card.Ready;
            // Tied to the page that asked, which signing in needs.
            e.NewWindow = card.View.CoreWebView2;
            e.Handled = true;
        }
        catch (Exception error) { Log.Write($"new window: {error}"); }
        finally { wait.Complete(); }
    }

    private async Task TakeIcon(CoreWebView2 web)
    {
        try
        {
            var url = web.Source;
            if (!Address.IsWeb(url) || web.FaviconUri.Length == 0) return;
            using var stream = await web.GetFaviconAsync(CoreWebView2FaviconImageFormat.Png);
            if (stream is null || stream.Size < 60) return;
            var bytes = new byte[stream.Size];
            using var reader = new DataReader(stream.GetInputStreamAt(0));
            await reader.LoadAsync((uint)stream.Size);
            reader.ReadBytes(bytes);
            browser.Look(Tab, icon: App.Icons.Keep(url, bytes));
        }
        catch (Exception e) { Log.Write($"icon: {e.Message}"); }
    }

    public async void Go(string url)
    {
        Saw();
        browser.Look(Tab, loading: true);
        try { await Ready; View.CoreWebView2.Navigate(url); }
        catch (ArgumentException) { browser.Look(Tab, loading: false); }
        catch (Exception e) { Log.Write($"go: {e}"); }
    }

    public void End() { Saw(); try { View.Close(); } catch (Exception e) { Log.Write($"end: {e.Message}"); } }
}

/// Where the pages are: one, or the pages of a split with a gap between.
internal sealed partial class Stage : Canvas
{
    private const double Gap = 7, LeastWide = 250, LeastHigh = 160;

    private readonly Dictionary<Tab, PageCard> cards = [];
    private readonly Grid blank;
    private readonly List<Grid> dividers = [];
    private Omnibox? field;
    private Tab? fieldOf;

    public MainWindow Window { get; }
    public Omnibox? BlankField => this.field;

    public Stage(MainWindow window)
    {
        Window = window;
        blank = new() { Background = window.Theme.Blank, BorderBrush = window.Theme.PaneEdge, BorderThickness = new(1), CornerRadius = new(8), Visibility = Visibility.Collapsed };
        Children.Add(blank);
        SizeChanged += (_, _) => Lay();
        window.Browser.Goes += tab => Card(tab).Go(tab.Url);
        // What was in front as the window was made was asked for before there
        // was anyone to hear it.
        foreach (var tab in window.Browser.Row.Tabs.Where(t => t.Awake && !t.IsBlank)) Card(tab).Go(tab.Url);
        window.Browser.Dropped += tab => { if (cards.Remove(tab, out var card)) { Children.Remove(card); card.End(); } };
        window.Theme.Changed += () =>
        {
            foreach (var card in cards.Values)
                if (card.View.CoreWebView2 is { } web) web.Profile.PreferredColorScheme = window.Theme.Dark ? CoreWebView2PreferredColorScheme.Dark : CoreWebView2PreferredColorScheme.Light;
        };
    }

    /// The engine ended, and every page's view with it: new ones are made.
    public void EngineEnded()
    {
        var gone = cards.Keys.ToList();
        foreach (var card in cards.Values) { Children.Remove(card); card.End(); }
        cards.Clear();
        Window.Browser.Ended(gone);
        Lay();
    }

    public PageCard Card(Tab tab)
    {
        if (cards.TryGetValue(tab, out var card)) return card;
        card = new(this, tab);
        cards[tab] = card;
        Children.Insert(0, card);
        return card;
    }

    /// Its picture once it has had a moment to draw.
    public async void Soon(PageCard card) { await Task.Delay(700); await card.Look(); }
    public Microsoft.UI.Xaml.Media.ImageSource? Picture(Tab tab) => cards.GetValueOrDefault(tab)?.Picture;

    /// The page drawn at a place, for what is let go on it.
    public (Tab Tab, Rect At)? PageAt(Point at)
    {
        foreach (var tab in Window.Browser.ActiveSplit?.Tabs ?? (Window.Browser.Active is { } one ? [one] : []))
        {
            FrameworkElement? card = tab.IsBlank ? blank : cards.GetValueOrDefault(tab);
            if (card is not { Visibility: Visibility.Visible }) continue;
            var rect = new Rect(GetLeft(card), GetTop(card), card.Width, card.Height);
            if (rect.Contains(at)) return (tab, rect);
        }
        return null;
    }

    public CoreWebView2? Web(Tab? tab) => tab is not null && cards.TryGetValue(tab, out var card) ? card.View.CoreWebView2 : null;
    public void Focus(Tab? tab) { if (tab is not null && cards.TryGetValue(tab, out var card)) card.View.Focus(FocusState.Programmatic); }

    private static void Put(FrameworkElement element, Rect at)
    {
        SetLeft(element, at.X);
        SetTop(element, at.Y);
        element.Width = Math.Max(0, at.Width);
        element.Height = Math.Max(0, at.Height);
        element.Visibility = Visibility.Visible;
    }

    public void Lay()
    {
        var (browser, whole) = (Window.Browser, new Rect(0, 0, ActualWidth, ActualHeight));
        var split = browser.ActiveSplit;
        var pages = split?.Tabs ?? (browser.Active is { } one ? [one] : []);
        // No room for them all: the one in use has it.
        if (split is not null && (split.Vertical ? whole.Height < LeastHigh * pages.Count : whole.Width < LeastWide * pages.Count)) { pages = [browser.Active!]; split = null; }
        foreach (var (tab, card) in cards) if (!pages.Contains(tab)) card.Visibility = Visibility.Collapsed;
        var empty = false;
        double from = 0, room = (split?.Vertical == true ? whole.Height : whole.Width) - Gap * (pages.Count - 1);
        for (var i = 0; i < pages.Count; i++)
        {
            var size = split is null ? room : Math.Round(room * split.Sizes[i]);
            if (split is not null && i == pages.Count - 1) size = room + Gap * i - from;
            var at = split?.Vertical == true ? new Rect(0, from, whole.Width, size) : new Rect(from, 0, size, whole.Height);
            if (pages[i].IsBlank) { empty = true; Put(blank, at); ShowField(pages[i]); }
            else if (cards.TryGetValue(pages[i], out var card)) { if (card.Visibility == Visibility.Collapsed) Soon(card); Put(card, at); }
            from += size + Gap;
            if (i < pages.Count - 1) Put(Divider(i), split!.Vertical ? new(0, from - Gap, whole.Width, Gap) : new(from - Gap, 0, Gap, whole.Height));
        }
        if (!empty) { blank.Visibility = Visibility.Collapsed; blank.Children.Clear(); field = null; fieldOf = null; }
        for (var i = Math.Max(0, pages.Count - 1); i < dividers.Count; i++) dividers[i].Visibility = Visibility.Collapsed;
        foreach (var card in cards.Values) card.CornerRadius = new(Window.Edge ? 0 : 8);
    }

    private void ShowField(Tab tab)
    {
        if (fieldOf != tab)
        {
            fieldOf = tab;
            blank.Children.Clear();
            field = new Omnibox(Window, FieldKind.Blank, tab.Draft) { HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Top };
            var shadow = Ui.Float(field, 20, Window.Theme.Dark);
            shadow.HorizontalAlignment = HorizontalAlignment.Center;
            shadow.VerticalAlignment = VerticalAlignment.Top;
            field.SizeChanged += (_, _) => (shadow.Width, shadow.Height) = (field.ActualWidth, field.ActualHeight);
            blank.Children.Add(shadow);
            blank.Children.Add(field);
        }
        var (w, top) = CardPlace(blank.Width, blank.Height);
        field!.Width = w;
        field.Margin = new(0, top, 0, 0);
        ((FrameworkElement)blank.Children[0]).Margin = field.Margin;
    }

    /// Where the new tab's card is over a page this big.
    public static (double Width, double Top) CardPlace(double width, double height) => (Math.Max(0, Math.Min(640, width - 28)), Math.Max(20, Math.Min(height * 0.24, height - 320)));

    private Grid Divider(int index)
    {
        if (index < dividers.Count) return dividers[index];
        var theme = Window.Theme;
        var pill = new Border { Width = 4, Height = 28, CornerRadius = new(2), Background = theme.Faint, Opacity = 0, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };
        var divider = new Grid { Background = Ui.Clear, Children = { pill } };
        Point? last = null;
        bool Vertical() => Window.Browser.ActiveSplit?.Vertical == true;
        void Light(bool on)
        {
            pill.Opacity = on ? 1 : 0;
            pill.Background = last is null ? theme.Faint : theme.Muted;
            (pill.Width, pill.Height) = Vertical() ? (last is null ? 28 : 40, 4) : (4, last is null ? 28 : 40);
        }
        divider.PointerEntered += (_, _) => { ProtectedCursor = Microsoft.UI.Input.InputSystemCursor.Create(Vertical() ? Microsoft.UI.Input.InputSystemCursorShape.SizeNorthSouth : Microsoft.UI.Input.InputSystemCursorShape.SizeWestEast); Light(true); };
        divider.PointerExited += (_, _) => { if (last is null) { ProtectedCursor = null; Light(false); } };
        divider.PointerPressed += (_, e) => { if (e.GetCurrentPoint(this).Properties.IsLeftButtonPressed && divider.CapturePointer(e.Pointer)) { last = e.GetCurrentPoint(this).Position; Light(true); } };
        divider.PointerMoved += (_, e) =>
        {
            if (last is not { } before || Window.Browser.ActiveSplit is not { } split) return;
            var now = e.GetCurrentPoint(this).Position;
            var (by, room) = split.Vertical ? (now.Y - before.Y, ActualHeight) : (now.X - before.X, ActualWidth);
            last = now;
            Window.Browser.DragSplit(index, by / Math.Max(1, room - Gap * (split.Tabs.Count - 1)));
        };
        void Drop() { last = null; Light(false); }
        divider.PointerReleased += (_, e) => { divider.ReleasePointerCapture(e.Pointer); Drop(); };
        divider.PointerCaptureLost += (_, _) => Drop();
        divider.DoubleTapped += (_, _) => Window.Browser.EvenSplit();
        divider.RightTapped += (_, e) =>
        {
            var browser = Window.Browser;
            var menu = new MenuFlyout { Items = {
                Ui.Item("Swap Pages", browser.SwapSplit), Ui.Item("Rotate", browser.RotateSplit), Ui.Item("Even Out", browser.EvenSplit), new MenuFlyoutSeparator(),
                Ui.Item("Separate", browser.Separate), Ui.Item(browser.ActiveSplit?.Tabs.Count > 2 ? "Close All" : "Close Both", () => browser.CloseAll([.. browser.ActiveSplit!.Tabs])) } };
            menu.ShowAt(divider, e.GetPosition(divider));
        };
        dividers.Add(divider);
        Children.Add(divider);
        return divider;
    }

    public void End() { foreach (var card in cards.Values) card.End(); cards.Clear(); }
}
