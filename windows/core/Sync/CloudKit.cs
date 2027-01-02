using System.Net;
using System.Net.Http.Headers;
using System.Text;
using System.Text.Json.Nodes;

namespace Lun;

/// Lun's zone in the person's own iCloud, asked over Apple's CloudKit Web
/// Services: the same records the Mac's CKSyncEngine has (SYNC.md).
///
/// Two keys go with each call. The API token says which app asks, and is made
/// once in Apple's console. The web token says who, comes from signing in on
/// Apple's page, and is another after every answer: the newest is kept.
public sealed class CloudKit(HttpClient http, string apiToken, Func<string?> kept, Action<string?> keep) : ICloud
{
    public const string Container = "iCloud.com.lunbrowser.lun";
    /// Where Apple's page goes when somebody has signed in. Nothing listens
    /// there: Lun takes the address before it is loaded.
    public const string Back = "http://localhost/lun-icloud";
    private const string Base = $"https://api.apple-cloudkit.com/database/1/{Container}/production/", Zone = "Search", Type = "Item";
    private const int Most = 200; // records in one call, by Apple's limit

    /// Apple's page to sign in on, as the last refusal gave it.
    public string? SignInPage { get; private set; }

    private static JsonObject ZoneId => new() { ["zoneName"] = Zone };

    /// The web token in the address Apple's page went back to.
    public static string? TokenIn(string url) =>
        url.StartsWith(Back, StringComparison.OrdinalIgnoreCase) && Uri.TryCreate(url, UriKind.Absolute, out var uri)
            ? uri.Query.TrimStart('?').Split('&').Select(p => p.Split('=', 2)).Where(p => p is ["ckWebAuthToken" or "ckSession", _]).Select(p => Uri.UnescapeDataString(p[1])).FirstOrDefault() : null;

    // MARK: asking

    private async Task<JsonObject> Ask(string path, JsonObject? body)
    {
        var who = kept();
        var url = $"{Base}{path}?ckAPIToken={Uri.EscapeDataString(apiToken)}" + (who is null ? "" : $"&ckWebAuthToken={Uri.EscapeDataString(who)}");
        using var request = new HttpRequestMessage(body is null ? HttpMethod.Get : HttpMethod.Post, url);
        if (body is not null) request.Content = new StringContent(body.ToJsonString(), Encoding.UTF8, new MediaTypeHeaderValue("application/json"));
        HttpResponseMessage response;
        string text;
        // The address holds both keys, so no error is passed on as it is.
        try { response = await http.SendAsync(request); text = await response.Content.ReadAsStringAsync(); }
        catch (Exception e) when (e is HttpRequestException or TaskCanceledException or IOException) { throw new CloudException("iCloud wasn't reached"); }
        using (response)
        {
            JsonObject? answer = null;
            try { answer = JsonNode.Parse(text) as JsonObject; } catch (System.Text.Json.JsonException) { }
            if ((response.Headers.TryGetValues("X-Apple-CloudKit-Web-Auth-Token", out var next) ? next.FirstOrDefault() : Word(answer, "webAuthToken") ?? Word(answer, "ckWebAuthToken")) is { Length: > 0 } token) keep(token);
            if (response.IsSuccessStatusCode && answer is not null) return answer;
            var (code, why) = (Word(answer, "serverErrorCode"), Word(answer, "reason"));
            if (Word(answer, "redirectURL") is { } page) SignInPage = page;
            if (code == "AUTHENTICATION_REQUIRED" || response.StatusCode == HttpStatusCode.MisdirectedRequest) { keep(null); throw new CloudException("Sign in to iCloud to sync", signedOut: true); }
            if (response.StatusCode is HttpStatusCode.TooManyRequests or HttpStatusCode.ServiceUnavailable) throw new CloudException("iCloud is busy");
            throw new CloudException($"iCloud said no: {why ?? code ?? $"{(int)response.StatusCode}"}");
        }
    }

