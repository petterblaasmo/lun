import Foundation

/// SVG's feTurbulence, as the Filter Effects spec writes it out in C: the
/// same lattice from the same seed, so Riso's grain, the brushed metal and
/// the chalk come out as the gallery's browser drew them, not merely alike.
/// Fractal noise only, no stitching: the gallery uses nothing else.
struct Turbulence {
    private static let size = 0x100
    private static let mask = 0xFF
    private static let perlinN = 0x1000

    private var lattice = [Int](repeating: 0, count: 0x100 + 0x100 + 2)
    /// Four channels' gradients, each `lattice.count` pairs, flattened.
    private var gradient = [Double](repeating: 0, count: 4 * (0x100 + 0x100 + 2) * 2)

    let baseX: Double
    let baseY: Double
    let octaves: Int

    init(seed: Int, baseX: Double, baseY: Double, octaves: Int) {
        self.baseX = baseX
        self.baseY = baseY
        self.octaves = octaves
        let size = Self.size, count = size + size + 2
        let m = 2_147_483_647, a = 16807, q = 127_773, r = 2836
        var s = seed
        if s <= 0 { s = -(s % (m - 1)) + 1 }
        if s > m - 1 { s = m - 1 }
        func random() -> Int {
            var result = a * (s % q) - r * (s / q)
            if result <= 0 { result += m }
            s = result
            return result
        }
        func at(_ k: Int, _ i: Int, _ j: Int) -> Int { (k * count + i) * 2 + j }
        var i = 0
        for k in 0..<4 {
            i = 0
            while i < size {
                lattice[i] = i
                for j in 0..<2 {
                    gradient[at(k, i, j)] = Double((random() % (size + size)) - size) / Double(size)
                }
                let x = gradient[at(k, i, 0)], y = gradient[at(k, i, 1)]
                let length = (x * x + y * y).squareRoot()
                gradient[at(k, i, 0)] = x / length
                gradient[at(k, i, 1)] = y / length
                i += 1
            }
        }
        i -= 1
        while i > 0 {
            let kept = lattice[i]
            let j = random() % size
            lattice[i] = lattice[j]
            lattice[j] = kept
            i -= 1
        }
        for i in 0..<(size + 2) {
            lattice[size + i] = lattice[i]
            for k in 0..<4 {
                for j in 0..<2 { gradient[at(k, size + i, j)] = gradient[at(k, i, j)] }
            }
        }
    }

    private func noise(_ channel: Int, _ x: Double, _ y: Double) -> Double {
        let count = Self.size + Self.size + 2
        var t = x + Double(Self.perlinN)
        let bx0 = Int(t) & Self.mask, bx1 = (bx0 + 1) & Self.mask
        let rx0 = t - Double(Int(t)), rx1 = rx0 - 1
        t = y + Double(Self.perlinN)
        let by0 = Int(t) & Self.mask, by1 = (by0 + 1) & Self.mask
        let ry0 = t - Double(Int(t)), ry1 = ry0 - 1
        let i = lattice[bx0], j = lattice[bx1]
        let b00 = lattice[i + by0], b10 = lattice[j + by0], b01 = lattice[i + by1], b11 = lattice[j + by1]
        let sx = rx0 * rx0 * (3 - 2 * rx0), sy = ry0 * ry0 * (3 - 2 * ry0)
        func dot(_ b: Int, _ rx: Double, _ ry: Double) -> Double {
            let at = (channel * count + b) * 2
            return rx * gradient[at] + ry * gradient[at + 1]
        }
        let a = dot(b00, rx0, ry0) + sx * (dot(b10, rx1, ry0) - dot(b00, rx0, ry0))
        let b = dot(b01, rx0, ry1) + sx * (dot(b11, rx1, ry1) - dot(b01, rx0, ry1))
        return a + sy * (b - a)
    }

    /// The channel's value at a point of user space, 0…1, as fractalNoise
    /// gives it: the octaves summed, then (sum + 1) / 2.
    func value(_ channel: Int, x: Double, y: Double) -> Double {
        var sum = 0.0, ratio = 1.0
        var vx = x * baseX, vy = y * baseY
        for _ in 0..<octaves {
            sum += noise(channel, vx, vy) / ratio
            vx *= 2; vy *= 2; ratio *= 2
        }
        return min(max((sum + 1) / 2, 0), 1)
    }
}
