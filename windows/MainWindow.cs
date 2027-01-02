using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using Microsoft.Web.WebView2.Core;
using Windows.Foundation;
using Windows.System;

namespace LunTest;

internal sealed class Tab
{
    public required int Id;
    public required WebView2 View;
    public required ListViewItem Row;
}

/// A sidebar with an address field, extension buttons and tabs, and the page
/// beside it. Just enough to find out what WebView2 can carry.
internal sealed partial class MainWindow : Window
{
    private static readonly (string Id, string What)[] Offered =
    [
        ("aeblfdkhhhdcdjpifhhbdiojplfjncoa", "1Password"),
        ("nngceckbapebfimnlniiiahkandclblb", "Bitwarden"),
    ];

    private readonly Grid stage = new();
    private readonly TextBox address = new() { PlaceholderText = "Search or type an address" };
    private readonly StackPanel buttons = new() { Orientation = Orientation.Horizontal, Spacing = 4 };
    private readonly ListView rows = new() { SelectionMode = ListViewSelectionMode.Single };
    private readonly TextBlock note = new() { TextWrapping = TextWrapping.Wrap, FontSize = 12 };
    private readonly Dictionary<string, (string Name, string? Popup)> extensions = [];
    /// The port a check drives the engine through; none when somebody uses it.
    private readonly int? bench;
    private int lastId;

    public List<Tab> Tabs { get; } = [];
    public CoreWebView2Environment? Engine { get; private set; }
    public Blocker.Report? Lists { get; private set; }
    public Popup? OpenPopup { get; private set; }
    public Tab? Selected => Tabs.Find(t => ReferenceEquals(t.Row, rows.SelectedItem));
    public IEnumerable<object> Extensions => extensions.Select(e => new { id = e.Key, name = e.Value.Name, popup = e.Value.Popup });

    public MainWindow(int? bench)
    {
        this.bench = bench;
        Paths.Use(bench);
        Title = "Lun test";
        AppWindow.Resize(new(1280, 820));

        var side = new StackPanel { Width = 248, Padding = new(10), Spacing = 8 };
        var moves = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 2 };
        moves.Children.Add(Quiet("\uE72B", "Back", () => Selected?.View.GoBack()));
        moves.Children.Add(Quiet("\uE72A", "Forward", () => Selected?.View.GoForward()));
        moves.Children.Add(Quiet("\uE72C", "Reload", () => Selected?.View.Reload()));
        moves.Children.Add(Quiet("\uE710", "New tab", () => _ = Open("about:blank")));
        side.Children.Add(moves);
        side.Children.Add(address);
        side.Children.Add(buttons);
        side.Children.Add(rows);
        side.Children.Add(note);
        note.Foreground = (Brush)Application.Current.Resources["LunMuted"];

        var card = new Border
        {
            CornerRadius = new(8), BorderThickness = new(1), Margin = new(0, 8, 8, 8), Child = stage,
            Background = (Brush)Application.Current.Resources["LunGround"],
            BorderBrush = (Brush)Application.Current.Resources["LunHairline"],
        };
        var root = new Grid { Background = (Brush)Application.Current.Resources["LunFrame"] };
        root.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        root.ColumnDefinitions.Add(new());
        Grid.SetColumn(card, 1);
        root.Children.Add(side);
        root.Children.Add(card);
        Content = root;

