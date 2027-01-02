using Xunit;

namespace Lun.Tests;

public sealed class FieldTests : IDisposable
{
    private static readonly DateTimeOffset Now = new(2027, 1, 2, 12, 0, 0, TimeSpan.Zero);
    private readonly string folder = Directory.CreateTempSubdirectory("lun-field").FullName;
    private readonly World world;
    private readonly Browser browser;

    public FieldTests() { world = new(new Store(folder), () => Now); browser = new(world); }
    public void Dispose() => Directory.Delete(folder, recursive: true);

    private static IEnumerable<PlaceKind> Kinds(IEnumerable<Suggestion> offers) => offers.Select(o => o.Kind);

    [Fact]
    public void A_command_said_in_full_comes_first() => Assert.Equal("file.newTab", Field.Offers(world, "new tab")[0].Url);

    [Fact]
    public void The_start_of_a_command_comes_last() => Assert.Equal("view.fold", Field.Offers(world, "sideb")[^1].Url);

    [Fact]
    public void An_address_is_not_searched_for() => Assert.DoesNotContain(PlaceKind.Search, Kinds(Field.Offers(world, "example.com/page")));

    [Fact]
    public void Words_are_searched_for()
    {
        Assert.Contains(PlaceKind.Search, Kinds(Field.Offers(world, "red shoes")));
        Assert.Equal("https://www.google.com/search?q=red%20shoes", Field.Destination(world, " red shoes "));
        Assert.Equal("https://example.com", Field.Destination(world, "example.com"));
        Assert.Null(Field.Destination(world, "  "));
    }

    [Fact]
    public void Open_tabs_are_found_by_every_word_of_title_and_address()
    {
        var one = browser.Open("https://example.com/shoes");
        browser.Titled(one, "Red things");
        browser.Open("https://example.com/hats");
        browser.Open("https://other.org/");
        Assert.Equal([one], Field.Tabs(browser, "red shoes"));
        Assert.Equal(2, Field.Tabs(browser, "example").Count);
    }

    [Fact]
    public void The_engine_saying_nothing_of_an_address_keeps_it()
    {
        var tab = browser.Open("data:text/html,hello");
        browser.Arrived(tab, "");
        Assert.Equal("data:text/html,hello", tab.Url);
    }

    [Fact]
    public void A_colour_lies_where_it_was_put()
    {
        foreach (var (x, y) in new[] { (0.5, 0.0), (-0.3, 0.6), (0.0, -0.9) })
        {
            var (px, py) = ColourField.Place(ColourField.Colour(x, y, 0.7));
            Assert.Equal(x, px, 2);
            Assert.Equal(y, py, 2);
        }
    }
}
