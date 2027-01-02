namespace Lun;

/// Where a new tab goes.
public enum Place { End, AfterCurrent, AfterSource }

/// One window's tabs, and everything that can be done with them. It draws
/// nothing: the window listens to Changed. The rules are the Mac's
/// (Sources/Search/Browser.swift).
public sealed class Browser
{
    private sealed record Closed(SessionEntry Entry, int Index, Guid Space, List<Guid>? Beside, DateTimeOffset At);

    public const int MostClosed = 12;

    private readonly Dictionary<Guid, Row> rows = [];
    private readonly Dictionary<Guid, SessionShape> unread = [];
    private readonly List<List<Closed>> closed = [];

    public World World { get; }
    public Guid Id { get; }
    public Space Space { get; private set; }
    public Row Row => RowOf(Space.Id);
    public Tab? Active => Row.Active;
    public TabSplit? ActiveSplit => Row.SplitOf(Active);
    public bool Folded { get; private set; }
    public string? Frame { get; set; }
    public bool CanReopen => closed.Count > 0 || World.Closed.Count > 0;
    /// The last thing closed was a window, not a tab here.
    public bool ReopensWindow => World.Closed.Count > 0 && (closed.Count == 0 || World.Closed[^1].At > closed[^1][0].At);

    public event Action? Changed;
    /// A tab's own look changed: title, icon, loading, sound.
    public event Action<Tab>? Told;
    /// The tab's page isn't needed any more: it closed, or was put down.
    public event Action<Tab>? Dropped;
    /// The tab should show its address, from the start.
    public event Action<Tab>? Goes;
    public event Action? Closes;

    public Browser(World world, WindowRecord? record = null)
    {
        World = world;
        Id = record?.Id ?? Guid.NewGuid();
        Frame = record?.Frame;
        Folded = record?.Folded == true;
        foreach (var (space, shape) in record?.Rows ?? []) if (Guid.TryParse(space, out var id)) unread[id] = shape;
        Space = world.Find(record?.Space ?? Space.First) ?? world.Spaces[0];
        world.Windows.Add(this);
        Arrive();
    }

    // MARK: rows

    /// A space's tabs, read from what was saved the first time they are asked
    /// for.
    public Row RowOf(Guid space)
    {
        if (rows.TryGetValue(space, out var row)) return row;
        rows[space] = row = new();
        unread.Remove(space, out var shape);
        var entries = new Dictionary<int, Tab>();
        for (var i = 0; i < (shape?.Tabs.Count ?? 0); i++)
        {
            var entry = shape!.Tabs[i];
            var pin = entry.PinID is { } id ? World.Pins(space).FirstOrDefault(p => p.Id == id) : null;
            if (entry.PinID is not null && pin is null || pin is not null && row.Tabs.Exists(t => t.Pin?.Id == pin.Id)) continue;
            row.Tabs.Add(entries[i] = new Tab
            {
                Url = pin?.Home ?? entry.Url, Title = pin is null ? entry.Title : "", Name = pin is null ? entry.Name : null, Pin = pin,
                GroupID = entry.GroupID, Touched = entry.Touched ?? World.Now, Muted = entry.Muted,
            });
        }
        row.Groups = Groups.Ordered(shape?.Groups ?? []);
        Sync(space, row);
        foreach (var split in shape?.Splits ?? [])
        {
            var tabs = split.Tabs.Select(i => entries.GetValueOrDefault(i)).OfType<Tab>().Where(t => !t.IsPinned && row.SplitOf(t) is null).Distinct().ToList();
            if (tabs.Count is < 2 or > TabSplit.Most) continue;
            row.Splits.Add(new(tabs, split.Axis == "vertical", split.Sizes) { Focused = split.Focused is { } f ? entries.GetValueOrDefault(f) : null, Together = split.Together, Name = split.Name });
        }
        Arrange(space, row);
        row.Active = shape is not null ? entries.GetValueOrDefault(shape.Active) : null;
        return row;
    }

    /// The space's pins each have a tab here, and no tab has a pin that is
    /// gone.
    private void Sync(Guid space, Row row)
    {
        var pins = World.Pins(space);
        foreach (var tab in row.Tabs.Where(t => t.IsPinned).ToList())
        {
            if (pins.FirstOrDefault(p => p.Id == tab.Pin!.Id) is { } pin) { tab.Pin = pin; continue; }
            if (!tab.Awake) row.Tabs.Remove(tab); // put down: nothing to keep
            tab.Pin = null;
        }
        foreach (var pin in pins.Where(p => !row.Tabs.Exists(t => t.Pin?.Id == p.Id)))
            row.Tabs.Add(new() { Url = pin.Home, Pin = pin, Touched = World.Now });
        Arrange(space, row);
    }

