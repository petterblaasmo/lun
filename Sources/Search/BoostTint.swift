/* This Source Code Form is subject to the terms of the Mozilla Public
 * License, v. 2.0. If a copy of the MPL was not distributed with this
 * file, You can obtain one at http://mozilla.org/MPL/2.0/. */

// Ported from Zen browser (https://github.com/zen-browser/desktop, MPL-2.0),
// src/zen/boosts/nsZenBoostsColorFilter.cpp: srgbToLinear, linearToSrgb,
// fastCbrt, zenPrecomputeAccent, zenRotateAccent and zenFilterColorChannel;
// and src/zen/boosts/ZenBoostsManager.sys.mjs: sanitizeSharedCSS,
// isSafeSharedSelector and isValidSharedDomain. This file stays under the
// MPL-2.0 as Zen's is; the rest of Lun is MIT (see THIRD_PARTY_NOTICES.md).
//
// Zen recolours every colour as Gecko paints it. WebKit has no such hook,
// so the same maths runs twice here: in Swift, colour by colour, for the
// panel and the tests; and as CSS, written once into custom properties on
// the page's root, which every recoloured colour on the page refers to
// through relative colour syntax (BoostColours.swift). A drag changes only
// those properties.

import Foundation

enum ZenTint {
    /// Swift's, not the floating window's (Float.swift).
    typealias Number = Swift.Float

    /// An accent in Oklab, with the strength Zen keeps in its alpha.
    struct Accent: Equatable {
        var L: Number
        var a: Number
        var b: Number
        /// 0 to 1: how far a colour is taken toward the accent.
        var strength: Number
    }

    static func srgbToLinear(_ c: Number) -> Number {
        c <= 0.04045 ? c * (1 / 12.92) : pow((c + 0.055) * (1 / 1.055), 2.4)
    }

    static func linearToSrgb(_ value: Number) -> Number {
        let c = max(0, value)
        return c <= 0.0031308 ? 12.92 * c : 1.055 * pow(c, 1 / 2.4) - 0.055
    }

    /// Zen's cube root: a bit-level first guess and two Newton steps, kept
    /// so a colour comes out to the byte as Zen's does.
    static func fastCbrt(_ x: Number) -> Number {
        if x == 0 { return 0 }
        let a = abs(x)
        let i = a.bitPattern / 3 + 0x2a50_4a2e
        var y = Number(bitPattern: i)
        y = (2 * y + a / (y * y)) * (1 / 3)
        y = (2 * y + a / (y * y)) * (1 / 3)
        return x < 0 ? -y : y
    }

    private static func oklab(_ red: UInt8, _ green: UInt8, _ blue: UInt8) -> (Number, Number, Number) {
        let lr = srgbToLinear(Number(red) / 255), lg = srgbToLinear(Number(green) / 255), lb = srgbToLinear(Number(blue) / 255)
        let l = fastCbrt(0.4122214708 * lr + 0.5363325363 * lg + 0.0514459929 * lb)
        let m = fastCbrt(0.2119034982 * lr + 0.6806995451 * lg + 0.1073969566 * lb)
        let s = fastCbrt(0.0883024619 * lr + 0.2817188376 * lg + 0.6299787005 * lb)
        return (0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
                1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
                0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s)
    }

    /// zenPrecomputeAccent: an sRGB accent and its strength (Zen's alpha,
    /// 0 to 255) in Oklab.
    static func accent(red: UInt8, green: UInt8, blue: UInt8, strength: UInt8) -> Accent {
        let (L, a, b) = oklab(red, green, blue)
        return Accent(L: L, a: a, b: b, strength: Number(strength) / 255)
    }

    /// zenRotateAccent: the same accent with its hue turned in the a/b plane.
    static func rotate(_ base: Accent, by degrees: Number) -> Accent {
        let angle = degrees * .pi / 180
        let c = cos(angle), s = sin(angle)
        return Accent(L: base.L, a: base.a * c - base.b * s, b: base.a * s + base.b * c, strength: base.strength)
    }

