namespace Lun;

public enum PlaceKind { Visited, Known, Searched, Search, Tab, Command }

/// A row under the address field.
public sealed record Suggestion(string Key, string Title, string Url, PlaceKind Kind);

public sealed record Visit
{
    public string Url { get; init; } = "";
    public string Key { get; init; } = "";
    public string Title { get; init; } = "";
    public int Count { get; init; }
    public DateTimeOffset Last { get; init; }
}

/// Where you have been, and what the address field proposes from it. Ranking
/// and completion are the Mac's (Sources/Search/History.swift).
public sealed class History
{
    public const int Most = 2000;

    private readonly Dictionary<string, Visit> visits = [];

    public History(IEnumerable<Visit>? visits = null) { foreach (var v in visits ?? []) this.visits[v.Key] = v; }

    public IReadOnlyCollection<Visit> All => visits.Values;
    public event Action? Changed;

    public void Record(string url, string title, DateTimeOffset now)
    {
        if (!Address.IsWeb(url) || !Uri.TryCreate(url, UriKind.Absolute, out var uri)) return;
        if (uri.UserInfo.Length > 0) url = url.Replace(uri.UserInfo + "@", "");
        Add(url, title);
        // A page deep in a site counts for its front door too, which is what
        // its name should find. Without a title it stays out of the lists.
        if (uri.AbsolutePath != "/" || uri.Query.Length > 0) Add($"{uri.Scheme}://{uri.Authority}/", "");
        if (visits.Count > Most + 250) Prune(now);
        Changed?.Invoke();

        void Add(string place, string name)
        {
            var key = Address.Identity(place);
            var old = visits.GetValueOrDefault(key);
            visits[key] = new() { Url = place, Key = key, Title = name.Length > 0 ? name : old?.Title ?? "", Count = (old?.Count ?? 0) + 1, Last = now };
        }
    }

    public void Retitle(string url, string title)
    {
        if (title.Length == 0 || visits.GetValueOrDefault(Address.Identity(url)) is not { } old || old.Title == title) return;
        visits[old.Key] = old with { Title = title };
        Changed?.Invoke();
    }

    private static double Worth(Visit v, DateTimeOffset now) => v.Count * Math.Exp(-Math.Max(0, (now - v.Last).TotalDays) / 30);

    private void Prune(DateTimeOffset now)
    {
        var newest = visits.Values.OrderByDescending(v => v.Last).Take(250).Select(v => v.Key).ToHashSet();
        var keep = visits.Values.Where(v => !newest.Contains(v.Key)).OrderByDescending(v => Worth(v, now)).Take(Most - 250).Select(v => v.Key).Concat(newest).ToHashSet();
        foreach (var key in visits.Keys.Where(k => !keep.Contains(k)).ToList()) visits.Remove(key);
    }

    /// The last few places, before anything is typed.
    public List<Suggestion> Recent(int limit, IReadOnlySet<string> open) =>
        [.. visits.Values.Where(v => v.Title.Length > 0).OrderByDescending(v => v.Last).Take(8).Where(v => !open.Contains(v.Key)).Take(limit).Select(v => Shown(v))];

    private static Suggestion Shown(Visit v) => Engine.Words(v.Url) is { } words
        ? new(words, words, v.Url, PlaceKind.Searched) : new(Address.Key(v.Url), v.Title, v.Url, PlaceKind.Visited);

    private static string Stripped(string text)
    {
        text = text.Trim().ToLowerInvariant();
        foreach (var start in new[] { "https://", "http://", "www." }) if (text.StartsWith(start)) text = text[start.Length..];
        return text;
    }

    public List<Suggestion> Suggestions(string typed, int limit, DateTimeOffset now, string region = "")
    {
        var needle = Stripped(typed);
        if (needle.Length == 0) return [];
        var words = needle.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries);
        var texts = visits.Values.Select(v => (Visit: v, Address: Stripped(Address.Key(v.Url)))).ToList();
        // A page is as popular as it and everything below it.
        var trails = new Dictionary<string, double>();
        foreach (var (visit, address) in texts)
        {
            var worth = Worth(visit, now);
            var path = address.Split('?')[0];
            for (var end = path.Length; end > 0; end = path.LastIndexOf('/', end - 1)) trails[path[..end]] = trails.GetValueOrDefault(path[..end]) + worth;
            if (path.Length != address.Length) trails[address] = trails.GetValueOrDefault(address) + worth;
        }
        var been = texts.Select(t => t.Address.Split('/', '?')[0].Split(':')[0]).ToHashSet();
        var known = KnownSites.In(region).Where(s => !been.Contains(s.Host)).ToList();

