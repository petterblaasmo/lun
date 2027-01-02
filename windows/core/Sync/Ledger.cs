namespace Lun;

/// What this device last agreed with iCloud, kept between launches. Each list
/// is the text iCloud has or is about to have, by record name.
public sealed class Ledger
{
    public Guid Device { get; init; } = Guid.NewGuid();
    /// Whose iCloud it is.
    public string? Account { get; set; }
    /// The first full fetch is done: from then on, what changes here goes up.
    public bool Joined { get; set; }
    public Dictionary<string, string> Values { get; init; } = [];
    public Dictionary<string, DateTimeOffset> At { get; init; } = [];
    public Dictionary<string, CloudVersion> Versions { get; init; } = [];
    /// Where the next fetch begins.
    public string? Place { get; set; }
    /// Offered, and not yet taken by iCloud.
    public HashSet<string> Unsent { get; init; } = [];
    /// Records whose first write from here iCloud hasn't taken: another
    /// device's version has never met this one's, so the two are joined and
    /// not weighed by their stamps.
    public HashSet<string> Joining { get; init; } = [];
    /// Spaces, pins and pin folders as iCloud last had them: what is missing
    /// from a list that comes was deleted there only if it is in this one.
    public Dictionary<string, string> Bases { get; init; } = [];
    /// Versions a newer app wrote that this one can't read. Ours isn't sent
    /// over one.
    public Dictionary<string, CloudRecord> Unread { get; init; } = [];
    /// The lists were copied before the first merge.
    public bool Copied { get; set; }

    /// A record of Lun's has been read or written, so the zone has been
    /// there. Gone now, somebody deleted it, and it isn't made again.
    public bool KnowsZone => Versions.Count > 0;
    public string DeviceKey => "device." + Merge.Name(Device);

    public void Forget(string key)
    {
        Values.Remove(key);
        At.Remove(key);
        Versions.Remove(key);
        Bases.Remove(key);
        Unread.Remove(key);
    }

    /// Everything forgotten but which device this is.
    public Ledger Fresh() => new() { Device = Device };
}
