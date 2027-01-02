using Xunit;

namespace Lun.Tests;

public class AddressTests
{
    // From Tests/AddressRegression and AddressTests.swift.
    [Theory]
    [InlineData("localhost:3000", "http://localhost:3000")]
    [InlineData("printer.local", "http://printer.local")]
    [InlineData("127.0.0.1:8080", "http://127.0.0.1:8080")]
    [InlineData("0.0.0.0:8080", "http://0.0.0.0:8080")]
    [InlineData("10.255.255.254:9000", "http://10.255.255.254:9000")]
    [InlineData("192.168.1.1", "http://192.168.1.1")]
    [InlineData("172.16.0.1", "http://172.16.0.1")]
    [InlineData("172.31.255.254", "http://172.31.255.254")]
    [InlineData("LOCALHOST:3000/Status?item=ABC#Top", "http://LOCALHOST:3000/Status?item=ABC#Top")]
    [InlineData("Printer.LOCAL:8080/Status", "http://Printer.LOCAL:8080/Status")]
    [InlineData("example.com", "https://example.com")]
    [InlineData("172.15.0.1", "https://172.15.0.1")]
    [InlineData("172.32.0.1", "https://172.32.0.1")]
    [InlineData("10.io", "https://10.io")]
    [InlineData("10.org/about", "https://10.org/about")]
    [InlineData("10.0.0.1.example.com", "https://10.0.0.1.example.com")]
    [InlineData("Example.COM/Status", "https://Example.COM/Status")]
    [InlineData("https://LOCALHOST:3000", "https://LOCALHOST:3000")]
    [InlineData("a.no/u?t=a|b&e=x%40y.no", "https://a.no/u?t=a%7Cb&e=x%40y.no")]
    [InlineData("", null)]
    [InlineData("hello world", null)]
    [InlineData("todo", null)]
    [InlineData("./report.pdf", null)]
    [InlineData("person@example.com", null)]
    [InlineData("javascript:alert(1)", null)]
    [InlineData("vnc://192.168.1.20", null)]
    public void Typed(string typed, string? expected) => Assert.Equal(expected, Address.Url(typed));

    [Theory]
    [InlineData("https://docs.swift.org/swift-book/", "docs.", "swift.org", "The Basics | Documentation", "The Basics | Documentation")]
    [InlineData("https://github.com/a/b/pulls", "", "github.com", "Pull requests · lun · GitHub", "Pull requests · lun")]
    [InlineData("https://www.github.com/", "", "github.com", "GitHub", null)]
    [InlineData("http://localhost:3000/", "", "localhost:3000", "localhost", null)]
    [InlineData("https://news.bbc.co.uk/x", "news.", "bbc.co.uk", "Oslo in snow - BBC News", "Oslo in snow - BBC News")]
    public void AtRestSays(string url, string lead, string name, string title, string? beside)
    {
        var rest = AtRest.Of(url)!;
        Assert.Equal((lead, name, beside), (rest.Lead, rest.Name, rest.Beside(title)));
    }
}

public class HistoryTests
{
    private static readonly DateTimeOffset Now = new(2027, 1, 2, 12, 0, 0, TimeSpan.Zero);

    private static History With(params (string Url, string Title, int Times)[] pages)
    {
        var history = new History();
        foreach (var (url, title, times) in pages) for (var i = 0; i < times; i++) history.Record(url, title, Now);
        return history;
    }

    [Fact]
    public void TheStartOfAnAddressComesBeforeAWordInATitle()
    {
        var history = With(("https://example.com/vg", "About vg", 20), ("https://vg.no/", "VG", 1));
        Assert.Equal("vg.no", history.Suggestions("vg", 5, Now)[0].Key);
    }

    [Fact]
    public void ATypoIsForgivenWhenThereIsRoom()
    {
        Assert.Contains(With(("https://spotify.com/", "Spotify", 1)).Suggestions("spotfiy", 5, Now), s => s.Key == "spotify.com");
        Assert.DoesNotContain(With(("https://spotify.com/", "Spotify", 1)).Suggestions("smootify", 5, Now), s => s.Key == "spotify.com");
    }

    [Fact]
    public void KnownSitesFollowTheCountryAndGiveWayOnceVisited()
    {
        Assert.Contains(new History().Suggestions("nr", 5, Now, "NO"), s => s is { Key: "nrk.no", Kind: PlaceKind.Known });
        Assert.DoesNotContain(new History().Suggestions("nr", 5, Now, "US"), s => s.Key == "nrk.no");
        Assert.Single(With(("https://www.nrk.no/", "NRK", 1)).Suggestions("nrk", 5, Now, "NO"));
    }

    [Fact]
    public void TheFieldFinishesAnAddress()
    {
        var history = With(("https://www.apple.com/", "Apple", 3), ("http://localhost:3000/", "Dev", 2));
        Assert.Equal(("le.com", "https://www.apple.com/"), History.Completion("app", history.Suggestions("app", 5, Now)));
        Assert.Equal("calhost:3000", History.Completion("lo", history.Suggestions("lo", 5, Now))?.Ending);
        Assert.Null(History.Completion("g", new History().Suggestions("g", 5, Now))); // only known, never visited
    }

    [Fact]
    public void AResultsPageIsShownAsItsWords() =>
        Assert.Equal(("lun browser", PlaceKind.Searched), With(("https://www.google.com/search?q=lun+browser", "lun browser - Google", 1)).Recent(5, new HashSet<string>()) is [var s] ? (s.Key, s.Kind) : default);

    [Fact]
    public void OnlyTheBestTwoThousandStay()
    {
        var history = new History();
        for (var i = 0; i < 2300; i++) history.Record($"https://s{i}.example/", "x", Now.AddMinutes(i));
        Assert.InRange(history.All.Count, History.Most, History.Most + 250);
        Assert.Contains(history.All, v => v.Url == "https://s2299.example/");
    }
}
