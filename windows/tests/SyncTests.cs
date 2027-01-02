using Xunit;

namespace Lun.Tests;

/// One person's iCloud, as it answers: a save over a version the sender
/// hasn't read is refused, so is one of a record that is gone, and so is
/// every one while there is no zone.
internal sealed class FakeCloud
{
    private readonly List<(string Key, CloudRecord? Record)> log = [];
    private DateTimeOffset clock = DateTimeOffset.FromUnixTimeSeconds(1_798_000_000);
    private int tag;
    public Dictionary<string, CloudRecord> Items { get; } = [];
    public int Zone { get; private set; }
    public bool HasZone { get; private set; }
    public HashSet<string> Full { get; } = [];
    public List<string> Written { get; } = [];

    public void Make() { if (HasZone) return; HasZone = true; Zone++; }
    public void Erase() { HasZone = false; Items.Clear(); log.Clear(); }
    public void Drop(string key) { if (Items.Remove(key)) log.Add((key, null)); }

    public CloudRecord Put(string key, string? data, DateTimeOffset at)
    {
        Make();
        clock += TimeSpan.FromMinutes(1);
        var record = new CloudRecord(key, data, at, new($"t{++tag}", clock, Items.GetValueOrDefault(key)?.Version.Created ?? clock));
        Items[key] = record;
        log.Add((key, record));
        return record;
    }

    public CloudChanges Since(string? place)
    {
        if (!HasZone) return new([], [], null, Zone: false);
        // A place in a zone that is gone is no place: the whole is read.
        var from = place?.Split('/') is [var zone, var n] && zone == $"{Zone}" ? int.Parse(n) : 0;
        var last = log.Skip(from).GroupBy(l => l.Key).Select(g => g.Last()).ToList();
        return new([.. last.Where(l => l.Record is not null).Select(l => l.Record!)], [.. last.Where(l => l.Record is null).Select(l => l.Key)], $"{Zone}/{log.Count}");
    }
}

internal sealed class Wire(FakeCloud cloud) : ICloud
{
    public bool Offline { get; set; }
    /// Once, between a fetch and the save that follows it.
    public Action? Meanwhile { get; set; }
    private void Reach() { if (Offline) throw new CloudException("iCloud wasn't reached"); }

    public Task<CloudChanges> Fetch(string? since)
    {
        Reach();
        var came = cloud.Since(since);
        var act = Meanwhile;
        Meanwhile = null;
        act?.Invoke();
        return Task.FromResult(came);
    }

    public Task<IReadOnlyList<CloudReply>> Save(IReadOnlyList<CloudSave> records)
    {
        Reach();
        return Task.FromResult<IReadOnlyList<CloudReply>>([.. records.Select(Save)]);
    }

    private CloudReply Save(CloudSave save)
    {
        if (!cloud.HasZone) return new(save.Key, CloudAnswer.ZoneGone);
        var there = cloud.Items.GetValueOrDefault(save.Key);
        if (there is not null && there.Version.Tag != save.Over?.Tag) return new(save.Key, CloudAnswer.Conflict, there);
        if (there is null && save.Over is not null) return new(save.Key, CloudAnswer.Unknown);
        if (cloud.Full.Contains(save.Key)) return new(save.Key, CloudAnswer.Refused, Why: "iCloud is full");
        cloud.Written.Add(save.Key);
        return new(save.Key, CloudAnswer.Taken, cloud.Put(save.Key, save.Data, save.At));
    }

    public Task Delete(IReadOnlyList<string> keys) { Reach(); foreach (var key in keys) cloud.Drop(key); return Task.CompletedTask; }
    public Task MakeZone() { Reach(); cloud.Make(); return Task.CompletedTask; }
    public Task EraseZone() { Reach(); cloud.Erase(); return Task.CompletedTask; }
}

/// A PC with Lun's files in a folder of its own.
internal sealed class Pc : IDisposable
{
    public string Folder { get; } = Directory.CreateTempSubdirectory("lun-sync").FullName;
    public World World { get; private set; }
    public Sync Sync { get; private set; }
    public Wire Wire { get; }
    public DateTimeOffset Clock { get; set; } = DateTimeOffset.FromUnixTimeSeconds(1_798_000_000);

