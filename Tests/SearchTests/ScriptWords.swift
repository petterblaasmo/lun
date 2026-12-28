import Foundation

/// What a script is made of, for comparing one with itself after its comments
/// went: every name, number and sign, each string and regular expression with
/// all that is in it, and a mark where one line ends and the next begins (a
/// statement can end there). Comments and other blanks are left out.
enum ScriptWords {
    static func of(_ source: String) -> [String] {
        let s = Array(source.utf8)
        var words: [String] = [], at = 0
        /// The last word that isn't a line's end.
        var last = ""
        func byte(_ i: Int) -> UInt8 { i < s.count ? s[i] : 0 }
        func take(to end: Int) {
            last = String(decoding: s[at..<min(end, s.count)], as: UTF8.self)
            words.append(last)
            at = end
        }
        while at < s.count {
            switch s[at] {
            case UInt8(ascii: " "), UInt8(ascii: "\t"), UInt8(ascii: "\r"):
                at += 1
            case UInt8(ascii: "\n"):
                if words.last != "\n" { words.append("\n") }
                at += 1
            case UInt8(ascii: "/") where byte(at + 1) == UInt8(ascii: "/"):
                while at < s.count, s[at] != UInt8(ascii: "\n") { at += 1 }
            case UInt8(ascii: "/") where byte(at + 1) == UInt8(ascii: "*"):
                at += 2
                while at < s.count, !(s[at] == UInt8(ascii: "*") && byte(at + 1) == UInt8(ascii: "/")) { at += 1 }
                at += 2
            case UInt8(ascii: "\""), UInt8(ascii: "'"):
                take(to: string(s, at))
            case UInt8(ascii: "`"):
                take(to: template(s, at))
            case UInt8(ascii: "/") where startsExpression(last):
                take(to: expression(s, at))
            case let c where isLetter(c):
                var end = at
                while end < s.count, isLetter(s[end]) { end += 1 }
                take(to: end)
            default:
                take(to: at + 1)
            }
        }
        return words
    }

    private static func isLetter(_ c: UInt8) -> Bool {
        c >= 0x80 || c == UInt8(ascii: "_") || c == UInt8(ascii: "$")
            || (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(c)
            || (UInt8(ascii: "a")...UInt8(ascii: "z")).contains(c | 0x20)
    }

    /// Whether a slash after `word` opens a regular expression rather than
    /// divides by something.
    private static func startsExpression(_ word: String) -> Bool {
        word.isEmpty || "(,=:[!&|?{};+-*%~^<>".contains(word)
            || ["return", "typeof", "case", "in", "of", "delete", "void", "throw", "new", "else", "do"].contains(word)
    }

    private static func string(_ s: [UInt8], _ start: Int) -> Int {
        var i = start + 1
        while i < s.count, s[i] != s[start] { i += s[i] == UInt8(ascii: "\\") ? 2 : 1 }
        return i + 1
    }

    private static func expression(_ s: [UInt8], _ start: Int) -> Int {
        var i = start + 1, listed = false
        while i < s.count, listed || s[i] != UInt8(ascii: "/") {
            switch s[i] {
            case UInt8(ascii: "\\"): i += 1
            case UInt8(ascii: "["): listed = true
            case UInt8(ascii: "]"): listed = false
            default: break
            }
            i += 1
        }
        return i + 1
    }

    /// With what is in its `${}`, a string or another template there too.
    private static func template(_ s: [UInt8], _ start: Int) -> Int {
        var i = start + 1, depth = 0
        while i < s.count {
            switch s[i] {
            case UInt8(ascii: "\\"): i += 2
            case UInt8(ascii: "`"):
                if depth == 0 { return i + 1 }
                i = template(s, i)
            case UInt8(ascii: "\"") where depth > 0, UInt8(ascii: "'") where depth > 0:
                i = string(s, i)
            case UInt8(ascii: "$") where i + 1 < s.count && s[i + 1] == UInt8(ascii: "{"):
                depth += 1
                i += 2
            case UInt8(ascii: "{") where depth > 0: depth += 1; i += 1
            case UInt8(ascii: "}") where depth > 0: depth -= 1; i += 1
            default: i += 1
            }
        }
        return i
    }
}
