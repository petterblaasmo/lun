namespace Lun;

/// The shape of a space's tab groups: which holds which, and in what order
/// they are drawn. The Mac's GroupTree (Sources/Search/TabGroup.swift).
public static class Groups
{
    /// As they can be trusted, each straight after the one that holds it. A
    /// parent that is gone, or a group that would hold itself, puts it at the
    /// top.
    public static List<SessionGroup> Ordered(IReadOnlyList<SessionGroup> groups)
    {
        List<SessionGroup> all = [.. groups.DistinctBy(g => g.Id)];
        for (var i = 0; i < all.Count; i++)
        {
            HashSet<Guid> met = [all[i].Id];
            for (var up = all[i].Parent; up is { } id; up = all.Find(g => g.Id == id)?.Parent)
                if (!met.Add(id) || !all.Exists(g => g.Id == id)) { all[i] = all[i] with { Parent = null }; break; }
        }
        List<SessionGroup> drawn = [];
        var next = new Stack<SessionGroup>(all.Where(g => g.Parent is null).Reverse());
        while (next.TryPop(out var group))
        {
            drawn.Add(group);
            foreach (var inside in all.Where(g => g.Parent == group.Id).Reverse()) next.Push(inside);
        }
        return drawn;
    }

    /// Those around one, nearest first.
    public static List<SessionGroup> Around(Guid id, IReadOnlyList<SessionGroup> groups)
    {
        List<SessionGroup> chain = [];
        for (var up = groups.FirstOrDefault(g => g.Id == id)?.Parent; up is not null && groups.FirstOrDefault(g => g.Id == up) is { } found && !chain.Contains(found); up = found.Parent) chain.Add(found);
        return chain;
    }

    /// One and every group inside it.
    public static HashSet<Guid> Within(Guid id, IReadOnlyList<SessionGroup> groups) => [id, .. groups.Where(g => Around(g.Id, groups).Exists(a => a.Id == id)).Select(g => g.Id)];
}
