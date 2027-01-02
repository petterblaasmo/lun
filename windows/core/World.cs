namespace Lun;

/// What every window shares: spaces, pins, folders, history and settings, and
/// the files they are kept in.
public sealed class World
{
    private const string SpacesFile = "spaces.json", PinsFile = "pins.json", FoldersFile = "pin-folders.json", HistoryFile = "history.json", WindowsFile = "windows.json", ClosedFile = "closed-windows.json";
    private const int MostClosed = 25;

    private readonly Func<DateTimeOffset> clock;

    public Store Store { get; }
    public Prefs Prefs { get; }
    public History History { get; }
    public List<Space> Spaces { get; }
    public List<Browser> Windows { get; } = [];
    /// The last one closed is last.
    public List<ClosedWindow> Closed { get; private set; } = [];
    private readonly Dictionary<string, List<PinDef>> pins;
    private readonly Dictionary<string, List<PinFolder>> folders;

    /// Something in what is shared changed, and every window shows it.
    public event Action? Changed;
    /// A window that was closed is back, and wants to be drawn.
    public event Action<Browser>? Opens;
    /// Something should be written before long.
    public event Action? Dirty;
    private bool historyDirty;

    public World(Store store, Func<DateTimeOffset>? clock = null)
    {
        Store = store;
        this.clock = clock ?? (() => DateTimeOffset.UtcNow);
        Prefs = new(store);
        Prefs.Changed += Tell;
        Spaces = store.Read<List<Space>>(SpacesFile) is { Count: > 0 } kept ? kept : [new() { Id = Space.First, Name = "Personal" }];
        pins = store.Read<Dictionary<string, List<PinDef>>>(PinsFile) ?? [];
        folders = store.Read<Dictionary<string, List<PinFolder>>>(FoldersFile) ?? [];
        History = new(store.Read<List<Visit>>(HistoryFile));
        History.Changed += () => { historyDirty = true; Dirty?.Invoke(); };
    }

    public DateTimeOffset Now => clock();
    private static string Key(Guid space) => space.ToString().ToUpperInvariant();

    public IReadOnlyList<PinDef> Pins(Guid space) => pins.GetValueOrDefault(Key(space)) ?? [];
    public IReadOnlyList<PinFolder> PinFolders(Guid space) => folders.GetValueOrDefault(Key(space)) ?? [];
    public bool IsRow(PinDef pin) => Prefs.ListsPins && pin.Listed == true;
    public Space? Find(Guid id) => Spaces.Find(s => s.Id == id);
    /// Never told by its place: sync may move it, and its sign-ins stay where
    /// they are.
    public bool SharesSignIns(Space space) => space.Id == Space.First || space.SharesSignIns == true;

    public void SetPins(Guid space, List<PinDef> list, List<PinFolder>? inFolders = null)
    {
        pins[Key(space)] = list;
        Store.Write(PinsFile, pins);
        if (inFolders is not null)
        {
            folders[Key(space)] = inFolders;
            Store.Write(FoldersFile, folders);
        }
        foreach (var window in Windows) window.TakePins(space);
        Tell();
    }

    public void SetFolders(Guid space, List<PinFolder> list) => SetPins(space, [.. Pins(space)], list);

    public Space AddSpace(string name, string? icon, int colour, bool sharesSignIns)
    {
        var space = new Space { Name = name, Icon = icon, Colour = colour, SharesSignIns = sharesSignIns ? true : null };
        Spaces.Add(space);
        SaveSpaces();
        Prefs.Spaces = true;
        return space;
    }

    /// Its tabs and pins close with it. The last one stays.
    public bool DeleteSpace(Space space)
    {
        if (Spaces.Count < 2) return false;
        Remove(space, Spaces.First(s => s != space));
        SaveSpaces();
        return true;
    }

    private void Remove(Space space, Space next)
    {
        foreach (var window in Windows) window.LetGo(space, next);
        Spaces.Remove(space);
        foreach (var window in Closed) window.Record.Rows.Remove(Key(space.Id));
        if (Closed.RemoveAll(w => !w.Holds) > 0) SaveClosed();
        pins.Remove(Key(space.Id));
        folders.Remove(Key(space.Id));
        Store.Write(PinsFile, pins);
        Store.Write(FoldersFile, folders);
        Store.Delete(SessionFile(space.Id));
        Removed?.Invoke(space);
    }

