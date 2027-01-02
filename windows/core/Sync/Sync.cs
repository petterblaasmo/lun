namespace Lun;

/// Where sync stands, in words for its row in the settings.
public sealed record SyncState(bool On, bool Joined, DateTimeOffset? Last = null, string? Problem = null, bool SignedOut = false);

/// Spaces, pins, pin folders and settings, the same on every device
/// (SYNC.md). The code follows the Mac's ICloudSync.swift; where they
/// differ it is because this one asks iCloud itself, one round at a time,
/// where the Mac has CKSyncEngine.
///
/// A round reads what is new, meets it with what is here, and sends what then
/// differs. Nothing here waits in the middle of a list: what comes is taken
/// whole between two calls to iCloud.
public sealed class Sync
{
    private const string File = "sync.json", OnFile = "sync-on.json";
    private const int MostTries = 4;

    private sealed record Switch(bool On, string? Why);

    private readonly World world;
    private readonly ICloud cloud;
    private readonly string name;
    private readonly Dictionary<string, string> refused = [];
    private readonly SemaphoreSlim one = new(1);
    private Ledger ledger;
    private HashSet<Guid> coming = [];
    private bool adopting;

    public SyncState State { get; private set; }
    /// The other devices' open tabs, by device.
    public Dictionary<string, DeviceTabs> Others { get; } = [];
    public event Action? Changed;

    public Sync(World world, ICloud cloud, string name)
    {
        (this.world, this.cloud, this.name) = (world, cloud, name);
        ledger = world.Store.Read<Ledger>(File) ?? new();
        var kept = world.Store.Read<Switch>(OnFile);
        State = new(kept?.On == true, ledger.Joined, Problem: kept?.Why);
        foreach (var (key, data) in ledger.Values) Show(key, data);
        if (State.On) Recover();
    }

    private void Keep() => world.Store.Write(File, ledger);
    private void Say(SyncState state) { State = state; Changed?.Invoke(); }

    // MARK: on and off

    /// Always as a device joining, and under a new id each time: turning off
    /// took the old one's record away.
    public void TurnOn()
    {
        if (State.On) return;
        ledger = new();
        Keep();
        world.Store.Write(OnFile, new Switch(true, null));
        Say(new(true, false));
    }

    /// Somebody signed in. Another person's iCloud is joined like any other,
    /// and what the last one had is forgotten.
    public void SignedIn(string account)
    {
        if (ledger.Account is { } last && last != account) { ledger = new(); Others.Clear(); refused.Clear(); }
        ledger.Account = account;
        Keep();
        Say(new(State.On, ledger.Joined, State.Last));
    }

    public void Trouble(string why) => Say(State with { Problem = why });

    /// This device's tabs leave the others. Everything else stays, in iCloud
    /// and here.
    public async Task TurnOff()
    {
        if (!State.On) return;
        var (key, was) = (ledger.DeviceKey, ledger.Joined);
        Off(null);
        await one.WaitAsync();
        try { if (was) await cloud.Delete([key]); }
        catch (CloudException) { } // it is off here all the same
        finally { one.Release(); }
    }

    private void Off(string? why)
    {
        ledger = ledger.Fresh();
        Keep();
        Others.Clear();
        refused.Clear();
        world.Store.Write(OnFile, new Switch(false, why));
        Say(new(false, false, Problem: why));
    }

    /// Lun's data taken out of iCloud, for every device. It stays on each.
    public async Task Erase()
    {
        Off("Off, but Lun's data may still be in iCloud. Delete again to be sure");
        await one.WaitAsync();
        try { await cloud.EraseZone(); if (!State.On) Off(null); }
        catch (CloudException e) { if (!State.On) Off("Off, but Lun's data is still in iCloud. " + e.Message); }
        finally { one.Release(); }
    }

    // MARK: a round

    /// Everything new both ways. One at a time; whoever asks meanwhile waits
    /// for it and then has one of their own.
    public async Task Round()
    {
        await one.WaitAsync();
        try
        {
            if (!State.On) return;
            for (var tries = 0; tries < MostTries && State.On; tries++)
            {
                if (!await Receive()) return;
                if (!State.On || await Send()) break;
            }
            if (State.On) Say(new(true, ledger.Joined, world.Now, refused.Values.FirstOrDefault()));
        }
        catch (CloudException e) { if (State.On) Say(State with { Problem = e.Message, SignedOut = e.SignedOut }); }
        finally { one.Release(); }
    }

