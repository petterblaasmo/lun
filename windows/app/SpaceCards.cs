using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Shapes;
using Windows.Foundation;
using Windows.System;

namespace Lun;

internal static class Swatches
{
    /// A circle of colour with a ring when it is the chosen one.
    public static Grid Dot(Theme theme, Brush? fill, string name, double size, bool chosen, Action act)
    {
        var ring = new Ellipse { StrokeThickness = 1.5, Stroke = chosen ? theme.Ink : Ui.Clear };
        var dot = new Ellipse { Width = size, Height = size, Fill = fill ?? Ui.Clear, Stroke = fill is null ? theme.Faint : null, StrokeThickness = 1 };
        var box = new Grid { Width = size + 7, Height = size + 7, Background = Ui.Clear, Children = { ring, dot } };
        if (fill is null) box.Children.Add(new Line { X1 = size - 4, Y1 = 0, X2 = 0, Y2 = size - 4, Stroke = theme.Faint, StrokeThickness = 1, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center });
        AutomationProperties.SetName(box, name);
        ToolTipService.SetToolTip(box, name);
        box.PointerEntered += (_, _) => { if (!chosen) ring.Stroke = theme.Ring; };
        box.PointerExited += (_, _) => { if (!chosen) ring.Stroke = Ui.Clear; };
        box.Tapped += (_, _) => act();
        return box;
    }

    public static LinearGradientBrush Gradient(SpaceGradient gradient)
    {
        var brush = new LinearGradientBrush { StartPoint = new(0, 0), EndPoint = new(1, 1) };
        for (var i = 0; i < 8; i++) brush.GradientStops.Add(new() { Offset = i / 7.0, Color = Theme.Colour(OKLab.Along(gradient.Readable, i / 7.0).Srgb) });
        return brush;
    }

    /// A pill with a word on it.
    public static Button Pill(Theme theme, string text, bool filled, Action act)
    {
        var button = new Button { Content = text, FontSize = 13, Height = 28, MinHeight = 0, Padding = new(12, 0, 12, 0), CornerRadius = new(14), BorderThickness = new(0), Foreground = filled ? theme.Ground : theme.Ink };
        foreach (var (key, brush) in new (string, Brush)[]
        {
            ("ButtonBackground", filled ? theme.Ink : theme.Fill), ("ButtonBackgroundPointerOver", filled ? theme.Title : theme.FillHover), ("ButtonBackgroundPressed", filled ? theme.Title : theme.FillHover),
            ("ButtonForeground", filled ? theme.Ground : theme.Ink), ("ButtonForegroundPointerOver", filled ? theme.Ground : theme.Ink), ("ButtonForegroundPressed", filled ? theme.Ground : theme.Ink),
        }) button.Resources[key] = brush;
        button.Click += (_, _) => act();
        return button;
    }
}

/// The card a new space is made in (NewSpaceCard in Sources/Search/SpaceSwipe.swift).
internal sealed partial class SpaceCard : Grid
{
    private readonly MainWindow window;
    private readonly TextBox name;
    private readonly StackPanel colours = new() { Orientation = Orientation.Horizontal, Spacing = 1, Margin = new(-3, 0, 0, 0) };
    private readonly Grid choices = new() { Height = 28, CornerRadius = new(8), ColumnDefinitions = { new(), new() } };
    private readonly TextBlock saying;
    private readonly Button pick;
    private string icon;
    private int colour;
    private bool shared = true;

    public event Action? Closed;
    private Theme Theme => window.Theme;

