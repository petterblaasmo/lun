using System.Text.Json;
using System.Text.Json.Serialization;

namespace Lun;

/// A page kept in a space: a square with its icon, or a row with its title
/// (Sources/Search/Pins.swift).
public sealed record PinDef
{
    public Guid Id { get; init; } = Guid.NewGuid();
    public string Letter { get; init; } = "";
    public string Home { get; init; } = "";
    public string Title { get; init; } = "";
    public string? Name { get; init; }
    public bool? Listed { get; init; }
    public Guid? Folder { get; init; }
    public Guid? Pair { get; init; }
    public double? Size { get; init; }
    public bool? Stacked { get; init; }
    public bool? Titled { get; init; }
    public string? PairName { get; init; }
}

public sealed record PinFolder
{
    public Guid Id { get; init; } = Guid.NewGuid();
    public string Name { get; init; } = "New Folder";
    public Guid? Parent { get; init; }
    public bool Collapsed { get; init; }
    public string? Feed { get; init; }
    /// A live folder's posts, kept as they are until live folders are here.
    public JsonElement? Items { get; init; }
    public List<Guid>? PinsAbove { get; init; }

    [JsonIgnore] public bool IsLive => Feed is not null;

    // A record compares its list by reference; what is in it is what counts.
    public bool Equals(PinFolder? other) => other is not null && Id == other.Id && Name == other.Name && Parent == other.Parent && Collapsed == other.Collapsed
        && Feed == other.Feed && (PinsAbove ?? []).SequenceEqual(other.PinsAbove ?? []);
    public override int GetHashCode() => Id.GetHashCode();
}

/// One line of the pinned rows as drawn.
public readonly record struct PinLine(Guid Id, bool IsFolder, int Depth);

/// A place among the pinned rows: in a folder or at the top, before something
/// that is there or last.
public readonly record struct PinPlace(Guid? Parent, Guid? Before = null);

/// How folders and pins lie together. The same rules as the Mac's
/// (Sources/Search/PinFolders.swift): a folder keeps the pins drawn above it.
public static class Folders
{
    private const string Top = "";
    private static string Key(Guid? parent) => parent?.ToString() ?? Top;

    /// Every level in its order, whether it is folded or not.
    public static Dictionary<string, List<PinLine>> Levels(IReadOnlyList<PinDef> pins, IReadOnlyList<PinFolder> folders)
    {
        folders = Sound(folders);
        var homes = folders.Where(f => !f.IsLive).Select(f => f.Id).ToHashSet();
        var levels = new Dictionary<string, List<PinLine>>();
        foreach (var parent in folders.Where(f => !f.IsLive).Select(f => (Guid?)f.Id).Prepend(null))
            levels[Key(parent)] = Interleave(
                [.. pins.Where(p => (p.Folder is { } f && homes.Contains(f) ? p.Folder : null) == parent).Select(p => p.Id)],
                [.. folders.Where(f => f.Parent == parent)]);
        return levels;
    }

    private static List<PinLine> Interleave(List<Guid> pins, List<PinFolder> folders)
    {
        List<PinLine> lines = [];
        var next = 0;
        foreach (var folder in folders)
        {
            var under = (folder.PinsAbove ?? []).Select(p => pins.LastIndexOf(p)).DefaultIfEmpty(-1).Max() + 1;
            for (; next < under; next++) lines.Add(new(pins[next], false, 0));
            lines.Add(new(folder.Id, true, 0));
        }
        lines.AddRange(pins.Skip(next).Select(p => new PinLine(p, false, 0)));
        return lines;
    }

    /// The rows as drawn. Pins in `open` show even inside a folded folder: it
    /// is folded to tidy away what rests in it, not the pages in use.
    public static List<PinLine> Lines(IReadOnlyList<PinDef> pins, IReadOnlyList<PinFolder> folders, IReadOnlySet<Guid> open)
    {
        var levels = Levels(pins, folders);
        var byId = folders.ToDictionary(f => f.Id);
        List<PinLine> lines = [];
        void Walk(Guid? parent, int depth, bool folded)
        {
            foreach (var line in levels.GetValueOrDefault(Key(parent)) ?? [])
            {
                if (!line.IsFolder) { if (!folded || open.Contains(line.Id)) lines.Add(line with { Depth = depth }); continue; }
                if (!folded) lines.Add(line with { Depth = depth });
                if (!byId[line.Id].IsLive) Walk(line.Id, depth + 1, folded || byId[line.Id].Collapsed);
            }
        }
        Walk(null, 0, false);
        return lines;
    }

