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
    private readonly Dictionary<string, (bool Pale, bool Dark)> inks = [];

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

    /// Whether it is see-through with nothing in it but near-white, or
    /// near-black. A site gives one or the other for a dark or light window,
    /// and the one kept can be from before the window changed.
    private (bool Pale, bool Dark) Ink(string name)
    {
        if (inks.TryGetValue(name, out var found)) return found;
        try
        {
            using var picture = new System.Drawing.Bitmap(Path.Combine(folder, name));
            var (clear, pale, dark, all) = (0, 0, 0, 0);
            for (var y = 0; y < picture.Height; y += 1 + picture.Height / 32)
                for (var x = 0; x < picture.Width; x += 1 + picture.Width / 32)
                {
                    var p = picture.GetPixel(x, y);
                    all++;
                    if (p.A < 128) clear++; else if (Math.Min(p.R, Math.Min(p.G, p.B)) > 215) pale++; else if (Math.Max(p.R, Math.Max(p.G, p.B)) < 60) dark++;
                }
            var drawn = all - clear;
            if (clear > all / 10) found = (pale > drawn * 0.95, dark > drawn * 0.95);
        }
        catch (Exception e) { Log.Write($"icon: {e.Message}"); }
        return inks[name] = found;
    }

    /// The icon, or the site's first letter on a tile while there is none.
    public FrameworkElement Mark(Theme theme, string url, double size, string? name = null, string? letter = null)
    {
        name ??= For(url);
        var radius = new CornerRadius(size * 0.22);
        if (name is not null && File.Exists(Path.Combine(folder, name)))
        {
            // One that would be lost on the column gets a ground to stand on.
            var ink = Ink(name);
            var lost = theme.Dark ? ink.Dark : ink.Pale;
            return new Border { Width = size, Height = size, CornerRadius = radius, Padding = new(lost ? size / 16 : 0), Background = lost ? Theme.Brush(Rgb.White(theme.Dark ? 1 : 0.13)) : null, IsHitTestVisible = false, VerticalAlignment = VerticalAlignment.Center, Child = new Image { Source = Picture(name) } };
        }
        var host = Address.Bare(Address.Host(url));
        letter ??= host.Length > 0 ? host[..1].ToUpperInvariant() : "•";
        var text = Ui.Text(letter, size * 0.56, theme.Muted, medium: true);
        text.HorizontalAlignment = HorizontalAlignment.Center;
        return new Border { Width = size, Height = size, CornerRadius = radius, Background = theme.Fill, Child = text, IsHitTestVisible = false, VerticalAlignment = VerticalAlignment.Center };
    }
}
