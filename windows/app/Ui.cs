using System.Numerics;
using Microsoft.UI.Composition;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Hosting;
using Microsoft.UI.Xaml.Markup;
using Microsoft.UI.Xaml.Media;
using Path = Microsoft.UI.Xaml.Shapes.Path;

namespace Lun;

internal static partial class Icons
{
    /// One of the Mac's symbols by its name, drawn from Lucide. `points` is
    /// the size the Mac gives the symbol, which is a little less than its box.
    public static FrameworkElement Make(string name, double points, Brush brush, double line = 1.25, bool fill = false)
    {
        var box = points * 1.2;
        return new Canvas
        {
            Width = box, Height = box, IsHitTestVisible = false, VerticalAlignment = VerticalAlignment.Center, HorizontalAlignment = HorizontalAlignment.Center,
            Children =
            {
                new Path
                {
                    Data = (Geometry)XamlBindingHelper.ConvertValue(typeof(Geometry), Paths[name]), Stroke = brush, Fill = fill ? brush : null, StrokeThickness = line * 24 / box,
                    StrokeLineJoin = PenLineJoin.Round, StrokeStartLineCap = PenLineCap.Round, StrokeEndLineCap = PenLineCap.Round,
                    RenderTransform = new ScaleTransform { ScaleX = box / 24, ScaleY = box / 24 },
                },
            },
        };
    }

    /// The same as a picture, which is what a menu takes.
    public static ImageSource Picture(string name, Windows.UI.Color colour)
    {
        var svg = $"<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 24 24' width='32' height='32' fill='none' stroke='#{colour.R:X2}{colour.G:X2}{colour.B:X2}' stroke-width='2' stroke-linecap='round' stroke-linejoin='round'><path d='{Paths[name]}'/></svg>";
        var source = new Microsoft.UI.Xaml.Media.Imaging.SvgImageSource { RasterizePixelWidth = 32, RasterizePixelHeight = 32 };
        _ = source.SetSourceAsync(new MemoryStream(System.Text.Encoding.UTF8.GetBytes(svg)).AsRandomAccessStream());
        return source;
    }

    public static void Colour(UIElement icon, Brush brush) { if (icon is Canvas { Children: [Path path] }) path.Stroke = brush; }
}

/// A round-cornered button that is only its symbol until the pointer is on it.
internal sealed partial class SoftButton : Button
{
    private readonly Theme theme;
    private string symbol = "";
    private readonly double points;
    private bool over;

    public SoftButton(Theme theme, string symbol, double points, string name, Action act, double size = 26)
    {
        this.theme = theme;
        this.points = points;
        Width = Height = size;
        MinWidth = MinHeight = 0;
        Padding = new(0);
        CornerRadius = new(8);
        BorderThickness = new(0);
        AllowFocusOnInteraction = false;
        foreach (var (key, brush) in new (string, Brush)[] { ("ButtonBackground", new SolidColorBrush()), ("ButtonBackgroundPointerOver", theme.Hover), ("ButtonBackgroundPressed", theme.Wash), ("ButtonBackgroundDisabled", new SolidColorBrush()) })
            Resources[key] = brush;
        Called(name);
        Show(symbol);
        Click += (_, _) => act();
        PointerEntered += (_, _) => { over = true; Paint(); };
        PointerExited += (_, _) => { over = false; Paint(); };
        IsEnabledChanged += (_, _) => Opacity = IsEnabled ? 1 : 0.4;
    }

    public void Called(string name)
    {
        AutomationProperties.SetName(this, name);
        ToolTipService.SetToolTip(this, name);
    }

    public void Show(string name)
    {
        if (symbol == name) return;
        symbol = name;
        Content = Icons.Make(name, points, theme.Muted);
        Paint();
    }

    private void Paint() { if (Content is UIElement icon) Icons.Colour(icon, over ? theme.Ink : theme.Muted); }
}

internal static class Ui
{
    public static TextBlock Text(string text, double size, Brush brush, bool medium = false) => new()
    {
        Text = text, FontSize = size, Foreground = brush, FontWeight = medium ? Microsoft.UI.Text.FontWeights.Medium : Microsoft.UI.Text.FontWeights.Normal,
        VerticalAlignment = VerticalAlignment.Center, TextWrapping = TextWrapping.NoWrap, IsHitTestVisible = false, FontFamily = Face,
    };

    /// Windows 11's own, which has the weight between regular and bold that
    /// the Mac picks out a tab with. Plain Segoe UI has none.
    public static readonly FontFamily Face = new("Segoe UI Variable Text, Segoe UI");

    /// Text that fades out over its last 16 points when there isn't room.
    public static void Fade(TextBlock text, SolidColorBrush brush)
    {
        void Paint()
        {
            if (!text.IsTextTrimmed || text.ActualWidth < 24) { text.Foreground = brush; return; }
            text.Foreground = new LinearGradientBrush
            {
                MappingMode = BrushMappingMode.Absolute, StartPoint = new(text.ActualWidth - 18, 0), EndPoint = new(text.ActualWidth - 2, 0),
                GradientStops = { new() { Color = brush.Color, Offset = 0 }, new() { Color = brush.Color with { A = 0 }, Offset = 1 } },
            };
        }
        text.TextTrimming = TextTrimming.Clip;
        text.Foreground = brush;
        if (text.Tag is Action old) old();
        void Trimmed(TextBlock s, IsTextTrimmedChangedEventArgs e) => Paint();
        void Sized(object s, SizeChangedEventArgs e) => Paint();
        text.IsTextTrimmedChanged += Trimmed;
        text.SizeChanged += Sized;
        text.Tag = () => { text.IsTextTrimmedChanged -= Trimmed; text.SizeChanged -= Sized; };
        Paint();
    }

