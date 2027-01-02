using System.Diagnostics;
using System.Drawing;
using System.IO.Pipes;
using System.Runtime.InteropServices;
using System.Text.Json;
using System.Text.Json.Nodes;
using Microsoft.Web.WebView2.Core;

namespace LunTest;

/// What the checks ask the app itself: one line of JSON in, one out, over a
/// named pipe. What happens inside a page they ask the engine (over that port).
internal sealed partial class Bench(MainWindow window, int port)
{
    public async Task Listen()
    {
        while (true)
        {
            await using var pipe = new NamedPipeServerStream($"lun-windows-test-{port}", PipeDirection.InOut, 1,
                PipeTransmissionMode.Byte, PipeOptions.Asynchronous | PipeOptions.CurrentUserOnly);
            await pipe.WaitForConnectionAsync();
            try
            {
                using var reader = new StreamReader(pipe, leaveOpen: true);
                await using var writer = new StreamWriter(pipe, leaveOpen: true) { AutoFlush = true };
                while (await reader.ReadLineAsync() is { } line)
                {
                    object? answer;
                    try { answer = await Do(JsonNode.Parse(line)!); }
                    catch (Exception e) { answer = new { error = $"{e.GetType().Name}: {e.Message}" }; }
                    await writer.WriteLineAsync(JsonSerializer.Serialize(answer));
                }
            }
            catch (IOException) { } // the other end left
        }
    }

    private async Task<object?> Do(JsonNode ask)
    {
        string Text(string key) => ask[key]!.GetValue<string>();
        Tab Which() => window.Tabs.Find(t => t.Id == ask["tab"]!.GetValue<int>()) ?? throw new ArgumentException("no such tab");
        switch (Text("do"))
        {
            case "about":
                return new { engine = window.Engine!.BrowserVersionString, process = Environment.ProcessId, lists = window.Lists };
            case "open":
                return new { tab = (await window.Open(Text("url"), ask["behind"]?.GetValue<bool>() ?? false)).Id };
            case "close": window.Close(Which()); return new { ok = true };
            case "select": window.Select(Which()); return new { ok = true };
            case "tabs":
                return window.Tabs.Select(t => new { tab = t.Id, url = t.View.CoreWebView2?.Source, title = t.View.CoreWebView2?.DocumentTitle });
            case "sleep":
                return new { ok = await Which().View.CoreWebView2.TrySuspendAsync() };
            case "install": return new { id = await window.Install(Text("id")) };
            case "load": return new { id = await window.Load(Text("folder")) };
            case "extensions": return window.Extensions;
            case "popup": return new { ok = await window.ShowPopup(Text("id")) is not null };
            case "blocker":
                foreach (var extension in await window.Tabs[0].View.CoreWebView2.Profile.GetBrowserExtensionsAsync())
                    if (extension.Name == "Lun Blocker") await extension.EnableAsync(ask["on"]!.GetValue<bool>());
                return new { ok = true };
            case "picture": Picture(Text("path")); return new { ok = true };
            case "quit": window.Close(); return new { ok = true };
            default: throw new ArgumentException("unknown");
        }
    }

    /// The whole window as it is drawn, pages included.
    private void Picture(string path)
    {
        var handle = WinRT.Interop.WindowNative.GetWindowHandle(window);
        var size = window.AppWindow.Size;
        using var bitmap = new Bitmap(size.Width, size.Height);
        using (var graphics = Graphics.FromImage(bitmap))
        {
            var target = graphics.GetHdc();
            PrintWindow(handle, target, 2); // PW_RENDERFULLCONTENT
            graphics.ReleaseHdc(target);
        }
        bitmap.Save(path);
    }

    [LibraryImport("user32")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static partial bool PrintWindow(nint window, nint target, uint flags);
}
