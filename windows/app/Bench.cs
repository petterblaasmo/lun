using System.Drawing;
using System.IO.Pipes;
using System.Runtime.InteropServices;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace Lun;

/// What the checks ask the app itself: one line of JSON in, one out, over a
/// named pipe. What happens inside a page they ask the engine (over that port).
internal sealed partial class Bench(int port)
{
    public async Task Listen()
    {
        while (true)
        {
            await using var pipe = new NamedPipeServerStream($"lun-windows-{port}", PipeDirection.InOut, 1,
                PipeTransmissionMode.Byte, PipeOptions.Asynchronous | PipeOptions.CurrentUserOnly);
            await pipe.WaitForConnectionAsync();
            try
            {
                using var reader = new StreamReader(pipe, leaveOpen: true);
                await using var writer = new StreamWriter(pipe, leaveOpen: true) { AutoFlush = true };
                while (await reader.ReadLineAsync() is { } line)
                {
                    string answer;
                    try { answer = JsonSerializer.Serialize(await Do(JsonNode.Parse(line)!)); }
                    catch (Exception e) { answer = JsonSerializer.Serialize(new { error = $"{e.GetType().Name}: {e.Message}" }); }
                    await writer.WriteLineAsync(answer);
                }
            }
            catch (IOException) { } // the other end left
        }
    }

    private static MainWindow Window => App.Windows[^1];

    private static async Task<object?> Do(JsonNode ask)
    {
        string Text(string key) => ask[key]!.GetValue<string>();
        double Number(string key) => ask[key]!.GetValue<double>();
        var (window, browser) = (Window, Window.Browser);
        Tab Which(string key = "tab") => browser.Row.Tabs.Find(t => t.Id == Guid.Parse(Text(key))) ?? throw new ArgumentException("no such tab");
        SessionGroup Group() => browser.Row.Groups.Find(g => g.Id == Guid.Parse(Text("group"))) ?? throw new ArgumentException("no such group");
        switch (Text("do"))
        {
            case "state":
                return new
                {
                    process = Environment.ProcessId, windows = App.Windows.Count, space = browser.Space.Name, spaces = browser.World.Spaces.Select(s => s.Name), folded = browser.Folded, dark = window.Theme.Dark,
                    title = window.Title, field = window.OpenField?.ToString(), typed = window.Field?.Box.Text, lines = window.Field?.Lines, active = browser.Active?.Id, focus = Focus(window),
                    tabs = browser.Row.Tabs.Select(t => new { id = t.Id, url = t.Url, title = t.Shown, pinned = t.IsPinned, awake = t.Awake, loading = t.Loading, blank = t.IsBlank, icon = t.Icon is not null, group = t.GroupID }),
                    groups = browser.Row.Groups.Select(g => new { id = g.Id, name = g.Name, folded = g.Collapsed }),
                    splits = browser.Row.Splits.Select(s => new { tabs = s.Tabs.Select(t => t.Id), vertical = s.Vertical }),
                    folders = browser.World.PinFolders(browser.Space.Id).Select(f => new { id = f.Id, name = f.Name, shut = f.Collapsed }),
                };
            case "run": window.Commands.Run(Text("id")); return new { ok = true };
            case "key":
                var key = Enum.Parse<Windows.System.VirtualKey>(Text("key"));
                return new { ok = window.Field is { } field && field.Box.FocusState != Microsoft.UI.Xaml.FocusState.Unfocused && field.Press(key, false, false) };
            case "type": window.Field!.Box.Text = Text("text"); window.Field.Box.Select(Text("text").Length, 0); await Task.Delay(80); return new { ok = true };
            case "open": return new { tab = browser.Open(Text("url"), front: ask["behind"]?.GetValue<bool>() != true).Id };
            case "select": browser.Select(Which()); return new { ok = true };
            case "pin": browser.Pin(Which(), asRow: ask["row"]?.GetValue<bool>() == true); return new { ok = true };
            case "group": return new { id = browser.NewGroup(Which())!.Id };
            case "fold": browser.EditGroup(Group() with { Collapsed = ask["on"]!.GetValue<bool>() }); return new { ok = true };
            case "folder": return new { id = browser.NewFolder(with: Which()).Id };
            case "split": browser.SplitWith(Which(), Which("with"), Enum.Parse<Edge>(Text("edge"))); return new { ok = true };
            case "space":
                var space = browser.World.AddSpace(Text("name"), ask["icon"]?.GetValue<string>(), ask["colour"]?.GetValue<int>() ?? 0, true);
                if (ask["preset"]?.GetValue<string>() is { } preset) space.Wear(Space.Presets.First(p => p.Name == preset).Gradient);
                browser.Switch(space);
                return new { ok = true };
            case "level": browser.Space.Level = Number("to"); browser.World.SaveSpaces(); return new { ok = true };
            case "set": browser.World.Prefs.GetType().GetProperty(Text("name"))!.SetValue(browser.World.Prefs, ask["to"]!.GetValueKind() is JsonValueKind.String ? Text("to") : ask["to"]!.GetValueKind() is JsonValueKind.Number ? Number("to") : ask["to"]!.GetValue<bool>()); return new { ok = true };
            // Where things are once what was done before is laid out.
            case "carry": window.Root.UpdateLayout(); return window.Side.Act(Which(), new(Number("x"), Number("y")), ask["drop"]?.GetValue<bool>() != false);
            case "where": window.Root.UpdateLayout(); return window.Side.Where();
            case "room": return window.Side.Room();
            case "peek": window.Peek(ask["on"]!.GetValue<bool>()); return new { ok = true };
            case "hold": window.Switcher.Held = ask["on"]!.GetValue<bool>(); return new { ok = true };
            case "colour": window.ChooseColour(); return new { ok = true };
            case "menu":
                var menu = Text("of") switch { "main" => window.Menus.Main(), "column" => window.Menus.Column(), "space" => window.Menus.For(browser.Space), "group" => window.Menus.For(browser.Row.Groups[0], () => { }), "folder" => window.Menus.For(browser.World.PinFolders(browser.Space.Id)[0], () => { }), _ => window.Menus.For(Which("of"), () => { }) };
                if (ask["show"]?.GetValue<bool>() == true) menu.ShowAt(window.Root, new Windows.Foundation.Point(60, 120));
                return menu.Items.Select(Words);
            case "size": window.AppWindow.Resize(new((int)Number("width"), (int)Number("height"))); return new { ok = true };
            case "hit": return new { part = (int)SendMessageW(Handle(window), 0x84, 0, (nint)(((int)Number("y") + window.AppWindow.Position.Y) << 16 | ((int)Number("x") + window.AppWindow.Position.X) & 0xffff)) };
            case "chord": return new { to = await Chord(window, [.. ask["held"]!.AsArray().Select(h => (byte)Enum.Parse<Windows.System.VirtualKey>(h!.GetValue<string>()))], (byte)Enum.Parse<Windows.System.VirtualKey>(Text("key"))) };
            case "popup":
                // A menu is a window of its own, which the picture of this one leaves out.
                nint popup = 0;
                while ((popup = FindWindowExW(0, popup, "Microsoft.UI.Content.PopupWindowSiteBridge", null)) != 0)
                    if (IsWindowVisible(popup) && GetWindowThreadProcessId(popup, 0) == GetCurrentThreadId()) { Picture(popup, Text("path")); return new { ok = true }; }
                return new { ok = false };
            case "picture": Picture(Handle(window), Text("path")); return new { ok = true };
            case "quit":
                App.Quit();
                return new { ok = true };
            default: throw new ArgumentException("unknown");
        }
    }

