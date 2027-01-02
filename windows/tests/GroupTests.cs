using Xunit;

namespace Lun.Tests;

public class GroupTests : IDisposable
{
    private readonly string folder = Path.Combine(Path.GetTempPath(), "lun-tests-" + Guid.NewGuid());
    private DateTimeOffset now = new(2027, 1, 2, 12, 0, 0, TimeSpan.Zero);
    private World world;
    private Browser browser;
    private readonly Tab a, b, c, d;

    public GroupTests()
    {
        (world, browser) = Start();
        (a, b, c, d) = (Page("a"), Page("b"), Page("c"), Page("d"));
    }

    public void Dispose() => Directory.Delete(folder, recursive: true);

    private (World, Browser) Start()
    {
        var made = new World(new Store(folder), () => now = now.AddSeconds(1));
        made.Restore();
        return (made, made.Windows[0]);
    }

    private Tab Page(string name) => browser.Open($"https://{name}.no/");
    private static string Name(Tab t) => t.IsBlank ? "blank" : Address.Host(t.Url)[..^3];
    /// As they are drawn: "Group 1[b c] a d".
    private string Order => string.Join(' ', browser.Row.Groups.Select(g => $"{g.Name}[{string.Join(' ', browser.Row.Tabs.Where(t => t.GroupID == g.Id).Select(Name))}]").Concat(browser.Row.Tabs.Where(t => t.GroupID is null).Select(Name)));
    private SessionGroup Group(string name = "Group 1") => browser.Row.Groups.Find(g => g.Name == name)!;
    private SessionGroup Made(params Tab[] tabs)
    {
        var id = browser.NewGroup(tabs[0])!.Id;
        foreach (var tab in tabs[1..]) browser.Move(tab, null, id);
        return browser.Row.Groups.Find(g => g.Id == id)!;
    }

    [Fact]
    public void GroupsStandBeforeTheTabsInNone()
    {
        Made(c, b);
        Assert.Equal("Group 1[c b] a d", Order);
        Assert.Equal([c, b, a, d], browser.Row.Tabs);
    }

    [Fact]
    public void AGroupGoesWithItsLastTab()
    {
        Made(c);
        browser.Move(c, d);
        Assert.Equal("a b c d", Order);
        Made(c);
        browser.Close(c);
        Assert.Equal("a b d", Order);
    }

    [Fact]
    public void ATabIsPutBeforeAnotherInTheGroupAndOpensIt()
    {
        var group = Made(b, c);
        browser.EditGroup(group with { Collapsed = true });
        browser.Move(d, c, group.Id);
        Assert.Equal("Group 1[b d c] a", Order);
        Assert.False(Group().Collapsed);
    }

    [Fact]
    public void AFoldedGroupShowsOnlyTheTabInFront()
    {
        var group = Made(b, c);
        browser.Select(c);
        browser.EditGroup(group with { Collapsed = true });
        Assert.Equal([c], browser.Row.Shown(Group()));
        browser.Select(a);
        Assert.Empty(browser.Row.Shown(Group()));
        // And the keys for the next tab pass it by.
        browser.Step(-1);
        Assert.Same(d, browser.Active);
    }

    [Fact]
    public void ClosedTogetherItComesBackWhole()
    {
        var group = Made(b, c);
        browser.EditGroup(group with { Name = "Trip", Colour = 4 });
        browser.CloseGroup(Group("Trip"));
        Assert.Equal("a d", Order);
        browser.Reopen();
        Assert.Equal("Trip[b c] a d", Order);
        Assert.Equal(4, Group("Trip").Colour);
    }

    [Fact]
    public void ASplitStaysTogetherInAndOut()
    {
        browser.SplitWith(b, a, Edge.Right);
        var group = Made(c);
        browser.Move(a, null, group.Id);
        Assert.Equal("Group 1[c a b] d", Order);
        // A tab joined to one in a group is in the group.
        browser.SplitWith(d, c, Edge.Right);
        Assert.Equal("Group 1[c d a b]", Order);
    }

    [Fact]
    public void GroupsInsideGroups()
    {
        var (outer, inner) = (Made(a), Made(b));
        browser.NestGroup(inner, outer.Id);
        Assert.Equal("Group 1[a] Group 2[b] c d", Order);
        browser.EditGroup(Group() with { Collapsed = true });
        browser.Select(c);
        Assert.Empty(browser.Row.Shown(Group("Group 2")));
        browser.Select(b);
        Assert.Equal([b], browser.Row.Shown(Group()));
        Assert.Empty(browser.Row.Shown(Group("Group 2")));
        // Not into itself.
        browser.NestGroup(Group(), Group("Group 2").Id);
        Assert.Null(Group().Parent);
        browser.Ungroup(Group());
        Assert.Equal("Group 2[b] a c d", Order);
        Assert.Null(Group("Group 2").Parent);
    }

    [Fact]
    public void AGroupMovesAmongTheOthersAndToAnotherSpace()
    {
        var (one, two) = (Made(a), Made(b, c));
        browser.MoveGroup(two, one);
        Assert.Equal("Group 2[b c] Group 1[a] d", Order);
        var work = world.AddSpace("Work", null, 0, true);
        browser.SendGroup(Group("Group 2"), work);
        Assert.Equal("Group 1[a] d", Order);
        browser.Switch(work);
        Assert.Equal("Group 2[b c]", Order);
    }

    [Fact]
    public void AGroupIsKeptAsAFolder()
    {
        browser.KeepAsFolder(Made(b, c));
        Assert.Equal(["Group 1"], world.PinFolders(browser.Space.Id).Select(f => f.Name));
        Assert.Equal(2, world.Pins(browser.Space.Id).Count(p => p.Folder == world.PinFolders(browser.Space.Id)[0].Id));
        Assert.Empty(browser.Row.Groups);
    }

    [Fact]
    public void LinksAndNewTabsBelongToTheGroup()
    {
        var group = Made(b, c);
        browser.Open("https://e.no/", Place.AfterSource, front: false, b);
        Assert.Equal("Group 1[b e c] a d", Order);
        browser.NewTabIn(group);
        Assert.Equal("Group 1[b e c blank] a d", Order);
        browser.Nudge(b, 1);
        Assert.Equal("Group 1[e b c] a d", Order.Replace(" blank", ""));
    }

    [Fact]
    public void TheyAreThereAfterARestart()
    {
        var group = Made(b, c);
        browser.EditGroup(group with { Name = "Trip", Colour = 2, Collapsed = true });
        world.Save();
        (world, browser) = Start();
        Assert.Equal("Trip[b c] a d", Order);
        Assert.True(Group("Trip").Collapsed);
    }
}