    private static string? Word(JsonNode? node, string key) => (node as JsonObject)?[key] is JsonValue value && value.TryGetValue(out string? word) ? word : null;
    private static JsonArray Many(JsonObject answer, string key) => answer[key] as JsonArray ?? [];

    /// Whose iCloud this is: an id of Apple's for this app, no name.
    public async Task<string> Who() => Word(await Ask("public/users/caller", null), "userRecordName") ?? throw new CloudException("iCloud didn't say who is signed in");

    /// Apple's page to sign in on, asked for when none is known.
    public async Task<string> SignIn()
    {
        if (SignInPage is null) try { await Who(); } catch (CloudException e) when (e.SignedOut) { }
        return SignInPage ?? throw new CloudException("iCloud gave no page to sign in on");
    }

    // MARK: records

    private static DateTimeOffset Time(JsonNode? stamp) => DateTimeOffset.FromUnixTimeMilliseconds(stamp?["timestamp"] is JsonValue v && v.TryGetValue(out long ms) ? ms : 0);

    private static CloudRecord Record(JsonObject record)
    {
        string? data = null;
        if (Word(record["fields"]?["data"], "value") is { } bytes) try { data = Encoding.UTF8.GetString(Convert.FromBase64String(bytes)); } catch (FormatException) { }
        var modified = Time(record["modified"]);
        var at = record["fields"]?["at"]?["value"] is JsonValue v && v.TryGetValue(out double ms) ? DateTimeOffset.UnixEpoch.AddMilliseconds(ms) : modified;
        return new(Word(record, "recordName")!, data, at, new(Word(record, "recordChangeTag") ?? "", modified, Time(record["created"])));
    }

    public async Task<CloudChanges> Fetch(string? since)
    {
        Dictionary<string, CloudRecord> records = [];
        HashSet<string> gone = [];
        for (var (place, more) = (since, true); ;)
        {
            var ask = new JsonObject { ["zoneID"] = ZoneId, ["resultsLimit"] = Most };
            if (place is not null) ask["syncToken"] = place;
            var answer = await Ask("private/changes/zone", new() { ["zones"] = new JsonArray(ask) });
            if (Many(answer, "zones").FirstOrDefault() is not JsonObject zone) throw new CloudException("iCloud's answer wasn't understood");
            if (Word(zone, "serverErrorCode") is { } code)
            {
                if (code is "ZONE_NOT_FOUND" or "NOT_FOUND") return new([], [], null, Zone: false);
                if (Waits(code)) throw new CloudException("iCloud is busy");
                // A place iCloud no longer knows: everything is read again.
                if (since is not null) return await Fetch(null);
                throw new CloudException($"iCloud said no: {Word(zone, "reason") ?? code}");
            }
            foreach (var record in Many(zone, "records").OfType<JsonObject>())
            {
                if (Word(record, "recordName") is not { } key) continue;
                if (record["deleted"]?.GetValue<bool>() == true) { records.Remove(key); gone.Add(key); }
                else if (Word(record, "recordType") == Type) { records[key] = Record(record); gone.Remove(key); }
            }
            place = Word(zone, "syncToken") ?? place;
            more = zone["moreComing"]?.GetValue<bool>() == true;
            if (!more) return new([.. records.Values], [.. gone], place);
        }
    }

    private static bool Waits(string code) => code is "THROTTLED" or "TRY_AGAIN_LATER" or "INTERNAL_ERROR" or "ZONE_BUSY";

