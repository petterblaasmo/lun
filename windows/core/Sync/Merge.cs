using System.Text.Encodings.Web;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace Lun;

/// How a list from another device is put together with this one's. The rules
/// are SYNC.md's, and the code follows the Mac's (ICloudSync.swift and
/// PinMerge.swift), so the same two lists come out alike on both. Both run
/// the cases in Tests/sync-cases.
public static class Merge
{
    /// What a record holds, for passing through what this app doesn't know.
    public enum Shape { Device, Pins, Folders, Spaces, Settings }

    /// The fields each shape is ours to set or clear. Any other field in a
    /// record is someone else's and rides along untouched.
    private static readonly Dictionary<Shape, HashSet<string>> Known = new()
    {
        [Shape.Pins] = ["id", "letter", "home", "title", "name", "listed", "folder", "pair", "stacked", "pairName"],
        [Shape.Folders] = ["id", "name", "parent", "feed", "pinsAbove"],
        [Shape.Spaces] = ["id", "name", "colour", "icon", "sharesSignIns", "downloads", "profile", "gradient", "strength", "dial", "ownColour", "grain", "appearance"],
        [Shape.Settings] = ["engine", "custom", "suggest", "look"],
    };

    /// An id as it is in a record's name.
    public static string Name(Guid id) => id.ToString().ToUpperInvariant();

    // MARK: JSON

    private static readonly JsonSerializerOptions Plain = new() { Encoder = JavaScriptEncoder.UnsafeRelaxedJsonEscaping };

    public static string Encode<T>(T value) => Canonical(JsonSerializer.SerializeToNode(value, Store.Json));

    /// JSON with its keys sorted, by one writer, so that what was read and
    /// what goes up are the same text when they say the same.
    public static string Canonical(JsonNode? node) => Sorted(node)?.ToJsonString(Plain) ?? "null";

    public static string? Canonical(string json) => Parse(json) is { } node ? Canonical(node) : null;

    private static JsonNode? Parse(string? json)
    {
        try { return json is null ? null : JsonNode.Parse(json); }
        catch (JsonException) { return null; }
    }

    private static JsonNode? Sorted(JsonNode? node) => node switch
    {
        JsonObject o => new JsonObject(o.OrderBy(p => p.Key, StringComparer.Ordinal).Select(p => KeyValuePair.Create(p.Key, Sorted(p.Value)))),
        JsonArray a => new JsonArray([.. a.Select(Sorted)]),
        _ => node?.DeepClone(),
    };

    /// A list this app can read, or null: then a newer one wrote it, and it
    /// isn't to be written over. A missing name or address counts as that.
    public static List<T>? List<T>(string? json)
    {
        string[] needs = typeof(T) == typeof(PinDef) ? ["id", "letter", "home", "title"] : typeof(T) == typeof(Space) ? ["id", "name", "colour"] : ["id", "name"];
        if (Parse(json) is not JsonArray list || list.Any(n => n is not JsonObject o || needs.Any(k => o[k] is null))) return null;
        return Read<List<T>>(json);
    }

    public static T? Read<T>(string? json) where T : class
    {
        try { return json is null ? null : JsonSerializer.Deserialize<T>(json, Store.Json); }
        catch (Exception e) when (e is JsonException or FormatException or NotSupportedException) { return null; }
    }

    /// Two versions of a list one after the other, for Outgoing to look
    /// fields up in: one in both is as the second has it.
    public static string? Together(string? one, string? two) =>
        Parse(one) is JsonArray a && Parse(two) is JsonArray b ? new JsonArray([.. a.Concat(b).Select(n => n?.DeepClone())]).ToJsonString(Plain) : two ?? one;