    private readonly ICloud? other;

    public Pc(FakeCloud cloud, string name = "PC", ICloud? over = null)
    {
        other = over;
        Name = name;
        Wire = new(cloud);
        (World, Sync) = Open();
    }

    public string Name { get; }
    private (World, Sync) Open()
    {
        var world = new World(new Store(Folder), () => Clock = Clock.AddSeconds(1));
        return (world, new Sync(world, other ?? Wire, Name));
    }

    public void Restart() => (World, Sync) = Open();
    public async Task<Pc> On() { Sync.TurnOn(); await Sync.Round(); return this; }
    public Task Round() => Sync.Round();

    public static Guid Home => Space.First;
    public IReadOnlyList<PinDef> Pins => World.Pins(Home);
    public IReadOnlyList<PinFolder> Folders => World.PinFolders(Home);
    public string Letters => string.Join(" ", Pins.Select(p => p.Letter));
    public string SpaceNames => string.Join(" ", World.Spaces.Select(s => s.Name));
    public PinDef Pin(string letter, Guid? folder = null, int? at = null)
    {
        var pin = new PinDef { Letter = letter, Home = $"https://{letter}.example/", Title = letter, Folder = folder, Listed = folder is null ? null : true };
        List<PinDef> list = [.. Pins];
        list.Insert(at ?? list.Count, pin);
        World.SetPins(Home, list);
        return pin;
    }
    public void Unpin(string letter) => World.SetPins(Home, [.. Pins.Where(p => p.Letter != letter)]);
    public void Change(string letter, Func<PinDef, PinDef> change) => World.SetPins(Home, [.. Pins.Select(p => p.Letter == letter ? change(p) : p)]);
    public Space Recolour(Space space, int colour) { space.Colour = colour; World.SaveSpaces(); return space; }

    public void Dispose() => Directory.Delete(Folder, recursive: true);
}

public class SyncTests : IDisposable
{
    private static readonly string PinsKey = "pins." + Merge.Name(Space.First), FoldersKey = "pinfolders." + Merge.Name(Space.First);
    private readonly FakeCloud cloud = new();
    private readonly List<Pc> all = [];

    private Pc New(string name = "PC") { var pc = new Pc(cloud, name); all.Add(pc); return pc; }
    private static async Task Settle(params Pc[] pcs) { for (var i = 0; i < 3; i++) foreach (var pc in pcs) await pc.Round(); }
    public void Dispose() { foreach (var pc in all) pc.Dispose(); }

    // MARK: joining

    [Fact]
    public async Task JoiningAddsTogetherAndDeletesNothing()
    {
        var (a, b) = (New(), New());
        a.Pin("a"); a.World.AddSpace("Work", null, 2, false);
        b.Pin("b"); b.World.AddSpace("Study", null, 3, false);
        await a.On(); await b.On(); await Settle(a, b);
        foreach (var pc in new[] { a, b })
        {
            Assert.Equal(["a", "b"], pc.Pins.Select(p => p.Letter).Order());
            Assert.Equal(["Personal", "Study", "Work"], pc.World.Spaces.Select(s => s.Name).Order());
        }
        Assert.Equal(a.Letters, b.Letters);
        Assert.Equal(a.SpaceNames, b.SpaceNames);
    }

    [Fact]
    public async Task ANewInstallClearsNothing()
    {
        var (a, b) = (New(), New());
        a.Pin("a"); a.World.AddSpace("Work", null, 2, false); a.World.Prefs.Look = "dark"; a.World.Prefs.Engine = "duckduckgo";
        await a.On(); await b.On(); await Settle(a, b);
        foreach (var pc in new[] { a, b })
            Assert.Equal(("a", "Personal Work", "dark", "duckduckgo"), (pc.Letters, pc.SpaceNames, pc.World.Prefs.Look, pc.World.Prefs.Engine));
    }

    [Fact]
    public async Task NothingOfANewInstallGoesUp()
    {
        await New().On();
        Assert.DoesNotContain(cloud.Items.Keys, k => !k.StartsWith("device."));
    }