        address.KeyDown += (_, e) => { if (e.Key == VirtualKey.Enter) Go(address.Text); };
        rows.SelectionChanged += (_, _) => Show();
        root.Loaded += async (_, _) =>
        {
            try { await Start(); }
            catch (Exception e) { Log.Write($"start: {e}"); note.Text = e.Message; }
        };
    }

    private async Task Start()
    {
        var options = new CoreWebView2EnvironmentOptions { AreBrowserExtensionsEnabled = true };
        // Only a check's own run listens, so only it can be driven from outside.
        if (bench is { } port) options.AdditionalBrowserArguments = $"--remote-debugging-port={port}";
        Engine = await CoreWebView2Environment.CreateWithOptionsAsync(null, Paths.In("web"), options);

        var first = await Open("about:blank");
        var profile = first.View.CoreWebView2.Profile;
        var (folder, report) = await Task.Run(Blocker.Build);
        Lists = report;
        try { await profile.AddBrowserExtensionAsync(folder); }
        catch (Exception e) { Log.Write($"blocker: {e.Message}"); note.Text = "The ad blocker didn't load: " + e.Message; }

        if (bench is { } open) _ = new Bench(this, open).Listen();
        else foreach (var (id, what) in Offered)
        {
            try { await Install(id); }
            catch (Exception e) { Log.Write($"{what}: {e.Message}"); }
        }
        Log.Write($"ready, engine {Engine.BrowserVersionString}");
    }

    public void Go(string text)
    {
        text = text.Trim();
        if (text.Length == 0 || Selected is not { } tab) return;
        var known = text.Contains("://") || text.StartsWith("about:");
        var url = known ? text
            : text.Contains('.') && !text.Contains(' ') ? "https://" + text
            : "https://duckduckgo.com/?q=" + Uri.EscapeDataString(text);
        tab.View.CoreWebView2.Navigate(url);
    }

    public async Task<Tab> Open(string url, bool behind = false)
    {
        var view = new WebView2();
        var title = new TextBlock { Text = "New tab", TextTrimming = TextTrimming.CharacterEllipsis };
        var row = new ListViewItem { Content = title };
        var tab = new Tab { Id = ++lastId, View = view, Row = row };
        Tabs.Add(tab);
        stage.Children.Add(view);
        rows.Items.Add(row);
        if (!behind || Tabs.Count == 1) rows.SelectedItem = row; else view.Visibility = Visibility.Collapsed;
        row.RightTapped += (_, _) => Close(tab);
        row.PointerPressed += (_, e) => { if (e.GetCurrentPoint(row).Properties.IsMiddleButtonPressed) Close(tab); };

        await view.EnsureCoreWebView2Async(Engine);
        var web = view.CoreWebView2;
        web.DocumentTitleChanged += (_, _) => title.Text = web.DocumentTitle;
        web.SourceChanged += (_, _) => { if (Selected == tab) address.Text = web.Source; };
        web.WindowCloseRequested += (_, _) => Close(tab);
        web.ProcessFailed += (_, e) => Log.Write($"process failed: {e.ProcessFailedKind} {e.Reason} {e.ProcessDescription} {e.ExitCode:x}");
        // A window a page opens becomes a tab, still tied to the page that
        // opened it: signing in with Google or Microsoft needs that.
        web.NewWindowRequested += async (_, e) =>
        {
            var wait = e.GetDeferral();
            try { e.NewWindow = (await Open("")).View.CoreWebView2; e.Handled = true; }
            finally { wait.Complete(); }
        };
        if (url.Length > 0) web.Navigate(url);
        return tab;
    }

    public void Close(Tab tab)
    {
        var at = Tabs.IndexOf(tab);
        if (at < 0) return;
        var wasSelected = Selected == tab;
        Tabs.RemoveAt(at);
        rows.Items.Remove(tab.Row);
        stage.Children.Remove(tab.View);
        tab.View.Close();
        if (Tabs.Count == 0) _ = Open("about:blank");
        else if (wasSelected) rows.SelectedItem = Tabs[Math.Min(at, Tabs.Count - 1)].Row;
    }

    public void Select(Tab tab) => rows.SelectedItem = tab.Row;

    private void Show()
    {
        foreach (var tab in Tabs) tab.View.Visibility = tab == Selected ? Visibility.Visible : Visibility.Collapsed;
        address.Text = Selected?.View.CoreWebView2?.Source is { } source && source != "about:blank" ? source : "";
    }

    public async Task<string> Install(string id)
    {
        return await Load(await Store.Fetch(id, Engine!.BrowserVersionString.Split(' ')[0]));
    }

    public async Task<string> Load(string folder)
    {
        var profile = Tabs[0].View.CoreWebView2.Profile;
        var added = await profile.AddBrowserExtensionAsync(folder);
        var (_, popup, icon) = Store.Describe(folder);
        extensions[added.Id] = (added.Name, popup);

        var button = new Button { Width = 32, Height = 32, Padding = new(6) };
        button.Content = icon is null ? added.Name[..1] : new Image { Source = new BitmapImage(new Uri(icon)) };
        ToolTipService.SetToolTip(button, added.Name);
        button.Click += async (_, _) =>
        {
            try { await ShowPopup(added.Id, button); }
            catch (Exception e) { Log.Write($"popup: {e}"); note.Text = e.Message; }
        };
        buttons.Children.Add(button);
        return added.Id;
    }

    /// WebView2 has no button or popup for an extension, so its popup page is
    /// shown in a web view of ours, under a button of ours.
    public async Task<WebView2?> ShowPopup(string id, FrameworkElement? under = null)
    {
        if (OpenPopup is { } open) open.IsOpen = false;
        if (!extensions.TryGetValue(id, out var extension) || extension.Popup is null) return null;
        under ??= buttons;

        var view = new WebView2 { Width = 380, Height = 600 };
        var at = under.TransformToVisual(Content).TransformPoint(new Point(0, under.ActualHeight + 6));
        var popup = new Popup
        {
            XamlRoot = Content.XamlRoot, IsLightDismissEnabled = true, HorizontalOffset = at.X, VerticalOffset = at.Y,
            Child = new Border
            {
                CornerRadius = new(8), BorderThickness = new(1), Child = view,
                Background = (Brush)Application.Current.Resources["LunGround"],
                BorderBrush = (Brush)Application.Current.Resources["LunHairline"],
            },
        };
        popup.Closed += (_, _) => { view.Close(); if (OpenPopup == popup) OpenPopup = null; };
        OpenPopup = popup;
        popup.IsOpen = true;
        await view.EnsureCoreWebView2Async(Engine);
        view.CoreWebView2.WindowCloseRequested += (_, _) => popup.IsOpen = false;
        view.CoreWebView2.NewWindowRequested += (from, e) => { e.Handled = true; popup.IsOpen = false; _ = Open(e.Uri); };
        if (Selected is { } tab)
            await view.CoreWebView2.AddScriptToExecuteOnDocumentCreatedAsync(
                "const page = " + System.Text.Json.JsonSerializer.Serialize(tab.View.CoreWebView2.Source) + ";" + ActiveTab);
        view.CoreWebView2.Navigate($"chrome-extension://{id}/{extension.Popup}");
        return view;
    }

    /// To an extension every web view is a window with one tab, so a popup that
    /// asks for the tab in front is told of itself. This tells it of the page.
    /// Found by address, which is enough for a test: two tabs on one address
    /// can be mixed up, and the extension's worker still isn't told.
    private const string ActiveTab = """
        (() => {
          const query = chrome.tabs?.query?.bind(chrome.tabs);
          if (!query) return;
          chrome.tabs.query = (asked = {}, answer) => {
            const { active, currentWindow, lastFocusedWindow, ...rest } = asked;
            const found = !active || !(currentWindow || lastFocusedWindow) ? query(asked)
              : query(rest).then((tabs) => tabs.filter((tab) => tab.url === page)
                  .sort((a, b) => b.lastAccessed - a.lastAccessed).slice(0, 1));
            if (answer) { found.then(answer); return; }
            return found;
          };
        })();
        """;

    private static Button Quiet(string glyph, string name, Action act)
    {
        var button = new Button
        {
            Content = new FontIcon { Glyph = glyph, FontSize = 14 }, Width = 32, Height = 32, Padding = new(0),
            Background = new SolidColorBrush(Microsoft.UI.Colors.Transparent), BorderThickness = new(0),
        };
        ToolTipService.SetToolTip(button, name);
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(button, name);
        button.Click += (_, _) => act();
        return button;
    }
}