    /// False when sync turned itself off.
    private async Task<bool> Receive()
    {
        var asked = ledger;
        var came = await cloud.Fetch(ledger.Place);
        if (asked != ledger) return false; // turned off, or on again, meanwhile
        if (!came.Zone)
        {
            if (ledger.KnowsZone) { Off(Gone); return false; }
            // Nothing of Lun's in this iCloud: this is the first device.
            await cloud.MakeZone();
            if (asked != ledger) return false;
        }
        // A record that was there, there again as a younger one: Lun's data was
        // deleted and sync turned on again elsewhere while this one was away.
        if (ledger.Joined && came.Records.Any(r => StaysInZone(r.Key) && ledger.Versions.TryGetValue(r.Key, out var had) && r.Version.Created > had.Created.AddSeconds(1))) { Off(Gone); return false; }
        ledger.Place = came.Place;
        // A folder's place is told by pins that may come after it.
        coming = [.. came.Records.Where(r => r.Key.StartsWith("pins.")).SelectMany(r => Merge.List<PinDef>(r.Data) ?? []).Select(p => p.Id)];
        foreach (var record in came.Records.OrderBy(r => Order(r.Key))) Arrived(record);
        coming = [];
        foreach (var key in came.Gone) { ledger.Forget(key); Others.Remove(key); }
        if (!ledger.Joined) Join(); else Publish();
        Keep();
        return true;
    }

    private const string Gone = "Off: Lun's data was deleted from iCloud, on another device. Turn on to start again";

    /// A record no device ever deletes by itself.
    private static bool StaysInZone(string key) => key is "spaces" or "settings" || IsPins(key) || key.StartsWith("bookmarks");

    /// True when everything is in, or what isn't has to wait.
    private async Task<bool> Send()
    {
        List<CloudSave> due = [.. ledger.Unsent.Where(k => ledger.Values.ContainsKey(k) && !ledger.Unread.ContainsKey(k)).OrderBy(Order)
            .Select(k => new CloudSave(k, ledger.Values[k], ledger.At.GetValueOrDefault(k, world.Now), ledger.Versions.GetValueOrDefault(k)))];
        if (due.Count == 0) return true;
        var asked = ledger;
        var replies = await cloud.Save(due);
        if (asked != ledger) return true;
        var again = false;
        foreach (var reply in replies)
        {
            var sent = due.First(d => d.Key == reply.Key);
            switch (reply.Answer)
            {
                case CloudAnswer.Taken: Taken(reply.Record!, sent.Data); break;
                case CloudAnswer.ZoneGone: Off(Gone); return true;
                // Deleted alone it is sent as new; a list every device shares
                // is only gone with the zone.
                case CloudAnswer.Unknown when sent.Over is not null && StaysInZone(reply.Key): Off(Gone); return true;
                case CloudAnswer.Unknown: ledger.Versions.Remove(reply.Key); again = true; break;
                case CloudAnswer.Conflict:
                    if (reply.Record is { } theirs) Arrived(theirs);
                    again = true;
                    break;
                case CloudAnswer.Refused: refused[reply.Key] = reply.Why ?? "iCloud didn't take it"; break;
                case CloudAnswer.Waits: throw new CloudException(reply.Why ?? "iCloud is busy");
            }
        }
        Keep();
        return !again;
    }

    private void Taken(CloudRecord record, string sent)
    {
        ledger.Versions[record.Key] = record.Version;
        if (IsMerged(record.Key)) ledger.Bases[record.Key] = sent;
        ledger.Joining.Remove(record.Key);
        // A save of an older value says nothing about a newer one.
        if (ledger.Values.GetValueOrDefault(record.Key) == sent) Confirmed(record.Key);
    }

    private void Confirmed(string key) { ledger.Unsent.Remove(key); refused.Remove(key); }

    // MARK: what changes here

    /// Spaces first, so pins have theirs; then the folders, so pins land in
    /// them at once.
    private static int Order(string key) => key == "spaces" ? 0 : key.StartsWith("pinfolders.") ? 1 : key.StartsWith("pins.") ? 2 : 3;
    private static bool IsPins(string key) => key.StartsWith("pins.") || key.StartsWith("pinfolders.");
    private static bool IsMerged(string key) => key == "spaces" || IsPins(key);
    private static string PinsKey(Guid space) => "pins." + Merge.Name(space);
    private static string FoldersKey(Guid space) => "pinfolders." + Merge.Name(space);

    private bool Offer(string key, string data, bool first = false)
    {
        if (ledger.Values.GetValueOrDefault(key) == data) return false;
        ledger.Values[key] = data;
        // Later than the version it goes over, whatever the clock here says.
        ledger.At[key] = Later(ledger.At.GetValueOrDefault(key));
        ledger.Unsent.Add(key);
        if (first) ledger.Joining.Add(key);
        return true;
    }

