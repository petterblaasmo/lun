namespace Lun;

/// A page in a row of tabs, or a place for one. The web view itself belongs
/// to the window; this is what there is to know about it.
public sealed class Tab
{
    public Guid Id { get; } = Guid.NewGuid();
    public string Url { get; internal set; } = "";
    public string Title { get; internal set; } = "";
    public string? Name { get; internal set; }
    public PinDef? Pin { get; internal set; }
    public Guid? GroupID { get; internal set; }
    public DateTimeOffset Touched { get; internal set; }
    public bool Muted { get; internal set; }
    /// A page that has been asked for since the window opened. The others
    /// load when somebody looks at them.
    public bool Awake { get; internal set; }
    /// Its process ended while nobody looked: it loads again when they do.
    public bool Stale { get; internal set; }
    internal List<DateTimeOffset> Ends { get; } = [];
    public bool Loading { get; internal set; }
    public bool Playing { get; internal set; }
    public string? Icon { get; internal set; }
    public Tab? Opener { get; internal set; }
    /// Words typed in the new tab's field and not sent.
    public string Draft { get; set; } = "";

    public bool IsBlank => Url.Length == 0;
    public bool IsPinned => Pin is not null;
    public string Shown => Name ?? Pin?.Name ?? (Title.Length > 0 ? Title : Pin?.Title is { Length: > 0 } kept ? kept
        : IsBlank ? "New Tab" : Address.Bare(Address.Host(Url)) is { Length: > 0 } host ? host : Url);
    /// A pin whose page has gone somewhere else than its own.
    public bool Wandered => Pin is { } pin && Awake && Address.Identity(Url) != Address.Identity(pin.Home);
}

/// One space's tabs in one window: squares, pinned rows, then the rest.
public sealed class Row
{
    public List<Tab> Tabs { get; } = [];
    public Tab? Active { get; internal set; }
    public List<TabSplit> Splits { get; } = [];
    public List<SessionGroup>? Groups { get; internal set; }
    public TabSplit? SplitOf(Tab? tab) => tab is null ? null : Splits.Find(s => s.Tabs.Contains(tab));
}