    public SpaceCard(MainWindow window)
    {
        this.window = window;
        var world = window.Browser.World;
        icon = Space.Icons.Select(i => i.Symbol).FirstOrDefault(i => !world.Spaces.Exists(s => s.Symbol(s == world.Spaces[0]) == i)) ?? "briefcase";
        VerticalAlignment = VerticalAlignment.Bottom;
        Margin = new(0, 0, 0, 8);
        TextBlock Label(string text) { var label = Ui.Text(text, 12, Theme.Muted); label.Margin = new(0, 0, 0, 6); return label; }

        var title = Ui.Text("New space", 15, Theme.Ink);
        title.FontWeight = Microsoft.UI.Text.FontWeights.SemiBold;
        pick = new() { Width = 26, Height = 26, MinWidth = 0, MinHeight = 0, Padding = new(0), CornerRadius = new(10), BorderThickness = new(0), Background = Ui.Clear, HorizontalAlignment = HorizontalAlignment.Right };
        AutomationProperties.SetName(pick, "Choose an icon");
        ToolTipService.SetToolTip(pick, "Choose an icon");
        pick.Click += (_, _) => Choose();
        name = new() { Style = (Style)Application.Current.Resources["PlainField"], PlaceholderText = "Name", PlaceholderForeground = Theme.Muted, Foreground = Theme.Ink, FontSize = 13, Padding = new(0), VerticalAlignment = VerticalAlignment.Center };
        AutomationProperties.SetName(name, "Name");
        var around = new Border { Height = 38, Margin = new(-3, 0, -3, 0), CornerRadius = new(13), BorderThickness = new(2), Padding = new(1), Child = new Border { Background = Theme.Fill, CornerRadius = new(10), Padding = new(12, 0, 12, 0), Child = name } };
        name.GotFocus += (_, _) => around.BorderBrush = colour > 0 ? Theme.Brush(Rgb.Parse(Space.Colours[colour].Hex)!.Value) : Theme.Accent;
        name.LostFocus += (_, _) => around.BorderBrush = null;
        name.PreviewKeyDown += (_, e) => { if (e.Key is VirtualKey.Enter or VirtualKey.Escape) { e.Handled = true; if (e.Key == VirtualKey.Enter) Create(); else Closed?.Invoke(); } };
        name.Loaded += (_, _) => name.Focus(FocusState.Programmatic);
        saying = new() { FontSize = 12, Foreground = Theme.Muted, TextWrapping = TextWrapping.Wrap, Margin = new(0, 8, 0, 0) };
        choices.Background = Theme.Fill;

        var inside = new StackPanel
        {
            Spacing = 14, Padding = new(16),
            Children =
            {
                new Grid { Children = { title, pick } },
                new StackPanel { Children = { Label("Name"), around } },
                new StackPanel { Children = { Label("Colour"), colours } },
                new StackPanel { Children = { Label("Sign-ins"), choices, saying } },
                new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6, HorizontalAlignment = HorizontalAlignment.Right, Children = { Swatches.Pill(Theme, "Cancel", false, () => Closed?.Invoke()), Swatches.Pill(Theme, "Create", true, Create) } },
            },
        };
        var card = new Border { Background = Theme.Raised, BorderBrush = Theme.EdgeFloat, BorderThickness = new(1), CornerRadius = new(16), Child = inside };
        Children.Add(Ui.Float(card, 16, Theme.Dark));
        Children.Add(card);
        Paint();
    }

    private void Paint()
    {
        pick.Content = Icons.Make(icon, 13, Theme.Ink);
        colours.Children.Clear();
        for (var i = 0; i < Space.Colours.Length; i++)
        {
            var at = i;
            colours.Children.Add(Swatches.Dot(Theme, i == 0 ? null : Theme.Brush(Rgb.Parse(Space.Colours[i].Hex)!.Value), Space.Colours[i].Name, 22, colour == i, () => { colour = at; Paint(); }));
        }
        choices.Children.Clear();
        foreach (var (at, text, on) in new[] { (0, "Shared", shared), (1, "Fresh", !shared) })
        {
            var label = Ui.Text(text, 13, on ? Theme.Ink : Theme.Muted, medium: on);
            label.HorizontalAlignment = HorizontalAlignment.Center;
            var part = new Border { Margin = new(2), CornerRadius = new(6), Background = on ? Theme.Live : Ui.Clear, Child = label };
            AutomationProperties.SetName(part, text);
            part.Tapped += (_, _) => { shared = at == 0; Paint(); };
            SetColumn(part, at);
            choices.Children.Add(part);
        }
        saying.Text = shared ? "Its own tabs and pins. Signed in wherever your other spaces are."
            : "Its own sign-ins, starting signed out. Bookmarks and extensions stay shared.";
    }

    private void Choose()
    {
        var grid = new VariableSizedWrapGrid { Orientation = Orientation.Horizontal, MaximumRowsOrColumns = 6, ItemWidth = 32, ItemHeight = 32 };
        var flyout = new Flyout { Content = grid };
        foreach (var (symbol, called) in Space.Icons)
            grid.Children.Add(new SoftButton(Theme, symbol, 13, called, () => { icon = symbol; flyout.Hide(); Paint(); name.Focus(FocusState.Programmatic); }, 28) { Background = symbol == icon ? Theme.Wash : Ui.Clear });
        flyout.ShowAt(pick);
    }

    public void Fill(string text, int colour, bool shared) { name.Text = text; (this.colour, this.shared) = (colour, shared); Paint(); }

    public void Create()
    {
        if (name.Text.Trim() is not { Length: > 0 } given) { name.Focus(FocusState.Programmatic); return; }
        Closed?.Invoke();
        window.Browser.Switch(window.Browser.World.AddSpace(given, icon, colour, shared));
    }
}

