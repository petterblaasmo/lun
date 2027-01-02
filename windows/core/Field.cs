namespace Lun;

/// What the address field lists and where Return goes
/// (Sources/Search/Browser.swift's placeOffers and submit).
public static class Field
{
    /// The words that run a command when they are all that was typed.
    private static readonly (string Id, string Title, string[] Words)[] Commands =
    [
        ("file.newTab", "New Tab", ["new tab"]),
        ("spaces.new", "New Space", ["new space"]),
        ("view.fold", "Toggle Sidebar", ["toggle sidebar", "sidebar"]),
    ];

    private static Suggestion Row((string Id, string Title, string[] Words) c) => new(c.Title, c.Title, c.Id, PlaceKind.Command);

    public static Suggestion NewTab => Row(Commands[0]);

    public static List<Suggestion> Offers(World world, string typed, string region = "")
    {
        var text = typed.Trim();
        if (text.Length == 0) return [];
        List<Suggestion> rows = [];
        var whole = Commands.FirstOrDefault(c => c.Words.Contains(text.ToLowerInvariant()));
        if (whole.Id is not null) rows.Add(Row(whole));
        var places = world.History.Suggestions(text, 5, world.Now, region);
        rows.AddRange(places.Take(3));
        if (Address.Url(text) is null) rows.Add(new(text, text, Engine.Url(world.Prefs.Engine, text), PlaceKind.Search));
        rows.AddRange(places.Skip(3));
        if (whole.Id is null && text.Length >= 3)
            rows.AddRange(Commands.Where(c => c.Words.Any(w => w.Split(' ').Prepend(w).Any(p => p.StartsWith(text, StringComparison.OrdinalIgnoreCase)))).Take(1).Select(Row));
        return [.. rows.DistinctBy(r => (r.Key, r.Kind == PlaceKind.Command))];
    }

    /// Open tabs for Ctrl+K, most recent first.
    public static List<Tab> Tabs(Browser browser, string typed)
    {
        var words = typed.ToLowerInvariant().Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries);
        return [.. browser.Row.Tabs.Where(t => t != browser.Active && !t.IsBlank).OrderByDescending(t => t.Touched)
            .Where(t => $"{t.Shown} {t.Title} {Address.Key(t.Url)}".ToLowerInvariant() is var all && words.All(all.Contains))];
    }

    /// Where the words go: an address as it is, anything else to the engine.
    public static string? Destination(World world, string typed) =>
        typed.Trim() is not { Length: > 0 } text ? null : Address.Url(text) ?? Engine.Url(world.Prefs.Engine, text);
}
