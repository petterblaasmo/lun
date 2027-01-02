using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Shapes;

namespace Lun;

/// A tab group: its heading, its tabs a step in under it, and behind them a
/// wash of its colour (groupBlock in Sources/Search/Side.swift).
internal sealed partial class GroupBlock : Grid
{
    private readonly Theme theme;
    private readonly Border wash = new() { CornerRadius = new(9), IsHitTestVisible = false };
    public StackPanel Lines { get; } = new() { Spacing = 2 };
    public GroupHead Head { get; }

    public GroupBlock(Sidebar side, SessionGroup group)
    {
        theme = side.Window.Theme;
        Head = new(side, group);
        Children.Add(wash);
        Children.Add(Lines);
    }

    public static Rgb? Colour(SessionGroup group) => group.Colour is { } c and > 0 && c < Space.Colours.Length ? Rgb.Parse(Space.Colours[c].Hex) : null;

    public void Take(SessionGroup group, int depth, bool rows)
    {
        Head.Take(group);
        Margin = new(Folder.Indent(depth), 0, 0, 0);
        // A tab picked out keeps clear of the wash's edge.
        Lines.Padding = new(0, 0, 0, rows && Colour(group) is not null ? 4 : 0);
        wash.Background = Colour(group) is { } colour ? Theme.Brush(colour.With(theme.Dark ? 0.11 : 0.07)) : null;
    }
}

internal sealed partial class GroupHead : ColumnItem
{
    private readonly Border face = new() { CornerRadius = new(10), IsHitTestVisible = false };
    private readonly Grid line = new() { Padding = new(10, 0, 10, 0), ColumnDefinitions = { new() { Width = new(24) }, new(), new() { Width = GridLength.Auto } } };
    private readonly Ellipse dot = new() { Width = 8, Height = 8, Margin = new(4, 0, 0, 0), HorizontalAlignment = HorizontalAlignment.Left, VerticalAlignment = VerticalAlignment.Center, IsHitTestVisible = false };
    private readonly TextBlock title;
    private readonly FrameworkElement chevron;

    public SessionGroup Model { get; private set; }

    public GroupHead(Sidebar side, SessionGroup group) : base(side)
    {
        Model = group;
        Height = 24;
        title = Ui.Text("", 12, Theme.Title);
        chevron = Icons.Make("chevron.right", 8.5, Theme.Muted, 1.4);
        chevron.RenderTransformOrigin = new(0.5, 0.5);
        foreach (var (element, column) in new (FrameworkElement, int)[] { (dot, 0), (title, 1), (chevron, 2) }) { SetColumn(element, column); line.Children.Add(element); }
        Children.Add(face);
        Children.Add(line);
    }

    public void Take(SessionGroup group) { Model = group; Paint(); }

    public override void Paint()
    {
        if (Children.Count == 0) return;
        face.Background = Over ? Theme.Hover : Ui.Clear;
        title.Text = Model.Name;
        Ui.Fade(title, Theme.Title);
        var colour = GroupBlock.Colour(Model);
        dot.Fill = colour is { } c ? Theme.Brush(c) : null;
        (dot.Stroke, dot.StrokeThickness) = colour is null ? (Theme.Title, 1.25) : (null, 0);
        chevron.Visibility = Over ? Visibility.Visible : Visibility.Collapsed;
        chevron.RenderTransform = new RotateTransform { Angle = Model.Collapsed ? 0 : 90 };
        AutomationProperties.SetName(this, Model.Name);
        AutomationProperties.SetHelpText(this, Model.Collapsed ? "Tab group, folded" : "Tab group");
    }

    public override void Clicked() => Browser.EditGroup(Model with { Collapsed = !Model.Collapsed });
    public void Rename() => EditName(line, 1, Model.Name, name => Browser.RenameGroup(Model, name));
    protected override MenuFlyout Menu() => Side.Window.Menus.For(Model, Rename);
}