    private static object Words(Microsoft.UI.Xaml.Controls.MenuFlyoutItemBase item) => item switch
    {
        Microsoft.UI.Xaml.Controls.MenuFlyoutSubItem sub => new { text = sub.Text, items = sub.Items.Select(Words) },
        Microsoft.UI.Xaml.Controls.MenuFlyoutItem one => one.Text + (one.KeyboardAcceleratorTextOverride is { Length: > 0 } keys ? $" [{keys}]" : "") + (one.IsEnabled ? "" : " (off)"),
        _ => "-",
    };

    private static string? Focus(MainWindow window) => window.Root.XamlRoot is { } xaml ? Microsoft.UI.Xaml.Input.FocusManager.GetFocusedElement(xaml)?.GetType().Name : null;
    private static nint Handle(MainWindow window) => WinRT.Interop.WindowNative.GetWindowHandle(window);

    /// A key as the keyboard would give it to whoever has the focus. Nothing
    /// typed for real reaches a desktop that isn't on screen.
    private static async Task<string?> Chord(MainWindow window, byte[] held, byte key)
    {
        var info = new GuiThreadInfo { Size = Marshal.SizeOf<GuiThreadInfo>() };
        var thread = GetWindowThreadProcessId(Handle(window), 0);
        if (!GetGUIThreadInfo(thread, ref info) || info.Focus == 0) return null;
        var (to, mine) = (GetWindowThreadProcessId(info.Focus, 0), GetCurrentThreadId());
        if (to != mine) AttachThreadInput(mine, to, true);
        var state = new byte[256];
        GetKeyboardState(state);
        var before = (byte[])state.Clone();
        foreach (var h in held) state[h] = 0x80;
        var seen = PageKeys.Seen;
        SetKeyboardState(state);
        var alt = held.Contains((byte)Windows.System.VirtualKey.Menu) && !held.Contains((byte)Windows.System.VirtualKey.Control);
        var scan = (nint)(MapVirtualKeyW(key, 0) << 16 | 1 | (alt ? 1u << 29 : 0));
        PostMessageW(info.Focus, alt ? 0x104u : 0x100u, key, scan);
        PostMessageW(info.Focus, alt ? 0x105u : 0x101u, key, scan | unchecked((nint)0xC0000000));
        for (var tries = 0; PageKeys.Seen == seen && tries < 100; tries++) await Task.Delay(20);
        await Task.Delay(20);
        SetKeyboardState(before);
        if (to != mine) AttachThreadInput(mine, to, false);
        var name = new char[64];
        return new string(name, 0, GetClassNameW(info.Focus, name, name.Length)) + (to == mine ? " in Lun's own thread" : " in another thread");
    }