    /// This device's value as it goes up: its own fields as it has them, laid
    /// over the last version written or read, so those it doesn't know stay.
    public static string Outgoing<T>(T value, string? last, Shape shape)
    {
        var mine = JsonSerializer.SerializeToNode(value, Store.Json);
        var before = Parse(last);
        if (shape == Shape.Device || before is null) return Canonical(mine);
        var keys = Known[shape];

        JsonObject Keep(JsonObject ours, JsonObject? old)
        {
            var merged = (JsonObject)ours.DeepClone();
            foreach (var (key, v) in old ?? []) if (!keys.Contains(key)) merged[key] = v?.DeepClone();
            // A row made a square, or taken out of its folder, is said: with
            // the last one just left out, the list would say nothing of rows
            // and read as one from a device that has none (CarryRows).
            if (shape == Shape.Pins) foreach (var key in new[] { "listed", "folder" }) if (!merged.ContainsKey(key) && old?.ContainsKey(key) == true) merged[key] = null;
            return merged;
        }
        if (shape == Shape.Settings) return Canonical(Keep(mine as JsonObject ?? [], before as JsonObject));
        var byId = new Dictionary<string, JsonObject>(StringComparer.OrdinalIgnoreCase);
        foreach (var node in (before as JsonArray ?? []).OfType<JsonObject>()) if (node["id"]?.ToString() is { } id) byId[id] = node;
        return Canonical(new JsonArray([.. (mine as JsonArray ?? []).OfType<JsonObject>().Select(n => Keep(n, byId.GetValueOrDefault(n["id"]!.ToString())))]));
    }

    // MARK: either

    private static Dictionary<Guid, T> ById<T>(IEnumerable<T> list, Func<T, Guid> id)
    {
        var all = new Dictionary<Guid, T>();
        foreach (var item in list) all.TryAdd(id(item), item);
        return all;
    }

    /// Three gone, and half of them or more, is a list that was lost or an
    /// old one, not one thing taken away after another.
    private static bool IsLoss(int gone, int all) => gone >= 3 && gone * 2 >= all;

    /// What is left of two lists, by id, in no order. `both`: one on both
    /// sides that was in the base, the newer list's first. `changed`: enough
    /// to be kept though the other side let it go. `keeps`: what theirs lacks
    /// wasn't let go of there.
    private static Dictionary<Guid, T> Met<T>(Dictionary<Guid, T> theirs, Dictionary<Guid, T> ours, Dictionary<Guid, T> was, bool theirsNewer, bool keeps, Func<T, T, T, T> both, Func<T, T, bool> changed) where T : class
    {
        var left = new Dictionary<Guid, T>();
        foreach (var id in theirs.Keys.Union(ours.Keys))
        {
            var (their, our, before) = (theirs.GetValueOrDefault(id), ours.GetValueOrDefault(id), was.GetValueOrDefault(id));
            if (their is not null && our is not null)
            {
                var (newer, older) = theirsNewer ? (their, our) : (our, their);
                left[id] = before is null ? newer : both(newer, older, before);
            }
            else if (their is not null) { if (before is null || changed(their, before)) left[id] = their; }
            else if (keeps || before is null || changed(our!, before)) left[id] = our!;
        }
        return left;
    }

    /// The order of two lists as one: the newer's (`oursLead`: ours), unless
    /// only the other side moved things about; then the other's new ones,
    /// each after the one it follows there.
    private static List<Guid> Order(IEnumerable<Guid> theirs, IEnumerable<Guid> ours, IReadOnlyList<Guid>? was, bool oursLead)
    {
        List<Guid> lead = [.. oursLead ? ours : theirs], other = [.. oursLead ? theirs : ours];
        var all = lead.Intersect(other).Intersect(was ?? []).ToHashSet();
        List<Guid> Common(IEnumerable<Guid>? list) => [.. (list ?? []).Where(all.Contains)];
        if (Common(lead).SequenceEqual(Common(was)) && !Common(other).SequenceEqual(Common(was))) (lead, other) = (other, lead);
        var there = lead.ToHashSet();
        List<Guid> first = [];
        var after = new Dictionary<Guid, List<Guid>>();
        Guid? last = null;
        foreach (var id in other)
        {
            if (there.Contains(id)) { last = id; continue; }
            if (last is not { } before) first.Add(id);
            else if (after.TryGetValue(before, out var some)) some.Add(id);
            else after[before] = [id];
        }
        var rest = lead.SelectMany(id => after.GetValueOrDefault(id, []).Prepend(id));
        return [.. (last is null || was is not { Count: > 0 } ? rest.Concat(first) : first.Concat(rest)).Distinct()];
    }

