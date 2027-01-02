using Xunit;

namespace Lun.Tests;

public class BrowserTests : IDisposable
{
    private readonly string folder = Path.Combine(Path.GetTempPath(), "lun-tests-" + Guid.NewGuid());
    private DateTimeOffset now = new(2027, 1, 2, 12, 0, 0, TimeSpan.Zero);
    private World world;
    private Browser browser;

    public BrowserTests() => (world, browser) = Start();
    public void Dispose() => Directory.Delete(folder, recursive: true);

    private (World, Browser) Start()
    {
        // Every look at the clock is later than the one before.
        var made = new World(new Store(folder), () => now = now.AddSeconds(1));
        made.Restore();
        return (made, made.Windows[0]);
    }

    private void Restart() { world.Save(); (world, browser) = Start(); }
    private Tab Page(string name, Place place = Place.End, bool front = true, Tab? source = null) => browser.Open($"https://{name}.no/", place, front, source);
    private string Order => string.Join(' ', browser.Row.Tabs.Select(t => (t.IsPinned ? "*" : "") + (t.IsBlank ? "blank" : Address.Host(t.Url)[..^3])));
    private Tab Named(string name) => browser.Row.Tabs.Find(t => t.Url == $"https://{name}.no/")!;

    [Fact]
    public void StartsWithAnEmptyTabWhichTheFirstPageReplaces()
    {
        Assert.Equal("blank", Order);
        Page("a");
        Assert.Equal("a", Order);
    }

    [Fact]
    public void LinksGoAfterTheirPageInTheOrderTheyWereClicked()
    {
        var a = Page("a");
        Page("b");
        browser.Select(a);
        Page("a1", Place.AfterSource, front: false, a);
        Page("a2", Place.AfterSource, front: false, a);
        Assert.Equal("a a1 a2 b", Order);
        Assert.Same(a, browser.Active);
    }

    [Fact]
    public void ALinkFromAPinGoesFirstAmongTheLooseTabs()
    {
        var a = Page("a");
        Page("b");
        browser.Pin(a);
        Page("a1", Place.AfterSource, front: false, a);
        Assert.Equal("*a a1 b", Order);
    }

    [Fact]
    public void ClosingGoesToTheRightAndBackToWhoOpenedIt()
    {
        Page("a"); var b = Page("b"); Page("c");
        browser.Select(b);
        browser.Close(b);
        Assert.Same(Named("c"), browser.Active);
        browser.Close(Named("c"));
        Assert.Same(Named("a"), browser.Active);

        Page("d");
        browser.Select(Named("a"));
        var link = Page("link", Place.AfterSource, source: Named("a"));
        browser.Close(link);
        Assert.Same(Named("a"), browser.Active);
    }

    [Fact]
    public void TheLastPageLeavesAnEmptyTabAndTheEmptyTabTakesTheWindow()
    {
        var closes = 0;
        browser.Closes += () => closes++;
        browser.Close(Page("a"));
        Assert.Equal(("blank", 0), (Order, closes));
        browser.Close(browser.Active!);
        Assert.Equal(1, closes);
    }

    [Fact]
    public void WhatWasClosedComesBackWhereItWas()
    {
        Page("a"); var b = Page("b"); Page("c");
        browser.Rename(b, "Mine");
        browser.Close(b);
        browser.Reopen();
        Assert.Equal("a b c", Order);
        Assert.Equal(("Mine", true), (browser.Active!.Name, browser.Active.Awake));
        browser.CloseAll([Named("a"), Named("c")]);
        browser.Reopen();
        Assert.Equal("a b c", Order);
        Assert.False(browser.CanReopen);
    }

    [Fact]
    public void APinIsPutDownInsteadOfClosed()
    {
        var a = Page("a"); Page("b");
        browser.Pin(a);
        browser.Select(a);
        browser.Arrived(a, "https://a.no/deep");
        Assert.True(a.Wandered);
        browser.Close(a);
        Assert.Equal("*a b", Order);
        Assert.Equal((false, "https://a.no/"), (a.Awake, a.Url));
        Assert.Same(Named("b"), browser.Active);
    }

    [Fact]
    public void ThePinsAreTheSameInEveryWindow()
    {
        var other = new Browser(world);
        browser.Pin(Page("a"));
        Assert.Equal("https://a.no/", Assert.Single(other.Row.Tabs, t => t.IsPinned).Url);
        browser.Unpin(Named("a"));
        Assert.DoesNotContain(other.Row.Tabs, t => t.IsPinned);
        Assert.Equal("a", Order);
    }

