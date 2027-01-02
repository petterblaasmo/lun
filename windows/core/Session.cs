namespace Lun;

// The saved shapes of a window's tabs (Sources/Search/Session.swift and
// Windows.swift). Fields Windows doesn't use yet are still read and written,
// so nothing is lost on the way through.

public sealed record SessionEntry
{
    public string Url { get; init; } = "";
    public string Title { get; init; } = "";
    public string? Pin { get; init; }
    public string? Name { get; init; }
    public string? Home { get; init; }
    public Guid? GroupID { get; init; }
    public Guid? PinID { get; init; }
    public DateTimeOffset? Touched { get; init; }
    public bool? Listed { get; init; }
    public bool Muted { get; init; }
}

public sealed record SessionSplit
{
    public List<int> Tabs { get; init; } = [];
    public string Axis { get; init; } = "horizontal";
    public List<double> Sizes { get; init; } = [];
    public int? Focused { get; init; }
    public bool? Together { get; init; }
    public string? Name { get; init; }
}

public sealed record SessionGroup
{
    public Guid Id { get; init; }
    public string Name { get; init; } = "";
    public bool Collapsed { get; init; }
    public int? Colour { get; init; }
    public Guid? Parent { get; init; }
}

public sealed record SessionShape
{
    public List<SessionEntry> Tabs { get; init; } = [];
    public int Active { get; init; } = -1;
    public List<SessionGroup>? Groups { get; init; }
    public List<SessionSplit> Splits { get; init; } = [];
}

public sealed record WindowRecord
{
    public Guid Id { get; init; } = Guid.NewGuid();
    /// "{{x, y}, {w, h}}", as the Mac writes it; from the top left here.
    public string? Frame { get; init; }
    public Guid Space { get; init; } = Lun.Space.First;
    public Dictionary<string, SessionShape> Rows { get; init; } = [];
    public bool? Folded { get; init; }
}

/// A window closed while others stayed open (Sources/Search/ClosedWindows.swift).
public sealed record ClosedWindow
{
    public WindowRecord Record { get; init; } = new();
    public DateTimeOffset At { get; init; }
    /// Closed with Keep History off: never in a file.
    [System.Text.Json.Serialization.JsonIgnore] public bool Brief { get; init; }
    /// Something to bring back. The pins are there anyway.
    [System.Text.Json.Serialization.JsonIgnore] public bool Holds => Record.Rows.Values.Any(r => r.Tabs.Exists(t => t.PinID is null));
}
