using System.Net;
using System.Text;

namespace Lun;

/// Whether what was typed is an address or words to search for. The rules and
/// their test cases are the Mac's (Sources/Search/Address.swift).
public static class Address
{
    private static readonly string[] Schemes = ["http", "https", "file", "about", "data", "chrome-extension"];

    public static string? Url(string typed)
    {
        var text = typed.Trim();
        if (text.Length == 0 || text.Contains(' ')) return null;
        if (text.IndexOf("://", StringComparison.Ordinal) is var cut and >= 0)
            return Schemes.Contains(text[..cut].ToLowerInvariant()) ? Link(text) : null;
        if (text.StartsWith("about:") || text.StartsWith("data:")) return text;

        var head = text.Split('/', '?', '#')[0];
        if (head.Contains('@')) return null;
        if (head.StartsWith("[::1]")) return Link("http://" + text);
        var host = head.Split(':')[0].ToLowerInvariant();
        if (!LooksLikeHost(host)) return null;
        return Link((IsLocal(host) ? "http://" : "https://") + text);
    }

    public static bool IsLocal(string host) => host is "localhost" or "127.0.0.1" or "0.0.0.0" || host.EndsWith(".localhost") || host.EndsWith(".local") || IsPrivate(host);

    private static bool LooksLikeHost(string host)
    {
        if (host == "localhost" || Octets(host) is not null) return true;
        var labels = host.Split('.');
        return labels.Length >= 2
            && labels.All(l => l.Length > 0 && l[0] != '-' && l[^1] != '-' && l.All(c => char.IsLetterOrDigit(c) || c == '-'))
            && labels[^1].Length >= 2 && labels[^1].All(char.IsLetter);
    }

    private static int[]? Octets(string host)
    {
        var parts = host.Split('.');
        if (parts.Length != 4) return null;
        var numbers = parts.Select(p => p.Length is > 0 and <= 3 && p.All(char.IsAsciiDigit) ? int.Parse(p) : 256).ToArray();
        return numbers.All(n => n <= 255) ? numbers : null;
    }

    private static bool IsPrivate(string host) => Octets(host) is [10, ..] or [192, 168, ..] or [172, >= 16 and <= 31, ..];

    /// Only what an address can't hold is escaped; what was escaped already
    /// stays as it is.
    private static string Link(string text)
    {
        var made = new StringBuilder();
        var hash = false;
        for (var i = 0; i < text.Length; i++)
        {
            var c = text[i];
            if (c == '%') made.Append(i + 2 < text.Length && char.IsAsciiHexDigit(text[i + 1]) && char.IsAsciiHexDigit(text[i + 2]) ? "%" : "%25");
            else if (c == '#') { made.Append(hash ? "%23" : "#"); hash = true; }
            else if (c is '|' or '"' or '<' or '>' or '\\' or '^' or '`' or '{' or '}') made.Append($"%{(int)c:X2}");
            else made.Append(c);
        }
        return made.ToString();
    }

    /// What makes two addresses the same page: no name or password, no
    /// fragment, no slash at the end.
    public static string Identity(string url)
    {
        if (!Uri.TryCreate(url, UriKind.Absolute, out var uri) || uri.Scheme is not ("http" or "https")) return url;
        return $"{uri.Scheme}://{uri.Authority.ToLowerInvariant()}{uri.AbsolutePath.TrimEnd('/')}{uri.Query}";
    }

    /// As it is listed: no scheme, no slash at the end.
    public static string Key(string url)
    {
        var identity = Identity(url);
        var at = identity.IndexOf("://", StringComparison.Ordinal);
        return at < 0 ? identity : WebUtility.UrlDecode(identity[(at + 3)..].Replace("+", "%2B"));
    }

    public static string Host(string url) => Uri.TryCreate(url, UriKind.Absolute, out var uri) ? uri.Host.ToLowerInvariant() : "";
    public static string Bare(string host) => host.StartsWith("www.") ? host[4..] : host;
    public static bool IsWeb(string url) => url.StartsWith("http://", StringComparison.OrdinalIgnoreCase) || url.StartsWith("https://", StringComparison.OrdinalIgnoreCase);
}

