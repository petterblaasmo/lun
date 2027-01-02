using Microsoft.UI.Xaml;

namespace LunTest;

public partial class App : Application
{
    private Window? window;

    public App()
    {
        InitializeComponent();
        UnhandledException += (_, e) => Log.Write($"unhandled: {e.Exception}");
    }

    protected override void OnLaunched(LaunchActivatedEventArgs args)
    {
        // The launch arguments are empty in an unpackaged app; these aren't.
        var words = Environment.GetCommandLineArgs();
        if (words is [_, "--hidden", var port] && HiddenDesktop.Relaunch(int.Parse(port)))
        {
            Exit();
            return;
        }
        var bench = Array.IndexOf(words, "--bench");
        window = new MainWindow(bench < 0 ? null : int.Parse(words[bench + 1]));
        window.Activate();
    }
}
