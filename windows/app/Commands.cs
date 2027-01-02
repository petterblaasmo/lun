using Windows.ApplicationModel.DataTransfer;
using Windows.System;

namespace Lun;

/// A key with what is held with it.
internal readonly record struct Chord(VirtualKey Key, bool Control = false, bool Shift = false, bool Alt = false)
{
    public override string ToString() => (Control ? "Ctrl+" : "") + (Alt ? "Alt+" : "") + (Shift ? "Shift+" : "") + Key switch
    {
        >= VirtualKey.Number0 and <= VirtualKey.Number9 => ((int)Key - (int)VirtualKey.Number0).ToString(),
        VirtualKey.Left => "Left", VirtualKey.Right => "Right", VirtualKey.Up => "Up", VirtualKey.Down => "Down",
        VirtualKey.PageUp => "PgUp", VirtualKey.PageDown => "PgDn",
        _ => Key.ToString(),
    };
}

internal sealed record Command(string Id, string Title, string Section, Chord? Key, Action Run, Func<bool>? Can = null, params Chord[] Also);

/// The Mac's menu commands by their ids (Sources/Search/Shortcuts.swift),
/// with Ctrl for its command key. Those Windows doesn't have yet are in
/// PARITY.md, not here.
internal sealed class Commands
{
    private readonly MainWindow window;
    private readonly Dictionary<Chord, Command> byKey = [];

    public IReadOnlyList<Command> All { get; }

    public Commands(MainWindow window)
    {
        this.window = window;
        var browser = window.Browser;
        static Chord C(VirtualKey key) => new(key, Control: true);
        static Chord CS(VirtualKey key) => new(key, Control: true, Shift: true);
        static Chord CA(VirtualKey key) => new(key, Control: true, Alt: true);
        static Chord A(VirtualKey key) => new(key, Alt: true);
        // The keys that have [ and ] on an American keyboard, as the Mac has
        // them. Others have them elsewhere, so the menus show the arrows.
        const VirtualKey open = (VirtualKey)219, shut = (VirtualKey)221;
        bool Page() => browser.Active is { IsBlank: false };
        bool Split() => browser.ActiveSplit is not null;

        List<Command> all =
        [
            new("file.newWindow", "New Window", "File", C(VirtualKey.N), () => App.NewWindow()),
            new("file.newTab", "New Tab", "File", C(VirtualKey.T), window.NewTab),
            new("file.reopen", "Reopen Closed Tab", "File", CS(VirtualKey.T), browser.Reopen, () => browser.CanReopen),
            new("file.openAddress", "Open Address…", "File", C(VirtualKey.L), window.EditAddress, null, A(VirtualKey.D), new(VirtualKey.F6)),
            new("file.closeTab", "Close Tab", "File", C(VirtualKey.W), () => { if (browser.Active is { } tab) browser.Close(tab); }, null, C(VirtualKey.F4)),
            new("file.closeWindow", "Close Window", "File", CS(VirtualKey.W), window.Close),
            new("app.sync", "Sync with iCloud…", "", null, window.ShowSync),
            new("app.quit", "Quit Lun", "", CS(VirtualKey.Q), App.Quit),

            new("view.fold", "Toggle Sidebar", "View", C(VirtualKey.S), window.Fold),
            new("view.look", "Toggle Dark Mode", "View", null, () => browser.World.Prefs.Look = window.Theme.Dark ? "light" : "dark"),
            new("view.reload", "Reload Page", "View", C(VirtualKey.R), () => window.Web?.Reload(), Page, new Chord(VirtualKey.F5)),
            new("view.reloadOrigin", "Reload Page From Origin", "View", CS(VirtualKey.R), () => _ = window.Web?.CallDevToolsProtocolMethodAsync("Page.reload", """{"ignoreCache":true}"""), Page, C(VirtualKey.F5)),
            new("view.inspector", "Web Inspector", "View", CA(VirtualKey.I), () => window.Web?.OpenDevToolsWindow(), Page, new Chord(VirtualKey.F12)),
            new("view.fullScreen", "Full Screen", "View", new(VirtualKey.F11), window.ToggleFullScreen),

            new("tabs.back", "Back", "Tabs", A(VirtualKey.Left), () => window.Web?.GoBack(), () => window.Web?.CanGoBack == true, C(open), new Chord(VirtualKey.GoBack)),
            new("tabs.forward", "Forward", "Tabs", A(VirtualKey.Right), () => window.Web?.GoForward(), () => window.Web?.CanGoForward == true, C(shut), new Chord(VirtualKey.GoForward)),
            new("tabs.next", "Next Tab", "Tabs", C(VirtualKey.PageDown), () => browser.Step(1), null, CS(shut)),
            new("tabs.previous", "Previous Tab", "Tabs", C(VirtualKey.PageUp), () => browser.Step(-1), null, CS(open)),
            new("tabs.recent", "Switch to Recent Tab", "Tabs", C(VirtualKey.Tab), () => window.Switcher.Step(1)),
            new("tabs.recentBack", "Switch to Recent Tab, Backwards", "", CS(VirtualKey.Tab), () => window.Switcher.Step(-1)),
            new("tabs.moveUp", "Move Tab Up", "Tabs", new(VirtualKey.Up, Alt: true, Shift: true), () => Nudge(-1)),
            new("tabs.moveDown", "Move Tab Down", "Tabs", new(VirtualKey.Down, Alt: true, Shift: true), () => Nudge(1)),
            new("tabs.search", "Search Tabs…", "Tabs", C(VirtualKey.K), window.SearchTabs),
            new("tabs.split", "Split Current Page", "Tabs", CA(VirtualKey.N), browser.ToggleSplit),
            new("tabs.focusLeftPane", "Focus Left Page", "", CA(VirtualKey.Left), () => Pane(-1), Split, CA(VirtualKey.Up)),
            new("tabs.focusRightPane", "Focus Right Page", "", CA(VirtualKey.Right), () => Pane(1), Split, CA(VirtualKey.Down)),
            new("tabs.swapSplit", "Swap Pages", "", null, browser.SwapSplit, Split),
            new("tabs.rotateSplit", "Rotate Split", "", null, browser.RotateSplit, Split),
            new("tabs.pin", "Pin Tab", "Tabs", null, () => { if (browser.Active is not { } tab) return; if (tab.IsPinned) browser.Unpin(tab); else browser.Pin(tab); }, Page),
            new("tabs.pinHome", "Back to Pinned Page", "Tabs", null, () => { if (browser.Active is { Wandered: true } tab) browser.GoHome(tab); }, () => browser.Active?.Wandered == true),
            new("tabs.rename", "Rename Tab", "Tabs", null, () => { if (browser.Active is { } tab) window.Side.Rename(tab); }),
            new("tabs.duplicate", "Duplicate Tab", "Tabs", null, () => { if (browser.Active is { } tab) browser.Duplicate(tab); }, Page),
            new("tabs.copyAddress", "Copy Address", "Tabs", CS(VirtualKey.C), () => { if (browser.Active is { } tab) Copy(tab.Url); }, Page),
            new("tabs.copyMarkdown", "Copy as Markdown Link", "Tabs", null, () => { if (browser.Active is { } tab) Copy($"[{tab.Shown}]({tab.Url})"); }, Page),
            new("tabs.pasteAndGo", "Paste and Go", "Tabs", CS(VirtualKey.V), PasteAndGo),
            new("tabs.closeOthers", "Close Other Tabs", "Tabs", null, () => CloseOthers(browser.Active)),
            new("tabs.mute", "Stop Sound in Tab", "Tabs", CS(VirtualKey.M), () => _ = window.Web?.ExecuteScriptAsync("for (const m of document.querySelectorAll('video,audio')) m.pause()"), Page),

            new("spaces.new", "New Space…", "Spaces", null, window.AskForSpace),
            new("spaces.next", "Next Space", "Spaces", null, () => StepSpace(1)),
            new("spaces.previous", "Previous Space", "Spaces", null, () => StepSpace(-1)),
        ];
        for (var n = 1; n <= 9; n++)
        {
            var number = n;
            all.Add(new($"tabs.{n}", $"Tab {n}", "", C(VirtualKey.Number0 + n), () => browser.SelectAt(number)));
            all.Add(new($"spaces.{n}", $"Space {n}", "", A(VirtualKey.Number0 + n), () => { if (browser.World.Prefs.Spaces && number <= browser.World.Spaces.Count) browser.Switch(browser.World.Spaces[number - 1]); }));
        }
        All = all;
        foreach (var command in all) foreach (var chord in command.Also.Concat(command.Key is { } key ? [key] : [])) byKey.Add(chord, command);
    }

