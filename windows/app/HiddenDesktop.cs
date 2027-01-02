using System.ComponentModel;
using System.Runtime.InteropServices;

namespace Lun;

/// Runs the app on a Windows desktop of its own, which is never the one on
/// screen. It draws as it always does, and nobody at the PC sees a window.
/// One for each run: two on one desktop take the keys from each other.
internal static partial class HiddenDesktop
{
    public static void Relaunch(int port)
    {
        var name = $"LunTest-{port}";
        const uint all = 0x10000000; // GENERIC_ALL
        if (CreateDesktopW(name, 0, 0, 0, all, 0) == 0) throw new Win32Exception();

        var startup = new StartupInfo { Size = Marshal.SizeOf<StartupInfo>(), Desktop = Marshal.StringToHGlobalUni(name) };
        var command = Marshal.StringToHGlobalUni($"\"{Environment.ProcessPath}\" --bench {port}");
        if (!CreateProcessW(0, command, 0, 0, false, 0, 0, 0, ref startup, out var child)) throw new Win32Exception();

        // The desktop lives as long as someone holds it: wait until the new
        // process has a window there.
        WaitForInputIdle(child.Process, 15_000);
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct StartupInfo
    {
        public int Size;
        public nint Reserved, Desktop, Title;
        public int X, Y, Width, Height, CharsX, CharsY, Fill, Flags;
        public short Show, Reserved2Size;
        public nint Reserved2, Input, Output, Error;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct ProcessInfo
    {
        public nint Process, Thread;
        public int ProcessId, ThreadId;
    }

    [LibraryImport("user32", StringMarshalling = StringMarshalling.Utf16, SetLastError = true)]
    private static partial nint CreateDesktopW(string name, nint device, nint mode, int flags, uint access, nint security);

    [LibraryImport("kernel32", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static partial bool CreateProcessW(nint app, nint command, nint processSecurity, nint threadSecurity,
        [MarshalAs(UnmanagedType.Bool)] bool inherit, uint flags, nint environment, nint folder,
        ref StartupInfo startup, out ProcessInfo process);

    [LibraryImport("user32")]
    private static partial uint WaitForInputIdle(nint process, uint milliseconds);
}