/// Everything a space can wear (SpaceLookPicker in Sources/Search/SpaceGradient.swift).
internal sealed partial class LookPicker : StackPanel
{
    private const double Wide = 256, High = 196, Rim = 11, Inset = 22, Handle = 20;

    private readonly MainWindow window;
    private readonly Space space;
    private readonly Canvas pad = new() { Width = Wide, Height = High };
    private readonly Canvas points = new() { Width = Wide, Height = High };
    private readonly StackPanel bar = new() { Orientation = Orientation.Horizontal, Spacing = 2 };
    private readonly VariableSizedWrapGrid chips = new() { Orientation = Orientation.Horizontal, MaximumRowsOrColumns = 6, ItemWidth = 42, ItemHeight = 33 };
    private readonly Slider strength;
    private int chosen;
    private int? held; // a point, or -1 for the knob on the rim
    private bool painting;

    private Theme Theme => window.Theme;
    private IReadOnlyList<OKLab> Colours => space.Paints;

    public LookPicker(MainWindow window, Space space)
    {
        (this.window, this.space) = (window, space);
        Spacing = 14;
        Width = Wide;
        strength = new() { Minimum = 0, Maximum = 100, StepFrequency = 1, Width = Wide - 26, VerticalAlignment = VerticalAlignment.Center };
        AutomationProperties.SetName(strength, "Strength");
        ToolTipService.SetToolTip(strength, "How strongly the space's colour shows");
        strength.ValueChanged += (_, e) => { if (painting) return; space.Level = e.NewValue / 100; Tell(); };

        for (double y = 6; y < High; y += 12)
            for (double x = 6; x < Wide; x += 12)
            {
                var (ux, uy) = Unit(new(x, y));
                if (ux * ux + uy * uy > 1) continue;
                var dot = new Ellipse { Width = 2.5, Height = 2.5, Opacity = 0.7, Fill = Theme.Brush(ColourField.Colour(ux, uy, 0.66).Srgb) };
                Canvas.SetLeft(dot, x - 1.25);
                Canvas.SetTop(dot, y - 1.25);
                pad.Children.Add(dot);
            }
        pad.Children.Add(points);
        var card = new Border { CornerRadius = new(8), BorderBrush = Theme.Hairline, BorderThickness = new(1), Child = pad };
        AutomationProperties.SetName(pad, "Colour field");
        pad.PointerPressed += (_, e) => { pad.CapturePointer(e.Pointer); Down(e.GetCurrentPoint(pad).Position); };
        pad.PointerMoved += (_, e) => { if (held is not null) Drag(e.GetCurrentPoint(pad).Position); };
        pad.PointerReleased += (_, e) => { held = null; pad.ReleasePointerCapture(e.Pointer); window.Browser.World.SaveSpaces(); };

        Children.Add(new StackPanel { Spacing = 8, Children = { card, bar } });
        Children.Add(chips);
        Children.Add(new StackPanel { Orientation = Orientation.Horizontal, Spacing = 10, Children = { Icons.Make("circle.lefthalf.filled", 12, Theme.Muted), strength } });
        Paint();
    }

    private static (double X, double Y) Unit(Point at) { var r = High / 2 - Inset; return ((at.X - Wide / 2) / r, (at.Y - High / 2) / r); }
    private static Point Spot((double X, double Y) unit) { var r = High / 2 - Inset; return new(Wide / 2 + unit.X * r, High / 2 + unit.Y * r); }
    private static Point Knob(double angle) { var r = High / 2 - Rim; var a = angle * Math.PI / 180; return new(Wide / 2 + r * Math.Sin(a), High / 2 - r * Math.Cos(a)); }
    private static double Apart(Point a, Point b) => Math.Sqrt((a.X - b.X) * (a.X - b.X) + (a.Y - b.Y) * (a.Y - b.Y));

    private void Down(Point at)
    {
        var colours = Colours;
        var near = Enumerable.Range(0, colours.Count).Select(i => (At: i, Far: Apart(at, Spot(ColourField.Place(colours[i]))))).OrderBy(p => p.Far).FirstOrDefault((At: 0, Far: 1e9));
        if (near.Far < Handle) { held = chosen = near.At; Paint(); return; }
        var (x, y) = Unit(at);
        if (colours.Count > 1 && Math.Sqrt(x * x + y * y) > 1) { held = -1; Drag(at); return; }
        // Nothing there: the chosen point comes to the pointer.
        held = chosen = Math.Min(chosen, Math.Max(0, colours.Count - 1));
        Drag(at);
    }

