using System.Runtime.InteropServices;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Windows.System;

namespace Lun;

/// Lun's own keys while a page has the focus. WebView2 says nothing about
/// them, but it has its window on Lun's thread, so each key passes through
/// Lun's messages first. Only this thread's are seen, never another app's.
internal static unsafe partial class PageKeys
{
    private const int GetMessageHook = 3, Removed = 1;
    private const uint KeyDown = 0x100, SystemKeyDown = 0x104;

    /// How many keys have come through, for a check that sends one.
    public static int Seen { get; private set; }

    public static void Listen()
    {
        if (SetWindowsHookExW(GetMessageHook, &Heard, 0, GetCurrentThreadId()) == 0) Log.Write($"page keys: {Marshal.GetLastPInvokeError()}");
    }

    [UnmanagedCallersOnly(CallConvs = [typeof(System.Runtime.CompilerServices.CallConvStdcall)])]
    private static nint Heard(int code, nint how, Message* message)
    {
        if (code >= 0 && how == Removed && message->What is KeyDown or SystemKeyDown)
        {
            Seen++;
            if (Takes(message->Window, (VirtualKey)message->First)) message->What = 0;
        }
        return CallNextHookEx(0, code, how, (nint)message);
    }

    private static bool Takes(nint target, VirtualKey key)
    {
        try
        {
            var root = GetAncestor(target, 2); // GA_ROOT
            var window = App.Windows.FirstOrDefault(w => WinRT.Interop.WindowNative.GetWindowHandle(w) == root);
            if (window?.Root.XamlRoot is not { } xaml || FocusManager.GetFocusedElement(xaml) is not WebView2) return false;
            var chord = new Chord(key, Down(VirtualKey.Control), Down(VirtualKey.Shift), Down(VirtualKey.Menu));
            if (!window.Wants(chord)) return false;
            // After this message, not in the middle of it.
            window.DispatcherQueue.TryEnqueue(() => window.Press(chord));
            return true;
        }
        catch (Exception e) { Log.Write($"page keys: {e}"); return false; }
    }

    private static bool Down(VirtualKey key) => GetKeyState((int)key) < 0;

    [StructLayout(LayoutKind.Sequential)]
    private struct Message { public nint Window; public uint What; public nint First, Second; public uint Time; public int X, Y; }

    [LibraryImport("user32", SetLastError = true)]
    private static partial nint SetWindowsHookExW(int kind, delegate* unmanaged[Stdcall]<int, nint, Message*, nint> act, nint module, uint thread);
    [LibraryImport("user32")] private static partial nint CallNextHookEx(nint hook, int code, nint first, nint second);
    [LibraryImport("user32")] private static partial nint GetAncestor(nint window, uint which);
    [LibraryImport("user32")] private static partial short GetKeyState(int key);
    [LibraryImport("kernel32")] private static partial uint GetCurrentThreadId();
}