    /// A space went, here or on another device. Its own sign-ins go too.
    public event Action<Space>? Removed;

    /// The spaces as another device left them. Those that are here stay the
    /// same objects, so the windows that show them still do.
    public void AdoptSpaces(IReadOnlyList<Space> list)
    {
        foreach (var space in list.Where(s => Find(s.Id) is null)) Spaces.Add(space);
        foreach (var gone in Spaces.Where(s => !list.Any(l => l.Id == s.Id)).ToList()) Remove(gone, Spaces.First(s => list.Any(l => l.Id == s.Id)));
        foreach (var space in list) Find(space.Id)!.Take(space);
        Spaces.Sort((a, b) => list.ToList().FindIndex(l => l.Id == a.Id).CompareTo(list.ToList().FindIndex(l => l.Id == b.Id)));
        SaveSpaces();
        if (Spaces.Count > 1) Prefs.Spaces = true;
    }

    /// Copies of the lists before sync merges, or takes something away.
    public bool CopyLists() => Store.Copy("synced", SpacesFile, PinsFile, FoldersFile);

    public void MoveSpace(Space space, int to)
    {
        Spaces.Remove(space);
        Spaces.Insert(Math.Clamp(to, 0, Spaces.Count), space);
        SaveSpaces();
    }

    public void SaveSpaces()
    {
        Store.Write(SpacesFile, Spaces);
        Tell();
    }

    private void Tell() => Changed?.Invoke();
    public void Soon() => Dirty?.Invoke();

    private static string SessionFile(Guid space) => space == Space.First ? "session.json" : $"session-{Key(space)}.json";

    /// The windows as they were, the one with the session files first.
    public void Restore()
    {
        var records = Store.Read<List<WindowRecord>>(WindowsFile) is { Count: > 0 } kept ? kept : [new()];
        for (var i = 0; i < records.Count; i++)
        {
            var record = records[i];
            if (i == 0) record = record with { Rows = Spaces.Select(s => (Key(s.Id), Store.Read<SessionShape>(SessionFile(s.Id)))).Where(r => r.Item2 is not null).ToDictionary(r => r.Item1, r => r.Item2!) };
            _ = new Browser(this, record);
        }
        // One that is open isn't closed: a crash between the two files.
        Closed = [.. (Store.Read<List<ClosedWindow>>(ClosedFile) ?? []).Where(c => c.At > Now.AddDays(-30) && !records.Exists(r => r.Id == c.Record.Id))];
    }

    /// Closes one window while others stay. It is kept with its tabs, for
    /// Reopen. Written as closed before it is no longer written as open.
    public void Close(Browser window)
    {
        var closed = new ClosedWindow { Record = window.Record(withRows: true), At = Now, Brief = !Prefs.KeepsHistory };
        Windows.Remove(window);
        if (closed.Holds)
        {
            Closed.Add(closed);
            if (Closed.Count > MostClosed) Closed.RemoveAt(0);
            SaveClosed();
        }
        Save();
    }

    public void ReopenWindow()
    {
        if (Closed.Count == 0) return;
        var record = Closed[^1].Record;
        Closed.RemoveAt(Closed.Count - 1);
        // Its space is gone: one it has tabs in.
        if (Find(record.Space) is null) record = record with { Space = Spaces.Find(s => record.Rows.TryGetValue(Key(s.Id), out var row) && row.Tabs.Exists(t => t.PinID is null))?.Id ?? Spaces[0].Id };
        var window = new Browser(this, record);
        Save();
        SaveClosed();
        Opens?.Invoke(window);
    }

    private void SaveClosed()
    {
        var kept = Closed.Where(c => !c.Brief).ToList();
        if (kept.Count > 0) Store.Write(ClosedFile, kept); else Store.Delete(ClosedFile);
    }

    public void Save()
    {
        if (Windows.Count > 0)
        {
            foreach (var space in Spaces)
                if (Windows[0].Shape(space.Id) is { } shape) Store.Write(SessionFile(space.Id), shape); else Store.Delete(SessionFile(space.Id));
            Store.Write(WindowsFile, Windows.Select((w, i) => w.Record(withRows: i > 0)).ToList());
        }
        if (historyDirty) { Store.Write(HistoryFile, History.All.ToList()); historyDirty = false; }
    }
}