    internal void TakePins(Guid space)
    {
        if (!rows.TryGetValue(space, out var row)) return;
        Sync(space, row);
        if (row.Active is not null && !row.Tabs.Contains(row.Active)) row.Active = null;
        if (space == Space.Id) Arrive();
    }

    /// Squares, then pinned rows as their folders have them, then the rest. A
    /// split's pages stand together.
    private void Arrange(Guid space, Row row)
    {
        var pins = World.Pins(space);
        var listed = pins.Where(World.IsRow).ToList();
        var lines = Folders.Levels(listed, World.PinFolders(space));
        var order = new Dictionary<Guid, int>();
        foreach (var pin in pins.Where(p => !World.IsRow(p))) order[pin.Id] = order.Count;
        foreach (var line in Folders.Lines(listed, World.PinFolders(space), listed.Select(p => p.Id).ToHashSet())) if (!line.IsFolder) order[line.Id] = order.Count;
        var loose = row.Tabs.Where(t => !t.IsPinned).ToList();
        foreach (var split in row.Splits)
        {
            var at = loose.FindIndex(split.Tabs.Contains);
            loose.RemoveAll(split.Tabs.Contains);
            loose.InsertRange(Math.Min(at, loose.Count), split.Tabs);
        }
        // Each group's tabs in the groups' order, then those in none. A group
        // lasts as long as it, or one inside it, has a tab.
        foreach (var tab in row.Tabs.Where(t => t.GroupID is not null && (t.IsPinned || row.GroupOf(t) is null))) tab.GroupID = null;
        foreach (var gone in row.Groups.Where(g => Groups.Within(g.Id, row.Groups) is var inside && !loose.Exists(t => t.GroupID is { } id && inside.Contains(id))).ToList()) { row.Groups.Remove(gone); goneGroups[gone.Id] = gone; }
        loose = [.. row.Groups.SelectMany(g => loose.Where(t => t.GroupID == g.Id)), .. loose.Where(t => t.GroupID is null)];
        var pinned = row.Tabs.Where(t => t.IsPinned).OrderBy(t => order.GetValueOrDefault(t.Pin!.Id, int.MaxValue)).ToList();
        row.Tabs.Clear();
        row.Tabs.AddRange(pinned);
        row.Tabs.AddRange(loose);
    }

    private int FirstLoose => Row.Tabs.TakeWhile(t => t.IsPinned).Count();

    /// The pinned rows as drawn, with the pages in use shown in shut folders.
    public List<PinLine> PinLines()
    {
        var listed = World.Pins(Space.Id).Where(World.IsRow).ToList();
        var open = Row.Tabs.Where(t => t.IsPinned && (t.Awake || t == Active)).Select(t => t.Pin!.Id).ToHashSet();
        return World.Prefs.ListsPins ? Folders.Lines(listed, World.PinFolders(Space.Id), open) : [];
    }

    private void Tell() { Arrange(Space.Id, Row); Changed?.Invoke(); World.Soon(); }

    // MARK: opening and choosing

    public Tab Open(string url, Place place = Place.End, bool front = true, Tab? source = null, bool adopted = false)
    {
        source ??= place == Place.AfterSource ? Active : null;
        var tab = new Tab { Url = url, Touched = World.Now, Opener = source, GroupID = source?.GroupID, Awake = adopted };
        var tabs = Row.Tabs;
        var at = tabs.Count;
        if (place == Place.AfterCurrent && Active is { } current) at = After(current);
        if (place == Place.AfterSource && source is not null && tabs.Contains(source))
            for (at = After(source); at < tabs.Count && tabs[at].Opener == source; at++) { }
        tabs.Insert(at, tab);
        if (front) Select(tab); else Tell();
        return tab;
    }

    /// The place after a tab: after its whole split, and never among the pins.
    private int After(Tab tab) => Math.Max(FirstLoose, Row.Tabs.IndexOf(Row.SplitOf(tab)?.Tabs[^1] ?? tab) + 1);

    /// A new empty tab, or the one that is there already.
    public Tab OpenBlank()
    {
        if (Row.Tabs.Find(t => t.IsBlank && t.Draft.Length == 0 && t.GroupID is null && Row.SplitOf(t) is null) is not { } blank) return Open("");
        Select(blank);
        return blank;
    }

    public void Select(Tab tab)
    {
        if (!Row.Tabs.Contains(tab)) return;
        var left = Row.Active;
        Row.Active = tab;
        tab.Touched = World.Now;
        if (Row.SplitOf(tab) is { } split) { split.Focused = tab; foreach (var page in split.Tabs) Wake(page); }
        Wake(tab);
        // An empty tab nobody wrote in goes when it is left.
        if (left is { IsBlank: true, Draft.Length: 0 } && left != tab && Row.SplitOf(left) is null) Row.Tabs.Remove(left);
        Tell();
    }

