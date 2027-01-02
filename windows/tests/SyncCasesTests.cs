using System.Runtime.CompilerServices;
using System.Text.Json.Nodes;
using Xunit;

namespace Lun.Tests;

/// The cases in Tests/sync-cases, which the Mac's tests run too
/// (SyncCasesTests.swift): two devices' lists, and what they come to.
public class SyncCasesTests
{
    private sealed record Case(string Name, string? Base, string Ours, string Theirs, bool TheirsNewer, string Merged, HashSet<Guid> Pins);

    private static string Root([CallerFilePath] string here = "") => Path.Combine(Path.GetDirectoryName(here)!, "..", "..", "Tests", "sync-cases");

    private static List<Case> Cases(string file) =>
    [
        .. JsonNode.Parse(File.ReadAllText(Path.Combine(Root(), file + ".json")))!.AsArray().Select(c => new Case(c!["name"]!.ToString(), c["base"]?.ToJsonString(), c["ours"]!.ToJsonString(),
            c["theirs"]!.ToJsonString(), c["theirsNewer"]!.GetValue<bool>(), c["merged"]!.ToJsonString(), [.. (c["pins"]?.AsArray() ?? []).Select(p => Guid.Parse(p!.ToString()))])),
    ];

    private static void Run<T>(string file, Func<Case, List<T>, List<T>, List<T>?, List<T>> merge, Func<List<T>, List<T>, List<T>> join, Func<Case, List<T>, string> up)
    {
        List<string> wrong = [];
        var cases = Cases(file);
        Assert.NotEmpty(cases);
        foreach (var one in cases)
        {
            var (theirs, ours) = (Merge.List<T>(one.Theirs)!, Merge.List<T>(one.Ours)!);
            var was = one.Base is null ? null : Merge.List<T>(one.Base)!;
            void Is(string got, string how) { if (got != Merge.Canonical(one.Merged)) wrong.Add($"{how}{one.Name}\n  got  {got}\n  want {Merge.Canonical(one.Merged)}"); }
            Is(up(one, merge(one, theirs, ours, was)), "");
            if (was is null) Is(up(one, join(theirs, ours)), "joining, ");
        }
        Assert.True(wrong.Count == 0, string.Join('\n', wrong));
    }

    [Fact]
    public void Pins() => Run<PinDef>("pins",
        (c, theirs, ours, was) => Merge.Pins(Merge.CarryRows(theirs, c.Theirs, ours), ours, was, c.TheirsNewer), Merge.Joined,
        (c, met) => { var over = Merge.Together(c.Ours, c.Theirs); return Merge.Outgoing(Merge.PinsUp(met, over), over, Merge.Shape.Pins); });

    [Fact]
    public void PinFolders() => Run<PinFolder>("pinfolders",
        (c, theirs, ours, was) => Merge.PinFolders(theirs, ours, was, c.TheirsNewer, c.Pins), (theirs, ours) => Merge.Adopted(theirs, ours, joining: true),
        (c, met) => { var over = Merge.Together(c.Ours, c.Theirs); return Merge.Outgoing(Merge.FoldersUp(met, over, c.Pins), over, Merge.Shape.Folders); });

    [Fact]
    public void Spaces() => Run<Space>("spaces",
        (c, theirs, ours, was) => Merge.Spaces(theirs, ours, was, c.TheirsNewer), Merge.Joined,
        (c, met) => Merge.Outgoing(met.Select(Merge.Up).ToList(), c.Theirs, Merge.Shape.Spaces));
}
