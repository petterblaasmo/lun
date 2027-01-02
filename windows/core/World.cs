namespace Lun;

/// What every window shares: spaces, pins, folders, history and settings, and
/// the files they are kept in.
public sealed class World
{
    private const string SpacesFile = "spaces.json", PinsFile = "pins.json", FoldersFile = "pin-folders.json", HistoryFile = "history.json", WindowsFile = "windows.json";

    private readonly Func<DateTimeOffset> clock;

    public Store Store { get; }
    public Prefs Prefs { get; }
    public History History { get; }
    public List<Space> Spaces { get; }
    public List<Browser> Windows { get; } = [];
    private readonly Dictionary<string, List<PinDef>> pins;
    private readonly Dictionary<string, List<PinFolder>> folders;

    /// Something in what is shared changed, and every window shows it.
    public event Action? Changed;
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
    public bool SharesSignIns(Space space) => space == Spaces[0] || space.Id == Space.First || space.SharesSignIns == true;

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
        var next = Spaces.First(s => s != space);
        foreach (var window in Windows) window.LetGo(space, next);
        Spaces.Remove(space);
        pins.Remove(Key(space.Id));
        folders.Remove(Key(space.Id));
        Store.Write(PinsFile, pins);
        Store.Write(FoldersFile, folders);
        Store.Delete(SessionFile(space.Id));
        SaveSpaces();
        return true;
    }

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