    private void Wake(Tab tab)
    {
        if (tab.IsBlank || tab.Awake && !tab.Stale) return;
        tab.Awake = true;
        tab.Stale = false;
        Goes?.Invoke(tab);
    }

    /// The pages' processes are gone. One on screen loads again at once, but
    /// twice a minute at most: a page that takes its process down as it
    /// loads would go on for ever. The others load when they are looked at.
    public void Ended(IReadOnlyList<Tab> tabs)
    {
        var shown = ActiveSplit?.Tabs ?? (Active is { } one ? [one] : []);
        foreach (var tab in tabs)
        {
            tab.Stale = true;
            tab.Loading = tab.Playing = false;
            if (!shown.Contains(tab)) { Told?.Invoke(tab); continue; }
            var now = World.Now;
            tab.Ends.RemoveAll(t => now - t > TimeSpan.FromMinutes(1));
            tab.Ends.Add(now);
            if (tab.Ends.Count <= 2) Wake(tab); else Told?.Invoke(tab);
        }
    }

    /// A page closes itself. Only one a page opened may: a tab you opened
    /// isn't the page's to close. Then back to the one that opened it.
    public void ClosesItself(Tab tab)
    {
        if (tab.Opener is not { } opener || tab.IsPinned || !Row.Tabs.Contains(tab)) return;
        if (Row.Tabs.Contains(opener)) Select(opener);
        Close(tab);
    }

    /// The tab shows another page.
    public void Go(Tab tab, string url)
    {
        tab.Url = url;
        tab.Title = "";
        tab.Draft = "";
        tab.Awake = true;
        tab.Stale = false;
        Goes?.Invoke(tab);
        Tell();
    }

    public void Step(int by)
    {
        if (Active is not { } tab) return;
        // A split is one place.
        var places = Places();
        var at = places.FindIndex(p => p == tab || Row.SplitOf(p)?.Tabs.Contains(tab) == true);
        Select(Focus(places[((at + by) % places.Count + places.Count) % places.Count]));
    }

    /// The nth place from 1; 9 is always the last.
    public void SelectAt(int number)
    {
        var places = Places();
        if (number == 9 ? places.Count > 0 : number <= places.Count) Select(Focus(places[number == 9 ? ^1 : number - 1]));
    }

    private List<Tab> Places()
    {
        var shown = PinLines().Where(l => !l.IsFolder).Select(l => l.Id).ToHashSet();
        return [.. Row.Tabs.Where(t => (Row.SplitOf(t) is not { } split || split.Tabs[0] == t) && (t.Pin is not { } pin || !World.IsRow(pin) || shown.Contains(pin.Id)) && Row.IsShown(t))];
    }

    private Tab Focus(Tab tab) => Row.SplitOf(tab)?.Focused ?? tab;

    /// Most recently seen first, for Ctrl+Tab. Sleeping pins are left out.
    public List<Tab> Recent() => [.. Row.Tabs.Where(t => !t.IsPinned || t.Awake).OrderByDescending(t => t == Active).ThenByDescending(t => t.Touched)];

    // MARK: closing

    public void Close(Tab tab)
    {
        if (tab.IsPinned) PutDown(tab); else CloseAll([tab]);
    }

    /// Several at once come back at once.
    public void CloseAll(IReadOnlyList<Tab> tabs)
    {
        tabs = [.. tabs.Where(t => Row.Tabs.Contains(t) && !t.IsPinned)];
        if (tabs.Count == 0) return;
        var keep = tabs.Where(t => !t.IsBlank).Select(t => new Closed(Entry(t), Row.Tabs.IndexOf(t), Space.Id, Row.SplitOf(t)?.Tabs.Where(o => o != t).Select(o => o.Id).ToList(), World.Now)).ToList();
        if (keep.Count > 0) { closed.Add(keep); if (closed.Count > MostClosed) closed.RemoveAt(0); }

        var loose = Row.Tabs.Count(t => !t.IsPinned);
        var real = tabs.Any(t => !t.IsBlank);
        var next = Active is { } active && tabs.Contains(active) ? After(active, tabs) : Active;
        foreach (var tab in tabs)
        {
            if (Row.SplitOf(tab) is { } split && !split.Remove(tab)) Row.Splits.Remove(split);
            Row.Tabs.Remove(tab);
            Dropped?.Invoke(tab);
        }
        if (next is null)
        {
            // The last one. A page leaves an empty tab; an empty tab leaves
            // nothing, and the window goes.
            if (real ? World.Prefs.CloseWindow : loose <= tabs.Count && !World.Prefs.KeepWindow && World.Spaces.Count < 2) { World.Soon(); Closes?.Invoke(); return; }
            Row.Active = null;
            Open("");
            return;
        }
        if (next != Active) { Row.Active = null; Select(next); } else Tell();
    }