    /// zenFilterColorChannel: one colour taken toward `dark` if it is dark,
    /// toward `light` if it is light, with a smooth crossfade between, as far
    /// as the strength says; its own lightness mostly kept, its alpha whole.
    static func filter(red: UInt8, green: UInt8, blue: UInt8, alpha: UInt8,
                       dark: Accent, light: Accent) -> (UInt8, UInt8, UInt8, UInt8) {
        if alpha == 0 { return (red, green, blue, alpha) }
        // Zen reads the strength from the accent's own alpha byte.
        let blend = (dark.strength * 255).rounded() / 255
        let (origL, origA, origB) = oklab(red, green, blue)

        let pivot: Number = 0.5
        let halfWidth = min(max(0.5 - blend * 0.45, 0.05), 0.5)
        var t = min(max((origL - (pivot - halfWidth)) / (2 * halfWidth), 0), 1)
        t = t * t * (3 - 2 * t)

        let selA = dark.a + (light.a - dark.a) * t
        let selB = dark.b + (light.b - dark.b) * t
        let selL = dark.L + (light.L - dark.L) * t
        let selStrength = dark.strength + (light.strength - dark.strength) * t

        let bA = origA + (selA - origA) * blend
        let bB = origB + (selB - origB) * blend
        let lumDelta = selL - origL
        let fL = origL + lumDelta * (blend * selStrength * 0.5)

        let rot = (lumDelta > 0 ? -1 : 1) * blend * selStrength * 0.25
        let cosR = cos(rot), sinR = sin(rot)
        let fA = bA * cosR - bB * sinR
        let fB = bA * sinR + bB * cosR

        let fl = fL + 0.3963377774 * fA + 0.2158037573 * fB
        let fm = fL - 0.1055613458 * fA - 0.0638541728 * fB
        let fs = fL - 0.0894841775 * fA - 1.2914855480 * fB
        let l3 = fl * fl * fl, m3 = fm * fm * fm, s3 = fs * fs * fs
        let r = 4.0767416621 * l3 - 3.3077115913 * m3 + 0.2309699292 * s3
        let g = -1.2684380046 * l3 + 2.6097574011 * m3 - 0.3413193965 * s3
        let b = -0.0041960863 * l3 - 0.7034186147 * m3 + 1.7076147010 * s3
        func byte(_ c: Number) -> UInt8 { UInt8(min(max(linearToSrgb(c) * 255 + 0.5, 0), 255)) }
        return (byte(r), byte(g), byte(b), alpha)
    }

    // MARK: - the same, as CSS

    /// Custom properties for the page's root that do zenFilterColorChannel
    /// in relative colour syntax: `oklab(from <colour> var(--P-l) var(--P-a)
    /// var(--P-b) / alpha)` is the colour recoloured. The accents are
    /// numbers written in; `l`, `a` and `b` are the colour's own channels,
    /// which the browser fills in where the colour is used, so one set of
    /// properties serves every colour on the page.
    ///
    /// Where Zen turns the hue one way or the other by whether the colour
    /// is lightened or darkened, `sign()` does; a colour whose lightness is
    /// kept exactly turns as one darkened, as in Zen.
    static func properties(dark: Accent, light: Accent, prefix: String) -> String {
        let s = (dark.strength * 255).rounded() / 255
        let halfWidth = min(max(0.5 - s * 0.45, 0.05), 0.5)
        let low = 0.5 - halfWidth, across = 1 / (2 * halfWidth)
        // Both accents are as strong as each other (a rotation keeps it),
        // so Zen's crossfaded strength is the strength.
        let kL = s * s * 0.5, turn = s * s * 0.25
        func n(_ value: Number) -> String {
            let text = String(format: "%.6f", value)
            return text == "-0.000000" ? "0.000000" : text
        }
        let p = "--\(prefix)-"
        return [
            "\(p)x: clamp(0, (l - \(n(low))) * \(n(across)), 1)",
            "\(p)t: (var(\(p)x) * var(\(p)x) * (3 - 2 * var(\(p)x)))",
            "\(p)d: (\(n(dark.L)) + \(n(light.L - dark.L)) * var(\(p)t) - l)",
            "\(p)s: sign(var(\(p)d) - 0.0000001)",
            "\(p)ba: (a * \(n(1 - s)) + \(n(s * dark.a)) + \(n(s * (light.a - dark.a))) * var(\(p)t))",
            "\(p)bb: (b * \(n(1 - s)) + \(n(s * dark.b)) + \(n(s * (light.b - dark.b))) * var(\(p)t))",
            "\(p)l: calc(l + var(\(p)d) * \(n(kL)))",
            "\(p)a: calc(var(\(p)ba) * \(n(cos(turn))) + var(\(p)s) * \(n(sin(turn))) * var(\(p)bb))",
            "\(p)b: calc(var(\(p)bb) * \(n(cos(turn))) - var(\(p)s) * \(n(sin(turn))) * var(\(p)ba))",
        ].joined(separator: "; ")
    }

    // MARK: - a boost from someone else

    /// Everything that could make a page load something, out of CSS that
    /// came from somebody else. Backslashes first, since the CSS parser
    /// reads `u\72l()` as `url()`.
    static func sanitizeSharedCSS(_ css: String) -> String {
        var out = css.replacingOccurrences(of: "\\", with: "")
        out = out.replacingOccurrences(of: #"@import\b[^;{]*;?"#, with: " ", options: [.regularExpression, .caseInsensitive])
        out = out.replacingOccurrences(of: #"\b(?:url|src|image-set|image)\s*\([^)]*\)?"#, with: "none",
                                       options: [.regularExpression, .caseInsensitive])
        return out
    }

    /// Whether a selector from somebody else can go before a rule's block
    /// without adding rules of its own.
    static func isSafeSharedSelector(_ selector: String) -> Bool {
        !selector.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !selector.contains("{") && !selector.contains("}")
    }

    /// A site's name as a shared boost gives it: a host and nothing else.
    static func isValidSharedDomain(_ domain: String) -> Bool {
        guard (1...253).contains(domain.count),
              domain.range(of: #"^[a-z0-9.-]+$"#, options: [.regularExpression, .caseInsensitive]) != nil,
              let url = URL(string: "https://\(domain)/") else { return false }
        return url.host()?.lowercased() == domain.lowercased()
    }
}