    [Fact]
    public async Task NothingIsSentWhileICloudHasntBeenRead()
    {
        var pc = New();
        pc.Pin("a");
        pc.Wire.Offline = true;
        await pc.On();
        Assert.False(pc.Sync.State.Joined);
        Assert.NotNull(pc.Sync.State.Problem);
        cloud.Put(PinsKey, Merge.Encode(new[] { new PinDef { Letter = "m", Home = "https://m.example/" } }), pc.Clock);
        pc.Wire.Offline = false;
        await pc.Round();
        Assert.Equal(["a", "m"], pc.Pins.Select(p => p.Letter).Order());
        Assert.Null(pc.Sync.State.Problem);
    }

    [Fact]
    public async Task TwoJoiningAtTheSameMomentLoseNothing()
    {
        var (a, b) = (New(), New());
        a.Pin("a"); b.Pin("b"); a.World.AddSpace("Work", null, 2, false); b.World.AddSpace("Study", null, 1, false);
        b.Sync.TurnOn();
        // All of a's first round happens after b has read, before b writes.
        b.Wire.Meanwhile = () => a.On().GetAwaiter().GetResult();
        await b.Round();
        await Settle(a, b);
        Assert.Equal(["a", "b"], a.Pins.Select(p => p.Letter).Order());
        Assert.Equal(a.Letters, b.Letters);
        Assert.Equal(3, a.World.Spaces.Count);
        Assert.Equal(a.SpaceNames, b.SpaceNames);
    }

    // MARK: one change at a time

    private async Task<(Pc, Pc)> Two(params string[] letters)
    {
        var (a, b) = (New("A"), New("B"));
        foreach (var letter in letters) a.Pin(letter);
        await a.On(); await b.On(); await Settle(a, b);
        cloud.Written.Clear();
        return (a, b);
    }

    [Fact]
    public async Task NoEcho()
    {
        var (a, b) = await Two("a", "b");
        await Settle(a, b);
        Assert.Empty(cloud.Written);
        a.Pin("c");
        await Settle(a, b);
        Assert.Equal([PinsKey], cloud.Written);
    }

    [Fact]
    public async Task APinMadeOnEachIsKeptAndAnUnpinnedOneGoes()
    {
        var (a, b) = await Two("a", "b", "c");
        a.Pin("x"); a.Unpin("b"); b.Pin("y");
        await Settle(a, b);
        Assert.Equal(["a", "c", "x", "y"], a.Pins.Select(p => p.Letter).Order());
        Assert.Equal(a.Letters, b.Letters);
    }

    [Fact]
    public async Task ARenameHereAndAMoveThereAreBothKept()
    {
        var (a, b) = await Two("a", "b", "c");
        a.Change("b", p => p with { Name = "Bee" });
        b.World.SetPins(Pc.Home, [b.Pins[2], b.Pins[0], b.Pins[1]]);
        await Settle(a, b);
        Assert.Equal(("c a b", "c a b", "Bee"), (a.Letters, b.Letters, b.Pins[2].Name));
    }

    [Fact]
    public async Task TheLastPinUnpinnedGoesEverywhere()
    {
        var (a, b) = await Two("a");
        a.Unpin("a");
        await Settle(a, b);
        Assert.Empty(b.Pins);
        Assert.Empty(a.Pins);
    }

    [Fact]
    public async Task AFolderAndItsPinsFollow()
    {
        var (a, b) = await Two("a");
        var folder = new PinFolder { Name = "Read" };
        a.World.SetFolders(Pc.Home, [folder]);
        a.Pin("in", folder.Id);
        await Settle(a, b);
        Assert.Equal("Read", Assert.Single(b.Folders).Name);
        Assert.Equal(folder.Id, b.Pins[^1].Folder);
        b.World.SetFolders(Pc.Home, [b.Folders[0] with { Collapsed = true }]);
        await Settle(a, b);
        Assert.False(a.Folders[0].Collapsed); // folded is each device's own
        a.World.SetPins(Pc.Home, [.. a.Pins.Select(p => p with { Folder = null })], []);
        await Settle(a, b);
        Assert.Empty(b.Folders);
        Assert.Equal("a in", b.Letters);
    }

