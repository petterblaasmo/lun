using System.Runtime.InteropServices.WindowsRuntime;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;

namespace Lun;

/// The grain in a space's colour: still noise, half lighter and half darker
/// than what is under it (Grain in Sources/Search/SpaceGradient.swift).
internal sealed partial class GrainLayer : Canvas
{
    private const int Side = 128, Tiles = 4;
    private static WriteableBitmap? noise;
    private (double, double, double) laid;

    public GrainLayer() => IsHitTestVisible = false;

    /// One tile of the Mac's noise, several times over, so a window takes few.
    private static WriteableBitmap Noise()
    {
        if (noise is not null) return noise;
        var (seed, tile) = (0x9E3779B9u, new byte[Side * Side * 4]);
        for (var i = 0; i < Side * Side; i++)
        {
            seed ^= seed << 13; seed ^= seed >> 17; seed ^= seed << 5;
            var v = seed / (double)uint.MaxValue * 2 - 1;
            var alpha = (byte)(Math.Min(Math.Abs(v), 1) * 255);
            var ink = v > 0 ? alpha : (byte)0;
            (tile[i * 4], tile[i * 4 + 1], tile[i * 4 + 2], tile[i * 4 + 3]) = (ink, ink, ink, alpha);
        }
        noise = new(Side * Tiles, Side * Tiles);
        using var pixels = noise.PixelBuffer.AsStream();
        for (var y = 0; y < Side * Tiles; y++) for (var t = 0; t < Tiles; t++) pixels.Write(tile, y % Side * Side * 4, Side * 4);
        return noise;
    }

    public void Lay(Space space, bool dark, double width, double height, double scale)
    {
        var amount = Math.Clamp(space.GrainLevel, 0, 1);
        if (amount == 0) { Opacity = 0; return; }
        // Up to 0.3 more of it shows; past that the grains grow too.
        var past = Math.Max(0, amount - 0.3) / 0.7;
        Opacity = (dark ? 0.04 : 0.035) * Wash.At(space.Level).Grain * (past > 0 ? 1 + 3 * past : amount / 0.3);
        var size = Side * Tiles / scale * (1 + 2 * past);
        if (laid == (width, height, size)) return;
        laid = (width, height, size);
        Children.Clear();
        for (double y = 0; y < height; y += size)
            for (double x = 0; x < width; x += size)
            {
                var image = new Image { Source = Noise(), Width = size, Height = size, Stretch = Stretch.Fill };
                SetLeft(image, x);
                SetTop(image, y);
                Children.Add(image);
            }
    }
}
