using Microsoft.UI.Xaml.Media;
using Windows.Foundation;
using Windows.UI;

namespace Lun;

/// The window's colours, from the Mac's Palette (Sources/Search/Design.swift).
/// Each is one brush that changes colour, so what is drawn with it follows the
/// space and light or dark by itself.
internal sealed class Theme
{
    // Opaque.
    public readonly SolidColorBrush Ground = new(), Deep = new(), Ink = new(), Muted = new(), Faint = new(), Hairline = new(), Raised = new();
    // Ink, with something showing through.
    public readonly SolidColorBrush Fill = new(), FillHover = new(), Rule = new(), Chip = new(), Drop = new(), Ring = new();
    // In the column, over the space's colour.
    public readonly SolidColorBrush Wash = new(), Hover = new(), Tile = new(), TileHover = new(), PinLive = new(), Live = new(), Title = new(), HoverOnTile = new(), TileLine = new();
    public readonly SolidColorBrush EdgeLift = new(), EdgeFloat = new(), PaneEdge = new(), LiftShadow = new(), Resting = new(), Selection = new(), Accent = new(), AccentWash = new(), Unsafe = new(), Cover = new();
    /// An empty tab's ground: a little of the space's colour.
    public readonly SolidColorBrush Blank = new();

    /// The window's own ground: the grey with the space's colour over it.
    public Brush Frame { get; private set; } = new SolidColorBrush();
    public bool Dark { get; private set; }
    public event Action? Changed;

    public static Color Colour(Rgb c) => Color.FromArgb(Rgb.Byte(c.A), Rgb.Byte(c.R), Rgb.Byte(c.G), Rgb.Byte(c.B));
    public static SolidColorBrush Brush(Rgb c) => new(Colour(c));

    public void Wear(Space space, bool dark, Size window)
    {
        Dark = dark;
        Rgb Grey(double light, double night) => Rgb.White(dark ? night : light);
        Rgb Ink(double light, double night) => Rgb.White(dark ? 0.93 : 0.09, dark ? night : light);
        Rgb Veil(double light, double night) => Rgb.White(dark ? 1 : 0, dark ? night : light);
        void Set(SolidColorBrush brush, Rgb c) => brush.Color = Colour(c);

        Set(Ground, Grey(1, 0.11));
        Set(Deep, Grey(1, 0.047));
        Set(this.Ink, Grey(0.09, 0.93));
        Set(Muted, Grey(0.353, 0.64));
        Set(Faint, Grey(0.83, 0.32));
        Set(Hairline, Grey(0.91, 0.20));
        Set(Raised, space.Over(Grey(1, 0.13), dark)[0] is var tinted && dark ? tinted : Grey(1, 0.13));
        Set(Fill, Ink(0.07, 0.08));
        Set(FillHover, Ink(0.11, 0.13));
        Set(Rule, Ink(0.10, 0.10));
        Set(Chip, Ink(0.035, 0.04));
        Set(Drop, Ink(0.16, 0.16));
        Set(Ring, Ink(0.35, 0.35));
        Set(Wash, Veil(0.07, 0.08));
        Set(Hover, Veil(0.04, 0.05));
        Set(Tile, Veil(0.065, 0.08));
        Set(TileHover, Veil(0.095, 0.115));
        Set(PinLive, Veil(0.11, 0.14));
        Set(Live, dark ? Rgb.White(1, 0.14) : Rgb.White(1));
        Set(Title, Veil(0.631, 0.611));
        Set(HoverOnTile, Veil(0.02, 0.025));
        Set(TileLine, Rgb.White(1, dark ? 0.06 : 0.16));
        Set(EdgeLift, Veil(0.05, 0.08));
        Set(EdgeFloat, Veil(0.08, 0.10));
        Set(PaneEdge, Veil(0.0678, 0.0678));
        Set(Resting, Grey(0.82, 0.43));
        Set(LiftShadow, Rgb.White(0, dark ? 0.22 : 0.06));
        // WinUI writes what is selected in white, so light can't have the Mac's pale grey.
        Set(Selection, Grey(0.45, 0.28));
        Set(Accent, space.Accent ?? Ink(0.75, 0.75));
        Set(AccentWash, space.Accent is { } a ? a.With(0.18) : Veil(0.07, 0.08));
        Set(Unsafe, Rgb.Parse(dark ? "#FABF24" : "#B5540A")!.Value);
        // The page under the new tab's card: nearly the ground, a little darker in light.
        Set(Cover, dark ? Grey(1, 0.11).With(0.74) : Rgb.White(0.87, 0.76));
        Set(Blank, space.Over(Grey(1, 0.047), dark, share: 0.45, most: 0.5)[0]);

        var stops = space.Over(Grey(0.955, 0.075), dark);
        Frame = stops.Count == 1 ? Brush(stops[0]) : Gradient(stops, space.Gradient!.Angle, window);
        Changed?.Invoke();
    }

    /// The line a CSS gradient has: through the middle, long enough for the
    /// corners to have the colours at its ends.
    private static LinearGradientBrush Gradient(IReadOnlyList<Rgb> stops, double angle, Size size)
    {
        var (dx, dy) = (Math.Sin(angle * Math.PI / 180), -Math.Cos(angle * Math.PI / 180));
        var (w, h) = (Math.Max(1, size.Width), Math.Max(1, size.Height));
        var half = (Math.Abs(w * dx) + Math.Abs(h * dy)) / 2;
        var brush = new LinearGradientBrush
        {
            MappingMode = BrushMappingMode.Absolute,
            StartPoint = new(w / 2 - dx * half, h / 2 - dy * half),
            EndPoint = new(w / 2 + dx * half, h / 2 + dy * half),
        };
        for (var i = 0; i < stops.Count; i++) brush.GradientStops.Add(new() { Color = Colour(stops[i]), Offset = i / (stops.Count - 1.0) });
        return brush;
    }
}