    private DateTimeOffset Later(DateTimeOffset than) => than.AddSeconds(1) is var after && after > world.Now ? after : world.Now;

    /// Everything here, offered: only what differs goes up.
    private void Publish(bool joining = false)
    {
        // Nothing (no pins, the one space or the settings of a new install)
        // goes up only over a record read or written here, when the last one
        // is taken away here. As a start it would clear every other device's.
        void Put<T>(string key, T value, Merge.Shape shape, bool nothing)
        {
            var last = ledger.Values.GetValueOrDefault(key);
            if (nothing && last is null) return;
            Offer(key, Merge.Outgoing(value, last, shape), first: joining || last is null);
        }
        Put("spaces", world.Spaces.Select(Merge.Up).ToList(), Merge.Shape.Spaces, Merge.IsStart(world.Spaces));
        foreach (var space in world.Spaces)
        {
            var (folders, pins) = (world.PinFolders(space.Id), world.Pins(space.Id));
            Put(FoldersKey(space.Id), Merge.FoldersUp(folders, ledger.Values.GetValueOrDefault(FoldersKey(space.Id)), PinIds(space.Id)), Merge.Shape.Folders, folders.Count == 0);
            Put(PinsKey(space.Id), Merge.PinsUp(pins, ledger.Values.GetValueOrDefault(PinsKey(space.Id))), Merge.Shape.Pins, pins.Count == 0);
        }
        Put("settings", Settings, Merge.Shape.Settings, Settings == SharedSettings.Start);

        // The tabs are stamped only when the list itself changed.
        var tabs = Tabs();
        var said = Merge.Read<DeviceTabs>(ledger.Values.GetValueOrDefault(ledger.DeviceKey));
        if (said is null || said.Name != name || !said.Tabs.SequenceEqual(tabs))
            Offer(ledger.DeviceKey, Merge.Outgoing(new DeviceTabs { Name = name, Platform = "windows", At = world.Now, Tabs = tabs }, null, Merge.Shape.Device));
    }

    /// Ordinary web pages in every window and space, each address once; pins
    /// go as pins.
    private List<DevicePage> Tabs() => [.. world.Windows.SelectMany(w => world.Spaces.SelectMany(s => w.Shape(s.Id)?.Tabs ?? []))
        .Where(t => t.PinID is null && Address.IsWeb(t.Url)).DistinctBy(t => t.Url).Select(t => new DevicePage(t.Url, t.Title))];

    // "Custom" and "Suggest" belong to an engine of one's own, which isn't here
    // yet: what the record says of them stays.
    private SharedSettings Settings => (Merge.Read<SharedSettings>(ledger.Values.GetValueOrDefault("settings")) ?? SharedSettings.Start) with { Look = world.Prefs.Look, Engine = EngineUp() };

    /// An engine only other devices have is theirs to keep: it is the chosen
    /// one until another is chosen here.
    private string EngineUp() => Merge.Read<SharedSettings>(ledger.Values.GetValueOrDefault("settings"))?.Engine is { } there && !Engine.All.Any(e => e.Id == there) && world.Prefs.Engine == Engine.All[0].Id ? there : world.Prefs.Engine;

    private HashSet<Guid> PinIds(Guid space) => [.. coming, .. world.Pins(space).Select(p => p.Id), .. (Merge.List<PinDef>(ledger.Values.GetValueOrDefault(PinsKey(space))) ?? []).Select(p => p.Id)];

    // MARK: joining

    /// The first fetch is over: what came is added to what is here, and the
    /// two together go up.
    private void Join()
    {
        CopyFirst();
        foreach (var key in ledger.Values.Keys.OrderBy(Order).ToList()) Apply(key, joining: true);
        ledger.Joined = true;
        Publish(joining: true);
    }

    private bool CopyFirst() => ledger.Copied || (ledger.Copied = world.CopyLists());

    /// A launch that finds nothing, or a list that lost most of what the last
    /// record had: its file didn't read. Nobody removed them, so they come
    /// back from that record before anything goes up.
    private void Recover()
    {
        if (!ledger.Joined) return;
        CopyFirst();
        var behind = world.Store.Misread.Count > 0;
        if (world.Prefs.IsNew || world.Store.Misread.Contains(Prefs.File)) Apply("settings", joining: true);
        world.Store.Misread.Clear();
        if (behind || Merge.IsStart(world.Spaces)) Apply("spaces", joining: true);
        foreach (var space in world.Spaces.ToList())
        {
            var (folders, pins) = (world.PinFolders(space.Id), world.Pins(space.Id));
            if (behind || folders.Count == 0 || Merge.IsLost(Merge.List<PinFolder>(ledger.Values.GetValueOrDefault(FoldersKey(space.Id))) ?? [], folders)) Apply(FoldersKey(space.Id), joining: true);
            if (behind || pins.Count == 0 || Merge.IsLost(Merge.List<PinDef>(ledger.Values.GetValueOrDefault(PinsKey(space.Id))) ?? [], pins)) Apply(PinsKey(space.Id), joining: true);
        }
        Keep();
    }