    public async Task<IReadOnlyList<CloudReply>> Save(IReadOnlyList<CloudSave> records)
    {
        List<CloudReply> replies = [];
        foreach (var some in records.Chunk(Most))
        {
            var operations = new JsonArray([.. some.Select(r =>
            {
                var record = new JsonObject
                {
                    ["recordName"] = r.Key, ["recordType"] = Type,
                    ["fields"] = new JsonObject
                    {
                        // Encrypted, as the Mac's `encryptedValues`: iCloud wants it said.
                        ["data"] = new JsonObject { ["value"] = Convert.ToBase64String(Encoding.UTF8.GetBytes(r.Data)), ["type"] = "BYTES", ["isEncrypted"] = true },
                        ["at"] = new JsonObject { ["value"] = r.At.ToUnixTimeMilliseconds(), ["type"] = "TIMESTAMP" },
                    },
                };
                if (r.Over is not null) record["recordChangeTag"] = r.Over.Tag;
                return (JsonNode)new JsonObject { ["operationType"] = r.Over is null ? "create" : "update", ["record"] = record };
            })]);
            var answer = await Ask("private/records/modify", new() { ["zoneID"] = ZoneId, ["atomic"] = false, ["operations"] = operations });
            var said = Many(answer, "records").OfType<JsonObject>().Where(r => Word(r, "recordName") is not null).ToDictionary(r => Word(r, "recordName")!);
            var met = said.Where(s => Word(s.Value, "serverErrorCode") is "CONFLICT" or "EXISTS").Select(s => s.Key).ToList();
            var there = met.Count > 0 ? await Look(met) : [];
            foreach (var record in some)
            {
                if (!said.TryGetValue(record.Key, out var reply)) { replies.Add(new(record.Key, CloudAnswer.Waits)); continue; }
                replies.Add(Word(reply, "serverErrorCode") switch
                {
                    null => new(record.Key, CloudAnswer.Taken, Record(reply)),
                    // Not there to read after all: it was deleted meanwhile.
                    "CONFLICT" or "EXISTS" => there.GetValueOrDefault(record.Key) is { } theirs ? new(record.Key, CloudAnswer.Conflict, theirs) : new(record.Key, CloudAnswer.Unknown),
                    "ZONE_NOT_FOUND" => new(record.Key, CloudAnswer.ZoneGone),
                    "NOT_FOUND" => new(record.Key, CloudAnswer.Unknown),
                    "QUOTA_EXCEEDED" => new(record.Key, CloudAnswer.Refused, Why: "Your iCloud storage is full"),
                    var code when Waits(code) => new(record.Key, CloudAnswer.Waits),
                    var code => new(record.Key, CloudAnswer.Refused, Why: $"iCloud said no: {Word(reply, "reason") ?? code}"),
                });
            }
        }
        return replies;
    }

    private async Task<Dictionary<string, CloudRecord>> Look(List<string> keys)
    {
        var answer = await Ask("private/records/lookup", new() { ["zoneID"] = ZoneId, ["records"] = new JsonArray([.. keys.Select(k => (JsonNode)new JsonObject { ["recordName"] = k })]) });
        return Many(answer, "records").OfType<JsonObject>().Where(r => Word(r, "serverErrorCode") is null && Word(r, "recordName") is not null).Select(Record).ToDictionary(r => r.Key);
    }

    public async Task Delete(IReadOnlyList<string> keys) => await Ask("private/records/modify", new()
    {
        ["zoneID"] = ZoneId, ["atomic"] = false,
        ["operations"] = new JsonArray([.. keys.Select(k => (JsonNode)new JsonObject { ["operationType"] = "forceDelete", ["record"] = new JsonObject { ["recordName"] = k } })]),
    });

    public Task MakeZone() => Zones("create");
    public Task EraseZone() => Zones("delete");

    private async Task Zones(string what)
    {
        var answer = await Ask("private/zones/modify", new() { ["operations"] = new JsonArray(new JsonObject { ["operationType"] = what, ["zone"] = new JsonObject { ["zoneID"] = ZoneId } }) });
        if (Many(answer, "zones").Select(z => (Code: Word(z, "serverErrorCode"), Why: Word(z, "reason"))).FirstOrDefault(z => z.Code is not null) is { Code: { } code } no
            && !(what == "delete" && code is "ZONE_NOT_FOUND" or "NOT_FOUND")) throw new CloudException(Waits(code) ? "iCloud is busy" : $"iCloud said no: {no.Why ?? code}");
    }
}