    private void Drag(Point at)
    {
        if (held == -1)
        {
            if (space.Gradient is not { } gradient) return;
            var angle = Math.Atan2(at.X - Wide / 2, High / 2 - at.Y) * 180 / Math.PI;
            angle = (angle + 360) % 360;
            // Even eighths hold on a little.
            if (Math.Abs(angle / 45 - Math.Round(angle / 45)) < 0.09) angle = Math.Round(angle / 45) * 45 % 360;
            space.Wear(gradient with { Angle = Math.Round(angle) });
        }
        else
        {
            var colours = Colours.ToList();
            var (x, y) = Unit(at);
            var moved = ColourField.Colour(x, y, colours.Count > chosen ? colours[chosen].Held.L : 0.70);
            if (colours.Count == 0) colours.Add(moved); else colours[chosen] = moved;
            space.Wear(colours);
        }
        Tell();
    }

    /// Seen at once, and written when the hand lets go or a moment later.
    private void Tell() { window.Wear(); Paint(); window.Browser.World.SaveSpaces(); }

    private void Paint()
    {
        painting = true;
        var colours = Colours;
        chosen = Math.Clamp(chosen, 0, Math.Max(0, colours.Count - 1));
        pad.Background = window.Theme.Frame;
        points.Children.Clear();
        void Put(FrameworkElement element, Point at) { Canvas.SetLeft(element, at.X - element.Width / 2); Canvas.SetTop(element, at.Y - element.Height / 2); points.Children.Add(element); }
        if (space.Gradient is { Usable: true } gradient) Put(new Ellipse { Width = 12, Height = 12, Fill = Theme.Raised, Stroke = Theme.Muted, StrokeThickness = 1.5 }, Knob(gradient.Angle));
        for (var i = 0; i < colours.Count; i++)
            Put(new Border
            {
                Width = Handle + 6, Height = Handle + 6, CornerRadius = new(Handle), Background = Theme.Brush(Rgb.White(1)), BorderThickness = new(1.5), BorderBrush = i == chosen ? Theme.Muted : Theme.EdgeFloat,
                Child = new Ellipse { Width = Handle, Height = Handle, Fill = Theme.Brush(colours[i].Srgb), HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center },
            }, Spot(ColourField.Place(colours[i])));

        bar.Children.Clear();
        foreach (var (id, symbol, tip) in new[] { ("auto", "circle.lefthalf.filled", "This space's window as the app is"), ("light", "sun.max", "This space's window light"), ("dark", "moon", "This space's window dark") })
            bar.Children.Add(new SoftButton(Theme, symbol, 12, tip, () => { space.Appearance = id == "auto" ? null : id; Tell(); }, 28) { CornerRadius = new(14), Background = (space.Appearance ?? "auto") == id ? Theme.Fill : Ui.Clear });
        bar.Children.Add(new Border { Width = Wide - 3 * 30 - 2 * 30 });
        bar.Children.Add(new SoftButton(Theme, "minus", 9, "Remove the Chosen Colour", () => { var less = Colours.ToList(); less.RemoveAt(chosen); space.Wear(less); Tell(); }, 28) { CornerRadius = new(14), IsEnabled = colours.Count > 1 });
        bar.Children.Add(new SoftButton(Theme, "plus", 9, "Add a Colour", () => { space.Wear(ColourField.Adding(Colours)); chosen = ColourField.Most; Tell(); }, 28) { CornerRadius = new(14), IsEnabled = colours.Count < ColourField.Most });

        chips.Children.Clear();
        void Chip(Brush? fill, string name, bool on, Action act) => chips.Children.Add(Swatches.Dot(Theme, fill, name, 22, on, () => { act(); chosen = 0; Tell(); }));
        var plain = space.Gradient is not { Usable: true } && space.OwnColour is null;
        for (var i = 0; i < Space.Colours.Length; i++) { var at = i; Chip(i == 0 ? null : Theme.Brush(Rgb.Parse(Space.Colours[i].Hex)!.Value), i == 0 ? "No Colour" : Space.Colours[i].Name, plain && space.Colour == i, () => space.Wear(at)); }
        foreach (var (name, preset) in Space.Presets) Chip(Swatches.Gradient(preset), name, space.Gradient?.Colours.SequenceEqual(preset.Colours) == true, () => space.Wear(preset with { Angle = space.Gradient?.Angle ?? 135 }));

        strength.IsEnabled = colours.Count > 0;
        strength.Value = Math.Round(space.Level * 100);
        painting = false;
    }
}
