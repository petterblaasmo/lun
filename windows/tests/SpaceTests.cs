using System.Text.Json;
using Xunit;

namespace Lun.Tests;

public class SpaceTests
{
    private static readonly Rgb LightFrame = Rgb.White(0.955), DarkFrame = Rgb.White(0.075);

    // Worked out from the Mac's formulas, page as a card.
    [Theory]
    [InlineData(1, 0, false, "#E7ECF4")]
    [InlineData(1, 0, true, "#18202C")]
    [InlineData(1, 0.75, false, "#BCD2F7")]
    [InlineData(1, 0.75, true, "#1C396B")]
    [InlineData(3, 0.5, false, "#F5E4C8")]
    [InlineData(3, 0.5, true, "#422E0F")]
    [InlineData(2, 1, false, "#70D9B4")]
    [InlineData(2, 1, true, "#0A4630")]
    public void TheWindowTakesTheSpacesColour(int colour, double level, bool dark, string expected) =>
        // To within one step of 255: the examples were rounded on the way.
        Assert.True(Rgb.Parse(expected) is { } e && Assert.Single(new Space { Colour = colour, Level = level }.Over(dark ? DarkFrame : LightFrame, dark)) is var c
            && new[] { e.R - c.R, e.G - c.G, e.B - c.B }.All(d => Math.Abs(d) < 1.5 / 255));

    [Fact]
    public void NoColourLeavesTheGrey() => Assert.Equal("#F4F4F4", Assert.Single(new Space().Over(LightFrame, false)).Hex);

    [Fact]
    public void SwatchesAreTheMacs()
    {
        Assert.Equal(["#C69612", "#E177A3"], Space.Presets[0].Gradient.Colours);
        Assert.Equal(["#00B7A8", "#53A3F2"], Space.Presets[1].Gradient.Colours);
    }

    [Fact]
    public void AGradientIs24Stops()
    {
        var space = new Space();
        space.Wear(Space.Presets[3].Gradient);
        Assert.Equal(24, space.Over(LightFrame, false).Count);
        space.Wear(4);
        Assert.Single(space.Over(LightFrame, false));
    }

    [Theory]
    [InlineData(0.0, null, null)]
    [InlineData(0.5, "rich", null)]
    [InlineData(0.6, "rich", 0.6)]
    [InlineData(1.0, "vivid", 1.0)]
    public void StrengthIsWrittenAsTheMacDoes(double level, string? strength, double? dial)
    {
        var space = new Space { Level = level };
        Assert.Equal((strength, dial, level), (space.Strength, space.Dial, space.Level));
    }

    [Fact]
    public void ReadsTheMacsFile()
    {
        var spaces = JsonSerializer.Deserialize<List<Space>>("""
            [{"id":"00000000-0000-0000-0000-000000000001","name":"Personal","colour":0,"icon":"house"},
             {"id":"6F9619FF-8B86-D011-B42D-00CF4FC964FF","name":"Work","colour":1,"gradient":{"colours":["#4285F5","#33A873"],"angle":90,"grain":false},"strength":"rich"}]
            """, Store.Json)!;
        Assert.Equal((2, 0.5, 90.0), (spaces[1].Paints.Count, spaces[1].Level, spaces[1].Gradient!.Angle));
        Assert.Contains("\"6F9619FF-8B86-D011-B42D-00CF4FC964FF\"", JsonSerializer.Serialize(spaces, Store.Json));
        Assert.DoesNotContain("paints", JsonSerializer.Serialize(spaces, Store.Json), StringComparison.OrdinalIgnoreCase);
    }
}

public class StoreTests : IDisposable
{
    private readonly string folder = Path.Combine(Path.GetTempPath(), "lun-tests-" + Guid.NewGuid());
    public void Dispose() { if (Directory.Exists(folder)) Directory.Delete(folder, recursive: true); }

    [Fact]
    public void ADamagedFileIsSetAsideAndTheOneBeforeItRead()
    {
        var store = new Store(folder);
        store.Write("x.json", new List<string> { "one" });
        store.Write("x.json", new List<string> { "two" });
        File.WriteAllText(store.PathTo("x.json"), "{ half");
        Assert.Equal(["one"], store.Read<List<string>>("x.json"));
        Assert.Single(Directory.GetFiles(folder, "x.unreadable-*.json"));
        Assert.Null(store.Read<List<string>>("never.json"));
    }

    [Fact]
    public void DatesAreSecondsSince2001() =>
        Assert.Equal("1", JsonSerializer.Serialize(new DateTimeOffset(2001, 1, 1, 0, 0, 1, TimeSpan.Zero), Store.Json));
}