        var found = new List<(Suggestion Row, double Score, string Address)>();
        void Look(Func<string, string, double?> fit)
        {
            foreach (var (visit, address) in texts)
                if (fit(address, address + " " + visit.Title.ToLowerInvariant()) is { } f)
                    found.Add((Shown(visit), f * Math.Log(2 + trails.GetValueOrDefault(address)), address));
            foreach (var site in known)
                if (fit(site.Host, site.Host + " " + site.Title.ToLowerInvariant()) is { } f)
                    found.Add((new(site.Host, site.Title, "https://" + site.Host, PlaceKind.Known), f * Math.Log(1.5), site.Host));
        }
        Look((address, all) => words.All(all.Contains) ? Fit(needle, words, address, all) : null);
        var typos = words.Select(w => (Word: w, Typos: w.Length < 4 ? 0 : w.Length < 10 ? 1 : 2)).ToList();
        if (found.Count < limit && typos.Any(w => w.Typos > 0))
            Look((_, all) => !words.All(all.Contains) && typos.All(w => all.Contains(w.Word) || Nearly(w.Word, w.Typos, all)) ? 1 : null);
        return [.. found.OrderByDescending(f => f.Score).ThenBy(f => f.Address.Length).Select(f => f.Row).DistinctBy(r => r.Key).Take(limit)];
    }

    private static double? Fit(string needle, string[] words, string address, string all)
    {
        if (address.StartsWith(needle, StringComparison.Ordinal)) return 4;
        if (StartsWord(needle, address.Split('/', '?', '#')[0])) return 3;
        if (needle.Length < 3) return null;
        return words.All(w => StartsWord(w, all)) ? 2 : 1;
    }

    private static bool StartsWord(string word, string text)
    {
        for (var at = text.IndexOf(word, StringComparison.Ordinal); at >= 0; at = text.IndexOf(word, at + 1, StringComparison.Ordinal))
            if (at == 0 || !char.IsLetterOrDigit(text[at - 1]) || !char.IsLetterOrDigit(word[0])) return true;
        return false;
    }

    /// Whether a word starts with what was typed, give or take its typos. Two
    /// letters that changed places count as one.
    private static bool Nearly(string typed, int typos, string text)
    {
        if (typos == 0) return false;
        foreach (var word in text.Split([.. " /.-_?=&#:|,()·–—"], StringSplitOptions.RemoveEmptyEntries))
        {
            if (word.Length < typed.Length - typos) continue;
            if (word[0] != typed[0] && !(word.Length > 1 && word[1] == typed[0] && word[0] == typed[1])) continue;
            int n = typed.Length, m = Math.Min(word.Length, typed.Length + typos);
            var d = new int[n + 1, m + 1];
            for (var i = 0; i <= n; i++) d[i, 0] = i;
            for (var j = 0; j <= m; j++) d[0, j] = j;
            for (var i = 1; i <= n; i++)
                for (var j = 1; j <= m; j++)
                {
                    d[i, j] = Math.Min(Math.Min(d[i - 1, j], d[i, j - 1]) + 1, d[i - 1, j - 1] + (typed[i - 1] == word[j - 1] ? 0 : 1));
                    if (i > 1 && j > 1 && typed[i - 1] == word[j - 2] && typed[i - 2] == word[j - 1]) d[i, j] = Math.Min(d[i, j], d[i - 2, j - 2] + 1);
                }
            for (var j = 0; j <= m; j++) if (d[n, j] <= typos) return true;
        }
        return false;
    }

    /// The rest of the best match, shown selected after the caret, and where
    /// Return then goes.
    public static (string Ending, string Url)? Completion(string typed, IReadOnlyList<Suggestion> rows)
    {
        if (typed.Length == 0) return null;
        var single = typed.Length == 1;
        if (single && rows.FirstOrDefault()?.Kind is not PlaceKind.Visited) return null;
        foreach (var row in single ? rows.Take(1) : rows)
        {
            if (row.Kind is not (PlaceKind.Visited or PlaceKind.Known)) continue;
            foreach (var key in row.Key.StartsWith("www.") ? new[] { row.Key, row.Key[4..] } : [row.Key])
            {
                if (key.Length < typed.Length || !key.StartsWith(typed, StringComparison.OrdinalIgnoreCase)) continue;
                if (single && key.IndexOfAny(['/', '?', '#']) >= 0) continue;
                var rest = key[typed.Length..];
                if (Address.Url(typed + rest) is not { } made || Address.Key(made) is var back && back != key && "www." + back != row.Key) continue;
                // The scheme has to come out the same too.
                if (made.StartsWith("https://") != row.Url.StartsWith("https://")) continue;
                return rest.Length == 0 ? null : (rest, row.Url);
            }
        }
        return null;
    }
}