    /// The pins and folders written back from their levels.
    private static (List<PinDef> Pins, List<PinFolder> Folders) Rebuilt(Dictionary<string, List<PinLine>> levels, IReadOnlyList<PinDef> pins, IReadOnlyList<PinFolder> folders)
    {
        var pinById = pins.ToDictionary(p => p.Id);
        var folderById = folders.ToDictionary(f => f.Id);
        List<PinDef> outPins = [];
        List<PinFolder> outFolders = [];
        var seen = new HashSet<Guid>();
        void Walk(Guid? parent)
        {
            List<Guid> above = [];
            foreach (var line in levels.GetValueOrDefault(Key(parent)) ?? [])
            {
                if (!seen.Add(line.Id)) continue;
                if (!line.IsFolder) { outPins.Add(pinById[line.Id] with { Folder = parent }); above.Add(line.Id); continue; }
                outFolders.Add(folderById[line.Id] with { Parent = parent, PinsAbove = above.Count == 0 ? null : [.. above] });
                Walk(line.Id);
            }
        }
        Walk(null);
        outPins.AddRange(pins.Where(p => !seen.Contains(p.Id)));
        outFolders.AddRange(folders.Where(f => !seen.Contains(f.Id)));
        return (outPins, outFolders);
    }

    /// A pin or a folder moved. Nothing changes if it can't go there.
    public static (List<PinDef> Pins, List<PinFolder> Folders) Move(Guid id, PinPlace to, IReadOnlyList<PinDef> pins, IReadOnlyList<PinFolder> folders)
    {
        var isFolder = folders.Any(f => f.Id == id);
        if (to.Before == id || isFolder && !CanMove(id, to.Parent, folders) || folders.Any(f => f.Id == to.Parent && f.IsLive)) return ([.. pins], [.. folders]);
        var levels = Levels(pins, folders);
        foreach (var level in levels.Values) level.RemoveAll(l => l.Id == id);
        if (!levels.TryGetValue(Key(to.Parent), out var into)) into = levels[Key(null)];
        var at = to.Before is { } before ? into.FindIndex(l => l.Id == before) : -1;
        into.Insert(at < 0 ? into.Count : at, new(id, isFolder, 0));
        return Rebuilt(levels, pins, folders);
    }

    /// Not into itself or anything inside it.
    public static bool CanMove(Guid id, Guid? parent, IReadOnlyList<PinFolder> folders)
    {
        for (var at = parent; at is { } here; at = folders.FirstOrDefault(f => f.Id == here)?.Parent) if (here == id) return false;
        return true;
    }

    /// The folder goes and what it held takes its place.
    public static (List<PinDef> Pins, List<PinFolder> Folders) Dissolve(Guid id, IReadOnlyList<PinDef> pins, IReadOnlyList<PinFolder> folders)
    {
        var levels = Levels(pins, folders);
        var held = levels.GetValueOrDefault(Key(id)) ?? [];
        levels.Remove(Key(id));
        foreach (var level in levels.Values)
            if (level.FindIndex(l => l.Id == id) is var at and >= 0) { level.RemoveAt(at); level.InsertRange(at, held); break; }
        return Rebuilt(levels, pins, [.. folders.Where(f => f.Id != id)]);
    }

    /// The folder and every folder in it.
    public static HashSet<Guid> Within(Guid id, IReadOnlyList<PinFolder> folders) => [.. folders.Where(f => !CanMove(id, f.Id, folders)).Select(f => f.Id)];

    /// The folders as they can be trusted: a parent that is gone, live or
    /// the folder itself puts it at the top. In a ring only the first is cut
    /// loose, so the others stay where they were put.
    public static List<PinFolder> Sound(IReadOnlyList<PinFolder> folders)
    {
        List<PinFolder> sound = [.. folders.DistinctBy(f => f.Id)];
        var place = sound.Select((f, i) => (f.Id, i)).ToDictionary(p => p.Id, p => p.i);
        for (var i = 0; i < sound.Count; i++)
            if (sound[i].Parent is { } parent && (!place.TryGetValue(parent, out var at) || at == i || sound[at].IsLive)) sound[i] = sound[i] with { Parent = null };
        var rooted = new bool[sound.Count];
        for (var i = 0; i < sound.Count; i++)
        {
            HashSet<int> walked = [];
            for (int? next = i; next is { } at && !rooted[at]; next = sound[at].Parent is { } parent ? place[parent] : null)
                if (!walked.Add(at)) { sound[i] = sound[i] with { Parent = null }; walked = [i]; break; }
            foreach (var at in walked) rooted[at] = true;
        }
        return sound;
    }
}
