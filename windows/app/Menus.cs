using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;

namespace Lun;

/// The menus: the one button that stands for the Mac's menu bar, and what a
/// right-click gives. Same words and order as the Mac's, less what isn't
/// here yet.
internal sealed class Menus(MainWindow window)
{
    private Browser Browser => window.Browser;
    private World World => window.Browser.World;
    private static MenuFlyoutSeparator Line => new();

    private MenuFlyoutItem Of(string id, string? title = null)
    {
        var command = window.Commands.All.First(c => c.Id == id);
        if (id == "file.reopen" && Browser.ReopensWindow) title = "Reopen Closed Window";
        return Ui.Item(title ?? command.Title, () => window.Commands.Run(id), command.Can?.Invoke() != false, command.Key?.ToString());
    }

    private static MenuFlyoutSubItem Sub(string title, params MenuFlyoutItemBase[] items)
    {
        var sub = new MenuFlyoutSubItem { Text = title };
        foreach (var item in items) sub.Items.Add(item);
        return sub;
    }

    private static MenuFlyout Menu(IEnumerable<MenuFlyoutItemBase?> items)
    {
        var menu = new MenuFlyout();
        foreach (var item in items) if (item is not null && !(item is MenuFlyoutSeparator && (menu.Items.Count == 0 || menu.Items[^1] is MenuFlyoutSeparator))) menu.Items.Add(item);
        foreach (var item in menu.Items) Close(item);
        return menu;
    }

    /// As close together as with a mouse, however the menu was opened.
    private static void Close(MenuFlyoutItemBase item)
    {
        if (item is MenuFlyoutSeparator) return;
        item.Padding = new(11, 5, 11, 6);
        item.MinHeight = 0;
        if (item is MenuFlyoutSubItem sub) foreach (var inner in sub.Items) Close(inner);
    }

    private IconElement Symbol(Space space) => Symbol(space.Symbol(space == World.Spaces[0]), space.Accent is { } accent ? Theme.Brush(accent) : window.Theme.Ink);

    private static ImageIcon Symbol(string name, Microsoft.UI.Xaml.Media.SolidColorBrush brush) => new() { Source = Icons.Picture(name, brush.Color) };

    public MenuFlyout Main()
    {
        MenuFlyoutSubItem Section(string name) => Sub(name, [.. window.Commands.All.Where(c => c.Section == name).Select(c => Of(c.Id))]);
        return Menu([Of("file.newTab"), Of("file.newWindow"), Line, Section("File"), Section("View"), Section("Tabs"), Section("Spaces"), Line,
            Sub("Appearance", Look("System", "system"), Look("Light", "light"), Look("Dark", "dark")),
            Sub("Search Engine", [.. Engine.All.Select(e => Tick(e.Name, World.Prefs.Engine == e.Id, () => World.Prefs.Engine = e.Id))]),
            Tick("Show Pins as Rows", World.Prefs.ListsPins, () => World.Prefs.ListsPins = !World.Prefs.ListsPins),
            Tick("Window Buttons in the Sidebar", World.Prefs.ButtonsInColumn, () => World.Prefs.ButtonsInColumn = !World.Prefs.ButtonsInColumn), Line, Of("app.sync"), Line, Of("app.quit")]);
        MenuFlyoutItemBase Look(string name, string id) => Tick(name, World.Prefs.Look == id, () => World.Prefs.Look = id);
    }

    private static ToggleMenuFlyoutItem Tick(string name, bool on, Action act, bool enabled = true)
    {
        var item = new ToggleMenuFlyoutItem { Text = name, IsChecked = on, IsEnabled = enabled };
        item.Click += (_, _) => act();
        return item;
    }

    /// The + at the column's foot.
    public MenuFlyout Plus() => Menu([Of("spaces.new"), Ui.Item("New Folder", () => NewFolder()), Line, Of("file.newTab")]);

