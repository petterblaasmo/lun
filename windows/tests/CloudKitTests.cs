using System.Net;
using System.Text;
using System.Text.Json.Nodes;
using Xunit;

namespace Lun.Tests;

/// Apple's web service over the stand-in for iCloud, as its documentation
/// says it answers: two records at a time, and a web token good for one call.
internal sealed class FakeApple(FakeCloud cloud) : HttpMessageHandler
{
    public string Good { get; set; } = "web+0/=";
    public List<string> Asked { get; } = [];
    public HttpStatusCode? Fails { get; set; }
    private int calls;

    protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken stop)
    {
        var path = request.RequestUri!.AbsolutePath.Split("/production/")[1];
        var query = request.RequestUri.Query.TrimStart('?').Split('&').Select(p => p.Split('=', 2)).ToDictionary(p => p[0], p => Uri.UnescapeDataString(p[1]));
        Asked.Add(path);
        Assert.Equal("api", query["ckAPIToken"]);
        if (Fails is { } code) return Say(new() { ["serverErrorCode"] = "THROTTLED" }, code);
        if (query.GetValueOrDefault("ckWebAuthToken") != Good) return Say(new() { ["serverErrorCode"] = "AUTHENTICATION_REQUIRED", ["redirectURL"] = "https://idmsa.example/sign-in" }, HttpStatusCode.MisdirectedRequest);
        var body = request.Content is null ? [] : (JsonObject)JsonNode.Parse(await request.Content.ReadAsStringAsync(stop))!;
        Good = $"web+{++calls}/=";
        var answer = Answer(path, body);
        answer["webAuthToken"] = Good;
        return Say(answer);
    }

    private static HttpResponseMessage Say(JsonObject answer, HttpStatusCode code = HttpStatusCode.OK) => new(code) { Content = new StringContent(answer.ToJsonString(), Encoding.UTF8, "application/json") };

    private static JsonObject Of(CloudRecord r) => new()
    {
        ["recordName"] = r.Key, ["recordType"] = "Item", ["recordChangeTag"] = r.Version.Tag,
        ["created"] = new JsonObject { ["timestamp"] = r.Version.Created.ToUnixTimeMilliseconds() }, ["modified"] = new JsonObject { ["timestamp"] = r.Version.Modified.ToUnixTimeMilliseconds() },
        ["fields"] = new JsonObject
        {
            ["data"] = new JsonObject { ["value"] = Convert.ToBase64String(Encoding.UTF8.GetBytes(r.Data!)), ["type"] = "BYTES", ["isEncrypted"] = true },
            ["at"] = new JsonObject { ["value"] = r.At.ToUnixTimeMilliseconds(), ["type"] = "TIMESTAMP" },
        },
    };

    private static JsonObject No(string key, string code) => new() { ["recordName"] = key, ["serverErrorCode"] = code, ["reason"] = code.ToLowerInvariant() };

    private JsonObject Answer(string path, JsonObject body)
    {
        switch (path)
        {
            case "public/users/caller": return new() { ["userRecordName"] = "_me" };
            case "private/zones/modify":
                if ((string)body["operations"]![0]!["operationType"]! == "create") cloud.Make(); else cloud.Erase();
                return new() { ["zones"] = new JsonArray(new JsonObject()) };
            case "private/changes/zone":
                var ask = body["zones"]![0]!;
                Assert.Equal("Search", (string?)ask["zoneID"]!["zoneName"]);
                // "place:skipped" while there is more of one answer to come.
                var place = ((string?)ask["syncToken"])?.Split(':') ?? [];
                var came = cloud.Since(place.Length > 0 && place[0] != "" ? place[0] : null);
                if (!came.Zone) return new() { ["zones"] = new JsonArray(new JsonObject { ["serverErrorCode"] = "ZONE_NOT_FOUND" }) };
                List<JsonObject> all = [.. came.Records.Select(Of), .. came.Gone.Select(k => new JsonObject { ["recordName"] = k, ["deleted"] = true })];
                var skip = place.Length > 1 ? int.Parse(place[1]) : 0;
                var more = all.Count > skip + 2;
                return new() { ["zones"] = new JsonArray(new JsonObject
                {
                    ["records"] = new JsonArray([.. all.Skip(skip).Take(2)]), ["moreComing"] = more,
                    ["syncToken"] = more ? $"{(place.Length > 0 ? place[0] : "")}:{skip + 2}" : came.Place,
                }) };
            case "private/records/lookup": return new() { ["records"] = new JsonArray([.. body["records"]!.AsArray().Select(r => (string)r!["recordName"]!).Select(k => cloud.Items.TryGetValue(k, out var r) ? Of(r) : No(k, "NOT_FOUND"))]) };
            case "private/records/modify": return new() { ["records"] = new JsonArray([.. body["operations"]!.AsArray().Select(o => One(o!))]) };
            default: throw new ArgumentException(path);
        }
    }

    private JsonObject One(JsonNode operation)
    {
        var record = operation["record"]!;
        var key = (string)record["recordName"]!;
        if ((string)operation["operationType"]! == "forceDelete") { cloud.Drop(key); return new() { ["recordName"] = key, ["deleted"] = true }; }
        if (!cloud.HasZone) return No(key, "ZONE_NOT_FOUND");
        var data = record["fields"]!["data"]!;
        Assert.True((bool)data["isEncrypted"]!);
        var there = cloud.Items.GetValueOrDefault(key);
        var over = (string?)record["recordChangeTag"];
        if (there is null ? over is not null : there.Version.Tag != over) return No(key, there is null ? "NOT_FOUND" : "CONFLICT");
        if (cloud.Full.Contains(key)) return No(key, "QUOTA_EXCEEDED");
        cloud.Written.Add(key);
        return Of(cloud.Put(key, Encoding.UTF8.GetString(Convert.FromBase64String((string)data["value"]!)), DateTimeOffset.FromUnixTimeMilliseconds((long)record["fields"]!["at"]!["value"]!)));
    }
}

