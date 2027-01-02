namespace Lun;

/// A colour on screen: three channels from 0 to 1, and how much covers.
public readonly record struct Rgb(double R, double G, double B, double A = 1)
{
    public static Rgb White(double white, double alpha = 1) => new(white, white, white, alpha);

    public static Rgb? Parse(string? hex)
    {
        if (hex is not { Length: 7 } || hex[0] != '#' || !int.TryParse(hex.AsSpan(1), System.Globalization.NumberStyles.HexNumber, null, out var n)) return null;
        return new((n >> 16) / 255.0, (n >> 8 & 255) / 255.0, (n & 255) / 255.0);
    }

    public string Hex => $"#{Byte(R):X2}{Byte(G):X2}{Byte(B):X2}";
    public static byte Byte(double channel) => (byte)Math.Round(Math.Clamp(channel, 0, 1) * 255, MidpointRounding.AwayFromZero);

    /// What is seen when `this` lies over something opaque.
    public Rgb Over(Rgb under) => new(under.R + (R - under.R) * A, under.G + (G - under.G) * A, under.B + (B - under.B) * A);
    public Rgb With(double alpha) => this with { A = alpha };
}

/// OKLab, where equal steps look equal. The same numbers as the Mac's
/// (Sources/Search/SpaceGradient.swift), so a space has the same colour on both.
public readonly record struct OKLab(double L, double A, double B)
{
    public double Chroma => Math.Sqrt(A * A + B * B);

    public static OKLab Polar(double lightness, double chroma, double hue) =>
        new(lightness, chroma * Math.Cos(hue * Math.PI / 180), chroma * Math.Sin(hue * Math.PI / 180));

    public static OKLab From(Rgb c)
    {
        static double Linear(double v) => v <= 0.04045 ? v / 12.92 : Math.Pow((v + 0.055) / 1.055, 2.4);
        double r = Linear(c.R), g = Linear(c.G), b = Linear(c.B);
        var l = Math.Cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b);
        var m = Math.Cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b);
        var s = Math.Cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b);
        return new(0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
            1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
            0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s);
    }

    private Rgb Linear
    {
        get
        {
            var l = Math.Pow(L + 0.3963377774 * A + 0.2158037573 * B, 3);
            var m = Math.Pow(L - 0.1055613458 * A - 0.0638541728 * B, 3);
            var s = Math.Pow(L - 0.0894841775 * A - 1.2914855480 * B, 3);
            return new(4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s,
                -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s,
                -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s);
        }
    }

    /// The nearest colour a screen has: same lightness and hue, less of it.
    public Rgb Srgb
    {
        get
        {
            static bool Fits(Rgb c) => c.R is >= -1e-6 and <= 1 + 1e-6 && c.G is >= -1e-6 and <= 1 + 1e-6 && c.B is >= -1e-6 and <= 1 + 1e-6;
            static double Encode(double v) { v = Math.Clamp(v, 0, 1); return v <= 0.0031308 ? 12.92 * v : 1.055 * Math.Pow(v, 1 / 2.4) - 0.055; }
            var c = Linear;
            if (!Fits(c))
            {
                double low = 0, high = 1;
                for (var i = 0; i < 16; i++)
                {
                    var middle = (low + high) / 2;
                    if (Fits(Scaled(middle).Linear)) low = middle; else high = middle;
                }
                c = Scaled(low).Linear;
            }
            return new(Encode(c.R), Encode(c.G), Encode(c.B));
        }
    }

    public OKLab Scaled(double by) => this with { A = A * by, B = B * by };

    /// Kept where a wash of it can be read on: neither near black nor white.
    public OKLab Held
    {
        get
        {
            var c = this with { L = Math.Clamp(L, 0.56, 0.80) };
            return c.Chroma > 0.20 ? c.Scaled(0.20 / c.Chroma) : c;
        }
    }

    public OKLab Mix(OKLab other, double t)
    {
        var mixed = new OKLab(L + (other.L - L) * t, A + (other.A - A) * t, B + (other.B - B) * t);
        var wanted = Chroma + (other.Chroma - Chroma) * t;
        return mixed.Chroma > 1e-4 ? mixed.Scaled(wanted / mixed.Chroma) : mixed;
    }

    public static OKLab Along(IReadOnlyList<OKLab> colours, double t)
    {
        var spot = Math.Clamp(t, 0, 1) * (colours.Count - 1);
        var i = Math.Min((int)spot, colours.Count - 2);
        return colours[i].Mix(colours[i + 1], spot - i);
    }

    public double Distance(OKLab o) => (L - o.L) * (L - o.L) + (A - o.A) * (A - o.A) + (B - o.B) * (B - o.B);
}

/// What a space's colour does to the window, at one place on the strength dial.
public readonly record struct Wash(double Light, double Dark, double Boost, double LightLow, double LightHigh, double DarkLow, double DarkHigh, double Grain)
{
    private static readonly (double Level, Wash Wash)[] Marks =
    [
        (0, new(0.07, 0.11, 1, 0, 1, 0, 1, 1)),
        (0.5, new(0.18, 0.22, 1.15, 0, 1, 0, 0.72, 1.25)),
        (0.75, new(0.30, 0.40, 1.3, 0.62, 1, 0.48, 0.58, 1.5)),
        (1, new(0.54, 0.50, 1.45, 0.72, 1, 0.42, 0.51, 2)),
    ];

    public static Wash At(double level)
    {
        level = Math.Clamp(level, 0, 1);
        var i = Math.Min(Array.FindLastIndex(Marks, m => m.Level <= level), Marks.Length - 2);
        var (a, b) = (Marks[i], Marks[i + 1]);
        var t = (level - a.Level) / (b.Level - a.Level);
        double Between(Func<Wash, double> of) => of(a.Wash) + (of(b.Wash) - of(a.Wash)) * t;
        return new(Between(w => w.Light), Between(w => w.Dark), Between(w => w.Boost), Between(w => w.LightLow), Between(w => w.LightHigh),
            Between(w => w.DarkLow), Between(w => w.DarkHigh), Between(w => w.Grain));
    }

    public double Alpha(bool dark) => dark ? Dark : Light;

    public OKLab Tone(OKLab c, bool dark)
    {
        var chroma = c.Chroma;
        if (chroma > 0) c = c.Scaled(Math.Min(chroma * Boost, Math.Max(chroma, 0.20)) / chroma);
        return c with { L = Math.Clamp(c.L, dark ? DarkLow : LightLow, dark ? DarkHigh : LightHigh) };
    }
}
