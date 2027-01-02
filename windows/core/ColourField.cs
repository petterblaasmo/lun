namespace Lun;

/// The colour pad as numbers: where a colour lies and what lies where, in a
/// disc of radius one with y down (Sources/Search/SpaceField.swift).
public static class ColourField
{
    public const int Most = 3;
    private const double MostChroma = 0.20;

    /// The most chroma a screen can show here: the rim's.
    private static double Rim(double lightness, double hue)
    {
        static bool Fits(OKLab c) => OKLab.From(c.Srgb).Distance(c) < 1e-6;
        if (Fits(OKLab.Polar(lightness, MostChroma, hue))) return MostChroma;
        double low = 0, high = MostChroma;
        for (var i = 0; i < 18; i++) { var middle = (low + high) / 2; if (Fits(OKLab.Polar(lightness, middle, hue))) low = middle; else high = middle; }
        return low;
    }

    /// The hue is the way round from the top, clockwise; how far out is how
    /// much of it.
    public static OKLab Colour(double x, double y, double lightness)
    {
        var out_ = Math.Min(1, Math.Sqrt(x * x + y * y));
        var hue = Math.Atan2(x, -y) * 180 / Math.PI;
        var held = Math.Clamp(lightness, 0.56, 0.80);
        return OKLab.Polar(held, out_ * Rim(held, hue), hue);
    }

    public static (double X, double Y) Place(OKLab colour)
    {
        var held = colour.Held;
        var hue = Math.Atan2(held.B, held.A);
        var most = Rim(held.L, hue * 180 / Math.PI);
        var r = most > 1e-9 ? Math.Min(1, held.Chroma / most) : 0;
        return (r * Math.Sin(hue), -r * Math.Cos(hue));
    }

    /// One more: the last one's turned a fifth of the way round, and as light.
    public static List<OKLab> Adding(IReadOnlyList<OKLab> colours)
    {
        if (colours.Count >= Most) return [.. colours];
        if (colours.Count == 0) return [OKLab.Polar(0.70, 0.14, 250)];
        var (x, y) = Place(colours[^1]);
        var turned = Math.Atan2(x, -y) + 72 * Math.PI / 180;
        var r = Math.Max(Math.Sqrt(x * x + y * y), 0.7);
        return [.. colours, Colour(r * Math.Sin(turned), -r * Math.Cos(turned), colours[^1].Held.L)];
    }
}