/// A page's address as the field says it at rest: what is before the domain,
/// the domain, and the page's title without the site's own name in it
/// (Sources/Search/AtRest.swift).
public sealed record AtRest(string Lead, string Name, string Path, bool Insecure)
{
    // Endings of two parts that are in common use. The whole list
    // (publicsuffix.org) comes with cookies and passwords, which need it.
    private static readonly HashSet<string> Two =
    [
        "co.uk", "org.uk", "ac.uk", "gov.uk", "me.uk", "com.au", "net.au", "org.au", "edu.au", "gov.au", "co.nz", "org.nz", "govt.nz", "co.jp", "ne.jp", "or.jp", "ac.jp",
        "com.br", "com.mx", "com.ar", "com.tr", "com.cn", "com.hk", "com.sg", "com.tw", "co.kr", "co.in", "co.za", "co.il", "com.ua", "com.pl", "github.io", "vercel.app", "netlify.app", "pages.dev", "web.app",
    ];

    public static AtRest? Of(string url)
    {
        if (!Uri.TryCreate(url, UriKind.Absolute, out var uri)) return null;
        if (uri.Scheme == "file") return new("", "File", "", false);
        if (uri.Scheme == "chrome-extension") return new("", "Extension page", "", false);
        if (uri.Scheme is not ("http" or "https")) return null;
        var host = uri.IdnHost == uri.Host ? uri.Host : uri.Host;
        var port = uri.IsDefaultPort ? "" : ":" + uri.Port;
        var path = WebUtility.UrlDecode((uri.AbsolutePath == "/" ? "" : uri.AbsolutePath).Replace("+", "%2B")) + uri.Query;
        var insecure = uri.Scheme == "http" && !Address.IsLocal(uri.Host) && !uri.IsLoopback;
        var labels = host.Split('.');
        if (uri.HostNameType is UriHostNameType.IPv4 or UriHostNameType.IPv6 || labels.Length <= 2) return new("", host + port, path, insecure);
        if (labels[0] == "www") labels = labels[1..];
        var keep = labels.Length > 2 && Two.Contains(string.Join('.', labels[^2..])) ? 3 : 2;
        if (labels.Length <= keep) return new("", string.Join('.', labels) + port, path, insecure);
        return new(string.Join('.', labels[..^keep]) + ".", string.Join('.', labels[^keep..]) + port, path, insecure);
    }

    private static readonly string[] Separators = [" | ", " - ", " – ", " — ", " · ", " • ", " :: ", " » ", " / "];

    /// The title without the site's name at either end; null when it says no
    /// more than the site does.
    public string? Beside(string title)
    {
        var words = string.Join(' ', new string([.. title.Where(c => c is not ((>= '\u202A' and <= '\u202E') or (>= '\u2066' and <= '\u2069') or '\u200E' or '\u200F' or '\u061C'))])
            .Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries));
        if (words.Length == 0) return null;
        var labels = (Lead + Name).Split(':')[0].Split('.').Select(Squeezed).Where(l => l.Length > 0).ToArray();
        var site = new HashSet<string> { Squeezed(Lead + Name) };
        for (var start = 0; start < labels.Length; start++)
            for (var end = start + 1; end <= labels.Length; end++) site.Add(string.Concat(labels[start..end]));

        List<(int From, int To)> pieces = [];
        var from = 0;
        while (Separators.Select(s => (At: words.IndexOf(s, from, StringComparison.Ordinal), s.Length)).Where(f => f.At >= 0).OrderBy(f => f.At).FirstOrDefault() is { Length: > 0 } next)
        {
            pieces.Add((from, next.At));
            from = next.At + next.Length;
        }
        pieces.Add((from, words.Length));
        while (pieces.Count > 1 && site.Contains(Squeezed(words[pieces[0].From..pieces[0].To]))) pieces.RemoveAt(0);
        while (pieces.Count > 1 && site.Contains(Squeezed(words[pieces[^1].From..pieces[^1].To]))) pieces.RemoveAt(pieces.Count - 1);
        var said = words[pieces[0].From..pieces[^1].To].Trim();
        return Squeezed(said) is var squeezed && (squeezed.Length == 0 || site.Contains(squeezed)) ? null : said;
    }

    private static string Squeezed(string text) => new([.. text.ToLowerInvariant().Where(char.IsLetterOrDigit)]);
}
