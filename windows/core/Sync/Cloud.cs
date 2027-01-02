namespace Lun;

/// Which version of a record iCloud has: its tag, and when iCloud took it
/// and first had it, by iCloud's own clock.
public sealed record CloudVersion(string Tag, DateTimeOffset Modified, DateTimeOffset Created);

/// A record as iCloud has it. No data when a newer app put it elsewhere.
public sealed record CloudRecord(string Key, string? Data, DateTimeOffset At, CloudVersion Version);

/// What a fetch brought since the place it began at. `Zone` is false when
/// there is no such zone: never made, or deleted.
public sealed record CloudChanges(IReadOnlyList<CloudRecord> Records, IReadOnlyList<string> Gone, string? Place, bool Zone = true);

public enum CloudAnswer
{
    Taken,
    /// Another version is there: the two are met.
    Conflict,
    ZoneGone,
    /// The record was deleted there.
    Unknown,
    /// Busy, or not reached: the same again later.
    Waits,
    Refused,
}

/// What iCloud said to one record sent. `Record`: as it is there now.
public sealed record CloudReply(string Key, CloudAnswer Answer, CloudRecord? Record = null, string? Why = null);

/// A record to send, over the version last seen.
public sealed record CloudSave(string Key, string Data, DateTimeOffset At, CloudVersion? Over);

/// iCloud couldn't be asked. `SignedOut`: it can once somebody signs in.
public sealed class CloudException(string message, bool signedOut = false) : Exception(message) { public bool SignedOut { get; } = signedOut; }

/// iCloud, or a stand-in for it in the tests. Each call says what came of it
/// or throws a CloudException, and changes nothing here.
public interface ICloud
{
    Task<CloudChanges> Fetch(string? since);
    Task<IReadOnlyList<CloudReply>> Save(IReadOnlyList<CloudSave> records);
    Task Delete(IReadOnlyList<string> keys);
    Task MakeZone();
    Task EraseZone();
}

/// One device's open tabs, for the others to list.
public sealed record DeviceTabs
{
    public string Name { get; init; } = "";
    public string Platform { get; init; } = "";
    public DateTimeOffset At { get; init; }
    public List<DevicePage> Tabs { get; init; } = [];
}

public sealed record DevicePage(string Url, string Title);

public sealed record SharedSettings
{
    public string? Engine { get; init; }
    public string? Custom { get; init; }
    public string? Suggest { get; init; }
    public string? Look { get; init; }

    public static SharedSettings Start => new() { Engine = "google", Custom = "", Suggest = "", Look = "system" };
}
