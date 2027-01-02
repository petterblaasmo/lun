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
    public List<SessionGroup> Groups { get; internal set; } = [];
    public SessionGroup? GroupOf(Tab tab) => tab.GroupID is { } id ? Groups.Find(g => g.Id == id) : null;

    /// What is drawn of a group: nothing inside a folded one but the tab in
    /// front, and that only in the outermost one that is folded.
    public List<Tab> Shown(SessionGroup group)
    {
        var around = Lun.Groups.Around(group.Id, Groups);
        if (around.Exists(g => g.Collapsed)) return [];
        if (!group.Collapsed) return [.. Tabs.Where(t => !t.IsPinned && t.GroupID == group.Id)];
        var front = SplitOf(Active)?.Tabs[0] ?? Active;
        return front is { IsPinned: false, GroupID: { } its } && Lun.Groups.Within(group.Id, Groups).Contains(its) ? [front, .. SplitOf(front)?.Tabs.Skip(1) ?? []] : [];
    }

    public bool IsShown(Tab tab) => GroupOf(tab) is not { } group || !group.Collapsed && !Lun.Groups.Around(group.Id, Groups).Exists(g => g.Collapsed) || tab == Active || SplitOf(tab) is { } split && split == SplitOf(Active);
    public TabSplit? SplitOf(Tab? tab) => tab is null ? null : Splits.Find(s => s.Tabs.Contains(tab));
}
