import Foundation

/// A script of Lun's own as it goes into a page: without the lines that are
/// only a comment, and without the blanks a line starts with.
///
/// A script that goes into every page goes into every frame of it too, an
/// ad's frame included, and WebKit keeps and reads all of it: a third of what
/// a page was given was comments and indentation. And WebKit keeps a string
/// at one byte a letter only while every letter fits in one (Latin-1): a
/// single dash or arrow, nearly always in a comment, doubled the whole
/// script.
///
/// Only whole lines whose first letters are `//`, and leading blanks. The
/// line breaks stay, so a statement that ends with its line still does, and
/// an error still names the right line. It reads no JavaScript, so a string
/// in backticks that runs over several lines would lose what its lines start
/// with: none of Lun's scripts has one, and LightScriptTests holds them to
/// it. Text from outside that a script carries, a person's CSS for one, goes
/// in as a string on one line (SiteStyles.literal), which nothing is taken
/// from. Never for a script that isn't Lun's own: one of the person's, or a
/// library, whose comments can be its licence.
enum LightScript {
    nonisolated static func of(_ source: String) -> String {
        var source = source
        return source.withUTF8 { letters in
            guard let start = letters.baseAddress else { return "" }
            let count = letters.count
            return String(unsafeUninitializedCapacity: count) { to in
                guard let out = to.baseAddress else { return 0 }
                var at = 0, written = 0
                while at < count {
                    while at < count, start[at] == UInt8(ascii: " ") || start[at] == UInt8(ascii: "\t") { at += 1 }
                    var end = at
                    while end < count, start[end] != UInt8(ascii: "\n") { end += 1 }
                    let comment = end - at >= 2 && start[at] == UInt8(ascii: "/") && start[at + 1] == UInt8(ascii: "/")
                    // With its line break, which stays either way.
                    let from = comment ? end : at, upTo = min(end + 1, count)
                    (out + written).initialize(from: start + from, count: upTo - from)
                    written += upTo - from
                    at = upTo
                }
                return written
            }
        }
    }
}
