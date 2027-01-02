using System.Text.Json;

namespace LunTest;

/// EasyList and EasyPrivacy as a browser extension of Lun's own, whose
/// request rules Chromium enforces itself (declarativeNetRequest). The same
/// idea as the Mac app's rule lists in WebKit: no script runs per request.
///
/// A test of the way, not the finished reading of the lists: rules with
/// regular expressions and the less used options are counted and left out.
internal static class Blocker
{
    private static readonly Dictionary<string, string> Kinds = new()
    {
        ["script"] = "script", ["image"] = "image", ["stylesheet"] = "stylesheet", ["object"] = "object",
        ["xmlhttprequest"] = "xmlhttprequest", ["subdocument"] = "sub_frame", ["ping"] = "ping",
        ["websocket"] = "websocket", ["media"] = "media", ["font"] = "font", ["other"] = "other",
    };

    public sealed record Report(int Read, int Rules, int Domains, int Hiding, int Skipped);

    public static (string Folder, Report Report) Build()
    {
        var folder = Paths.In("blocker");
        Directory.CreateDirectory(folder);
        var rules = new List<Dictionary<string, object>>();
        // "||host^" with nothing more to say: tens of thousands of them, which
        // fit in one rule each way.
        var hosts = new HashSet<string>();
        var hostsElsewhere = new HashSet<string>();
        var hiding = new List<string>();
        int read = 0, skipped = 0;

        foreach (var list in new[] { "easylist.txt", "easyprivacy.txt" })
        foreach (var raw in File.ReadLines(Path.Combine(AppContext.BaseDirectory, "FilterLists", list)))
        {
            var line = raw.Trim();
            if (line.Length == 0 || line[0] is '!' or '[') continue;
            read++;
            if (line.Contains("##") || line.Contains("#@#") || line.Contains("#?#") || line.Contains("#$#"))
            {
                // For every site only; a site's own are for the real thing.
                if (line.StartsWith("##") && !line.Contains(":-abp") && !line.Contains(":has-text")) hiding.Add(line[2..]);
                else skipped++;
                continue;
            }
            if (Rule(line, hosts, hostsElsewhere) is { } rule) { if (rule.Count > 0) rules.Add(rule); }
            else skipped++;
        }

        if (hosts.Count > 0) rules.Add(Hosts(hosts, elsewhere: false));
        if (hostsElsewhere.Count > 0) rules.Add(Hosts(hostsElsewhere, elsewhere: true));
        for (var i = 0; i < rules.Count; i++) rules[i]["id"] = i + 1;

        File.WriteAllText(Path.Combine(folder, "rules.json"), JsonSerializer.Serialize(rules));
        // One bad selector undoes the whole rule it is in, so each has its own.
        File.WriteAllLines(Path.Combine(folder, "hide.css"), hiding.Select(s => s + "{display:none!important}"));
        File.WriteAllText(Path.Combine(folder, "manifest.json"), """
            {
              "manifest_version": 3, "name": "Lun Blocker", "version": "1",
              "permissions": ["declarativeNetRequest"], "host_permissions": ["<all_urls>"],
              "declarative_net_request": { "rule_resources": [{ "id": "lists", "enabled": true, "path": "rules.json" }] },
              "content_scripts": [{ "matches": ["<all_urls>"], "css": ["hide.css"], "all_frames": true, "run_at": "document_start" }]
            }
            """);
        return (folder, new Report(read, rules.Count, hosts.Count + hostsElsewhere.Count, hiding.Count, skipped));
    }

    private static Dictionary<string, object> Hosts(HashSet<string> hosts, bool elsewhere)
    {
        var condition = new Dictionary<string, object> { ["requestDomains"] = hosts.Order().ToArray() };
        if (elsewhere) condition["domainType"] = "thirdParty";
        return new() { ["priority"] = 1, ["action"] = new { type = "block" }, ["condition"] = condition };
    }

    /// Null for a rule that isn't understood, empty for one that went in with
    /// the hosts.
    private static Dictionary<string, object>? Rule(string line, HashSet<string> hosts, HashSet<string> hostsElsewhere)
    {
        var allow = line.StartsWith("@@");
        if (allow) line = line[2..];
        var cut = line.LastIndexOf('$');
        var pattern = cut < 0 ? line : line[..cut];
        if (pattern.Length > 1 && pattern[0] == '/' && pattern[^1] == '/') return null; // a regular expression
        string[] options = cut < 0 ? [] : line[(cut + 1)..].Split(',');
        var condition = new Dictionary<string, object>();
        List<string> kinds = [], not = [], on = [], off = [];
        foreach (var option in options)
        {
            var negative = option.StartsWith('~');
            var name = option.TrimStart('~');
            if (name is "third-party") condition["domainType"] = negative ? "firstParty" : "thirdParty";
            else if (name is "match-case") condition["isUrlFilterCaseSensitive"] = true;
            else if (name is "document" && allow) kinds.Add("main_frame");
            else if (Kinds.TryGetValue(name, out var kind)) (negative ? not : kinds).Add(kind);
            else if (name.StartsWith("domain=")) foreach (var site in name[7..].Split('|')) (site[0] == '~' ? off : on).Add(site.TrimStart('~'));
            else return null; // popup, csp, redirect, rewrite, generichide…
        }
        if (on.Concat(off).Any(s => s.Any(c => c > 127 || c == '*'))) return null;
        if (kinds.Count > 0) condition["resourceTypes"] = kinds;
        else if (not.Count > 0) condition["excludedResourceTypes"] = not.Append("main_frame").ToArray();
        if (on.Count > 0) condition["initiatorDomains"] = on;
        if (off.Count > 0) condition["excludedInitiatorDomains"] = off;

        if (pattern.Any(c => c > 127) || pattern.StartsWith("||*")) return null;
        if (!allow && pattern.StartsWith("||") && pattern.EndsWith('^')
            && pattern[2..^1] is var host && host.All(c => char.IsAsciiLetterOrDigit(c) || c is '.' or '-')
            && condition.Keys.All(k => k == "domainType") && options.All(o => o == "third-party"))
        {
            (options.Length == 0 ? hosts : hostsElsewhere).Add(host.ToLowerInvariant());
            return [];
        }
        if (pattern.Length > 0 && pattern != "*") condition["urlFilter"] = pattern;
        else if (condition.Count == 0) return null;
        return new() { ["priority"] = allow ? 2 : 1, ["action"] = new { type = allow ? kinds.Contains("main_frame") ? "allowAllRequests" : "allow" : "block" }, ["condition"] = condition };
    }
}
