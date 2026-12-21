// The arithmetic of Apple Passwords' pairing (ApplePasswordsProtocol.swift
// in Search): numbers as big as SRP's 3072-bit group needs, and powers
// modulo one.
//
// A module of its own so that it is compiled optimised in every build
// (Package.swift). Unoptimised, a power takes a second where it takes eight
// milliseconds, and the tests that pair took five and a half minutes of
// every CI run.

/// An unsigned number as big as SRP needs, in 32-bit limbs, least
/// significant first. Only the few operations the handshake uses.
public struct SRPNumber: Equatable {
    /// No high zero limbs: zero is the empty array.
    public private(set) var limbs: [UInt32]

    public init(limbs: [UInt32]) {
        var limbs = limbs
        while limbs.last == 0 { limbs.removeLast() }
        self.limbs = limbs
    }

    public init(_ value: UInt32) { self.init(limbs: [value]) }

    /// From big-endian bytes, as on the wire.
    public init<Bytes: Collection>(bytes: Bytes) where Bytes.Element == UInt8 {
        var limbs: [UInt32] = []
        limbs.reserveCapacity(bytes.count / 4 + 1)
        var limb: UInt32 = 0
        var shift: UInt32 = 0
        for byte in bytes.reversed() {
            limb |= UInt32(byte) << shift
            shift += 8
            if shift == 32 {
                limbs.append(limb)
                limb = 0
                shift = 0
            }
        }
        if shift > 0 { limbs.append(limb) }
        self.init(limbs: limbs)
    }

    public var isZero: Bool { limbs.isEmpty }

    /// Big-endian, no leading zero bytes (a zero is one zero byte), the way
    /// Apple's extension writes a number it hashes.
    public var bytes: [UInt8] {
        var out: [UInt8] = []
        out.reserveCapacity(limbs.count * 4)
        for limb in limbs.reversed() {
            out.append(UInt8(truncatingIfNeeded: limb >> 24))
            out.append(UInt8(truncatingIfNeeded: limb >> 16))
            out.append(UInt8(truncatingIfNeeded: limb >> 8))
            out.append(UInt8(truncatingIfNeeded: limb))
        }
        let first = out.firstIndex { $0 != 0 } ?? max(0, out.count - 1)
        return out.isEmpty ? [0] : Array(out[first...])
    }

    /// Big-endian, left-padded with zeros to `length` bytes.
    public func padded(_ length: Int) -> [UInt8] {
        let raw = bytes
        guard raw.count < length else { return Array(raw.suffix(length)) }
        return [UInt8](repeating: 0, count: length - raw.count) + raw
    }

    public var bitLength: Int {
        guard let top = limbs.last else { return 0 }
        return (limbs.count - 1) * 32 + (32 - top.leadingZeroBitCount)
    }

    public func bit(_ index: Int) -> Bool {
        let limb = index / 32
        guard limb < limbs.count else { return false }
        return (limbs[limb] >> UInt32(index % 32)) & 1 == 1
    }

    public static func compare(_ a: SRPNumber, _ b: SRPNumber) -> Int {
        if a.limbs.count != b.limbs.count { return a.limbs.count < b.limbs.count ? -1 : 1 }
        for i in stride(from: a.limbs.count - 1, through: 0, by: -1) where a.limbs[i] != b.limbs[i] {
            return a.limbs[i] < b.limbs[i] ? -1 : 1
        }
        return 0
    }

    public static func < (a: SRPNumber, b: SRPNumber) -> Bool { compare(a, b) < 0 }

    public static func + (a: SRPNumber, b: SRPNumber) -> SRPNumber {
        let count = max(a.limbs.count, b.limbs.count)
        var out = [UInt32](repeating: 0, count: count + 1)
        var carry: UInt64 = 0
        for i in 0..<count {
            let sum = UInt64(i < a.limbs.count ? a.limbs[i] : 0) + UInt64(i < b.limbs.count ? b.limbs[i] : 0) + carry
            out[i] = UInt32(truncatingIfNeeded: sum)
            carry = sum >> 32
        }
        out[count] = UInt32(carry)
        return SRPNumber(limbs: out)
    }

    /// a − b, for a ≥ b only.
    public static func - (a: SRPNumber, b: SRPNumber) -> SRPNumber {
        precondition(compare(a, b) >= 0, "SRPNumber: negative difference")
        var out = a.limbs
        var borrow: Int64 = 0
        for i in 0..<out.count {
            var diff = Int64(out[i]) - Int64(i < b.limbs.count ? b.limbs[i] : 0) - borrow
            borrow = diff < 0 ? 1 : 0
            if diff < 0 { diff += 1 << 32 }
            out[i] = UInt32(diff)
        }
        return SRPNumber(limbs: out)
    }