    public MenuFlyout Column() => Menu([Of("file.newTab"), Of("file.reopen"), Ui.Item("New Folder", () => NewFolder()), Of("spaces.new"), Line, Of("tabs.pasteAndGo"), Line,
        Ui.Item(Browser.Folded ? "Keep the Sidebar Out" : "Hide Sidebar", window.Fold, keys: window.Commands.KeysOf("view.fold"))]);

    private void NewFolder(Guid? parent = null, Tab? with = null)
    {
        var folder = Browser.NewFolder(parent, with);
        window.DispatcherQueue.TryEnqueue(() => window.Side.Rename(folder.Id));
    }

    // MARK: a tab

    public MenuFlyout For(Tab tab, Action rename)
    {
        var web = !tab.IsBlank;
        string? Keys(string id) => tab == Browser.Active && window.Commands.KeysOf(id) is { Length: > 0 } keys ? keys : null;
        List<MenuFlyoutItemBase?> items =
        [
            Ui.Item("Reload", () => window.Stage.Web(tab)?.Reload(), web && tab.Awake, Keys("view.reload")),
            Ui.Item("Duplicate", () => Browser.Duplicate(tab), web),
            Ui.Item("Rename", rename),
            Line,
        ];
        if (tab.Pin is { } pin)
        {
            var row = World.IsRow(pin);
            if (tab.Wandered) { items.Add(Ui.Item("Back to Pinned Page", () => Browser.GoHome(tab))); items.Add(Ui.Item("Replace Pinned Page with Current URL", () => Browser.Repin(tab))); }
            if (World.Prefs.ListsPins) items.Add(Ui.Item(row ? "Show as Square" : "Show as Row", () => Browser.ShowAsRow(tab, !row)));
            items.Add(Ui.Item("Unpin", () => Browser.Unpin(tab)));
            items.Add(Ui.Item("Delete", () => Browser.DeletePin(tab)));
            items.Add(Line);
            if (row)
            {
                items.Add(Ui.Item("New Folder", () => NewFolder(with: tab)));
                if (MoveToFolder(pin.Folder, null, to => Browser.MovePin(pin.Id, new(to)), "Move to Folder", "Remove from Folder") is { } move) items.Add(move);
            }
        }
        else items.Add(Ui.Item("Pin", () => Browser.Pin(tab), web));
        items.Add(Line);
        if (!tab.IsPinned) items.Add(ToGroup(tab));
        if (!tab.IsPinned && web && World.Prefs.Spaces) items.Add(Sub("Move to Space",
            [.. World.Spaces.Where(s => s != Browser.Space).Select(s => { var item = Ui.Item(s.Name, () => Browser.Send(tab, s)); item.Icon = Symbol(s); return item; })]));
        items.Add(Splits(tab));
        items.Add(Line);
        items.Add(Sub("Copy",
            Ui.Item("Address", () => Commands.Copy(tab.Url), web, Keys("tabs.copyAddress")),
            Ui.Item("Markdown Link", () => Commands.Copy($"[{tab.Shown}]({tab.Url})"), web)));
        items.Add(Line);
        items.Add(Ui.Item(tab.Muted ? "Unmute Tab" : "Mute Tab", () => window.Mute(tab), web));
        items.Add(Line);
        items.Add(Ui.Item("Close Tab", () => Browser.Close(tab), !tab.IsPinned || tab.Awake, Keys("file.closeTab")));
        var loose = Browser.Row.Tabs.Where(t => !t.IsPinned).ToList();
        var below = tab.IsPinned ? loose : [.. loose.Skip(loose.IndexOf(Browser.Row.SplitOf(tab)?.Tabs[^1] ?? tab) + 1)];
        items.Add(Sub("Close More",
            Ui.Item("Other Tabs", () => window.Commands.CloseOthers(tab), loose.Exists(t => t != tab)),
            Ui.Item("Tabs Below", () => Browser.CloseAll(below), below.Count > 0), Line, Of("file.reopen")));
        return Menu(items);
    }

