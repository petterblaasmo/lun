using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Shapes;

namespace Lun;

/// Close, minimise and maximise in the column's corner, where and as the Mac
/// has them (Sources/Search/Lights.swift): grey while another app is in
/// front, and their signs under the pointer.
internal sealed partial class Lights : StackPanel
{
    private const double Apart = 23, Size = 14;
    private readonly List<(Ellipse Disc, FrameworkElement Sign, SolidColorBrush Colour)> all = [];
    private readonly MainWindow window;
    private bool over, front = true;

    public Lights(MainWindow window)
    {
        this.window = window;
        Orientation = Orientation.Horizontal;
        Background = Ui.Clear;
        // The first one's middle is 26 from the window's edge.
        Margin = new(26 - 8 - Apart / 2, 0, 0, 0);
        Add("Close", "xmark", "#FF5F57", window.Close);
        Add("Minimise", "minus", "#FEBC2E", () => (window.AppWindow.Presenter as OverlappedPresenter)?.Minimize());
        Add("Maximise", "plus", "#28C840", () =>
        {
            if (window.AppWindow.Presenter is not OverlappedPresenter presenter) return;
            if (presenter.State == OverlappedPresenterState.Maximized) presenter.Restore(); else presenter.Maximize();
        });
        PointerEntered += (_, _) => { over = true; Paint(); };
        PointerExited += (_, _) => { over = false; Paint(); };
        window.Activated += (_, e) => { front = e.WindowActivationState != WindowActivationState.Deactivated; Paint(); };
        window.Theme.Changed += Paint;
        Paint();
    }

    private void Add(string name, string symbol, string colour, Action act)
    {
        var disc = new Ellipse { Width = Size, Height = Size };
        var sign = Icons.Make(symbol, 7.5, new SolidColorBrush(Theme.Colour(Rgb.White(0, 0.55))), 1.3);
        var button = new Button
        {
            Width = Apart, Height = 26, MinWidth = 0, MinHeight = 0, Padding = new(0), BorderThickness = new(0), AllowFocusOnInteraction = false, IsTabStop = false,
            Content = new Grid { Children = { disc, sign } },
        };
        foreach (var key in new[] { "ButtonBackground", "ButtonBackgroundPointerOver", "ButtonBackgroundPressed" }) button.Resources[key] = Ui.Clear;
        AutomationProperties.SetName(button, name);
        button.Click += (_, _) => act();
        Children.Add(button);
        all.Add((disc, sign, Theme.Brush(Rgb.Parse(colour)!.Value)));
    }

    private void Paint()
    {
        foreach (var (disc, sign, colour) in all)
        {
            disc.Fill = front || over ? colour : window.Theme.Resting;
            sign.Visibility = over ? Visibility.Visible : Visibility.Collapsed;
        }
    }
}