    // MARK: pins

    /// Another device's pins met with ours. `was` is the list iCloud last
    /// had: what is missing on one side and unchanged on the other since was
    /// unpinned, and a change beats that. A pin's page, its letter, its name,
    /// where it is filed and its split are each a change of their own; one
    /// changed on both sides is the newer list's.
    ///
    /// Nothing is taken for unpinned there when theirs is a lost list, with
    /// no base, or when what would go couldn't be kept first (`keeps`).
    public static List<PinDef> Pins(IReadOnlyList<PinDef> theirs, IReadOnlyList<PinDef> ours, IReadOnlyList<PinDef>? was, bool theirsNewer, bool keeps = false)
    {
        var (before, here) = (was ?? [], ours);
        theirs = Named(theirs, before);
        ours = Named(ours, before);
        var (known, their, mine) = (ById(before, p => p.Id), ById(theirs, p => p.Id), ById(ours, p => p.Id));
        var lost = IsLost(before, theirs);
        var all = lost || keeps;
        var chosen = Met(their, mine, known, theirsNewer, all, Met,
            (pin, old) => pin.Home != old.Home || pin.Letter != old.Letter || pin.Name != old.Name || !SamePlace(pin, old) || !SameSplit(pin, old));

        // The same page pinned on both sides since is one pin: iCloud's, so
        // that every device lets the same one go. From a lost list, the one
        // everybody had already. One for one: two of a page pinned here on
        // purpose aren't both taken for the one pinned there.
        List<PinDef> New(IReadOnlyList<PinDef> list, Dictionary<Guid, PinDef> other) => [.. list.Where(p => !known.ContainsKey(p.Id) && !other.ContainsKey(p.Id) && chosen.ContainsKey(p.Id))];
        void Drop(IEnumerable<PinDef> list, IEnumerable<PinDef> alreadyIn)
        {
            var homes = alreadyIn.GroupBy(p => p.Home).ToDictionary(g => g.Key, g => g.Count());
            foreach (var pin in list) if (homes.GetValueOrDefault(pin.Home) > 0) { homes[pin.Home]--; chosen.Remove(pin.Id); }
        }
        if (all) Drop(New(theirs, mine), ours.Where(p => known.ContainsKey(p.Id) && !their.ContainsKey(p.Id) && chosen.ContainsKey(p.Id)));
        if (!keeps) Drop(New(ours, their), New(theirs, mine));

        return Named([.. Order(theirs.Select(p => p.Id), ours.Select(p => p.Id), was?.Select(p => p.Id).ToList(), lost || !theirsNewer).Where(chosen.ContainsKey).Select(id => chosen[id])], here);
    }

    /// Each split under the id `other` has for the same pins together. A
    /// `pair` only tells which pins stand side by side: a window gives its
    /// splits new ones each time it opens.
    private static List<PinDef> Named(IReadOnlyList<PinDef> pins, IReadOnlyList<PinDef> other)
    {
        static Dictionary<Guid, string> Splits(IEnumerable<PinDef> list) => list.Where(p => p.Pair is not null).GroupBy(p => p.Pair!.Value)
            .ToDictionary(g => g.Key, g => string.Join(' ', g.Select(p => p.Id).Distinct().Order()));
        var (theirs, ours) = (Splits(other), Splits(pins));
        var known = new Dictionary<string, Guid>();
        foreach (var pin in other) if (pin.Pair is { } pair) known[theirs[pair]] = pair;
        return [.. pins.Select(p => p.Pair is { } pair && known.TryGetValue(ours[pair], out var name) ? p with { Pair = name } : p)];
    }

