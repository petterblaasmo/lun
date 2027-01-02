using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using Microsoft.UI.Dispatching;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;

namespace Lun;

/// Sync as the app runs it: when it asks iCloud, who is signed in, and the
/// tab they sign in on. What is synced, and how, is in core/Sync.
internal sealed class CloudSync
{
    private const string TokenFile = "icloud-api-token", WhoFile = "icloud-sign-in";
    /// Nobody tells Windows when another device wrote, as Apple tells the Mac.
    private static readonly TimeSpan InUse = TimeSpan.FromSeconds(30), Away = TimeSpan.FromMinutes(5), AfterAChange = TimeSpan.FromSeconds(3);

    private readonly World world;
    private readonly CloudKit cloud;
    private readonly DispatcherQueueTimer next, changed;
    private (Tab Tab, MainWindow Window)? signing;

    public Sync Sync { get; }

    /// Null in a build with no token from Apple: it can't sync.
    public static CloudSync? Start(World world, DispatcherQueue queue) =>
        File.Exists(world.Store.PathTo(TokenFile)) && File.ReadAllText(world.Store.PathTo(TokenFile)).Trim() is { Length: > 0 } token ? new(world, queue, token) : null;

    private CloudSync(World world, DispatcherQueue queue, string token)
    {
        this.world = world;
        cloud = new(new HttpClient { Timeout = TimeSpan.FromSeconds(30) }, token, () => Secret.Read(world.Store.PathTo(WhoFile)), who => Secret.Write(world.Store.PathTo(WhoFile), who));
        Sync = new(world, cloud, Environment.MachineName);
        (next, changed) = (queue.CreateTimer(), queue.CreateTimer());
        (next.Interval, changed.Interval) = (InUse, AfterAChange);
        changed.IsRepeating = false;
        next.Tick += (_, _) => { if (App.InUse || DateTimeOffset.UtcNow - last > Away) Ask(); };
        changed.Tick += (_, _) => Ask();
        world.Changed += Soon;
        world.Dirty += Soon;
        next.Start();
        Ask();
    }

    private DateTimeOffset last;
    private bool asking;

    private void Soon() { if (Sync.State.On && !Sync.IsAdopting && !changed.IsRunning) changed.Start(); }

    public async void Ask()
    {
        if (asking || !Sync.State.On) return;
        (asking, last) = (true, DateTimeOffset.UtcNow);
        try { await Sync.Round(); }
        catch (Exception e) { Log.Write($"sync: {e}"); }
        finally { asking = false; }
    }

    // MARK: on, off, and who

    public async void TurnOn(MainWindow window)
    {
        Sync.TurnOn();
        try { await Sync.Round(); }
        catch (Exception e) { Log.Write($"sync: {e}"); }
        if (Sync.State.SignedOut) SignIn(window);
    }

    public async void SignIn(MainWindow window)
    {
        try { signing = (window.Browser.Open(await cloud.SignIn(), Place.End, front: true), window); }
        catch (CloudException e) { Log.Write($"sign in: {e.Message}"); }
    }

    /// A page is about to load. True when it is Apple's, done: only from the
    /// tab opened to sign in, so no other page can hand over an account.
    public bool Takes(Tab tab, string url)
    {
        if (signing is not { } mine || tab != mine.Tab || CloudKit.TokenIn(url) is not { } token) return false;
        signing = null;
        Secret.Write(world.Store.PathTo(WhoFile), token);
        mine.Window.DispatcherQueue.TryEnqueue(async () =>
        {
            mine.Window.Browser.Close(tab);
            try { Sync.SignedIn(await cloud.Who()); await Sync.Round(); }
            catch (Exception e) { Log.Write($"signed in: {e.Message}"); Sync.Trouble(e.Message); }
            mine.Window.ShowSync();
        });
        return true;
    }
}