    /// Which tab is in front once these are gone.
    private Tab? After(Tab tab, IReadOnlyList<Tab> going)
    {
        bool Stays(Tab? t) => t is not null && !going.Contains(t);
        if (Row.SplitOf(tab)?.Partner(tab) is { } partner && Stays(partner)) return partner;
        var loose = Row.Tabs.Where(t => !t.IsPinned && t != tab && !going.Contains(t)).ToList();
        var pins = Row.Tabs.Where(t => t.IsPinned).OrderByDescending(t => t.Awake).ThenByDescending(t => t.Touched).ToList();
        if (loose.Count == 0) return tab.IsBlank ? pins.Find(p => p.Awake) : World.Prefs.NewAfterLast ? null : pins.Find(p => p.Awake);
        var before = Recent().Where(t => t != tab && Stays(t)).FirstOrDefault();
        if (before is not null && (World.Prefs.CloseGoesBack || before == tab.Opener)) return before;
        var right = Row.Tabs.Skip(Row.Tabs.IndexOf(tab) + 1).FirstOrDefault(Stays);
        return Focus(right ?? loose[^1]);
    }

    /// A pin never closes: its page is let go of, and it waits at its own.
    public void PutDown(Tab tab)
    {
        var inFront = Active == tab;
        tab.Awake = tab.Stale = false;
        tab.Loading = tab.Playing = false;
        tab.Url = tab.Pin!.Home;
        tab.Title = "";
        Dropped?.Invoke(tab);
        if (!inFront) { Tell(); return; }
        var awake = Row.Tabs.Where(t => t != tab && t.Awake).OrderBy(t => t.IsPinned).ThenByDescending(t => t.Touched).FirstOrDefault();
        Row.Active = null;
        if (awake is not null) Select(awake); else OpenBlank();
    }

    public void Reopen()
    {
        if (ReopensWindow) { World.ReopenWindow(); return; }
        if (closed.Count == 0) return;
        var step = closed[^1];
        closed.RemoveAt(closed.Count - 1);
        if (World.Find(step[0].Space) is { } space && space != Space) Switch(space);
        Tab? last = null;
        foreach (var one in step)
        {
            if (one.Entry.GroupID is { } id && !Row.Groups.Exists(g => g.Id == id) && goneGroups.TryGetValue(id, out var group)) Row.Groups = Groups.Ordered([.. Row.Groups, group]);
            var tab = new Tab { Url = one.Entry.Url, Title = one.Entry.Title, Name = one.Entry.Name, Muted = one.Entry.Muted, GroupID = one.Entry.GroupID, Touched = World.Now };
            Row.Tabs.Insert(Math.Clamp(one.Index, FirstLoose, Row.Tabs.Count), tab);
            if (one.Beside?.Select(id => Row.Tabs.Find(t => t.Id == id)).FirstOrDefault(t => t is { IsPinned: false }) is { } partner) Join(tab, partner, Row.SplitOf(partner)?.Vertical == true ? Edge.Bottom : Edge.Right);
            last ??= tab;
        }
        Arrange(Space.Id, Row);
        Select(last!);
    }

    public void Duplicate(Tab tab)
    {
        var at = After(tab);
        var copy = new Tab { Url = tab.Url, Title = tab.Title, Icon = tab.Icon, GroupID = tab.GroupID, Touched = World.Now };
        Row.Tabs.Insert(at, copy);
        Select(copy);
    }

    public void Rename(Tab tab, string name)
    {
        name = name.Trim();
        if (tab.Pin is { } pin) { EditPin(pin with { Name = name.Length == 0 ? null : name }); return; }
        tab.Name = name.Length == 0 ? null : name;
        Tell();
    }

    // MARK: moving

    /// Before another loose tab, or last, in a group or in none. A split moves
    /// whole. The group it goes into opens.
    public void Move(Tab tab, Tab? before, Guid? group = null)
    {
        if (tab.IsPinned) { Unpin(tab); }
        var moving = Row.SplitOf(tab)?.Tabs.ToList() ?? [tab];
        if (before is not null && moving.Contains(before)) return;
        foreach (var one in moving) one.GroupID = group;
        if (group is { } id && Row.Groups.Find(g => g.Id == id) is { Collapsed: true } shut) Put(shut with { Collapsed = false });
        before = Row.SplitOf(before)?.Tabs[0] ?? before;
        Row.Tabs.RemoveAll(moving.Contains);
        var at = before is null ? -1 : Row.Tabs.IndexOf(before);
        Row.Tabs.InsertRange(at < 0 ? Row.Tabs.Count : Math.Max(at, FirstLoose), moving);
        Tell();
    }