    [Fact]
    public void FoldersKeepTheirPlaceAmongThePins()
    {
        world.Prefs.ListsPins = true;
        foreach (var name in new[] { "a", "b", "c" }) browser.Pin(Page(name), asRow: true);
        var folder = browser.NewFolder(with: Named("b"));
        Assert.Equal("[New Folder] a c", Lines()); // a new one is above the pins
        browser.MovePin(folder.Id, new(null, Named("c").Pin!.Id));
        Assert.Equal("a [New Folder] c", Lines());
        browser.DeleteFolder(world.PinFolders(Space.First)[0], andPins: false);
        Assert.Equal("a b c", Lines());

        string Lines() => string.Join(' ', browser.PinLines().Where(l => l.Depth == 0).Select(l =>
            l.IsFolder ? $"[{world.PinFolders(Space.First).First(f => f.Id == l.Id).Name}]" : Address.Host(world.Pins(Space.First).First(p => p.Id == l.Id).Home)[..^3]));
    }

    [Fact]
    public void AShutFolderShowsOnlyThePagesInUse()
    {
        world.Prefs.ListsPins = true;
        foreach (var name in new[] { "a", "b" }) browser.Pin(Page(name), asRow: true);
        Page("c");
        var folder = browser.NewFolder(with: Named("a"));
        browser.MovePin(Named("b").Pin!.Id, new(folder.Id));
        browser.Close(Named("b"));
        browser.EditFolder(world.PinFolders(Space.First)[0] with { Collapsed = true });
        Assert.Equal([Named("a").Pin!.Id], browser.PinLines().Where(l => !l.IsFolder).Select(l => l.Id));
    }

    [Fact]
    public void AFolderCantGoIntoItself()
    {
        var outer = browser.NewFolder();
        var inner = browser.NewFolder(outer.Id);
        browser.MovePin(outer.Id, new(inner.Id));
        Assert.Equal([(outer.Id, 0), (inner.Id, 1)], browser.PinLines().Select(l => (l.Id, l.Depth)));
    }

    [Fact]
    public void DeletingAFolderWithItsPinsCanBeUndoneAsTabs()
    {
        world.Prefs.ListsPins = true;
        Page("b");
        var folder = browser.NewFolder(with: Page("a"));
        browser.Select(Named("b"));
        browser.DeleteFolder(folder, andPins: true);
        Assert.Empty(world.PinFolders(Space.First));
        Assert.DoesNotContain("*a", Order);
    }

    [Fact]
    public void ASplitStandsTogetherAndMovesWhole()
    {
        Page("a"); Page("b"); Page("c"); Page("d");
        browser.SplitWith(Named("d"), Named("a"), Edge.Right);
        Assert.Equal("a d b c", Order);
        browser.Move(Named("a"), null);
        Assert.Equal("b c a d", Order);
        browser.Step(1);
        Assert.Same(Named("b"), browser.Active);
        browser.Step(-1);
        Assert.Same(Named("d"), browser.Active); // the page last in front in it
        browser.Close(Named("d"));
        Assert.Same(Named("a"), browser.Active);
        Assert.Empty(browser.Row.Splits);
    }

    [Fact]
    public void ASplitHoldsFourAndSharesWhatOneLeaves()
    {
        foreach (var name in new[] { "a", "b", "c", "d", "e" }) Page(name);
        foreach (var name in new[] { "b", "c", "d", "e" }) browser.SplitWith(Named(name), Named("a"), Edge.Right);
        var split = Assert.Single(browser.Row.Splits);
        Assert.Equal(4, split.Tabs.Count);
        split.Drag(0, 0.5);
        Assert.Equal(0.1, split.Sizes[1], 6);
        browser.Close(split.Tabs[0]);
        Assert.Equal(1, split.Sizes.Sum(), 6);
        Assert.Equal(3, split.Tabs.Count);
    }

    [Fact]
    public void EverythingComesBackAndOnlyWhatIsSeenLoads()
    {
        Page("a"); Page("b"); Page("c"); var p = Page("p");
        browser.Pin(p);
        browser.SplitWith(Named("b"), Named("a"), Edge.Bottom);
        var work = world.AddSpace("Work", "briefcase", 1, sharesSignIns: true);
        browser.Switch(work);
        Page("w");
        browser.Switch(world.Spaces[0]);
        browser.Select(Named("c"));
        Restart();
        Assert.Equal("*p a b c", Order);
        Assert.Equal([Named("c")], browser.Row.Tabs.Where(t => t.Awake));
        Assert.True(Assert.Single(browser.Row.Splits).Vertical);
        Assert.True(world.Prefs.Spaces);
        browser.Switch(world.Spaces[1]);
        Assert.Equal("w", Order);
    }