    [Fact]
    public async Task ASpaceMadeOnOneSurvivesAColourChangedOnTheOther()
    {
        var (a, b) = await Two();
        var work = a.World.AddSpace("Work", "star", 2, false);
        b.Recolour(b.World.Spaces[0], 4);
        await Settle(a, b);
        foreach (var pc in new[] { a, b }) Assert.Equal((4, 2, "star"), (pc.World.Spaces[0].Colour, pc.World.Spaces[1].Colour, pc.World.Spaces[1].Icon));
        Assert.True(b.World.Prefs.Spaces);
        Assert.Equal(work.Id, b.World.Spaces[1].Id);
    }

    [Fact]
    public async Task ASpaceDeletedThereGoesHereAndAWindowInItMoves()
    {
        var (a, b) = await Two();
        var work = a.World.AddSpace("Work", null, 2, false);
        await Settle(a, b);
        var window = new Browser(b.World);
        window.Switch(b.World.Find(work.Id)!);
        List<Space> removed = [];
        b.World.Removed += removed.Add;
        a.World.DeleteSpace(work);
        await Settle(a, b);
        Assert.Equal(("Personal", "Personal"), (b.SpaceNames, window.Space.Name));
        Assert.Equal(work.Id, Assert.Single(removed).Id);
    }

    [Fact]
    public async Task AWindowKeepsItsSpaceWhenItChanges()
    {
        var (a, b) = await Two();
        var window = new Browser(b.World);
        a.Recolour(a.World.Spaces[0], 3);
        await Settle(a, b);
        Assert.Equal(3, window.Space.Colour);
        Assert.Same(b.World.Spaces[0], window.Space);
    }

    [Fact]
    public async Task AMovedSpaceKeepsItsSignIns()
    {
        var (a, b) = await Two();
        a.World.AddSpace("Work", null, 2, false);
        await Settle(a, b);
        a.World.MoveSpace(a.World.Spaces[1], 0);
        await Settle(a, b);
        Assert.Equal("Work Personal", b.SpaceNames);
        Assert.False(b.World.SharesSignIns(b.World.Spaces[0]));
        Assert.True(b.World.SharesSignIns(b.World.Spaces[1]));
    }

    [Fact]
    public async Task TheLatestSettingWins()
    {
        var (a, b) = await Two();
        b.Clock += TimeSpan.FromHours(1);
        a.World.Prefs.Look = "dark";
        await a.Round();
        b.World.Prefs.Look = "light";
        await Settle(b, a);
        Assert.Equal(("light", "light"), (a.World.Prefs.Look, b.World.Prefs.Look));
    }

    [Fact]
    public async Task ASettingThisAppDoesntKnowIsLeftAsItIs()
    {
        var pc = New();
        cloud.Put("settings", """{"engine":"custom","custom":"https://s.example/?q=%s","look":"dark","later":7}""", pc.Clock);
        await pc.On();
        pc.World.Prefs.Look = "light";
        await pc.Round();
        Assert.Equal("""{"custom":"https://s.example/?q=%s","engine":"custom","later":7,"look":"light"}""", cloud.Items["settings"].Data);
        pc.World.Prefs.Engine = "duckduckgo";
        await pc.Round();
        Assert.Contains("\"engine\":\"duckduckgo\"", cloud.Items["settings"].Data);
    }

    [Fact]
    public async Task ADeviceWhoseClockIsBehindIsHeard()
    {
        var (a, b) = await Two("a");
        b.Clock -= TimeSpan.FromDays(3);
        b.Change("a", p => p with { Name = "From b" });
        await Settle(b, a);
        Assert.Equal("From b", a.Pins[0].Name);
    }

    // MARK: in the way of each other

    [Fact]
    public async Task ASaveOverSomebodyElsesIsMet()
    {
        var (a, b) = await Two("a");
        a.Pin("x"); b.Pin("y");
        b.Wire.Meanwhile = () => a.Round().GetAwaiter().GetResult();
        await b.Round();
        await a.Round();
        Assert.Equal(["a", "x", "y"], b.Pins.Select(p => p.Letter).Order());
        Assert.Equal(a.Letters, b.Letters);
    }