    /// One place up or down, within the pins or within the rest.
    public void Nudge(Tab tab, int by)
    {
        if (tab.Pin is { } pin)
        {
            var kin = World.Pins(Space.Id).Where(p => World.IsRow(p) == World.IsRow(pin) && p.Folder == pin.Folder).ToList();
            var to = kin.FindIndex(p => p.Id == pin.Id) + by;
            if (to < 0 || to >= kin.Count) return;
            MovePin(pin.Id, new(pin.Folder, by < 0 ? kin[to].Id : to + 1 < kin.Count ? kin[to + 1].Id : null));
            return;
        }
        var places = Row.Tabs.Where(t => !t.IsPinned && t.GroupID == tab.GroupID && (Row.SplitOf(t) is not { } s || s.Tabs[0] == t)).ToList();
        var at = places.IndexOf(Row.SplitOf(tab)?.Tabs[0] ?? tab) + by;
        if (at < 0 || at >= places.Count) return;
        Move(tab, by < 0 ? places[at] : at + 1 < places.Count ? places[at + 1] : null, tab.GroupID);
    }

    // MARK: groups

    private readonly Dictionary<Guid, SessionGroup> goneGroups = [];

    private void Put(SessionGroup group) => Row.Groups = [.. Row.Groups.Select(g => g.Id == group.Id ? group : g)];

    public SessionGroup? NewGroup(Tab tab)
    {
        if (tab.IsPinned) return null;
        var group = new SessionGroup { Id = Guid.NewGuid(), Name = $"Group {Row.Groups.Count + 1}" };
        Row.Groups.Add(group);
        Move(tab, null, group.Id);
        return group;
    }

    public void EditGroup(SessionGroup group) { Put(group); Tell(); }

    public void RenameGroup(SessionGroup group, string name)
    {
        name = name.Trim();
        if (name.Length > 0) EditGroup(group with { Name = name });
    }

    public void FoldGroups(bool fold) { Row.Groups = [.. Row.Groups.Select(g => g with { Collapsed = fold })]; Tell(); }

    /// Its tabs, and the groups inside it, go up into the one that held it.
    public void Ungroup(SessionGroup group)
    {
        foreach (var tab in Row.Tabs.Where(t => t.GroupID == group.Id)) tab.GroupID = group.Parent;
        Row.Groups = Groups.Ordered([.. Row.Groups.Where(g => g.Id != group.Id).Select(g => g.Parent == group.Id ? g with { Parent = group.Parent } : g)]);
        Tell();
    }

    private List<Tab> TabsIn(SessionGroup group) => Groups.Within(group.Id, Row.Groups) is var inside ? [.. Row.Tabs.Where(t => t.GroupID is { } id && inside.Contains(id))] : [];

    /// Together, so one Reopen brings the group back whole.
    public void CloseGroup(SessionGroup group) => CloseAll(TabsIn(group));

    public void NewTabIn(SessionGroup group)
    {
        if (group.Collapsed) Put(group with { Collapsed = false });
        var tab = new Tab { Touched = World.Now, GroupID = group.Id };
        Row.Tabs.Add(tab);
        Select(tab);
    }

    /// Before another group beside it, or last there.
    public void MoveGroup(SessionGroup group, SessionGroup? before)
    {
        if (before is not null && Groups.Within(group.Id, Row.Groups).Contains(before.Id)) return;
        List<SessionGroup> rest = [.. Row.Groups.Where(g => g.Id != group.Id)];
        rest.Insert(before is null ? rest.Count : rest.FindIndex(g => g.Id == before.Id), group with { Parent = before?.Parent });
        Row.Groups = Groups.Ordered(rest);
        Tell();
    }

    /// Into another group, last there, or out at the top.
    public void NestGroup(SessionGroup group, Guid? into)
    {
        if (into is { } id && Groups.Within(group.Id, Row.Groups).Contains(id)) return;
        Row.Groups = Groups.Ordered([.. Row.Groups.Where(g => g.Id != group.Id), group with { Parent = into }]);
        Tell();
    }