    /// The pins as they go up over the record as it was: its splits' ids stay.
    public static List<PinDef> PinsUp(IReadOnlyList<PinDef> pins, string? last) => List<PinDef>(last) is { } record ? Named(pins, record) : [.. pins];

    public static bool IsLost(IReadOnlyList<PinDef> known, IReadOnlyList<PinDef> list)
    {
        var (ids, homes) = (list.Select(p => p.Id).ToHashSet(), list.Select(p => p.Home).ToHashSet());
        return IsLoss(known.Count(p => !ids.Contains(p.Id) && !homes.Contains(p.Home)), known.Count);
    }

    private static bool SamePlace(PinDef a, PinDef b) => (a.Listed == true) == (b.Listed == true) && a.Folder == b.Folder;
    private static bool SameSplit(PinDef a, PinDef b) => a.Pair == b.Pair && a.Size == b.Size && a.Stacked == b.Stacked && a.PairName == b.PairName;

    /// A pin both sides have: what the newer list changed, and what only the
    /// older one did.
    private static PinDef Met(PinDef newer, PinDef older, PinDef before)
    {
        var met = newer;
        // Another page beats a new title for the old one: the two go
        // together, and a title may be one the page gave itself.
        if (newer.Home == before.Home && (older.Home != before.Home || newer.Title == before.Title && newer.Titled == before.Titled))
            met = met with { Home = older.Home, Title = older.Title, Titled = older.Titled };
        if (newer.Letter == before.Letter) met = met with { Letter = older.Letter };
        if (newer.Name == before.Name) met = met with { Name = older.Name };
        if (SamePlace(newer, before)) met = met with { Listed = older.Listed, Folder = older.Folder };
        if (SameSplit(newer, before)) met = met with { Pair = older.Pair, Size = older.Size, Stacked = older.Stacked, PairName = older.PairName };
        return met;
    }

    /// Joining: iCloud's pins, then each of ours not there by id or address.
    public static List<PinDef> Joined(IReadOnlyList<PinDef> theirs, IReadOnlyList<PinDef> ours) =>
        [.. theirs, .. ours.Where(p => !theirs.Any(t => t.Id == p.Id || t.Home == p.Home))];

    /// Pins from a device that knows neither rows nor folders: the ones here
    /// keep theirs. Only when nothing in what came says either.
    public static List<PinDef> CarryRows(IReadOnlyList<PinDef> came, string raw, IReadOnlyList<PinDef> local)
    {
        if (Parse(raw) is not JsonArray list || list.OfType<JsonObject>().Any(o => o.ContainsKey("listed") || o.ContainsKey("folder"))) return [.. came];
        return [.. came.Select(p => local.FirstOrDefault(m => m.Id == p.Id) is { } mine ? p with { Listed = mine.Listed, Folder = mine.Folder } : p)];
    }

    // MARK: pin folders

