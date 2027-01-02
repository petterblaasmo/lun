using System.Text.Json.Serialization;

namespace Lun;

public sealed record SpaceGradient
{
    public List<string> Colours { get; init; } = [];
    public double Angle { get; init; } = 135;
    public bool Grain { get; init; }

    [JsonIgnore] public List<OKLab> Readable => [.. Colours.Select(Rgb.Parse).OfType<Rgb>().Take(3).Select(c => OKLab.From(c).Held)];
    [JsonIgnore] public bool Usable => Readable.Count >= 2;
}

/// A set of tabs with a name, an icon and a colour. Shape and meaning are the
/// Mac's (Sources/Search/Spaces.swift).
public sealed class Space
{
    public static readonly Guid First = Guid.Parse("00000000-0000-0000-0000-000000000001");

    public Guid Id { get; init; } = Guid.NewGuid();
    public string Name { get; set; } = "";
    public int Colour { get; set; }
    public string? Icon { get; set; }
    public bool? SharesSignIns { get; set; }
    public string? Downloads { get; set; }
    public Guid? Profile { get; set; }
    public SpaceGradient? Gradient { get; set; }
    public string? Strength { get; set; }
    public double? Dial { get; set; }
    public string? OwnColour { get; set; }
    public double? Grain { get; set; }
    public string? Appearance { get; set; }

    /// Everything but which it is, as another has it.
    public void Take(Space other)
    {
        (Name, Colour, Icon, SharesSignIns, Downloads, Profile) = (other.Name, other.Colour, other.Icon, other.SharesSignIns, other.Downloads, other.Profile);
        (Gradient, Strength, Dial, OwnColour, Grain, Appearance) = (other.Gradient, other.Strength, other.Dial, other.OwnColour, other.Grain, other.Appearance);
    }

    public static readonly (string Name, string Hex)[] Colours =
        [("No colour", "#737885"), ("Blue", "#4285F5"), ("Green", "#33A873"), ("Orange", "#F59E33"), ("Red", "#E65466"), ("Violet", "#9E66E6")];

    public static readonly (string Symbol, string Name)[] Icons =
    [
        ("briefcase", "Work"), ("building.2", "Office"), ("desktopcomputer", "Desktop"), ("laptopcomputer", "Laptop"),
        ("chevron.left.forwardslash.chevron.right", "Code"), ("terminal", "Terminal"), ("sparkles", "AI"), ("brain.head.profile", "Thinking"),
        ("lightbulb", "Ideas"), ("gamecontroller", "Games"), ("beach.umbrella", "Leisure"), ("cup.and.saucer", "Café"),
        ("music.note", "Music"), ("film", "Film"), ("paintpalette", "Art"), ("camera", "Photos"), ("house", "Home"), ("book", "Reading"),
        ("graduationcap", "Studies"), ("cart", "Shopping"), ("airplane", "Travel"), ("dumbbell", "Sport"), ("leaf", "Nature"), ("heart", "Personal"),
    ];

    private static readonly Dictionary<string, string> Swatches = new (string Name, double L, double C, double H)[]
    {
        ("Red", .70, .14, 25), ("Orange", .70, .14, 55), ("Amber", .70, .14, 85), ("Lime", .70, .14, 125), ("Green", .70, .14, 150),
        ("Teal", .70, .14, 185), ("Cyan", .70, .14, 215), ("Blue", .70, .14, 250), ("Indigo", .70, .14, 275), ("Violet", .70, .14, 300),
        ("Magenta", .70, .14, 330), ("Pink", .70, .14, 355), ("Graphite", .62, .015, 260), ("Sand", .78, .045, 75),
    }.ToDictionary(s => s.Name, s => OKLab.Polar(s.L, s.C, s.H).Srgb.Hex);

    public static readonly (string Name, SpaceGradient Gradient)[] Presets = new (string, string[])[]
    {
        ("Sunrise", ["Amber", "Pink"]), ("Lagoon", ["Teal", "Blue"]), ("Orchard", ["Lime", "Teal"]), ("Dusk", ["Indigo", "Magenta", "Orange"]),
        ("Glacier", ["Cyan", "Indigo"]), ("Ember", ["Red", "Amber"]), ("Peach", ["Orange", "Pink"]), ("Aurora", ["Green", "Cyan", "Violet"]),
        ("Berry", ["Magenta", "Violet"]), ("Harbour", ["Graphite", "Blue"]), ("Dune", ["Sand", "Amber", "Red"]), ("Meadow", ["Lime", "Green", "Teal"]),
    }.Select(p => (p.Item1, new SpaceGradient { Colours = [.. p.Item2.Select(c => Swatches[c])] })).ToArray();