    public void SendGroup(SessionGroup group, Space to)
    {
        if (to == Space) return;
        var (inside, tabs, target) = (Groups.Within(group.Id, Row.Groups), TabsIn(group), RowOf(to.Id));
        target.Groups = Groups.Ordered([.. target.Groups, .. Row.Groups.Where(g => inside.Contains(g.Id)).Select(g => g.Id == group.Id ? g with { Parent = null } : g)]);
        foreach (var tab in tabs.Where(t => !t.IsBlank))
            target.Tabs.Add(new() { Url = tab.Url, Title = tab.Title, Name = tab.Name, Icon = tab.Icon, Muted = tab.Muted, Touched = tab.Touched, GroupID = tab.GroupID });
        CloseAll(tabs);
        if (tabs.Exists(t => !t.IsBlank)) closed.RemoveAt(closed.Count - 1); // not closed: over there
        Arrange(to.Id, target);
        Tell();
    }

    /// The group as a folder of pins.
    public void KeepAsFolder(SessionGroup group)
    {
        var tabs = TabsIn(group).Where(t => !t.IsBlank).ToList();
        var folder = NewFolder();
        RenameFolder(folder, group.Name);
        foreach (var tab in tabs) Pin(tab, asRow: true, place: new(folder.Id));
        CloseAll(TabsIn(group)); // an empty tab can't be pinned
    }

    /// To another space, where it is in front next time.
    public void Send(Tab tab, Space to)
    {
        if (to == Space || tab.IsPinned || tab.IsBlank) return;
        var target = RowOf(to.Id);
        var sent = new Tab { Url = tab.Url, Title = tab.Title, Name = tab.Name, Icon = tab.Icon, Muted = tab.Muted, Touched = World.Now };
        CloseAll([tab]);
        closed.RemoveAt(closed.Count - 1); // it isn't closed, it is over there
        target.Tabs.Add(sent);
        target.Active = sent;
        Tell();
    }

    // MARK: pins

    public void Pin(Tab tab, bool? asRow = null, PinPlace? place = null, Guid? beforeSquare = null)
    {
        if (tab.IsPinned || tab.IsBlank) return;
        if (Row.SplitOf(tab) is { } split && !split.Remove(tab)) Row.Splits.Remove(split);
        var pins = World.Pins(Space.Id);
        var row = World.Prefs.ListsPins && (asRow ?? pins.Any(p => p.Listed == true));
        var host = Address.Bare(Address.Host(tab.Url));
        var pin = new PinDef { Home = tab.Url, Title = tab.Title, Name = tab.Name, Letter = host.Length > 0 ? host[..1].ToUpperInvariant() : "•", Listed = row ? true : null };
        tab.Pin = pin;
        tab.Name = null;
        List<PinDef> list = [.. pins];
        var at = beforeSquare is { } b ? list.FindIndex(p => p.Id == b) : -1;
        list.Insert(at < 0 ? list.Count : at, pin);
        if (row && place is { } where) Lay(list, (rows, folders) => Folders.Move(pin.Id, where, rows, folders));
        else World.SetPins(Space.Id, list);
    }

    /// Its page stays, at the top of the rest.
    public void Unpin(Tab tab)
    {
        if (tab.Pin is not { } pin) return;
        tab.Pin = null;
        tab.Name = pin.Name;
        if (tab.Title.Length == 0) tab.Title = pin.Title;
        World.SetPins(Space.Id, [.. World.Pins(Space.Id).Where(p => p.Id != pin.Id)]);
        Row.Tabs.Remove(tab);
        Row.Tabs.Insert(FirstLoose, tab);
        Tell();
    }

    public void DeletePin(Tab tab)
    {
        Unpin(tab);
        Close(tab);
    }

    public void GoHome(Tab tab) { if (tab.Pin is { } pin) Go(tab, pin.Home); }
    public void Repin(Tab tab) { if (tab.Pin is { } pin) EditPin(pin with { Home = tab.Url, Title = tab.Title }); }
    public void ShowAsRow(Tab tab, bool row) { if (tab.Pin is { } pin) EditPin(pin with { Listed = row ? true : null, Folder = null }); }

    private void EditPin(PinDef pin) => World.SetPins(Space.Id, [.. World.Pins(Space.Id).Select(p => p.Id == pin.Id ? pin : p)]);

    /// A pinned row or a folder to a place among the rows.
    public void MovePin(Guid id, PinPlace to)
    {
        var pins = World.Pins(Space.Id);
        if (pins.FirstOrDefault(p => p.Id == id) is { } pin && !World.IsRow(pin)) { MoveSquare(id, to.Before); return; }
        Lay(pins, (rows, folders) => Folders.Move(id, to, rows, folders));
    }

    /// The rows and folders laid anew. Squares are in none, so they stay out.
    private void Lay(IReadOnlyList<PinDef> pins, Func<IReadOnlyList<PinDef>, IReadOnlyList<PinFolder>, (List<PinDef> Pins, List<PinFolder> Folders)> how)
    {
        var laid = how([.. pins.Where(p => p.Listed == true)], World.PinFolders(Space.Id));
        World.SetPins(Space.Id, [.. pins.Where(p => p.Listed != true), .. laid.Pins], laid.Folders);
    }

