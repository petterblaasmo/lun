namespace LunTest;

internal static class Paths
{
    /// Checks get a world of their own, so they never touch what somebody
    /// signed in to by hand.
    public static string World { get; private set; } = "";

    public static void Use(int? bench)
    {
        World = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
            bench is { } port ? $"LunTest-bench-{port}" : "LunTest");
        Directory.CreateDirectory(World);
    }

    public static string In(params string[] parts) => Path.Combine([World, .. parts]);
}

internal static class Log
{
    public static void Write(string line)
    {
        if (Paths.World.Length == 0) Paths.Use(null);
        File.AppendAllText(Paths.In("log.txt"), $"{DateTime.Now:HH:mm:ss.fff} {line}\n");
    }
}
