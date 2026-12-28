import Foundation

// Typos in the address field: a word with a letter wrong, missing or
// swapped still finds what it meant (#762). Only a fallback, ranked below
// exact matches.
//
// Works on bytes because it runs over the whole history on every key, and
// String's own search was several times slower. Only a word with something
// outside ASCII in it is counted letter by letter, for "ø" is two bytes and
// "국" three, and each is one letter to get wrong.

enum Fuzzy {
    /// A word as typed, made ready once for all it is held against.
    struct Word {
        let bytes: [UInt8]
        fileprivate let letters: [Character]
        /// Nothing outside ASCII in it, so its bytes are its letters.
        fileprivate let plain: Bool
        /// The first letter's bytes, written either way an accent can be.
        fileprivate let first: [[UInt8]]
        /// The typos forgiven: one, or two from ten letters. None under four
        /// letters, where a guess is noise. Two from eight let "smootify"
        /// find Spotify, a different site.
        let typos: Int

        init(_ word: some StringProtocol) {
            bytes = Array(word.utf8)
            letters = Array(word)
            plain = bytes.allSatisfy { $0 < 0x80 }
            let letter = String(letters.prefix(1))
            first = plain ? [Array(letter.utf8)]
                : [Array(letter.precomposedStringWithCanonicalMapping.utf8), Array(letter.decomposedStringWithCanonicalMapping.utf8)]
            typos = letters.count < 4 ? 0 : letters.count < 10 ? 1 : 2
        }
    }

    /// 1 if every word is in `text` as typed, 0 if one needed a typo
    /// forgiven, nil if one isn't there. Both are lowercased.
    static func match(_ typed: [Word], in text: String) -> Int? {
        var text = text
        return text.withUTF8 { text in
            var slipped = false
            for word in typed where !contains(text, word.bytes) {
                guard nearly(word, in: text) else { return nil }
                slipped = true
            }
            return slipped ? 0 : 1
        }
    }

    /// Whether a word in `text` starts with `typed`, give or take the typos
    /// it is forgiven.
    static func nearly(_ typed: Word, in text: String) -> Bool {
        var text = text
        return text.withUTF8 { nearly(typed, in: $0) }
    }

    /// "dwn" for downloads: the letters in order, starting with the first.
    static func abbreviates(_ typed: some StringProtocol, _ word: some StringProtocol) -> Bool {
        guard let first = typed.first, word.first == first else { return false }
        var rest = typed.dropFirst()[...]
        for letter in word.dropFirst() where letter == rest.first { rest = rest.dropFirst() }
        return rest.isEmpty
    }

    static func contains(_ text: UnsafeBufferPointer<UInt8>, _ word: [UInt8]) -> Bool {
        word.withUnsafeBytes { memmem(text.baseAddress, text.count, $0.baseAddress, $0.count) != nil }
    }

    /// Whether `word` starts a word of `text`: "api" in "team/api", not "rapid".
    static func startsWord(_ word: [UInt8], in text: UnsafeBufferPointer<UInt8>) -> Bool {
        guard let base = text.baseAddress, !word.isEmpty, text.count >= word.count else { return false }
        let anywhere = !inWord(word[0])
        return word.withUnsafeBytes { word in
            var from = 0
            while from < text.count, let hit = memmem(base + from, text.count - from, word.baseAddress, word.count) {
                let at = UnsafeRawPointer(base).distance(to: hit)
                if anywhere || at == 0 || !inWord(text[at - 1]) { return true }
                from = at + 1
            }
            return false
        }
    }

    /// Letters and digits, and anything outside ASCII.
    private static func inWord(_ byte: UInt8) -> Bool {
        byte >= 0x80 || (byte >= 0x30 && byte <= 0x39) || (byte >= 0x61 && byte <= 0x7A)
    }

    private static func nearly(_ typed: Word, in text: UnsafeBufferPointer<UInt8>) -> Bool {
        guard typed.typos > 0 else { return false }
        let shortest = typed.letters.count - typed.typos
        var start = 0
        while start < text.count {
            guard inWord(text[start]) else { start += 1; continue }
            var end = start
            var seen: UInt8 = 0
            while end < text.count, inWord(text[end]) { seen |= text[end]; end += 1 }
            defer { start = end }
            // No letter is less than a byte.
            guard end - start >= shortest else { continue }
            let word = UnsafeBufferPointer(rebasing: text[start..<end])
            if typed.plain, seen < 0x80 {
                if typed.bytes.withUnsafeBufferPointer({ begins(word, $0, typos: typed.typos) }) { return true }
            } else {
                // Reading the letters out costs more than all of the above:
                // only where the first is there, in ASCII first or second.
                let head = UnsafeBufferPointer(rebasing: word.prefix(seen < 0x80 ? 2 : word.count))
                if typed.first.contains(where: { contains(head, $0) }), nearly(typed, byLetterIn: word) { return true }
            }
        }
        return false
    }

    /// The same by letters. What `inWord` takes for one word may be several:
    /// a dash or a quotation mark is outside ASCII too, and no letter.
    private static func nearly(_ typed: Word, byLetterIn text: UnsafeBufferPointer<UInt8>) -> Bool {
        let words = Array(String(decoding: text, as: UTF8.self)).split { !$0.isLetter && !$0.isNumber }
        return typed.letters.withUnsafeBufferPointer { letters in
            words.contains { word in word.withUnsafeBufferPointer { begins($0, letters, typos: typed.typos) } }
        }
    }

    /// Whether `word` starts with `typed` but for so many typos: the edit
    /// distance to each start of it, where swapping two letters counts as one.
    private static func begins<Letter: Equatable>(_ word: UnsafeBufferPointer<Letter>, _ typed: UnsafeBufferPointer<Letter>,
                                                  typos: Int) -> Bool {
        // People rarely get the first letter wrong, so require it (or a
        // swap with the second). This skips most words cheaply.
        guard word.count >= typed.count - typos,
              word[0] == typed[0] || (word[0] == typed[1] && word[1] == typed[0])
        else { return false }
        let columns = min(word.count, typed.count + typos), width = columns + 1
        return withUnsafeTemporaryAllocation(of: Int.self, capacity: 3 * width) { cells in
            // A start of another length costs the difference in typos, so a
            // row is worked out only as far from the diagonal as could still
            // match. All past that is one typo too many.
            cells.initialize(repeating: typos + 1)
            var before = 0, above = width, row = 2 * width
            for j in 0...min(columns, typos) { cells[above + j] = j }
            for i in 1...typed.count {
                let low = max(1, i - typos), high = min(columns, i + typos)
                // Over what an earlier row left there.
                cells[row + low - 1] = low == 1 ? i : typos + 1
                var least = typos + 1
                for j in low...high {
                    var best = min(cells[above + j] + 1, cells[row + j - 1] + 1,
                                   cells[above + j - 1] + (typed[i - 1] == word[j - 1] ? 0 : 1))
                    if i > 1, j > 1, typed[i - 1] == word[j - 2], typed[i - 2] == word[j - 1] {
                        best = min(best, cells[before + j - 2] + 1)
                    }
                    cells[row + j] = best
                    least = min(least, best)
                }
                // Already too many typos.
                if least > typos { return false }
                (before, above, row) = (above, row, before)
            }
            return true
        }
    }
}
