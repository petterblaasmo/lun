namespace Lun;

/// Where words go (Sources/Search/Engine.swift).
public static class Engine
{
    public static readonly (string Id, string Name, string Search)[] All =
    [
        ("google", "Google", "https://www.google.com/search?q=%s"),
        ("duckduckgo", "DuckDuckGo", "https://duckduckgo.com/?q=%s"),
        ("bing", "Bing", "https://www.bing.com/search?q=%s"),
        ("ecosia", "Ecosia", "https://www.ecosia.org/search?q=%s"),
        ("startpage", "Startpage", "https://www.startpage.com/sp/search?query=%s"),
        ("kagi", "Kagi", "https://kagi.com/search?q=%s"),
        ("brave", "Brave Search", "https://search.brave.com/search?q=%s"),
        ("qwant", "Qwant", "https://www.qwant.com/?q=%s"),
    ];

    public static (string Id, string Name, string Search) Named(string id) => All.FirstOrDefault(e => e.Id == id) is { Id: not null } found ? found : All[0];

    public static string Url(string id, string words) => Named(id).Search.Replace("%s", Uri.EscapeDataString(words));

    /// The words a results page was asked for, or null if it isn't one.
    public static string? Words(string url)
    {
        if (!Uri.TryCreate(url, UriKind.Absolute, out var uri)) return null;
        foreach (var (_, _, search) in All)
        {
            var engine = new Uri(search.Replace("%s", "x"));
            if (!uri.Host.Equals(engine.Host, StringComparison.OrdinalIgnoreCase) || uri.AbsolutePath != engine.AbsolutePath) continue;
            var name = engine.Query.TrimStart('?').Split('=')[0];
            foreach (var pair in uri.Query.TrimStart('?').Split('&'))
                if (pair.StartsWith(name + "=")) return Uri.UnescapeDataString(pair[(name.Length + 1)..].Replace('+', ' ')) is { Length: > 0 } words ? words : null;
        }
        return null;
    }
}