    /// Soft shadows under a card, drawn in an element that lies behind it.
    public static Canvas Shadows(FrameworkElement card, double radius, params (double Alpha, double Radius, double Y)[] shadows)
    {
        var host = new Canvas { IsHitTestVisible = false };
        var compositor = ElementCompositionPreview.GetElementVisual(host).Compositor;
        var all = compositor.CreateContainerVisual();
        var shape = compositor.CreateShapeVisual();
        var rounded = compositor.CreateRoundedRectangleGeometry();
        rounded.CornerRadius = new((float)radius);
        var fill = compositor.CreateSpriteShape(rounded);
        fill.FillBrush = compositor.CreateColorBrush(Microsoft.UI.Colors.Black);
        shape.Shapes.Add(fill);
        var surface = compositor.CreateVisualSurface();
        surface.SourceVisual = shape;
        List<SpriteVisual> sprites = [];
        foreach (var (alpha, blur, y) in shadows)
        {
            var shadow = compositor.CreateDropShadow();
            shadow.BlurRadius = (float)(blur * 2);
            shadow.Offset = new(0, (float)y, 0);
            shadow.Opacity = (float)alpha;
            shadow.Color = Microsoft.UI.Colors.Black;
            shadow.Mask = compositor.CreateSurfaceBrush(surface);
            var sprite = compositor.CreateSpriteVisual();
            sprite.Shadow = shadow;
            sprites.Add(sprite);
            all.Children.InsertAtTop(sprite);
        }
        ElementCompositionPreview.SetElementChildVisual(host, all);
        void Size()
        {
            var size = new Vector2((float)card.ActualWidth, (float)card.ActualHeight);
            shape.Size = rounded.Size = surface.SourceSize = size;
            foreach (var sprite in sprites) sprite.Size = size;
        }
        card.SizeChanged += (_, _) => Size();
        Size();
        return host;
    }

    /// The Mac's "float" elevation: lists and cards over the page.
    public static Canvas Float(FrameworkElement card, double radius, bool dark) =>
        dark ? Shadows(card, radius, (0.30, 3, 2), (0.50, 18, 12)) : Shadows(card, radius, (0.04, 3, 2), (0.12, 18, 12));

    /// Grows from 97 % and comes into view.
    public static void Arrive(UIElement element, float from = 0.97f, double ms = 260, Vector2? centre = null)
    {
        if (!Motion) return;
        var visual = ElementCompositionPreview.GetElementVisual(element);
        var c = visual.Compositor;
        var ease = c.CreateCubicBezierEasingFunction(new(0.2f, 0.9f), new(0.3f, 1));
        var size = element.ActualSize;
        visual.CenterPoint = new(size * (centre ?? new(0.5f, 0)), 0);
        var scale = c.CreateVector3KeyFrameAnimation();
        scale.InsertKeyFrame(0, new(from, from, 1));
        scale.InsertKeyFrame(1, Vector3.One, ease);
        scale.Duration = TimeSpan.FromMilliseconds(ms);
        var fade = c.CreateScalarKeyFrameAnimation();
        fade.InsertKeyFrame(0, 0);
        fade.InsertKeyFrame(1, 1, ease);
        fade.Duration = TimeSpan.FromMilliseconds(ms * 0.6);
        visual.StartAnimation("Scale", scale);
        visual.StartAnimation("Opacity", fade);
    }

    /// From here on, a new place in its panel is somewhere it slides to.
    public static void Slides(UIElement element, bool on = true)
    {
        var visual = ElementCompositionPreview.GetElementVisual(element);
        if (!on || !Motion) { visual.ImplicitAnimations = null; return; }
        var c = visual.Compositor;
        var slide = c.CreateVector3KeyFrameAnimation();
        slide.Target = "Offset";
        slide.InsertExpressionKeyFrame(1, "this.FinalValue", c.CreateCubicBezierEasingFunction(new(0.2f, 0.9f), new(0.3f, 1)));
        slide.Duration = TimeSpan.FromMilliseconds(260);
        var all = c.CreateImplicitAnimationCollection();
        all["Offset"] = slide;
        visual.ImplicitAnimations = all;
    }

    public static void SlideFrom(UIElement element, double x, double y = 0, double ms = 200)
    {
        if (!Motion) return;
        ElementCompositionPreview.SetIsTranslationEnabled(element, true);
        var visual = ElementCompositionPreview.GetElementVisual(element);
        var c = visual.Compositor;
        var slide = c.CreateVector3KeyFrameAnimation();
        slide.InsertKeyFrame(0, new((float)x, (float)y, 0));
        slide.InsertKeyFrame(1, Vector3.Zero, c.CreateCubicBezierEasingFunction(new(0.2f, 0.9f), new(0.3f, 1)));
        slide.Duration = TimeSpan.FromMilliseconds(ms);
        visual.StartAnimation("Translation", slide);
    }

    /// Seen through, but still something to click on.
    public static readonly Microsoft.UI.Xaml.Media.SolidColorBrush Clear = new(Microsoft.UI.Colors.Transparent);

    public static bool Motion { get; } = new Windows.UI.ViewManagement.UISettings().AnimationsEnabled;

    public static MenuFlyoutItem Item(string text, Action act, bool enabled = true, string? keys = null)
    {
        var item = new MenuFlyoutItem { Text = text, IsEnabled = enabled };
        if (keys is not null) item.KeyboardAcceleratorTextOverride = keys;
        item.Click += (_, _) => act();
        return item;
    }
}
