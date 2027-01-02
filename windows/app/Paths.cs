namespace Lun;

internal static class Paths
{
    /// A check has a folder of its own, so it never touches somebody's tabs
    /// or what they are signed in to.
    public static string World { get; private set; } = "";

    public static void Use(int? bench) => World = Directory.CreateDirectory(Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), bench is { } port ? $"Lun-bench-{port}" : "Lun")).FullName;
}

internal static class Log
{
    private const long Most = 1 << 20;
    private static readonly Lock writing = new();

    public static void Write(string line)
    {
        if (Paths.World.Length == 0) return;
        var path = Path.Combine(Paths.World, "log.txt");
        lock (writing)
        {
            if (File.Exists(path) && new FileInfo(path).Length > Most) File.Delete(path);
            File.AppendAllText(path, $"{DateTime.Now:yyyy-MM-dd HH:mm:ss.fff} {line}\n");
        }
    }
}
