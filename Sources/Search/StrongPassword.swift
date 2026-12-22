import CryptoKit
import Foundation

/// The box for a new password the caret is in, and what the page asks of one.
struct NewPasswordBox: Equatable {
    /// The page script's name for the box and the one that repeats it.
    let id: String
    /// The box's `passwordrules`, as Safari and Chrome read it.
    var rules: String? = nil
    var minLength: Int? = nil
    var maxLength: Int? = nil
}

/// A password made up for a new-password box (#1661), from the system's
/// cryptographic randomness, within what the page says it takes.
enum StrongPassword {
    /// `passwordrules`: "minlength: 12; maxlength: 20; required: lower;
    /// required: upper, digit; allowed: [-_]; max-consecutive: 2".
    struct Rules: Equatable {
        /// One character at least from each of these.
        var required: [Set<Character>] = []
        var allowed: Set<Character> = []
        var minLength = 0
        var maxLength = Int.max
        var maxConsecutive = Int.max

        init(_ text: String = "") {
            for rule in Self.split(text, at: ";") {
                guard let colon = rule.firstIndex(of: ":") else { continue }
                let name = rule[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
                let value = rule[rule.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                switch name {
                case "required":
                    let set = Self.characters(value)
                    if !set.isEmpty { required.append(set) }
                case "allowed": allowed.formUnion(Self.characters(value))
                case "minlength": if let n = Self.count(value) { minLength = max(minLength, n) }
                case "maxlength": if let n = Self.count(value) { maxLength = min(maxLength, n) }
                case "max-consecutive": if let n = Self.count(value) { maxConsecutive = min(maxConsecutive, n) }
                default: break
                }
            }
        }

        private static func count(_ text: String) -> Int? { Int(text).flatMap { $0 > 0 ? $0 : nil } }

        /// Split at `mark`, but not inside a [class]. The class ends at its
        /// first "]", or at the next one if two stand together: a "]" of
        /// its own can only be the last thing in it.
        private static func split(_ text: String, at mark: Character) -> [String] {
            var parts = [""], inside = false
            let all = Array(text)
            for (i, c) in all.enumerated() {
                if c == "[" { inside = true }
                if c == "]", !(i + 1 < all.count && all[i + 1] == "]") { inside = false }
                if c == mark, !inside { parts.append("") } else { parts[parts.count - 1].append(c) }
            }
            return parts
        }

        private static func characters(_ text: String) -> Set<Character> {
            split(text, at: ",").reduce(into: []) { out, part in
                let part = part.trimmingCharacters(in: .whitespaces)
                if part.hasPrefix("["), part.hasSuffix("]"), part.count > 2 {
                    out.formUnion(part.dropFirst().dropLast().filter { StrongPassword.printable.contains($0) })
                    return
                }
                switch part.lowercased() {
                case "upper": out.formUnion(StrongPassword.upper)
                case "lower": out.formUnion(StrongPassword.lower)
                case "digit": out.formUnion(StrongPassword.digit)
                case "special": out.formUnion(StrongPassword.special)
                case "ascii-printable", "unicode": out.formUnion(StrongPassword.printable)
                default: break
                }
            }
        }
    }

    static let upper = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZ")
    static let lower = Set("abcdefghijklmnopqrstuvwxyz")
    static let digit = Set("0123456789")
    /// Without the space: at either end of a password, sites trim it.
    static let special = Set("-~!@#$%^&*_+=`|(){}[:;\"'<>,.?]/\\")
    static let printable = upper.union(lower).union(digit).union(special)
    /// Taken for one another when read off a screen: left out where the rest
    /// is enough.
    private static let alike = Set("lIO01")

    /// As long as Safari's.
    static let usual = 20
    /// Under this many bits it isn't strong, and none is offered: a box that
    /// takes eight digits is better left to you.
    static let leastBits = 45.0

    /// What to put in `box`, best first; none when it takes nothing strong.
    /// A page's own `pattern` is known to the page alone, which takes the
    /// first that fits: one in Safari's shape, one of letters and digits,
    /// one with punctuation too. A page that spells its rules out gets
    /// just those.
    static func candidates(for box: NewPasswordBox) -> [String] {
        var random = SystemBytes()
        return candidates(for: box, using: &random)
    }

    static func candidates(for box: NewPasswordBox, using random: inout some RandomNumberGenerator) -> [String] {
        let rules = Rules(box.rules ?? "")
        let least = max(rules.minLength, box.minLength ?? 0)
        let most = min(rules.maxLength, box.maxLength.flatMap { $0 > 0 ? $0 : nil } ?? .max)
        guard least <= most, least <= 128 else { return [] }
        let length = min(max(usual, least), most)
        guard rules.required.isEmpty, rules.allowed.isEmpty else {
            return [make(length, required: rules.required, allowed: rules.allowed, run: rules.maxConsecutive, &random)].compactMap { $0 }
        }
        let plain = [upper, lower, digit]
        var out: [String?] = []
        if length == usual, let letters = make(18, required: plain, run: rules.maxConsecutive, &random) {
            let all = Array(letters)
            out.append([all[0..<6], all[6..<12], all[12..<18]].map { String($0) }.joined(separator: "-"))
        }
        out.append(make(length, required: plain, run: rules.maxConsecutive, &random))
        out.append(make(length, required: plain + [Set("!@#$%*")], run: rules.maxConsecutive, &random))
        return out.compactMap { $0 }
    }

    private static func make(_ length: Int, required: [Set<Character>], allowed: Set<Character> = [], run: Int,
                             _ random: inout some RandomNumberGenerator) -> String? {
        func clear(_ set: Set<Character>) -> Set<Character> {
            let rest = set.subtracting(alike)
            return rest.isEmpty ? set : rest
        }
        // In an order of their own, so what is drawn depends on the
        // randomness alone.
        let must = required.map { clear($0).sorted() }
        let any = clear(required.reduce(allowed) { $0.union($1) }).sorted()
        guard !any.isEmpty, must.count <= length, Double(length) * log2(Double(any.count)) >= leastBits else { return nil }
        // Runs too long are drawn again rather than mended, which would
        // favour some passwords; a rule nothing can meet gives up.
        for _ in 0..<200 {
            var drawn = must.map { $0.randomElement(using: &random)! }
            while drawn.count < length { drawn.append(any.randomElement(using: &random)!) }
            drawn.shuffle(using: &random)
            if longestRun(drawn) <= run { return String(drawn) }
        }
        return nil
    }

    static func longestRun(_ text: [Character]) -> Int {
        var longest = 0, now = 0
        for (i, c) in text.enumerated() {
            now = i > 0 && text[i - 1] == c ? now + 1 : 1
            longest = max(longest, now)
        }
        return longest
    }

    /// The system's cryptographic randomness, as pairing uses it.
    struct SystemBytes: RandomNumberGenerator {
        mutating func next() -> UInt64 {
            SRPClient.secureRandom(8).reduce(0) { $0 << 8 | UInt64($1) }
        }
    }
}

/// A password made up for a page, remembered only well enough to know it
/// when the page sends it, as AppleFill is.
struct MadePassword {
    /// The page's origin it was made for, the only one it is saved for.
    let origin: String
    private let key = SymmetricKey(size: .bits256)
    private let mark: Data

    init(origin: String, password: String) {
        self.origin = origin
        mark = Data(HMAC<SHA256>.authenticationCode(for: Data(password.utf8), using: key))
    }

    func matches(origin: String?, password: String) -> Bool {
        origin == self.origin
            && HMAC<SHA256>.isValidAuthenticationCode(mark, authenticating: Data(password.utf8), using: key)
    }
}