    /// As pins are: a name, the folder that holds it, its feed and its place
    /// among the pins are each a change of their own. `pins`: every pin this
    /// space's lists know, by which a place is told. Whether one is folded,
    /// and a feed's posts, stay this device's.
    public static List<PinFolder> PinFolders(IReadOnlyList<PinFolder> theirs, IReadOnlyList<PinFolder> ours, IReadOnlyList<PinFolder>? was, bool theirsNewer, IReadOnlySet<Guid> pins, bool keeps = false)
    {
        var (known, their, mine) = (ById(was ?? [], f => f.Id), ById(theirs, f => f.Id), ById(ours, f => f.Id));
        var lost = IsLost(was ?? [], theirs);
        var chosen = Met(their, mine, known, theirsNewer, lost || keeps,
            (newer, older, before) => newer with
            {
                Name = newer.Name == before.Name ? older.Name : newer.Name,
                Parent = newer.Parent == before.Parent ? older.Parent : newer.Parent,
                Feed = newer.Feed == before.Feed ? older.Feed : newer.Feed,
            },
            (folder, old) => folder.Name != old.Name || folder.Parent != old.Parent || folder.Feed != old.Feed);

        foreach (var (id, our) in mine)
        {
            if (!chosen.ContainsKey(id) || !their.TryGetValue(id, out var there)) continue;
            var before = Above(known.GetValueOrDefault(id)?.PinsAbove, pins) ?? [];
            bool Moved(PinFolder folder) => Above(folder.PinsAbove, pins) is { } now && !now.SetEquals(before);
            var (newer, older) = theirsNewer ? (there, our) : (our, there);
            chosen[id] = chosen[id] with { PinsAbove = Moved(newer) ? newer.PinsAbove : Moved(older) ? older.PinsAbove : our.PinsAbove };
        }
        List<PinFolder> list = [.. Order(theirs.Select(f => f.Id), ours.Select(f => f.Id), was?.Select(f => f.Id).ToList(), lost || !theirsNewer).Where(chosen.ContainsKey).Select(id => chosen[id])];
        // Kept, with the folder holding it deleted on the other side, or two
        // each moved into the other: at the top, never nowhere.
        return Folders.Sound(Adopted(list, ours, joining: false));
    }

    public static bool IsLost(IReadOnlyList<PinFolder> known, IReadOnlyList<PinFolder> list) => IsLoss(known.Count(k => !list.Any(f => f.Id == k.Id)), known.Count);

    /// The pins a folder stands under, among the space's own; none: above
    /// every pin. Null when it names some and the space has none of them,
    /// which says nothing of where it is.
    private static HashSet<Guid>? Above(List<Guid>? above, IReadOnlySet<Guid> pins)
    {
        if (above is not { Count: > 0 }) return [];
        var known = above.Where(pins.Contains).ToHashSet();
        return known.Count == 0 ? null : known;
    }

    /// A folder as it goes up: what it is and where, never how it is shown.
    public sealed record CloudFolder(Guid Id, string Name, Guid? Parent, string? Feed, List<Guid>? PinsAbove);

    /// Where a folder stands goes up when it was moved, and only when this
    /// device can say where; otherwise what the record says stays.
    public static List<CloudFolder> FoldersUp(IReadOnlyList<PinFolder> folders, string? last, IReadOnlySet<Guid> pins)
    {
        var record = new Dictionary<Guid, PinFolder>();
        foreach (var folder in List<PinFolder>(last) ?? []) record[folder.Id] = folder;
        return [.. folders.Select(f =>
        {
            var (ours, old) = (Above(f.PinsAbove, pins), record.GetValueOrDefault(f.Id));
            var stays = ours is null || old is not null && ours.SetEquals(Above(old.PinsAbove, pins) ?? []);
            return new CloudFolder(f.Id, f.Name, f.Parent, f.Feed, stays ? old?.PinsAbove : f.PinsAbove);
        })];
    }

    /// The folders iCloud has, made this device's: folded or not as here, and
    /// a live folder's posts kept while its feed is the same. `joining`: ours
    /// that iCloud doesn't have come after.
    public static List<PinFolder> Adopted(IReadOnlyList<PinFolder> theirs, IReadOnlyList<PinFolder> local, bool joining)
    {
        List<PinFolder> all = [.. theirs.Select(f =>
        {
            var mine = local.FirstOrDefault(m => m.Id == f.Id);
            return f with { Collapsed = mine?.Collapsed ?? false, Items = f.Feed is not null && mine?.Feed == f.Feed ? mine.Items : null };
        })];
        if (joining) all.AddRange(local.Where(m => !theirs.Any(t => t.Id == m.Id)));
        return all;
    }

    // MARK: spaces

    /// A space as it goes up: nothing only this device's, and no profile.
    public static Space Up(Space space)
    {
        var copy = Read<Space>(Encode(space))!;
        copy.Downloads = null;
        copy.Profile = null;
        return copy;
    }

    public static bool Same(Space a, Space b) => Encode(Up(a)) == Encode(Up(b));