    [Fact]
    public void ASpaceTakesItsTabsAndPinsWithIt()
    {
        var work = world.AddSpace("Work", null, 2, false);
        browser.Switch(work);
        browser.Pin(Page("w"));
        Assert.True(world.DeleteSpace(work));
        Assert.Same(world.Spaces[0], browser.Space);
        Assert.Empty(world.Pins(work.Id));
        Assert.False(world.DeleteSpace(world.Spaces[0]));
    }

    [Fact]
    public void ATabSentToASpaceIsInFrontThere()
    {
        var work = world.AddSpace("Work", null, 2, false);
        Page("a"); Page("b");
        browser.Send(Named("b"), work);
        Assert.Equal("a", Order);
        Assert.False(browser.CanReopen);
        browser.Switch(work);
        Assert.Equal("b", Order);
        Assert.Same(Named("b"), browser.Active);
    }

    [Fact]
    public void ThePlacesAreNumberedAndNineIsTheLast()
    {
        foreach (var name in new[] { "a", "b", "c" }) Page(name);
        browser.SelectAt(2);
        Assert.Same(Named("b"), browser.Active);
        browser.SelectAt(9);
        Assert.Same(Named("c"), browser.Active);
        browser.SelectAt(7);
        Assert.Same(Named("c"), browser.Active);
    }

    [Fact]
    public void NudgingStopsAtTheEnds()
    {
        foreach (var name in new[] { "a", "b", "c" }) Page(name);
        browser.Nudge(Named("a"), 1);
        Assert.Equal("b a c", Order);
        browser.Nudge(Named("b"), -1);
        browser.Nudge(Named("c"), 1);
        Assert.Equal("b a c", Order);
    }

    [Fact]
    public void AClosedWindowComesBackAlsoAfterARestart()
    {
        Page("a");
        var other = new Browser(world, new());
        other.Open("https://b.no/");
        other.Open("https://c.no/");
        world.Close(other);
        Assert.Single(world.Windows);
        Restart();
        Assert.Single(world.Windows);
        Assert.True(browser.ReopensWindow);
        Browser? back = null;
        world.Opens += made => back = made;
        browser.Reopen();
        Assert.Equal(["https://b.no/", "https://c.no/"], back!.Row.Tabs.Select(t => t.Url));
        Assert.Equal(2, world.Windows.Count);
        Assert.False(browser.CanReopen);
        Restart();
        Assert.Equal(2, world.Windows.Count);
        Assert.Empty(world.Closed);
    }

    [Fact]
    public void WhatWasClosedLastComesBackFirst()
    {
        Page("a");
        var b = Page("b");
        var other = new Browser(world, new());
        other.Open("https://c.no/");
        world.Close(other);
        browser.Close(b);
        browser.Reopen();
        Assert.Equal("a b", Order);
        Assert.Single(world.Windows);
        browser.Reopen();
        Assert.Equal(2, world.Windows.Count);
    }

    [Fact]
    public void AnEmptyWindowIsNotKeptAndNoneIsWrittenWithoutHistory()
    {
        Page("a");
        world.Close(new(world, new()));
        Assert.Empty(world.Closed);
        world.Prefs.KeepsHistory = false;
        var other = new Browser(world, new());
        other.Open("https://b.no/");
        world.Close(other);
        Assert.True(browser.ReopensWindow);
        Restart();
        Assert.Empty(world.Closed);
    }

    [Fact]
    public void OnlyATabAPageOpenedClosesItself()
    {
        var a = Page("a");
        Page("b");
        browser.Select(a);
        browser.ClosesItself(a);
        Assert.Equal("a b", Order);
        var c = Page("c", Place.AfterSource, source: a);
        browser.ClosesItself(c);
        Assert.Equal("a b", Order);
        Assert.Equal(a, browser.Active);
    }

    [Fact]
    public void ADeadPageLoadsAgainWhenSeenButNotForEver()
    {
        var a = Page("a");
        var b = Page("b");
        List<Tab> asked = [];
        browser.Goes += asked.Add;
        browser.Ended([a, b]);
        Assert.Equal([b], asked);
        browser.Select(a);
        Assert.Equal([b, a], asked);
        browser.Ended([a]);
        browser.Ended([a]);
        browser.Ended([a]);
        Assert.Equal([b, a, a, a], asked);
    }
}
