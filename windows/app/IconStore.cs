using System.Security.Cryptography;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media.Imaging;

namespace Lun;

/// Sites' icons, kept as files and found by page, then by site.
internal sealed class IconStore
{
    private const string Index = "icons-pages.json";
    private readonly Store store;
    private readonly string folder;
    private readonly Dictionary<string, string> pages;
    private readonly Dictionary<string, BitmapImage> pictures = [];

    public IconStore(Store store)
    {
        this.store = store;
        folder = Directory.CreateDirectory(store.PathTo("icons")).FullName;
        pages = store.Read<Dictionary<string, string>>(Index) ?? [];
    }

    private static string Page(string url) => Address.Key(url).Split('?')[0];

    public string? For(string url) => pages.GetValueOrDefault(Page(url)) ?? pages.GetValueOrDefault(Address.Bare(Address.Host(url)));

    public string Keep(string url, byte[] png)
    {
        var name = Convert.ToHexStringLower(SHA256.HashData(png).AsSpan(0, 16)) + ".png";
        var path = Path.Combine(folder, name);
        if (!File.Exists(path)) File.WriteAllBytes(path, png);
        if (pages.GetValueOrDefault(Page(url)) == name && pages.ContainsKey(Address.Bare(Address.Host(url)))) return name;
        pages[Page(url)] = name;
        pages[Address.Bare(Address.Host(url))] = name;
        store.Write(Index, pages);
        return name;
    }

    private BitmapImage Picture(string name)
    {
        if (pictures.TryGetValue(name, out var found)) return found;
        return pictures[name] = new BitmapImage(new Uri(Path.Combine(folder, name))) { DecodePixelWidth = 64 };
    }

    /// The icon, or the site's first letter on a tile while there is none.
    public FrameworkElement Mark(Theme theme, string url, double size, string? name = null, string? letter = null)
    {
        name ??= For(url);
        var radius = new CornerRadius(size * 0.22);
        if (name is not null && File.Exists(Path.Combine(folder, name)))
            return new Border { Width = size, Height = size, CornerRadius = radius, IsHitTestVisible = false, VerticalAlignment = VerticalAlignment.Center, Child = new Image { Source = Picture(name), Width = size, Height = size } };
        var host = Address.Bare(Address.Host(url));
        letter ??= host.Length > 0 ? host[..1].ToUpperInvariant() : "•";
        var text = Ui.Text(letter, size * 0.56, theme.Muted, medium: true);
        text.HorizontalAlignment = HorizontalAlignment.Center;
        return new Border { Width = size, Height = size, CornerRadius = radius, Background = theme.Fill, Child = text, IsHitTestVisible = false, VerticalAlignment = VerticalAlignment.Center };
    }
}