    private Command? Named(string id) => All.FirstOrDefault(c => c.Id == id);
    public string KeysOf(string id) => Named(id)?.Key?.ToString() ?? "";

    public void Run(string id)
    {
        if (Named(id) is not { } command) { Log.Write($"no command {id}"); return; }
        if (command.Can?.Invoke() != false) command.Run();
    }

    public bool Has(Chord chord) => byKey.ContainsKey(chord);

    /// Whether the key is one of Lun's. It is then done, and nobody else's.
    public bool Take(Chord chord)
    {
        if (!byKey.TryGetValue(chord, out var command)) return false;
        Run(command.Id);
        return true;
    }

    private void Nudge(int by) { if (window.Browser.Active is { } tab) window.Browser.Nudge(tab, by); }

    private void Pane(int by)
    {
        if (window.Browser.ActiveSplit is not { } split) return;
        var at = split.Tabs.IndexOf(window.Browser.Active!) + by;
        if (at >= 0 && at < split.Tabs.Count) window.Browser.Select(split.Tabs[at]);
    }

    private void StepSpace(int by)
    {
        var spaces = window.Browser.World.Spaces;
        var at = spaces.IndexOf(window.Browser.Space) + by;
        if (at >= 0 && at < spaces.Count) window.Browser.Switch(spaces[at]);
    }

    public void CloseOthers(Tab? tab)
    {
        if (tab is null) return;
        var keep = window.Browser.Row.SplitOf(tab)?.Tabs ?? [tab];
        window.Browser.CloseAll([.. window.Browser.Row.Tabs.Where(t => !keep.Contains(t) && !t.IsPinned)]);
    }

    public static void Copy(string text)
    {
        var package = new DataPackage();
        package.SetText(text);
        Clipboard.SetContent(package);
    }

    public async void PasteAndGo()
    {
        try
        {
            var content = Clipboard.GetContent();
            if (!content.Contains(StandardDataFormats.Text)) return;
            if (Field.Destination(window.Browser.World, await content.GetTextAsync()) is { } url) window.Go(url, FieldKind.Launch, behind: false);
        }
        catch (Exception e) { Log.Write($"paste: {e.Message}"); }
    }
}