    [Fact]
    public async Task WhatIsChangedOfflineGoesUpAfterARestart()
    {
        var (a, b) = await Two("a", "b");
        a.Wire.Offline = true;
        a.Pin("x"); a.Unpin("a");
        await a.Round();
        b.Pin("y");
        await b.Round();
        a.Restart();
        a.Wire.Offline = false;
        await Settle(a, b);
        Assert.Equal(["b", "x", "y"], b.Pins.Select(p => p.Letter).Order());
        Assert.Equal(a.Letters, b.Letters);
    }

    [Fact]
    public async Task WhatICloudHasNoRoomForIsSaidAndSentLater()
    {
        var (a, b) = await Two("a");
        cloud.Full.Add(PinsKey);
        a.Pin("x");
        await a.Round();
        Assert.Equal("iCloud is full", a.Sync.State.Problem);
        cloud.Full.Clear();
        await Settle(a, b);
        Assert.Null(a.Sync.State.Problem);
        Assert.Equal("a x", b.Letters);
    }

    // MARK: lists that were lost

    [Fact]
    public async Task AListThatLostMostTakesNothingAway()
    {
        var (_, b) = await Two("a", "b", "c", "d", "e");
        cloud.Put(PinsKey, Merge.Encode(b.Pins.Take(1).ToList()), b.Clock.AddHours(1));
        await b.Round();
        Assert.Equal(5, b.Pins.Count);
        Assert.Equal(5, Merge.List<PinDef>(cloud.Items[PinsKey].Data)!.Count);
    }

    [Fact]
    public async Task AnEmptyListOfSpacesDeletesNone()
    {
        var (a, b) = await Two();
        a.World.AddSpace("Work", null, 2, false);
        await Settle(a, b);
        cloud.Put("spaces", "[]", b.Clock.AddHours(1));
        await Settle(a, b);
        Assert.Equal("Personal Work", b.SpaceNames);
        Assert.Equal("Personal Work", a.SpaceNames);
    }

    [Theory]
    [InlineData(true)]
    [InlineData(false)]
    public async Task FilesThatAreLostComeBackAndDeleteNothing(bool unreadable)
    {
        var (a, b) = await Two("a", "b", "c", "d");
        a.World.AddSpace("Work", null, 2, false);
        a.World.SetFolders(Pc.Home, [new() { Name = "Read" }]);
        a.World.Prefs.Look = "dark";
        await Settle(a, b);
        foreach (var name in new[] { "spaces.json", "pins.json", "pin-folders.json", "settings.json" })
        {
            File.Delete(Path.Combine(a.Folder, "Backups", "latest", name));
            if (unreadable) File.WriteAllText(Path.Combine(a.Folder, name), "{"); else File.Delete(Path.Combine(a.Folder, name));
        }
        a.Restart();
        Assert.Equal(("a b c d", "Personal Work", "Read"), (a.Letters, a.SpaceNames, a.Folders.Single().Name));
        await Settle(a, b);
        Assert.Equal(("a b c d", "Personal Work", "Read"), (b.Letters, b.SpaceNames, b.Folders.Single().Name));
        Assert.Equal(("dark", "dark"), (a.World.Prefs.Look, b.World.Prefs.Look));
    }

    [Fact]
    public async Task AnUnpinningJustBeforeQuittingStays()
    {
        var (a, b) = await Two("a", "b", "c", "d");
        a.Unpin("b");
        a.Restart();
        await Settle(a, b);
        Assert.Equal(("a c d", "a c d"), (a.Letters, b.Letters));
    }

    [Fact]
    public async Task TheListsAreCopiedBeforeTheFirstMergeAndBeforeAPinGoes()
    {
        var (a, b) = (New(), New());
        a.Pin("a"); b.Pin("b");
        await a.On(); await b.On();
        var copies = Path.Combine(b.Folder, "Backups", "synced");
        string[] Copies() => Directory.GetFiles(copies, "pins.*.json");
        Assert.DoesNotContain("a.example", File.ReadAllText(Assert.Single(Copies())));
        await a.Round();
        a.Unpin("b");
        await a.Round(); await b.Round();
        Assert.Equal("a", b.Letters);
        Assert.Contains(Copies(), c => File.ReadAllText(c) is var kept && kept.Contains("a.example") && kept.Contains("b.example"));
    }

