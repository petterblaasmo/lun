using Microsoft.UI.Dispatching;
using Microsoft.UI.Xaml;
using Microsoft.Web.WebView2.Core;

namespace Lun;

public partial class App : Application
{
    private static Task<CoreWebView2Environment>? engine;
    private static int? bench;
    private static EventWaitHandle? again;
    private static readonly List<MainWindow> windows = [];

    internal static World World { get; private set; } = null!;
    internal static IconStore Icons { get; private set; } = null!;
    internal static IReadOnlyList<MainWindow> Windows => windows;
    internal static CloudSync? Cloud { get; private set; }
    /// One of Lun's windows is the one in front.
    internal static bool InUse { get; private set; }

    public App()
    {
        InitializeComponent();
        UnhandledException += (_, e) => Log.Write($"unhandled: {e.Exception}");
    }

    /// The engine every page shares, started with the first of them.
    internal static Task<CoreWebView2Environment> Engine() => engine ??= Start();

    private const string Going = "erase.json";

    /// A space's own sign-ins go with it. The engine holds their folder while
    /// it runs, so they go before it starts the next time.
    internal static void Erase(Space space) => World.Store.Write(Going, (World.Store.Read<List<Guid>>(Going) ?? []).Append(space.Id).ToList());

    private static void EraseGone()
    {
        foreach (var id in World.Store.Read<List<Guid>>(Going) ?? [])
        {
            var folder = Path.Combine(Paths.World, "web", "EBWebView", PageCard.Profile(id));
            try { if (World.Find(id) is null && Directory.Exists(folder)) Directory.Delete(folder, recursive: true); }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException) { Log.Write($"erase: {e.Message}"); return; }
        }
        World.Store.Delete(Going);
    }

    private static async Task<CoreWebView2Environment> Start()
    {
        EraseGone();
        var options = new CoreWebView2EnvironmentOptions { AreBrowserExtensionsEnabled = true, ScrollBarStyle = CoreWebView2ScrollbarStyle.FluentOverlay };
        // Only a check's own run listens, so only it can be driven from outside.
        if (bench is { } port) options.AdditionalBrowserArguments = $"--remote-debugging-port={port}";
        var made = await CoreWebView2Environment.CreateWithOptionsAsync(null, Path.Combine(Paths.World, "web"), options);
        // With its last page closed it ends too, and starts itself again.
        made.BrowserProcessExited += (_, e) =>
        {
            if (e.BrowserProcessExitKind != CoreWebView2BrowserProcessExitKind.Failed) return;
            Log.Write("the engine ended");
            engine = null;
            foreach (var window in windows) window.Stage.EngineEnded();
        };
        return made;
    }

    protected override void OnLaunched(LaunchActivatedEventArgs args)
    {
        // The launch arguments are empty in an unpackaged app; these aren't.
        var words = Environment.GetCommandLineArgs();
        if (words is [_, "--hidden", var hidden]) { HiddenDesktop.Relaunch(int.Parse(hidden)); Exit(); return; }
        if (words is [_, "--bench", var port]) bench = int.Parse(port);
        Paths.Use(bench);

        // One Lun per folder: starting it again opens a window in the first.
        again = new(false, EventResetMode.AutoReset, $"Local\\Lun-again-{bench}", out var first);
        if (!first) { again.Set(); Exit(); return; }
        var queue = DispatcherQueue.GetForCurrentThread();
        new Thread(() => { while (again.WaitOne()) queue.TryEnqueue(() => NewWindow()); }) { IsBackground = true }.Start();

        PageKeys.Listen();
        World = new(new Store(Paths.World));
        Icons = new(World.Store);
        World.Restore();
        World.Opens += browser => Show(browser);
        World.Removed += space => { if (!World.SharesSignIns(space)) Erase(space); };
        var saving = queue.CreateTimer();
        saving.Interval = TimeSpan.FromSeconds(1.2);
        saving.IsRepeating = false;
        saving.Tick += (_, _) => Save();
        World.Dirty += () => { if (!saving.IsRunning) saving.Start(); };
        foreach (var browser in World.Windows.ToList()) Show(browser);
        Cloud = CloudSync.Start(World, queue);
        if (bench is { } on) _ = new Bench(on).Listen();
    }

    private static bool quitting;

    /// Every window goes, and all of them are there again next time.
    internal static void Quit()
    {
        quitting = true;
        foreach (var window in windows.ToList()) window.Close();
    }

    private static void Save(Action? how = null)
    {
        try { (how ?? World.Save)(); }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { Log.Write($"save: {e.Message}"); }
    }

    private static MainWindow? front;

    private static MainWindow Show(Browser browser)
    {
        var window = new MainWindow(browser);
        windows.Add(window);
        window.Activated += (_, e) =>
        {
            var was = InUse;
            InUse = e.WindowActivationState != WindowActivationState.Deactivated;
            if (InUse && !was) Cloud?.Ask();
            if (InUse) front = window;
        };
        window.Closed += (_, _) =>
        {
            windows.Remove(window);
            // The last one is there again next time, and so are all of them
            // after a quit. Any other is closed, and can be reopened.
            Save(windows.Count > 0 && !quitting ? () => World.Close(browser) : World.Save);
            window.End();
            // Windows brings the next one to the front, but not always the
            // keys with it.
            if (front == window && !quitting && windows.Count > 0) { windows[^1].Activate(); windows[^1].FocusPage(); }
        };
        window.Activate();
        return window;
    }

    internal static MainWindow NewWindow(Space? space = null)
    {
        var from = windows.LastOrDefault();
        return Show(new Browser(World, new() { Space = (space ?? from?.Browser.Space)?.Id ?? Space.First }));
    }
}