    // MARK: what comes in

    private static bool Readable(string key, string? data) =>
        key == "spaces" ? Merge.List<Space>(data) is not null
        : key.StartsWith("pins.") ? Merge.List<PinDef>(data) is not null
        : key.StartsWith("pinfolders.") ? Merge.List<PinFolder>(data) is not null
        : key == "settings" ? Merge.Read<SharedSettings>(data) is not null
        : data is not null && Merge.Canonical(data) is not null;

    private void Arrived(CloudRecord record)
    {
        var key = record.Key;
        // A fetch that set out before our last save landed brings the version
        // from before it: what was just made isn't in it, and nobody deleted it.
        if (ledger.Versions.TryGetValue(key, out var had) && record.Version.Modified < had.Modified) return;
        ledger.Versions[key] = record.Version;
        if (!Readable(key, record.Data)) { if (key != ledger.DeviceKey) ledger.Unread[key] = record; return; }
        ledger.Unread.Remove(key);
        var (text, before) = (Merge.Canonical(record.Data!)!, ledger.Bases.GetValueOrDefault(key));
        if (IsMerged(key)) ledger.Bases[key] = text;
        if (key == ledger.DeviceKey) return; // only this device writes it

        if (!ledger.Joined) { (ledger.Values[key], ledger.At[key]) = (text, record.At); return; }
        if (ledger.Joining.Contains(key))
        {
            // Both turned on at the same moment: theirs and ours have never met.
            (ledger.Values[key], ledger.At[key]) = (text, record.At);
            Apply(key, joining: true);
            Publish();
            if (ledger.Values[key] == text) { ledger.Joining.Remove(key); Confirmed(key); }
            return;
        }
        if (IsMerged(key)) { Meet(key, text, record, before, keeps: !CopyFirst()); return; }
        if (key == "settings")
        {
            // Latest wins. A change here not yet offered is the latest there
            // is, and goes up over theirs (Publish).
            var ours = ledger.Values.GetValueOrDefault(key);
            if (ours is null ? Settings != SharedSettings.Start : Merge.Outgoing(Settings, ours, Merge.Shape.Settings) != ours)
            {
                (ledger.Values[key], ledger.At[key]) = (text, record.At);
                return;
            }
            if (ours is not null && ledger.At[key] > record.At)
            {
                if (ours != text) ledger.Unsent.Add(key); else Confirmed(key);
                return;
            }
        }
        (ledger.Values[key], ledger.At[key]) = (text, record.At);
        Confirmed(key);
        Apply(key, joining: false);
    }