/// A file only this Windows account can read.
internal static class Secret
{
    public static string? Read(string path)
    {
        try { return File.Exists(path) ? Encoding.UTF8.GetString(Turn(File.ReadAllBytes(path), hide: false)) : null; }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or Win32Exception) { Log.Write($"secret: {e.Message}"); return null; }
    }

    public static void Write(string path, string? value)
    {
        try { if (value is null) File.Delete(path); else File.WriteAllBytes(path, Turn(Encoding.UTF8.GetBytes(value), hide: true)); }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or Win32Exception) { Log.Write($"secret: {e.Message}"); }
    }

    private static byte[] Turn(byte[] bytes, bool hide)
    {
        var held = GCHandle.Alloc(bytes, GCHandleType.Pinned);
        try
        {
            Blob from = new() { Size = bytes.Length, Data = held.AddrOfPinnedObject() }, to = default;
            if (!(hide ? CryptProtectData(ref from, null, 0, 0, 0, 1, ref to) : CryptUnprotectData(ref from, 0, 0, 0, 0, 1, ref to))) throw new Win32Exception();
            var done = new byte[to.Size];
            Marshal.Copy(to.Data, done, 0, to.Size);
            LocalFree(to.Data);
            return done;
        }
        finally { CryptographicOperations.ZeroMemory(hide ? bytes : []); held.Free(); }
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct Blob { public int Size; public nint Data; }

    [DllImport("crypt32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    private static extern bool CryptProtectData(ref Blob from, string? name, nint more, nint reserved, nint ask, int flags, ref Blob to);
    [DllImport("crypt32.dll", SetLastError = true)]
    private static extern bool CryptUnprotectData(ref Blob from, nint name, nint more, nint reserved, nint ask, int flags, ref Blob to);
    [DllImport("kernel32.dll")]
    private static extern nint LocalFree(nint memory);
}

/// Sync's row from the Mac's settings, on a card until the settings are here.
internal sealed partial class SyncCard : Grid
{
    private readonly MainWindow window;
    private readonly CloudSync? cloud = App.Cloud;
    private readonly TextBlock line;
    private readonly ToggleSwitch on = new() { MinWidth = 0, OnContent = "", OffContent = "", HorizontalAlignment = HorizontalAlignment.Right, VerticalAlignment = VerticalAlignment.Center, Margin = new(0, -6, -2, -6) };
    private readonly Button signIn, erase;
    private bool sure, painting;

    public event Action? Closed;

    public SyncCard(MainWindow window)
    {
        this.window = window;
        var theme = window.Theme;
        VerticalAlignment = VerticalAlignment.Bottom;
        Margin = new(0, 0, 0, 8);
        var title = Ui.Text("Sync with iCloud", 15, theme.Ink);
        title.FontWeight = Microsoft.UI.Text.FontWeights.SemiBold;
        line = new() { FontSize = 12, Foreground = theme.Muted, TextWrapping = TextWrapping.Wrap };
        AutomationProperties.SetName(on, "Sync with iCloud");
        on.Toggled += (_, _) => { if (painting || cloud is null) return; if (on.IsOn) cloud.TurnOn(window); else _ = cloud.Sync.TurnOff(); };
        signIn = Swatches.Pill(theme, "Sign In…", true, () => { cloud?.SignIn(window); Closed?.Invoke(); });
        erase = Swatches.Pill(theme, "Delete from iCloud…", false, () =>
        {
            if (sure) _ = cloud!.Sync.Erase();
            sure = !sure;
            Paint();
        });
        var inside = new StackPanel
        {
            Spacing = 12, Padding = new(16),
            Children =
            {
                new Grid { Children = { title, on } }, line,
                new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6, HorizontalAlignment = HorizontalAlignment.Right, Children = { erase, signIn, Swatches.Pill(theme, "Done", false, () => Closed?.Invoke()) } },
            },
        };
        var card = new Border { Background = theme.Raised, BorderBrush = theme.EdgeFloat, BorderThickness = new(1), CornerRadius = new(16), Child = inside };
        Children.Add(Ui.Float(card, 16, theme.Dark));
        Children.Add(card);
        if (cloud is not null) { Loaded += (_, _) => cloud.Sync.Changed += Paint; Unloaded += (_, _) => cloud.Sync.Changed -= Paint; }
        Paint();
    }

    private void Paint()
    {
        painting = true;
        var state = cloud?.Sync.State ?? new(false, false);
        (on.IsEnabled, on.IsOn) = (cloud is not null, state.On);
        line.Text = sure ? "Pins, spaces, bookmarks, open tabs and settings leave iCloud for every device. What is on each device stays. Sync turns off here and on your other devices."
            : cloud is null ? "This build has no key from Apple, so it can't sync"
            : state.Problem is { } problem ? problem
            : !state.On ? "With your Mac and iPhone: pins, spaces, open tabs, search engine and light or dark. Never private tabs, passwords or sign-ins"
            : state.Last is { } last ? $"Synced {last.LocalDateTime:t}" : "Checking iCloud…";
        signIn.Visibility = state is { On: true, SignedOut: true } ? Visibility.Visible : Visibility.Collapsed;
        erase.Visibility = state.On ? Visibility.Visible : Visibility.Collapsed;
        erase.Content = sure ? "Delete for Every Device" : "Delete from iCloud…";
        painting = false;
    }
}