    public static func * (a: SRPNumber, b: SRPNumber) -> SRPNumber {
        guard !a.isZero, !b.isZero else { return SRPNumber(limbs: []) }
        var out = [UInt32](repeating: 0, count: a.limbs.count + b.limbs.count)
        for i in 0..<a.limbs.count {
            var carry: UInt64 = 0
            let x = UInt64(a.limbs[i])
            for j in 0..<b.limbs.count {
                let t = UInt64(out[i + j]) + x * UInt64(b.limbs[j]) + carry
                out[i + j] = UInt32(truncatingIfNeeded: t)
                carry = t >> 32
            }
            out[i + b.limbs.count] = UInt32(carry)
        }
        return SRPNumber(limbs: out)
    }
}

/// Multiplication and powers modulo one odd number, in Montgomery form, so
/// no long division is ever needed. Every input must already be below the
/// modulus.
public struct SRPModulus {
    public let n: SRPNumber
    private let size: Int
    private let inverse: UInt32
    private let r2: [UInt32]

    public init(_ n: SRPNumber) {
        precondition(n.bit(0), "SRPModulus: the modulus must be odd")
        self.n = n
        size = n.limbs.count
        // −n⁻¹ mod 2³², by Newton's iteration.
        var inv: UInt32 = 1
        for _ in 0..<5 { inv = inv &* (2 &- n.limbs[0] &* inv) }
        inverse = 0 &- inv
        // R² mod n, R = 2^(32·size), by doubling 1 that many times.
        var x = SRPNumber(1)
        for _ in 0..<(64 * size) {
            x = x + x
            if SRPNumber.compare(x, n) >= 0 { x = x - n }
        }
        r2 = Self.fixed(x, size)
    }

    private static func fixed(_ x: SRPNumber, _ size: Int) -> [UInt32] {
        var limbs = x.limbs
        limbs += [UInt32](repeating: 0, count: max(0, size - limbs.count))
        return limbs
    }

    /// a·b·R⁻¹ mod n (CIOS).
    private func product(_ a: [UInt32], _ b: [UInt32]) -> [UInt32] {
        let s = size
        var t = [UInt32](repeating: 0, count: s + 2)
        n.limbs.withUnsafeBufferPointer { n in
            a.withUnsafeBufferPointer { a in
                b.withUnsafeBufferPointer { b in
                    t.withUnsafeMutableBufferPointer { t in
                        for i in 0..<s {
                            var carry: UInt64 = 0
                            let bi = UInt64(b[i])
                            for j in 0..<s {
                                let x = UInt64(t[j]) + UInt64(a[j]) * bi + carry
                                t[j] = UInt32(truncatingIfNeeded: x)
                                carry = x >> 32
                            }
                            var x = UInt64(t[s]) + carry
                            t[s] = UInt32(truncatingIfNeeded: x)
                            t[s + 1] = UInt32(x >> 32)
                            let m = UInt64(t[0] &* inverse)
                            x = UInt64(t[0]) + m * UInt64(n[0])
                            carry = x >> 32
                            for j in 1..<s {
                                x = UInt64(t[j]) + m * UInt64(n[j]) + carry
                                t[j - 1] = UInt32(truncatingIfNeeded: x)
                                carry = x >> 32
                            }
                            x = UInt64(t[s]) + carry
                            t[s - 1] = UInt32(truncatingIfNeeded: x)
                            t[s] = t[s + 1] &+ UInt32(x >> 32)
                        }
                    }
                }
            }
        }
        var out = SRPNumber(limbs: Array(t[0...s]))
        if SRPNumber.compare(out, n) >= 0 { out = out - n }
        return Self.fixed(out, s)
    }

    private func into(_ x: SRPNumber) -> [UInt32] {
        precondition(SRPNumber.compare(x, n) < 0, "SRPModulus: input not reduced")
        return product(Self.fixed(x, size), r2)
    }

    private func out(_ x: [UInt32]) -> SRPNumber {
        var one = [UInt32](repeating: 0, count: size)
        one[0] = 1
        return SRPNumber(limbs: product(x, one))
    }

    public func multiply(_ a: SRPNumber, _ b: SRPNumber) -> SRPNumber {
        out(product(into(a), into(b)))
    }

    /// base^exponent mod n; the exponent may be any size.
    public func power(_ base: SRPNumber, _ exponent: SRPNumber) -> SRPNumber {
        let b = into(base)
        var r = into(SRPNumber(1))
        let bits = exponent.bitLength
        guard bits > 0 else { return SRPNumber(1) }
        for i in stride(from: bits - 1, through: 0, by: -1) {
            r = product(r, r)
            if exponent.bit(i) { r = product(r, b) }
        }
        return out(r)
    }

    /// a − b mod n, both below n.
    public func subtract(_ a: SRPNumber, _ b: SRPNumber) -> SRPNumber {
        SRPNumber.compare(a, b) >= 0 ? a - b : (a + n) - b
    }
}
