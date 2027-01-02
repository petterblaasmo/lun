using System.Buffers.Binary;
using System.IO.Compression;
using System.Security.Cryptography;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace LunTest;

/// Gets an extension from the Chrome Web Store and lays it out as the folder
/// WebView2 wants. Only the id is checked against the package's key here; the
/// real app has to check the signature too, as the Mac app's Crx.swift does.
internal static class Store
{
    private static readonly HttpClient Web = new();

    public static async Task<string> Fetch(string id, string chromiumVersion)
    {
        var folder = Paths.In("extensions", id);
        if (File.Exists(Path.Combine(folder, "manifest.json"))) return folder;

        var data = await Web.GetByteArrayAsync("https://clients2.google.com/service/update2/crx?response=redirect"
            + $"&prodversion={chromiumVersion}&acceptformat=crx3&x=id%3D{id}%26installsource%3Dondemand%26uc");
        if (data.Length < 12 || data[0] != 'C' || data[1] != 'r' || data[2] != '2' || data[3] != '4')
            throw new InvalidDataException($"{id}: not an extension package ({data.Length} bytes)");
        var header = BinaryPrimitives.ReadInt32LittleEndian(data.AsSpan(8));
        var key = Keys(data.AsSpan(12, header)).FirstOrDefault(k => IdOf(k) == id)
            ?? throw new InvalidDataException($"{id}: no key in the package gives this id");

        var unpacking = folder + ".new";
        if (Directory.Exists(unpacking)) Directory.Delete(unpacking, recursive: true);
        using (var zip = new ZipArchive(new MemoryStream(data, 12 + header, data.Length - 12 - header)))
            zip.ExtractToDirectory(unpacking);
        // The store's own signatures: an unpacked folder may not have them.
        var metadata = Path.Combine(unpacking, "_metadata");
        if (Directory.Exists(metadata)) Directory.Delete(metadata, recursive: true);

        // With its key in the manifest the extension keeps its id from the
        // store, which its own servers and desktop apps know it by.
        var path = Path.Combine(unpacking, "manifest.json");
        var manifest = JsonNode.Parse(File.ReadAllText(path), documentOptions: new() { CommentHandling = JsonCommentHandling.Skip, AllowTrailingCommas = true })!.AsObject();
        manifest["key"] = Convert.ToBase64String(key);
        File.WriteAllText(path, manifest.ToJsonString());
        Directory.Move(unpacking, folder);
        return folder;
    }

    /// The page behind the extension's button, and its name and picture.
    public static (string Name, string? Popup, string? Icon) Describe(string folder)
    {
        var manifest = JsonNode.Parse(File.ReadAllText(Path.Combine(folder, "manifest.json")))!;
        var action = manifest["action"] ?? manifest["browser_action"];
        var icons = (action?["default_icon"] as JsonObject) ?? manifest["icons"] as JsonObject;
        var icon = icons?.OrderBy(i => Math.Abs(int.Parse(i.Key) - 32)).FirstOrDefault().Value?.GetValue<string>();
        return (manifest["name"]!.GetValue<string>(), action?["default_popup"]?.GetValue<string>(),
            icon is null ? null : Path.Combine(folder, icon.TrimStart('/').Replace('/', '\\')));
    }

    private static string IdOf(byte[] key) =>
        string.Concat(SHA256.HashData(key).Take(16).SelectMany(b => new[] { (char)('a' + (b >> 4)), (char)('a' + (b & 15)) }));

    /// The public keys in a CRX3 header: field 1 of each proof in fields 2 and 3.
    private static List<byte[]> Keys(ReadOnlySpan<byte> header)
    {
        List<byte[]> keys = [];
        foreach (var (field, proof) in Fields(header))
            if (field is 2 or 3)
                foreach (var (inner, value) in Fields(proof))
                    if (inner == 1) keys.Add(value);
        return keys;
    }

    private static List<(int, byte[])> Fields(ReadOnlySpan<byte> data)
    {
        List<(int, byte[])> fields = [];
        var at = 0;
        while (at < data.Length)
        {
            var tag = Number(data, ref at);
            if ((tag & 7) != 2) break; // everything in the header is bytes
            var length = Number(data, ref at);
            fields.Add((tag >> 3, data.Slice(at, length).ToArray()));
            at += length;
        }
        return fields;
    }

    private static int Number(ReadOnlySpan<byte> data, ref int at)
    {
        int value = 0, shift = 0;
        while (true)
        {
            var b = data[at++];
            value |= (b & 127) << shift;
            if (b < 128) return value;
            shift += 7;
        }
    }
}