    /// Spaces, pins or folders from another device, met with ours one by one,
    /// whichever list is newer. Ours goes up again when theirs lacked
    /// anything. `keeps`: nothing may go from here, as the lists couldn't be
    /// copied first.
    private void Meet(string key, string text, CloudRecord record, string? before, bool keeps)
    {
        var (kept, stamp) = (ledger.Values.GetValueOrDefault(key), ledger.At.GetValueOrDefault(key));
        (ledger.Values[key], ledger.At[key]) = (text, record.At);
        Confirmed(key);
        bool Newer(string up) => record.At >= (kept is not null && up == kept ? stamp : Later(stamp));

        if (key == "spaces")
        {
            var (theirs, ours) = (Merge.List<Space>(text)!, world.Spaces.ToList());
            var newer = Newer(Merge.Outgoing(ours.Select(Merge.Up).ToList(), kept, Merge.Shape.Spaces));
            // With no list yet, the first space began as a new install's on
            // both sides: what differs from that was changed.
            bool HasFirst(List<Space> list) => list.Exists(s => s.Id == Space.First);
            var was = Merge.List<Space>(before) ?? (HasFirst(theirs) && HasFirst(ours) ? [Merge.Start()] : null);
            var met = Merge.Adopted(Merge.Spaces(theirs, ours, was, newer), ours);
            if (ours.Exists(s => !met.Exists(m => m.Id == s.Id)) && (keeps || !world.CopyLists())) met = Merge.Adopted([.. met, .. ours.Where(s => !met.Exists(m => m.Id == s.Id))], ours);
            AdoptSpaces(met);
            Offer(key, Merge.Outgoing(met.Select(Merge.Up).ToList(), text, Merge.Shape.Spaces));
            return;
        }
        // Kept until its space is here, and then taken whole (Apply).
        if (!Guid.TryParse(key[(key.IndexOf('.') + 1)..], out var space) || world.Find(space) is null) return;
        if (key.StartsWith("pins."))
        {
            var ours = world.Pins(space);
            string Up(IReadOnlyList<PinDef> pins, string? over) => Merge.Outgoing(Merge.PinsUp(pins, over), over, Merge.Shape.Pins);
            var theirs = Merge.CarryRows(Merge.List<PinDef>(text)!, text, ours);
            var newer = Newer(Up(ours, kept));
            List<PinDef> Met(bool all) => Merge.Pins(theirs, ours, Merge.List<PinDef>(before), newer, all);
            var met = Met(keeps);
            if (!keeps && ours.Any(p => !met.Exists(m => m.Id == p.Id)) && !world.CopyLists()) met = Met(true);
            if (!met.SequenceEqual(ours)) Adopting(() => world.SetPins(space, met));
            Offer(key, Up(met, Merge.Together(kept, text)));
        }
        else
        {
            var (ours, pins) = (world.PinFolders(space), PinIds(space));
            string Up(IReadOnlyList<PinFolder> folders, string? over) => Merge.Outgoing(Merge.FoldersUp(folders, over, pins), over, Merge.Shape.Folders);
            var newer = Newer(Up(ours, kept));
            List<PinFolder> Met(bool all) => Merge.PinFolders(Merge.List<PinFolder>(text)!, ours, Merge.List<PinFolder>(before), newer, pins, all);
            var met = Met(keeps);
            if (!keeps && ours.Any(f => !met.Exists(m => m.Id == f.Id)) && !world.CopyLists()) met = Met(true);
            if (!met.SequenceEqual(ours)) Adopting(() => world.SetFolders(space, met));
            Offer(key, Up(met, Merge.Together(kept, text)));
        }
    }

    /// What is kept for a key, made this device's.
    private void Apply(string key, bool joining)
    {
        if (!ledger.Values.TryGetValue(key, out var text) || !Readable(key, text)) return;
        if (key == "spaces")
        {
            var theirs = Merge.List<Space>(text)!;
            AdoptSpaces(Merge.Adopted(Merge.Joined(theirs, world.Spaces), world.Spaces));
        }
        else if (IsPins(key))
        {
            if (!Guid.TryParse(key[(key.IndexOf('.') + 1)..], out var space) || world.Find(space) is null) return;
            if (key.StartsWith("pins."))
            {
                var (ours, came) = (world.Pins(space), Merge.List<PinDef>(text)!);
                var pins = Merge.CarryRows(came, text, ours);
                if (joining) pins = Merge.Joined(pins, ours);
                if (!pins.SequenceEqual(ours)) Adopting(() => world.SetPins(space, pins));
            }
            else
            {
                var ours = world.PinFolders(space);
                var folders = Merge.Adopted(Merge.List<PinFolder>(text)!, ours, joining);
                if (!folders.SequenceEqual(ours)) Adopting(() => world.SetFolders(space, folders));
            }
        }
        else if (key == "settings")
        {
            // Only values this app knows.
            var settings = Merge.Read<SharedSettings>(text)!;
            Adopting(() =>
            {
                if (Engine.All.Any(e => e.Id == settings.Engine)) world.Prefs.Engine = settings.Engine!;
                if (settings.Look is "light" or "dark" or "system") world.Prefs.Look = settings.Look;
            });
        }
        else Show(key, text);
    }

    private void Show(string key, string text)
    {
        if (key.StartsWith("device.") && key != ledger.DeviceKey && Merge.Read<DeviceTabs>(text) is { } tabs) Others[key] = tabs;
    }

    private void AdoptSpaces(List<Space> list)
    {
        var made = list.Where(s => world.Find(s.Id) is null).ToList();
        if (list.Count != world.Spaces.Count || !list.Zip(world.Spaces).All(p => p.First.Id == p.Second.Id && Merge.Same(p.First, p.Second))) Adopting(() => world.AdoptSpaces(list));
        // Folders and pins that came before their space did.
        foreach (var space in made) { Apply(FoldersKey(space.Id), joining: true); Apply(PinsKey(space.Id), joining: true); }
    }

    /// What sync itself puts here isn't a change to send.
    private void Adopting(Action act)
    {
        adopting = true;
        try { act(); } finally { adopting = false; }
    }

    public bool IsAdopting => adopting;
}