/// Somewhere to begin before there is any history
/// (Sources/Search/KnownSites.swift).
public static class KnownSites
{
    public static IEnumerable<(string Host, string Title)> In(string region) => Everywhere.Concat(Regional.GetValueOrDefault(region) ?? []);

    private static readonly (string, string)[] Everywhere =
    [
        ("google.com", "Google"), ("mail.google.com", "Gmail"), ("drive.google.com", "Google Drive"), ("calendar.google.com", "Google Calendar"),
        ("maps.google.com", "Google Maps"), ("youtube.com", "YouTube"), ("github.com", "GitHub"), ("figma.com", "Figma"),
        ("vercel.com", "Vercel"), ("notion.so", "Notion"), ("linear.app", "Linear"), ("slack.com", "Slack"),
        ("discord.com", "Discord"), ("x.com", "X"), ("linkedin.com", "LinkedIn"), ("instagram.com", "Instagram"),
        ("reddit.com", "Reddit"), ("news.ycombinator.com", "Hacker News"), ("stackoverflow.com", "Stack Overflow"), ("claude.ai", "Claude"),
        ("chatgpt.com", "ChatGPT"), ("dribbble.com", "Dribbble"), ("behance.net", "Behance"), ("awwwards.com", "Awwwards"),
        ("mobbin.com", "Mobbin"), ("siteinspire.com", "SiteInspire"), ("are.na", "Are.na"), ("pinterest.com", "Pinterest"),
        ("framer.com", "Framer"), ("webflow.com", "Webflow"), ("developer.apple.com", "Apple Developer"), ("swift.org", "Swift"),
        ("npmjs.com", "npm"), ("supabase.com", "Supabase"), ("stripe.com", "Stripe"), ("shopify.com", "Shopify"),
        ("cloudflare.com", "Cloudflare"), ("netlify.com", "Netlify"), ("apple.com", "Apple"), ("spotify.com", "Spotify"),
        ("netflix.com", "Netflix"), ("wikipedia.org", "Wikipedia"), ("deepl.com", "DeepL"), ("loom.com", "Loom"),
    ];

    private static readonly Dictionary<string, (string, string)[]> Regional = new()
    {
        ["NO"] = [("vg.no", "VG"), ("nrk.no", "NRK"), ("finn.no", "FINN.no"), ("yr.no", "Yr")],
        ["SE"] = [("svt.se", "SVT"), ("aftonbladet.se", "Aftonbladet"), ("blocket.se", "Blocket"), ("smhi.se", "SMHI")],
        ["DK"] = [("dr.dk", "DR"), ("tv2.dk", "TV 2"), ("dba.dk", "DBA"), ("dmi.dk", "DMI")],
        ["FI"] = [("yle.fi", "Yle"), ("hs.fi", "Helsingin Sanomat"), ("tori.fi", "Tori")],
        ["DE"] = [("tagesschau.de", "tagesschau"), ("kleinanzeigen.de", "Kleinanzeigen"), ("bahn.de", "Deutsche Bahn"), ("amazon.de", "Amazon")],
        ["NL"] = [("nos.nl", "NOS"), ("nu.nl", "NU.nl"), ("marktplaats.nl", "Marktplaats"), ("bol.com", "bol")],
        ["FR"] = [("lemonde.fr", "Le Monde"), ("leboncoin.fr", "leboncoin"), ("amazon.fr", "Amazon")],
        ["GB"] = [("bbc.co.uk", "BBC"), ("gov.uk", "GOV.UK"), ("nhs.uk", "NHS"), ("amazon.co.uk", "Amazon")],
        ["US"] = [("amazon.com", "Amazon"), ("ebay.com", "eBay"), ("espn.com", "ESPN")],
    };
}
