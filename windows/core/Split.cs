namespace Lun;

public enum Edge { Left, Right, Top, Bottom }

/// Two to four pages shown together, sharing one place among the tabs
/// (Sources/Search/Split.swift).
public sealed class TabSplit
{
    public const int Most = 4;

    public Guid Id { get; } = Guid.NewGuid();
    public List<Tab> Tabs { get; }
    public bool Vertical { get; set; }
    public List<double> Sizes { get; private set; }
    public Tab? Focused { get; set; }
    public bool? Together { get; set; }
    public string? Name { get; set; }

    public TabSplit(IEnumerable<Tab> tabs, bool vertical = false, IReadOnlyList<double>? sizes = null)
    {
        Tabs = [.. tabs];
        Vertical = vertical;
        Sizes = sizes?.Count == Tabs.Count ? Clamp(sizes) : Even(Tabs.Count);
    }

    public bool IsFull => Tabs.Count >= Most;

    /// Where the keys go when this one leaves: the next, or the one before.
    public Tab? Partner(Tab tab)
    {
        var i = Tabs.IndexOf(tab);
        return i < 0 || Tabs.Count < 2 ? null : Tabs[i + 1 < Tabs.Count ? i + 1 : i - 1];
    }

    public bool Insert(Tab tab, Tab? beside = null, bool before = false)
    {
        if (IsFull || Tabs.Contains(tab)) return false;
        var at = beside is null ? -1 : Tabs.IndexOf(beside);
        Tabs.Insert(at < 0 ? Tabs.Count : before ? at : at + 1, tab);
        Sizes = Even(Tabs.Count);
        return true;
    }

    /// Its share goes to the others in proportion. False when one is left,
    /// which is no split.
    public bool Remove(Tab tab)
    {
        var i = Tabs.IndexOf(tab);
        if (i < 0) return Tabs.Count >= 2;
        Tabs.RemoveAt(i);
        Sizes.RemoveAt(i);
        var total = Sizes.Sum();
        Sizes = total > 0 ? Clamp([.. Sizes.Select(s => s / total)]) : Even(Tabs.Count);
        if (Focused == tab) Focused = null;
        return Tabs.Count >= 2;
    }

    public void Swap() { Tabs.Reverse(); Sizes.Reverse(); }
    public void EvenOut() => Sizes = Even(Tabs.Count);

    /// The divider after page `index` moved by a share of the whole.
    public void Drag(int index, double by)
    {
        var least = Least(Tabs.Count);
        by = Math.Clamp(by, least - Sizes[index], Sizes[index + 1] - least);
        Sizes[index] += by;
        Sizes[index + 1] -= by;
    }

    public static double Least(int count) => count <= 2 ? 0.2 : 0.1;
    public static List<double> Even(int count) => [.. Enumerable.Repeat(1.0 / Math.Max(1, count), count)];

    public static List<double> Clamp(IReadOnlyList<double> sizes)
    {
        if (sizes.Count == 2)
        {
            var first = Math.Clamp(double.IsFinite(sizes[0]) ? sizes[0] : 0.5, 0.2, 0.8);
            return [first, 1 - first];
        }
        var finite = sizes.Select(s => double.IsFinite(s) && s > 0 ? s : 1).ToList();
        var total = finite.Sum();
        var shares = finite.Select(s => s / total).ToList();
        if (shares.Count <= 2) return shares;
        var least = Least(shares.Count);
        var missing = shares.Sum(s => Math.Max(0, least - s));
        if (missing <= 0) return shares;
        var spare = shares.Sum(s => Math.Max(0, s - least));
        return [.. shares.Select(s => s < least ? least : s - (s - least) / spare * missing)];
    }
}