    public void MoveSquare(Guid id, Guid? before)
    {
        List<PinDef> pins = [.. World.Pins(Space.Id)];
        if (id == before || pins.Find(p => p.Id == id) is not { } pin) return;
        pins.Remove(pin);
        var at = before is { } b ? pins.FindIndex(p => p.Id == b) : -1;
        pins.Insert(at < 0 ? pins.Count : at, pin);
        World.SetPins(Space.Id, pins);
    }

    public PinFolder NewFolder(Guid? parent = null, Tab? with = null)
    {
        World.Prefs.ListsPins = true;
        // Above its level's pins and under its folders; beside the pin it holds.
        var folder = new PinFolder { Parent = parent ?? with?.Pin?.Folder };
        World.SetFolders(Space.Id, [.. World.PinFolders(Space.Id), folder]);
        if (with?.Pin is { } pin) MovePin(pin.Id, new(folder.Id));
        else if (with is not null) Pin(with, asRow: true, place: new(folder.Id));
        return folder;
    }

    public void EditFolder(PinFolder folder) => World.SetFolders(Space.Id, [.. World.PinFolders(Space.Id).Select(f => f.Id == folder.Id ? folder : f)]);

    public void RenameFolder(PinFolder folder, string name)
    {
        name = name.Trim();
        if (name.Length > 0) EditFolder(folder with { Name = name.Length > 200 ? name[..200] : name });
    }

    /// The folder alone, and what it held takes its place; or all of it.
    public void DeleteFolder(PinFolder folder, bool andPins)
    {
        var (pins, folders) = (World.Pins(Space.Id), World.PinFolders(Space.Id));
        if (!andPins) { Lay(pins, (rows, all) => Folders.Dissolve(folder.Id, rows, all)); return; }
        var inside = Folders.Within(folder.Id, folders);
        var going = pins.Where(p => p.Folder is { } f && inside.Contains(f)).ToList();
        var step = going.Select(p => new Closed(new() { Url = p.Home, Title = p.Title, Name = p.Name }, FirstLoose, Space.Id, null, World.Now)).ToList();
        if (step.Count > 0) closed.Add(step);
        foreach (var tab in Row.Tabs.Where(t => t.Pin is { } p && going.Contains(p)).ToList()) { if (tab.Awake) Dropped?.Invoke(tab); tab.Awake = false; }
        World.SetPins(Space.Id, [.. pins.Except(going)], [.. folders.Where(f => !inside.Contains(f.Id))]);
    }

    // MARK: split view

    /// `tab` beside `other`, at one of its edges. Pages that already share a
    /// split only take in one more its own way.
    public void SplitWith(Tab tab, Tab other, Edge edge)
    {
        if (tab == other || !Row.Tabs.Contains(other)) return;
        tab = Loose(tab);
        other = Loose(other);
        Join(tab, other, edge);
        Arrange(Space.Id, Row);
        Row.Active = null;
        Select(tab);
    }

    /// A pin stays where it is, and its page comes along as a tab.
    private Tab Loose(Tab tab)
    {
        if (!tab.IsPinned) return tab;
        var copy = new Tab { Url = tab.Url, Title = tab.Title, Icon = tab.Icon, Touched = World.Now };
        Row.Tabs.Insert(FirstLoose, copy);
        return copy;
    }

    private void Join(Tab tab, Tab other, Edge edge)
    {
        if (Row.SplitOf(tab) is { } old && !old.Remove(tab)) Row.Splits.Remove(old);
        tab.GroupID = other.GroupID;
        var vertical = edge is Edge.Top or Edge.Bottom;
        var before = edge is Edge.Left or Edge.Top;
        if (Row.SplitOf(other) is { } split)
        {
            if (!split.IsFull) { if (split.Tabs.Count == 2 && split.Vertical != vertical) split.Vertical = vertical; split.Insert(tab, other, before); }
            return;
        }
        Row.Splits.Add(new(before ? [tab, other] : [other, tab], vertical));
    }

    /// An empty page to the right, or the split undone if there is one.
    public void ToggleSplit()
    {
        if (ActiveSplit is not null) { Separate(); return; }
        if (Active is not { IsBlank: false } tab) return;
        var blank = new Tab { Touched = World.Now };
        Row.Tabs.Insert(After(tab), blank);
        SplitWith(blank, tab, Edge.Right);
    }

    public void TakeOut(Tab tab)
    {
        if (Row.SplitOf(tab) is not { } split) return;
        if (!split.Remove(tab)) Row.Splits.Remove(split);
        Row.Tabs.Remove(tab);
        Row.Tabs.Insert(Row.Tabs.IndexOf(split.Tabs[^1]) + 1, tab);
        Tell();
    }