    public string Symbol(bool first) => Icons.Any(i => i.Symbol == Icon) ? Icon! : first ? "house" : "briefcase";

    /// Where on the dial it is: the exact place if it has one that agrees with
    /// its step, else the step's own.
    [JsonIgnore]
    public double Level
    {
        get
        {
            var step = Strength is "rich" or "vivid" ? Strength : "subtle";
            return Dial is { } dial && StepNear(dial) == step ? dial : step switch { "rich" => 0.5, "vivid" => 0.75, _ => 0 };
        }
        set
        {
            var level = Math.Clamp(value, 0, 1);
            var step = StepNear(level);
            Strength = step == "subtle" ? null : step;
            Dial = level is 0 or 0.5 or 0.75 ? null : level;
        }
    }

    public static string StepNear(double dial) => dial < 0.25 ? "subtle" : dial < 0.625 ? "rich" : "vivid";

    [JsonIgnore] public double GrainLevel => Grain is { } grain && grain > 0 == (Gradient?.Grain ?? grain > 0) ? grain : Gradient?.Grain == true ? 0.3 : 0;

    /// The colours it paints with, already held: none, one, or a gradient's.
    [JsonIgnore]
    public IReadOnlyList<OKLab> Paints
    {
        get
        {
            if (Gradient is { Usable: true } gradient) return gradient.Readable;
            if (Rgb.Parse(OwnColour) is { } own && OKLab.From(own).Held is var held && Nearest(held) == Colour) return [held];
            return Colour > 0 && Colour < Colours.Length ? [OKLab.From(Rgb.Parse(Colours[Colour].Hex)!.Value)] : [];
        }
    }

    /// The one colour its icon and accents have.
    [JsonIgnore] public Rgb? Accent => Paints is { Count: > 0 } paints ? paints[0].Srgb : null;

    public static int Nearest(OKLab c) => Enumerable.Range(1, Colours.Length - 1).MinBy(i => c.Distance(OKLab.From(Rgb.Parse(Colours[i].Hex)!.Value)));

    public void Wear(int colour) { Colour = colour; Gradient = null; OwnColour = null; }
    public void Wear(SpaceGradient gradient) { Gradient = gradient; OwnColour = null; Colour = gradient.Readable is { Count: > 0 } c ? Nearest(c[0]) : 0; }

    /// What the pad's points say: none, one colour of its own, or a gradient.
    public void Wear(IReadOnlyList<OKLab> points)
    {
        if (points.Count == 0) { Wear(0); return; }
        if (points.Count > 1) { Wear(new SpaceGradient { Colours = [.. points.Select(p => p.Srgb.Hex)], Angle = Gradient?.Angle ?? 135, Grain = Gradient?.Grain == true }); return; }
        Wear(Nearest(points[0].Held));
        OwnColour = points[0].Srgb.Hex;
    }

    /// The window's colour: its grey with the space's over it. One colour, or
    /// 24 even stops of a gradient that goes across the whole window.
    public IReadOnlyList<Rgb> Over(Rgb ground, bool dark, double share = 1, double most = 1)
    {
        var paints = Paints;
        if (paints.Count == 0) return [ground];
        var wash = Wash.At(Math.Min(Level, most));
        var alpha = wash.Alpha(dark) * share;
        var toned = paints.Select(c => wash.Tone(c, dark)).ToList();
        if (toned.Count == 1) return [toned[0].Srgb.With(alpha).Over(ground)];
        return [.. Enumerable.Range(0, 24).Select(i => OKLab.Along(toned, i / 23.0).Srgb.With(alpha).Over(ground))];
    }

    /// An icon's colour in the row of spaces while another is in front.
    public static Rgb Resting(Rgb accent, bool dark)
    {
        var c = OKLab.From(accent);
        if (c.Chroma > 0.14) c = c.Scaled(0.14 / c.Chroma);
        return (c with { L = dark ? 0.80 : 0.44 }).Srgb.With(dark ? 0.72 : 0.75);
    }
}