    private MenuFlyoutSubItem ToGroup(Tab tab)
    {
        List<MenuFlyoutItemBase> items = [Ui.Item("New Group", () => { if (Browser.NewGroup(tab) is { } made) window.DispatcherQueue.TryEnqueue(() => window.Side.Rename(made.Id)); })];
        var all = Browser.Row.Groups;
        if (all.Count > 0) items.Add(Line);
        items.AddRange(all.Select(g => Ui.Item(new string(' ', 4 * Groups.Around(g.Id, all).Count) + g.Name, () => Browser.Move(tab, null, g.Id), tab.GroupID != g.Id)));
        if (tab.GroupID is not null) items.AddRange([Line, Ui.Item("Remove from Group", () => Browser.Move(tab, Browser.Row.Tabs.Find(t => !t.IsPinned && t.GroupID is null)))]);
        return Sub("Move to Group", [.. items]);
    }

    public MenuFlyout For(SessionGroup group, Action rename)
    {
        var all = Browser.Row.Groups;
        return Menu([
            Ui.Item("New Tab in Group", () => Browser.NewTabIn(group)),
            Line,
            Ui.Item("Rename Group", rename),
            Ui.Item(group.Collapsed ? "Expand Group" : "Collapse Group", () => Browser.EditGroup(group with { Collapsed = !group.Collapsed })),
            Sub("Colour", [.. Space.Colours.Select((c, i) => Tick(c.Name, (group.Colour ?? 0) == i, () => Browser.EditGroup(group with { Colour = i == 0 ? null : i })))]),
            all.Count > 1 ? Sub("Move Group Into", [.. all.Where(g => g.Id != group.Id).Select(g => Ui.Item(new string(' ', 4 * Groups.Around(g.Id, all).Count) + g.Name, () => Browser.NestGroup(group, g.Id),
                group.Parent != g.Id && !Groups.Within(group.Id, all).Contains(g.Id)))]) : null,
            group.Parent is { } parent ? Ui.Item("Move Out of Group", () => Browser.NestGroup(group, all.Find(g => g.Id == parent)?.Parent)) : null,
            World.Prefs.Spaces && World.Spaces.Count > 1 ? Sub("Move Group to Space", [.. World.Spaces.Where(s => s != Browser.Space).Select(s => { var item = Ui.Item(s.Name, () => Browser.SendGroup(group, s)); item.Icon = Symbol(s); return item; })]) : null,
            Line,
            Ui.Item("Ungroup Tabs", () => Browser.Ungroup(group)),
            Ui.Item("Keep as Folder", () => Browser.KeepAsFolder(group)),
            Ui.Item("Close Group", () => Browser.CloseGroup(group)),
        ]);
    }

    private MenuFlyoutItemBase Splits(Tab tab)
    {
        if (Browser.Row.SplitOf(tab) is not { } split)
        {
            var adding = Browser.ActiveSplit is not null && Browser.Active != tab;
            return Ui.Item(adding ? "Add to Split View" : "Open in Split View", () =>
            {
                if (Browser.Active is not { } front) return;
                if (front == tab) Browser.ToggleSplit(); else Browser.SplitWith(tab, front, Edge.Right);
            }, !(adding && Browser.ActiveSplit!.IsFull));
        }
        void Front() { if (Browser.ActiveSplit != split) Browser.Select(tab); }
        List<MenuFlyoutItemBase> items =
        [
            Ui.Item("Swap Pages", () => { Front(); Browser.SwapSplit(); }),
            Ui.Item("Rotate Split", () => { Front(); Browser.RotateSplit(); }),
            Line,
        ];
        if (split.Tabs.Count > 2) items.Add(Ui.Item("Remove from Split View", () => Browser.TakeOut(tab)));
        items.Add(Ui.Item("Separate Split Tabs", () => { Front(); Browser.Separate(); }));
        items.Add(Ui.Item(split.Tabs.Count > 2 ? "Close All Pages" : "Close Both Pages", () => Browser.CloseAll([.. split.Tabs])));
        return Sub("Split View", [.. items]);
    }

