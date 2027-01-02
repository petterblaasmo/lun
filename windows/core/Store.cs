using System.Text.Json;
using System.Text.Json.Serialization;

namespace Lun;

/// Lun's folder and the files in it. They have the same names and the same
/// JSON as the Mac's (Sources/Search/Store.swift), so a space or a pin means
/// the same on both.
public sealed class Store(string folder)
{
    public string Folder { get; } = Directory.CreateDirectory(folder).FullName;

    public static readonly JsonSerializerOptions Json = new()
    {
        PropertyNamingPolicy = JsonNamingPolicy.CamelCase,
        DefaultIgnoreCondition = JsonIgnoreCondition.WhenWritingNull,
        Converters = { new AppleDate(), new UpperGuid() },
    };

    /// Files that couldn't be read since the start: what is here instead is
    /// older, or nothing, and nobody chose it.
    public HashSet<string> Misread { get; } = [];

    public string PathTo(string name) => Path.Combine(Folder, name);

    /// What a file holds, or null if there is none. One that can't be read is
    /// set aside under another name, never written over, and the copy from
    /// before the last save is used instead.
    public T? Read<T>(string name) where T : class
    {
        var path = PathTo(name);
        if (File.Exists(path))
        {
            try { if (JsonSerializer.Deserialize<T>(File.ReadAllBytes(path), Json) is { } value) return value; }
            catch (Exception e) when (e is JsonException or NotSupportedException or FormatException) { }
            Misread.Add(name);
            var aside = $"{Path.GetFileNameWithoutExtension(name)}.unreadable-{DateTimeOffset.UtcNow.ToUnixTimeSeconds()}.json";
            File.Move(path, PathTo(aside), overwrite: true);
        }
        else return null;
        try { return JsonSerializer.Deserialize<T>(File.ReadAllBytes(Backup(name)), Json); }
        catch (Exception e) when (e is JsonException or NotSupportedException or FormatException or IOException) { return null; }
    }

    /// Written beside and then put in place, so a crash leaves the old file
    /// or the new one and never half of either.
    public void Write<T>(string name, T value)
    {
        var path = PathTo(name);
        var writing = PathTo($".{name}.writing");
        using (var file = new FileStream(writing, FileMode.Create, FileAccess.Write, FileShare.None))
        {
            JsonSerializer.Serialize(file, value, Json);
            file.Flush(flushToDisk: true);
        }
        if (File.Exists(path))
        {
            Directory.CreateDirectory(Path.GetDirectoryName(Backup(name))!);
            File.Replace(writing, path, Backup(name), ignoreMetadataErrors: true);
        }
        else File.Move(writing, path);
    }

    public void Delete(string name) { if (File.Exists(PathTo(name))) File.Delete(PathTo(name)); }

    /// The files as they are, copied under the time, the last 30 of each.
    /// False when one couldn't be.
    public bool Copy(string into, params string[] names)
    {
        try
        {
            var folder = Directory.CreateDirectory(Path.Combine(Folder, "Backups", into)).FullName;
            foreach (var name in names.Where(n => File.Exists(PathTo(n))))
            {
                var stem = Path.GetFileNameWithoutExtension(name);
                var kept = Directory.GetFiles(folder, stem + ".*.json").Order(StringComparer.Ordinal).ToList();
                if (kept.Count > 0 && File.ReadAllBytes(kept[^1]).AsSpan().SequenceEqual(File.ReadAllBytes(PathTo(name)))) continue;
                File.Copy(PathTo(name), Path.Combine(folder, $"{stem}.{DateTime.UtcNow:yyyyMMdd-HHmmss-fffffff}.json"));
                foreach (var old in kept.SkipLast(29)) File.Delete(old);
            }
            return true;
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { return false; }
    }

    private string Backup(string name) => Path.Combine(Folder, "Backups", "latest", name);

    /// Swift's JSONEncoder writes a date as seconds since 2001.
    private sealed class AppleDate : JsonConverter<DateTimeOffset>
    {
        private static readonly DateTimeOffset Start = new(2001, 1, 1, 0, 0, 0, TimeSpan.Zero);
        public override DateTimeOffset Read(ref Utf8JsonReader reader, Type type, JsonSerializerOptions options) => Start.AddSeconds(reader.GetDouble());
        public override void Write(Utf8JsonWriter writer, DateTimeOffset value, JsonSerializerOptions options) => writer.WriteNumberValue((value - Start).TotalSeconds);
    }

    private sealed class UpperGuid : JsonConverter<Guid>
    {
        public override Guid Read(ref Utf8JsonReader reader, Type type, JsonSerializerOptions options) => Guid.Parse(reader.GetString()!);
        public override void Write(Utf8JsonWriter writer, Guid value, JsonSerializerOptions options) => writer.WriteStringValue(value.ToString().ToUpperInvariant());
    }
}