    // MARK: what a newer app wrote

    [Fact]
    public async Task AFieldThisAppDoesntKnowStays()
    {
        var pc = New();
        cloud.Put(PinsKey, """[{"id":"00000000-0000-0000-0000-0000000000AA","letter":"m","home":"https://m.example/","title":"m","later":{"x":1}}]""", pc.Clock);
        await pc.On();
        pc.Pin("a");
        await pc.Round();
        Assert.Contains("\"later\":{\"x\":1}", cloud.Items[PinsKey].Data);
        Assert.Contains("a.example", cloud.Items[PinsKey].Data);
    }

    [Theory]
    [InlineData(null)]
    [InlineData("""{"v":2}""")]
    public async Task AListThisAppCantReadIsNotWrittenOver(string? data)
    {
        var (a, _) = await Two("a", "b");
        cloud.Put(PinsKey, data, a.Clock);
        a.Pin("x");
        await a.Round(); await a.Round();
        Assert.Equal(data, cloud.Items[PinsKey].Data);
        Assert.Equal("a b x", a.Letters);
    }

    [Fact]
    public async Task ARecordWithANameItDoesntKnowIsLeftAlone()
    {
        var (a, _) = await Two("a");
        cloud.Put("rows.later", """{"v":1}""", a.Clock);
        await a.Round(); a.Restart(); await a.Round();
        Assert.Equal("""{"v":1}""", cloud.Items["rows.later"].Data);
    }

    // MARK: off, and deleted

    [Fact]
    public async Task TurningOffTakesOnlyThisDevicesTabsAway()
    {
        var (a, b) = await Two("a");
        Assert.Equal("B", Assert.Single(a.Sync.Others).Value.Name);
        await b.Sync.TurnOff();
        await a.Round();
        Assert.Empty(a.Sync.Others);
        Assert.Contains(PinsKey, cloud.Items.Keys);
        Assert.Equal("a", b.Letters);
        b.Pin("x");
        await b.Round();
        Assert.Equal("a", Merge.List<PinDef>(cloud.Items[PinsKey].Data)!.Single().Letter);
        b.Restart();
        Assert.False(b.Sync.State.On);
    }

    [Fact]
    public async Task DataDeletedTurnsSyncOffAndStaysHere()
    {
        var (a, b) = await Two("a");
        await a.Sync.Erase();
        b.Pin("x");
        await b.Round();
        Assert.False(b.Sync.State.On);
        Assert.Contains("deleted", b.Sync.State.Problem);
        Assert.False(cloud.HasZone);
        Assert.Equal(("a", "a x"), (a.Letters, b.Letters));
    }

    [Fact]
    public async Task AZoneMadeAgainElsewhereIsNotFilledFromHere()
    {
        var (a, b) = await Two("a", "b");
        await a.Sync.Erase();
        a.World.SetPins(Pc.Home, []);
        a.Pin("new");
        await a.On();
        await b.Round();
        Assert.False(b.Sync.State.On);
        Assert.Equal("new", Merge.List<PinDef>(cloud.Items[PinsKey].Data)!.Single().Letter);
    }

    [Fact]
    public async Task ErasingOfflineSaysTheDataIsStillThere()
    {
        var (a, _) = await Two("a");
        a.Wire.Offline = true;
        await a.Sync.Erase();
        Assert.False(a.Sync.State.On);
        Assert.Contains("still in iCloud", a.Sync.State.Problem);
    }

    [Fact]
    public async Task AnotherPersonsICloudIsJoinedAndNotMistakenForALoss()
    {
        var (a, _) = await Two("a", "b", "c");
        a.Sync.SignedIn("one");
        a.Sync.SignedIn("one");
        Assert.True(a.Sync.State.Joined);
        cloud.Erase();
        cloud.Put(PinsKey, Merge.Encode(new[] { new PinDef { Letter = "m", Home = "https://m.example/" } }), a.Clock);
        a.Sync.SignedIn("two");
        await a.Round();
        Assert.True(a.Sync.State.On);
        Assert.Equal(["a", "b", "c", "m"], a.Pins.Select(p => p.Letter).Order());
    }

    // MARK: open tabs