    private MenuFlyoutSubItem? MoveToFolder(Guid? now, Guid? folder, Action<Guid?> move, string title, string top)
    {
        var all = World.PinFolders(Browser.Space.Id).Where(f => !f.IsLive && f.Id != folder).ToList();
        if (all.Count == 0 && folder is null) return null;
        int Depth(PinFolder f) => all.Find(p => p.Id == f.Parent) is { } parent ? Depth(parent) + 1 : 0;
        List<MenuFlyoutItemBase> items = [.. all.Select(f => Ui.Item(new string(' ', 4 * Depth(f)) + f.Name, () => move(f.Id), now != f.Id && (folder is not { } own || Folders.CanMove(own, f.Id, all))))];
        var up = Ui.Item(top, () => move(null), now is not null);
        if (folder is not null) items.InsertRange(0, items.Count > 0 ? [up, Line] : [up]);
        else if (now is not null) items.AddRange([Line, up]);
        return Sub(title, [.. items]);
    }

    public MenuFlyout For(PinFolder folder, Action rename)
    {
        var holds = World.Pins(Browser.Space.Id).Any(p => p.Folder is { } f && Folders.Within(folder.Id, World.PinFolders(Browser.Space.Id)).Contains(f));
        return Menu([
            Ui.Item("Rename Folder", rename),
            Ui.Item(folder.Collapsed ? "Expand Folder" : "Collapse Folder", () => Browser.EditFolder(folder with { Collapsed = !folder.Collapsed })),
            Ui.Item("New Folder Inside", () => NewFolder(folder.Id)),
            MoveToFolder(folder.Parent, folder.Id, to => Browser.MovePin(folder.Id, new(to)), "Move Folder To", "Top of Pinned Rows"),
            Line,
            Ui.Item("Delete Folder", () => Browser.DeleteFolder(folder, andPins: false)),
            holds ? Ui.Item("Delete Folder and Pins", () => Browser.DeleteFolder(folder, andPins: true)) : null,
        ]);
    }

    // MARK: a space

    public MenuFlyout For(Space here)
    {
        var at = World.Spaces.IndexOf(here);
        List<MenuFlyoutItemBase?> items = [.. World.Spaces.Select((s, i) =>
        {
            var item = Tick(s.Name, s == here, () => Browser.Switch(s));
            item.Icon = Symbol(s);
            if (i < 9) item.KeyboardAcceleratorTextOverride = $"Alt+{i + 1}";
            return item;
        })];
        items.AddRange([Line, Of("spaces.new"), Line,
            Ui.Item($"Rename “{here.Name}”…", () => _ = window.AskName("Rename Space", here.Name, name => { if (name.Trim() is { Length: > 0 } given) { here.Name = given; World.SaveSpaces(); } })),
            Sub("Icon", [.. Space.Icons.Select(i =>
            {
                var item = Tick(i.Name, here.Symbol(at == 0) == i.Symbol, () => { here.Icon = i.Symbol; World.SaveSpaces(); });
                item.Icon = Symbol(i.Symbol, window.Theme.Ink);
                return item;
            })]),
            Ui.Item("Colour…", () => window.DispatcherQueue.TryEnqueue(window.ChooseColour)),
            Browser.Row.Groups.Exists(g => !g.Collapsed) ? Ui.Item("Fold All Groups", () => Browser.FoldGroups(true)) : null,
            Browser.Row.Groups.Exists(g => g.Collapsed) ? Ui.Item("Unfold All Groups", () => Browser.FoldGroups(false)) : null,
            at > 0 ? Ui.Item("Move Left", () => World.MoveSpace(here, at - 1)) : null,
            at < World.Spaces.Count - 1 ? Ui.Item("Move Right", () => World.MoveSpace(here, at + 1)) : null]);
        if (World.Spaces.Count > 1)
            items.AddRange([Line, Ui.Item($"Delete “{here.Name}”…", () => _ = window.Sure($"Delete “{here.Name}”?",
                World.SharesSignIns(here) ? "Its tabs and pins close. Your sign-ins, history and bookmarks stay."
                    : "Its tabs and pins close, and its cookies and sign-ins are erased from this PC. History and bookmarks stay.",
                "Delete", () => window.DeleteSpace(here)))]);
        return Menu(items);
    }
}