    /// The whole window as it is drawn, pages included.
    private static void Picture(nint handle, string path)
    {
        var (at, full) = (new Rect(), new Rect());
        GetWindowRect(handle, ref at);
        using var bitmap = new Bitmap(at.Right - at.Left, at.Bottom - at.Top);
        using (var graphics = Graphics.FromImage(bitmap))
        {
            var target = graphics.GetHdc();
            PrintWindow(handle, target, 2); // PW_RENDERFULLCONTENT
            graphics.ReleaseHdc(target);
        }
        // Around it Windows keeps an edge nobody sees, to resize by.
        DwmGetWindowAttribute(handle, 9, ref full, Marshal.SizeOf<Rect>()); // DWMWA_EXTENDED_FRAME_BOUNDS
        using var cut = bitmap.Clone(new Rectangle(full.Left - at.Left, full.Top - at.Top, full.Right - full.Left, full.Bottom - full.Top), bitmap.PixelFormat);
        cut.Save(path);
    }

    [LibraryImport("user32")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static partial bool PrintWindow(nint window, nint target, uint flags);

    [StructLayout(LayoutKind.Sequential)]
    private struct GuiThreadInfo
    {
        public int Size, Flags;
        public nint Active, Focus, Capture, MenuOwner, MoveSize, Caret;
        public int Left, Top, Right, Bottom;
    }

    private struct Rect { public int Left, Top, Right, Bottom; }

    [LibraryImport("user32", StringMarshalling = StringMarshalling.Utf16)] private static partial nint FindWindowExW(nint parent, nint after, string kind, string? title);
    [LibraryImport("user32")] [return: MarshalAs(UnmanagedType.Bool)] private static partial bool IsWindowVisible(nint window);
    [LibraryImport("user32")] [return: MarshalAs(UnmanagedType.Bool)] private static partial bool GetWindowRect(nint window, ref Rect rect);
    [LibraryImport("dwmapi")] private static partial int DwmGetWindowAttribute(nint window, int what, ref Rect value, int size);
    [LibraryImport("user32")] private static partial nint SendMessageW(nint window, uint message, nint first, nint second);
    [LibraryImport("user32")] [return: MarshalAs(UnmanagedType.Bool)] private static partial bool PostMessageW(nint window, uint message, nint first, nint second);
    [LibraryImport("user32")] private static partial uint GetWindowThreadProcessId(nint window, nint process);
    [LibraryImport("user32", StringMarshalling = StringMarshalling.Utf16)] private static partial int GetClassNameW(nint window, [Out] char[] name, int room);
    [LibraryImport("kernel32")] private static partial uint GetCurrentThreadId();
    [LibraryImport("user32")] private static partial uint MapVirtualKeyW(uint key, uint how);
    [LibraryImport("user32")] [return: MarshalAs(UnmanagedType.Bool)] private static partial bool GetGUIThreadInfo(uint thread, ref GuiThreadInfo info);
    [LibraryImport("user32")] [return: MarshalAs(UnmanagedType.Bool)] private static partial bool AttachThreadInput(uint mine, uint to, [MarshalAs(UnmanagedType.Bool)] bool on);
    [LibraryImport("user32")] [return: MarshalAs(UnmanagedType.Bool)] private static partial bool GetKeyboardState(byte[] state);
    [LibraryImport("user32")] [return: MarshalAs(UnmanagedType.Bool)] private static partial bool SetKeyboardState(byte[] state);
}