    [Fact]
    public async Task OrdinaryTabsShowOnTheOtherAndPrivateOnesNever()
    {
        var (a, b) = await Two("a");
        var window = new Browser(a.World);
        a.World.Windows.Add(window);
        window.Open("https://one.example/");
        await Settle(a, b);
        var seen = Assert.Single(b.Sync.Others).Value;
        Assert.Equal(("A", "windows"), (seen.Name, seen.Platform));
        Assert.Equal(["https://one.example/"], seen.Tabs.Select(t => t.Url));
        cloud.Written.Clear();
        await Settle(a, b);
        Assert.Empty(cloud.Written);
    }

    // MARK: any order

    /// Three devices pinning, unpinning, renaming, filing and moving, and
    /// syncing or cut off whenever: they end with one list, all that was added
    /// in it and none that was taken away, and then nobody writes any more.
    [Fact]
    public Task ThreeInAnyOrderEndWithOneListAndStop() => Parallel.ForEachAsync(Enumerable.Range(1, 25), async (seed, _) =>
        {
            var (dice, icloud) = (new Random(seed), new FakeCloud());
            Pc[] pcs = [new(icloud), new(icloud), new(icloud)];
            for (var i = 1; i <= 30; i++) pcs[0].Pin($"s{i}");
            foreach (var pc in pcs) await pc.On();
            var (kept, gone) = (pcs[0].Pins.Select(p => p.Letter).ToHashSet(), new HashSet<string>());
            HashSet<string> spaces = ["Personal"];
            // Even ones are only changed, odd ones only taken away: a change
            // beats a deletion, whichever came first.
            static bool Even(string letter) => int.Parse(letter[1..]) % 2 == 0;
            for (var step = 100; step < 180; step++)
            {
                var pc = pcs[dice.Next(3)];
                switch (dice.Next(11))
                {
                    case 0 or 1:
                        kept.Add($"n{step}");
                        pc.Pin($"n{step}", pc.Folders.Count > 0 && dice.Next(2) == 0 ? pc.Folders[dice.Next(pc.Folders.Count)].Id : null, dice.Next(pc.Pins.Count + 1));
                        break;
                    case 2 when gone.Count < 8 && pc.Pins.FirstOrDefault(p => !Even(p.Letter)) is { } odd: pc.Unpin(odd.Letter); gone.Add(odd.Letter); break;
                    case 3 when pc.Pins.Where(p => Even(p.Letter)).ToList() is { Count: > 0 } even: pc.Change(even[dice.Next(even.Count)].Letter, p => p with { Name = $"named {step}" }); break;
                    case 4: pc.World.SetPins(Pc.Home, [.. pc.Pins.Skip(1), pc.Pins[0]]); break;
                    case 5: pc.World.SetFolders(Pc.Home, [.. pc.Folders, new() { Name = $"f{step}" }]); break;
                    case 6: pc.World.AddSpace($"S{step}", null, dice.Next(6), false); spaces.Add($"S{step}"); break;
                    case 7: pc.Recolour(pc.World.Spaces[dice.Next(pc.World.Spaces.Count)], dice.Next(6)); break;
                    case 8: pc.Wire.Offline = !pc.Wire.Offline; break;
                    case 9: pc.Restart(); break;
                    default: await pc.Round(); break;
                }
            }
            foreach (var pc in pcs) pc.Wire.Offline = false;
            await Settle(pcs);
            await Settle(pcs);
            icloud.Written.Clear();
            await Settle(pcs);
            Assert.True(icloud.Written.Count == 0, $"seed {seed}: never settles, {string.Join(" ", icloud.Written)}");
            foreach (var pc in pcs)
            {
                Assert.Equal(pcs[0].Pins, pc.Pins);
                Assert.Equal(pcs[0].Folders, pc.Folders);
                Assert.Equal(Merge.Encode(pcs[0].World.Spaces), Merge.Encode(pc.World.Spaces));
                Assert.Equal(kept.Except(gone).Order(), pc.Pins.Select(p => p.Letter).Order());
                Assert.Equal(spaces.Order(), pc.World.Spaces.Select(s => s.Name).Order());
                pc.Dispose();
            }
        });
}