    public static Space Start() => new() { Id = Space.First, Name = "Personal" };

    /// The one space a new install has. Not a list anyone chose.
    public static bool IsStart(IReadOnlyList<Space> spaces) => spaces.Count == 1 && Same(spaces[0], Start());

    public static List<Space> Joined(IReadOnlyList<Space> theirs, IReadOnlyList<Space> ours) => [.. theirs, .. ours.Where(s => !theirs.Any(t => t.Id == s.Id))];

    /// Another device's spaces met with ours, space by space. One made on
    /// either side stays, one deleted on either side goes, and one changed on
    /// both is the newer list's, the whole of it. The order is the one of the
    /// side that changed it. With no base nothing is taken for deleted, nor
    /// from a lost list; and two deletions never leave none.
    public static List<Space> Spaces(IReadOnlyList<Space> theirs, IReadOnlyList<Space> ours, IReadOnlyList<Space>? was, bool theirsNewer)
    {
        var (known, mine, their) = (ById(was ?? [], s => s.Id), ById(ours, s => s.Id), ById(theirs, s => s.Id));
        var lost = IsLost(theirs, ours, was);
        Space? Kept(Guid id)
        {
            var (m, t, before) = (mine.GetValueOrDefault(id), their.GetValueOrDefault(id), known.GetValueOrDefault(id));
            if (m is null) return before is null ? t : null;
            if (t is null) return before is null || lost ? m : null;
            if (before is null) return theirsNewer ? t : m;
            var (we, they) = (!Same(m, before), !Same(t, before));
            return we != they ? we ? m : t : theirsNewer ? t : m;
        }
        List<Guid> Shared(IEnumerable<Space>? list) => [.. (list ?? []).Select(s => s.Id).Where(id => known.ContainsKey(id) && mine.ContainsKey(id) && their.ContainsKey(id))];
        var oursLead = lost || !Shared(ours).SequenceEqual(Shared(was)) && Shared(theirs).SequenceEqual(Shared(was));
        var (lead, other) = oursLead ? (ours, theirs) : (theirs, ours);
        List<Guid> ids = [.. lead.Select(s => s.Id)];
        // The other side's new ones after the space they follow there.
        for (var i = 0; i < other.Count; i++)
        {
            if (ids.Contains(other[i].Id)) continue;
            var after = other.Take(i).LastOrDefault(s => ids.Contains(s.Id));
            ids.Insert(after is null ? 0 : ids.IndexOf(after.Id) + 1, other[i].Id);
        }
        List<Space> met = [.. ids.Select(Kept).OfType<Space>()];
        return met.Count > 0 ? met : [.. (was ?? []).Select(s => mine.GetValueOrDefault(s.Id) ?? their.GetValueOrDefault(s.Id)).OfType<Space>()];
    }

    /// Two or more of the spaces here that iCloud had missing at once, or none
    /// at all: lost rather than changed. The first never counts.
    private static bool IsLost(IReadOnlyList<Space> theirs, IReadOnlyList<Space> ours, IReadOnlyList<Space>? was) =>
        theirs.Count == 0 || ours.Count(s => s.Id != Space.First && was?.Any(w => w.Id == s.Id) == true && !theirs.Any(t => t.Id == s.Id)) >= 2;

    /// The spaces iCloud has, made this device's: its downloads folder, and
    /// whether it has sign-ins of its own, kept from here; the first space
    /// never taken away.
    public static List<Space> Adopted(IReadOnlyList<Space> theirs, IReadOnlyList<Space> local)
    {
        List<Space> all = [.. theirs.Select(s =>
        {
            var space = Up(s);
            if (local.FirstOrDefault(l => l.Id == s.Id) is { } mine) { space.Downloads = mine.Downloads; space.SharesSignIns = mine.SharesSignIns; }
            return space;
        })];
        if (!all.Exists(s => s.Id == Space.First) && local.FirstOrDefault(l => l.Id == Space.First) is { } first) all.Insert(0, first);
        return all;
    }
}