public class CloudKitTests : IDisposable
{
    private readonly FakeCloud cloud = new();
    private readonly List<Pc> all = [];
    private static readonly string PinsKey = "pins." + Merge.Name(Space.First);
    public void Dispose() { foreach (var pc in all) pc.Dispose(); }

    private (Pc, FakeApple, CloudKit, Func<string?>) New(string? token = "web+0/=")
    {
        var apple = new FakeApple(cloud);
        var kit = new CloudKit(new HttpClient(apple), "api", () => token, t => token = t);
        var pc = new Pc(cloud, over: kit);
        all.Add(pc);
        return (pc, apple, kit, () => token);
    }

    [Fact]
    public async Task TwoPcsSyncOverApplesService()
    {
        var ((a, _, _, _), (b, _, _, _)) = (New(), New());
        foreach (var letter in new[] { "a", "æøå", "c", "d" }) a.Pin(letter);
        a.World.AddSpace("Work", "star", 2, false); a.World.Prefs.Look = "dark";
        await a.On(); await b.On(); await a.Round();
        Assert.Equal(("a æøå c d", "Personal Work", "dark"), (b.Letters, b.SpaceNames, b.World.Prefs.Look));
        // Both change before either hears of the other: the second is refused
        // and meets the first.
        a.Unpin("c"); b.Pin("x");
        await b.Round(); await a.Round(); await b.Round();
        Assert.Equal(("a æøå d x", "a æøå d x"), (a.Letters, b.Letters));
        await b.Sync.TurnOff();
        await a.Round();
        Assert.Empty(a.Sync.Others);
        cloud.Written.Clear();
        await a.Round();
        Assert.Empty(cloud.Written);
    }

    [Fact]
    public async Task ASaveThatIsRefusedBringsTheirs()
    {
        var (_, apple, kit, _) = New();
        cloud.Put(PinsKey, "[]", DateTimeOffset.UnixEpoch);
        cloud.Full.Add("spaces");
        var replies = await kit.Save([new(PinsKey, "[1]", DateTimeOffset.UnixEpoch, null), new("spaces", "[]", DateTimeOffset.UnixEpoch, null), new("new", "{}", DateTimeOffset.UnixEpoch.AddSeconds(5), null)]);
        Assert.Equal([CloudAnswer.Conflict, CloudAnswer.Refused, CloudAnswer.Taken], replies.Select(r => r.Answer));
        Assert.Equal("[]", replies[0].Record!.Data);
        Assert.Equal(DateTimeOffset.UnixEpoch.AddSeconds(5), replies[2].Record!.At);
        apple.Fails = HttpStatusCode.ServiceUnavailable;
        Assert.False((await Assert.ThrowsAsync<CloudException>(() => kit.Fetch(null))).SignedOut);
    }

    [Fact]
    public async Task SignedOutSaysWhereToSignIn()
    {
        var (pc, apple, kit, token) = New("old");
        await pc.On();
        Assert.True(pc.Sync.State.SignedOut);
        Assert.Null(token());
        Assert.Equal("https://idmsa.example/sign-in", await kit.SignIn());
        apple.Good = CloudKit.TokenIn(CloudKit.Back + "?ckWebAuthToken=a%2Bb%2F%3D&x=1")!;
        Assert.Equal("a+b/=", apple.Good);
    }

    [Theory]
    [InlineData("https://evil.example/?ckWebAuthToken=x")]
    [InlineData("http://localhost/lun-icloud?other=x")]
    public void OnlyApplesWayBackIsTaken(string url) => Assert.Null(CloudKit.TokenIn(url));

    /// The address of a call holds both keys.
    [Fact]
    public async Task NoErrorTellsTheKeys()
    {
        var kit = new CloudKit(new HttpClient(new Broken()), "api-key", () => "web-key", _ => { });
        Assert.DoesNotContain("key", (await Assert.ThrowsAsync<CloudException>(() => kit.Fetch(null))).ToString());
    }

    private sealed class Broken : HttpMessageHandler
    {
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken stop) => throw new HttpRequestException($"no {request.RequestUri}");
    }
}