    public void Separate()
    {
        if (ActiveSplit is not { } split) return;
        Row.Splits.Remove(split);
        foreach (var blank in split.Tabs.Where(t => t.IsBlank && t != Active).ToList()) Row.Tabs.Remove(blank);
        Tell();
    }

    public void SwapSplit() { if (ActiveSplit is { } split) { split.Swap(); Arrange(Space.Id, Row); Tell(); } }
    public void RotateSplit() { if (ActiveSplit is { } split) { split.Vertical = !split.Vertical; Tell(); } }
    public void EvenSplit() { if (ActiveSplit is { } split) { split.EvenOut(); Tell(); } }
    public void DragSplit(int index, double by) { if (ActiveSplit is { } split) { split.Drag(index, by); Tell(); } }

    // MARK: spaces

    public void Switch(Space space)
    {
        if (space == Space || !World.Spaces.Contains(space)) return;
        if (Active is { IsBlank: true, Draft.Length: 0 } blank && Row.SplitOf(blank) is null) { Row.Tabs.Remove(blank); Row.Active = null; }
        Space = space;
        Arrive();
    }

    /// What is in front in this space, or its first tab, or an empty one.
    private void Arrive()
    {
        var tab = Active ?? Row.Tabs.Find(t => !t.IsPinned);
        if (tab is null) Open(""); else Select(tab);
    }

    internal void LetGo(Space space, Space next)
    {
        if (rows.TryGetValue(space.Id, out var row)) foreach (var tab in row.Tabs) Dropped?.Invoke(tab);
        if (Space == space) Switch(next);
        rows.Remove(space.Id);
        unread.Remove(space.Id);
        closed.RemoveAll(step => step[0].Space == space.Id);
    }

    public void Fold() { Folded = !Folded; Tell(); }

    // MARK: what a page tells

    public void Arrived(Tab tab, string url)
    {
        // Of a page with its text in the address, the engine says nothing.
        if (tab.Url == url || url is "" or "about:blank") return;
        tab.Url = url;
        Told?.Invoke(tab);
        World.Soon();
    }

    public void Finished(string url, string title)
    {
        if (World.Prefs.KeepsHistory) World.History.Record(url, title, World.Now);
    }

    public void Titled(Tab tab, string title)
    {
        if (tab.Title == title) return;
        tab.Title = title;
        World.History.Retitle(tab.Url, title);
        Told?.Invoke(tab);
        World.Soon();
    }

    public void Look(Tab tab, bool? loading = null, bool? playing = null, bool? muted = null, string? icon = null)
    {
        tab.Loading = loading ?? tab.Loading;
        tab.Playing = playing ?? tab.Playing;
        tab.Muted = muted ?? tab.Muted;
        tab.Icon = icon ?? tab.Icon;
        Told?.Invoke(tab);
    }

    // MARK: saving

    private static SessionEntry Entry(Tab t) => new()
    {
        Url = t.Url, Title = t.Title, Name = t.Name, Pin = t.Pin?.Letter, Home = t.Pin?.Home, PinID = t.Pin?.Id, Listed = t.Pin?.Listed,
        GroupID = t.GroupID, Touched = t.Touched, Muted = t.Muted,
    };

    public SessionShape? Shape(Guid space)
    {
        if (!rows.TryGetValue(space, out var row)) return unread.GetValueOrDefault(space);
        var kept = row.Tabs.Where(t => !t.IsBlank).ToList();
        return new()
        {
            Tabs = [.. kept.Select(Entry)],
            Active = row.Active is { } active ? kept.IndexOf(active) : -1,
            Groups = row.Groups.Count > 0 ? row.Groups : null,
            Splits = [.. row.Splits.Select(s => (Split: s, At: s.Tabs.Select(t => kept.IndexOf(t)).ToList())).Where(s => s.At.TrueForAll(i => i >= 0)).Select(s => new SessionSplit
            {
                Tabs = s.At, Axis = s.Split.Vertical ? "vertical" : "horizontal", Sizes = s.Split.Sizes, Together = s.Split.Together, Name = s.Split.Name,
                Focused = s.Split.Focused is { } f ? kept.IndexOf(f) : null,
            })],
        };
    }

    public WindowRecord Record(bool withRows) => new()
    {
        Id = Id, Frame = Frame, Space = Space.Id, Folded = Folded ? true : null,
        Rows = withRows ? World.Spaces.Where(s => Shape(s.Id) is not null).ToDictionary(s => s.Id.ToString().ToUpperInvariant(), s => Shape(s.Id)!) : [],
    };
}
