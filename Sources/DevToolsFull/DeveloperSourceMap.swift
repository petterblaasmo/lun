import Foundation

// What a source map says, read: Foundation only, so the unit tests
// compile this file as it is (Tests/SearchTests/DevTools/SourceMap).

/// Where a map is decoded and parsed: off the main thread, which a 15 MB
/// map stalled for seconds, and one map at a time, so a page's twenty
/// large maps aren't twenty parses in memory at once.
actor DeveloperSourceMapQueue {
    static let shared = DeveloperSourceMapQueue()

    func run<T: Sendable>(_ work: @Sendable () throws -> T) rethrows -> T { try work() }
}

/// A Source Map v3 (sourcemaps.info/spec.html): `sources` resolved against
/// `sourceRoot` and the map's own address, `sourcesContent`, `names` and the
/// base64 VLQ `mappings`; an index map's `sections` are flattened into one.
struct DeveloperSourceMap: Equatable {
    /// One segment of `mappings`. Lines and columns are 0-based, as the
    /// protocol and the spec count them.
    struct Mapping: Equatable {
        var generatedLine: Int
        var generatedColumn: Int
        /// Index into `sources`; nil for a segment that maps to nothing.
        var source: Int?
        var originalLine = 0
        var originalColumn = 0
        var name: Int?
    }

    /// Where a compiled position came from.
    struct Original: Equatable {
        let url: String
        let line: Int
        let column: Int
        let name: String?
    }

    /// A position in the compiled file.
    struct Generated: Equatable, Hashable {
        let line: Int
        let column: Int
    }

    enum ParseError: LocalizedError {
        case notJSON
        case unsupportedVersion
        case badMappings

        var errorDescription: String? {
            switch self {
            case .notJSON: return "The source map isn’t JSON."
            case .unsupportedVersion: return "Only version 3 source maps are supported."
            case .badMappings: return "The source map’s mappings couldn’t be read."
            }
        }
    }

    private(set) var sources: [String] = []
    private(set) var sourcesContent: [String?] = []
    private(set) var names: [String] = []
    /// Indices into `sources` of the map's ignore list: known third-party
    /// code, which Chrome adds to the debugger's ignore list.
    private(set) var ignoredSources = Set<Int>()
    /// Ordered by generated line, then column.
    private(set) var mappings: [Mapping] = []
    /// Indices into `mappings`, ordered by source, original line and column.
    private var reverse: [Int] = []

    /// `mapURL` is where the map was read from (nil for a data: URL), which
    /// its relative `sources` resolve against; else the compiled file's.
    init(text: String, mapURL: String?, scriptURL: String?) throws {
        // A map may start with Chrome's XSSI guard, )]}' on its own line.
        var body = Substring(text)
        if body.hasPrefix(")]}") { body = body.drop { $0 != "\n" } }
        guard let data = body.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw ParseError.notJSON }
        try self.init(json: json, base: mapURL ?? scriptURL)
    }

    init(json: [String: Any], base: String?) throws {
        // A dictionary, not a search of `sources` per entry, which was quadratic.
        var known: [String: Int] = [:]
        try add(json, base: base, line: 0, column: 0, depth: 0, known: &known)
        // Stable: segments out of order on a line keep their order among equals.
        mappings = mappings.enumerated().sorted {
            ($0.element.generatedLine, $0.element.generatedColumn, $0.offset)
                < ($1.element.generatedLine, $1.element.generatedColumn, $1.offset)
        }.map(\.element)
        let all = mappings
        reverse = all.indices.filter { all[$0].source != nil }.sorted {
            let left = all[$0], right = all[$1]
            return (left.source!, left.originalLine, left.originalColumn, left.generatedLine, left.generatedColumn)
                < (right.source!, right.originalLine, right.originalColumn, right.generatedLine, right.generatedColumn)
        }
    }

    /// `known` finds a source an earlier section or entry named.
    private mutating func add(_ json: [String: Any], base: String?, line: Int, column: Int, depth: Int,
                              known: inout [String: Int]) throws {
        if let version = json["version"] as? Int, version != 3 { throw ParseError.unsupportedVersion }
        if let sections = json["sections"] as? [[String: Any]] {
            // An index map: each section a map of its own, placed at an
            // offset in the compiled file. Sections by url are not fetched
            // (Chrome doesn't either).
            guard depth < 4 else { return }
            for section in sections {
                guard let map = section["map"] as? [String: Any] else { continue }
                let offset = section["offset"] as? [String: Any] ?? [:]
                let offsetLine = offset["line"] as? Int ?? 0, offsetColumn = offset["column"] as? Int ?? 0
                guard Self.fits(offsetLine), Self.fits(offsetColumn) else { throw ParseError.badMappings }
                try add(map, base: base, line: line + offsetLine,
                        column: offsetLine == 0 ? column + offsetColumn : offsetColumn,
                        depth: depth + 1, known: &known)
            }
            return
        }
        let root = json["sourceRoot"] as? String
        let listed = json["sources"] as? [Any] ?? []
        let content = json["sourcesContent"] as? [Any] ?? []
        // Sources already named by an earlier section keep their index.
        var indices: [Int] = []
        for (index, item) in listed.enumerated() {
            let url = DeveloperSourceMapURL.source(item as? String ?? "", root: root, base: base)
            let text = content.indices.contains(index) ? content[index] as? String : nil
            if let existing = known[url] {
                if sourcesContent[existing] == nil { sourcesContent[existing] = text }
                indices.append(existing)
            } else {
                known[url] = sources.count
                indices.append(sources.count)
                sources.append(url)
                sourcesContent.append(text)
            }
        }
        // The sources the map marks as third-party (`ignoreList`, or
        // Chrome's older `x_google_ignoreList`), by index into `sources`.
        let ignoreList = (json["ignoreList"] ?? json["x_google_ignoreList"]) as? [Any] ?? []
        for item in ignoreList {
            guard let index = (item as? NSNumber)?.intValue, indices.indices.contains(index) else { continue }
            ignoredSources.insert(indices[index])
        }
        let nameOffset = names.count
        names += (json["names"] as? [Any] ?? []).map { $0 as? String ?? "" }
        guard let text = json["mappings"] as? String else { return }
        guard let decoded = Self.decodeMappings(text) else { throw ParseError.badMappings }
        for var mapping in decoded {
            if let source = mapping.source {
                guard indices.indices.contains(source) else { continue }
                mapping.source = indices[source]
            }
            if let name = mapping.name {
                mapping.name = name >= 0 && nameOffset + name < names.count ? nameOffset + name : nil
            }
            if mapping.generatedLine == 0 { mapping.generatedColumn += column }
            mapping.generatedLine += line
            mappings.append(mapping)
        }
    }

    // MARK: VLQ

    /// Whether a position is one a real file could have: 31 bits, as the
    /// spec and every browser allow. With each field held to that, no sum of
    /// them can overflow, which stops the app; the map is refused instead.
    static func fits(_ value: Int) -> Bool { (0...Int(Int32.max)).contains(value) }

    /// The largest VLQ field: 31 bits and its sign bit, at most seven digits.
    private static let largestField = Int(UInt32.max)

    private static let digits: [Int8] = {
        var table = [Int8](repeating: -1, count: 256)
        for (index, byte) in "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/".utf8.enumerated() {
            table[Int(byte)] = Int8(index)
        }
        return table
    }()

    /// The numbers one base64 VLQ segment holds, or nil if it is not one.
    static func decodeVLQ(_ text: String) -> [Int]? {
        var values: [Int] = []
        var value = 0
        var shift = 0
        for byte in text.utf8 {
            let digit = Int(digits[Int(byte)])
            guard digit >= 0, shift <= 30 else { return nil }
            value += (digit & 31) << shift
            if digit & 32 != 0 {
                shift += 5
                continue
            }
            guard value <= largestField else { return nil }
            values.append(value & 1 == 1 ? -(value >> 1) : value >> 1)
            value = 0
            shift = 0
        }
        return shift == 0 ? values : nil
    }

    /// `mappings` into segments with absolute positions: the generated
    /// column restarts each line, the other fields run on from the last.
    static func decodeMappings(_ text: String) -> [Mapping]? {
        var result: [Mapping] = []
        var line = 0, column = 0, source = 0, originalLine = 0, originalColumn = 0, name = 0
        var fields: [Int] = []
        fields.reserveCapacity(5)
        var value = 0
        var shift = 0

        func flush() -> Bool {
            guard shift == 0 else { return false }
            switch fields.count {
            case 0: return true
            case 1:
                column += fields[0]
                result.append(Mapping(generatedLine: line, generatedColumn: column))
            case 4, 5:
                column += fields[0]
                source += fields[1]
                originalLine += fields[2]
                originalColumn += fields[3]
                var mapping = Mapping(generatedLine: line, generatedColumn: column, source: source,
                                      originalLine: originalLine, originalColumn: originalColumn)
                if fields.count == 5 {
                    name += fields[4]
                    mapping.name = name
                }
                if source >= 0, originalLine >= 0, originalColumn >= 0, column >= 0 { result.append(mapping) }
            default:
                // Two or three fields: not a segment the spec has; skipped,
                // as Chrome skips it, rather than losing the whole map.
                break
            }
            fields.removeAll(keepingCapacity: true)
            return true
        }

        for byte in text.utf8 {
            switch byte {
            case UInt8(ascii: ","):
                guard flush() else { return nil }
            case UInt8(ascii: ";"):
                guard flush() else { return nil }
                line += 1
                column = 0
            default:
                let digit = Int(digits[Int(byte)])
                guard digit >= 0, shift <= 30 else { return nil }
                value += (digit & 31) << shift
                if digit & 32 != 0 {
                    shift += 5
                } else {
                    guard value <= largestField else { return nil }
                    fields.append(value & 1 == 1 ? -(value >> 1) : value >> 1)
                    value = 0
                    shift = 0
                }
            }
        }
        return flush() ? result : nil
    }

    // MARK: Lookups

    /// The authored place of a compiled position: the last segment on the
    /// line at or before the column, or the line's first when the column is
    /// before them all (a breakpoint at a line's start).
    func original(line: Int, column: Int) -> Original? {
        var low = 0, high = mappings.count
        while low < high {
            let middle = (low + high) / 2
            let item = mappings[middle]
            if (item.generatedLine, item.generatedColumn) <= (line, column) { low = middle + 1 } else { high = middle }
        }
        var index = low - 1
        if index < 0 || mappings[index].generatedLine != line {
            guard low < mappings.count, mappings[low].generatedLine == line else { return nil }
            index = low
        }
        let item = mappings[index]
        guard let source = item.source, sources.indices.contains(source) else { return nil }
        return Original(url: sources[source], line: item.originalLine, column: item.originalColumn,
                        name: item.name.flatMap { names.indices.contains($0) ? names[$0] : nil })
    }

    /// Where an authored line went in the compiled file: one position per
    /// compiled line it landed on, at the first column there, in order. A
    /// line with no code moves on to the next one that has some, as
    /// Chrome's breakpoints do. A `column` keeps segments at or after it.
    func generated(source url: String, line: Int, column: Int? = nil) -> [Generated] {
        guard let source = sources.firstIndex(of: url) else { return [] }
        // The first segment of this source at or after the line.
        var low = 0, high = reverse.count
        while low < high {
            let middle = (low + high) / 2
            let item = mappings[reverse[middle]]
            if (item.source!, item.originalLine) < (source, line) { low = middle + 1 } else { high = middle }
        }
        guard low < reverse.count, mappings[reverse[low]].source == source else { return [] }
        let found = mappings[reverse[low]].originalLine
        var segments: [Mapping] = []
        for index in reverse[low...] {
            let item = mappings[index]
            guard item.source == source, item.originalLine == found else { break }
            segments.append(item)
        }
        if let column, found == line {
            let after = segments.filter { $0.originalColumn >= column }
            if !after.isEmpty { segments = after }
        }
        var first: [Int: Int] = [:]
        for item in segments { first[item.generatedLine] = min(first[item.generatedLine] ?? .max, item.generatedColumn) }
        return first.keys.sorted().map { Generated(line: $0, column: first[$0]!) }
    }

    /// The authored file's text, when the map carries it.
    func content(of url: String) -> String? {
        sources.firstIndex(of: url).flatMap { sourcesContent[$0] }
    }

    /// The addresses of the map's ignore list.
    var ignoredSourceURLs: [String] { ignoredSources.sorted().map { sources[$0] } }

    /// The stretches of the compiled file that came from the given sources,
    /// as WebKit's Debugger.setShouldBlackboxURL takes them: each
    /// [startLine, startColumn, endLine, endColumn], 0-based, the end where
    /// the next segment from another source (or from none) starts. `line`
    /// and `column` move them to where the file starts in its document.
    func generatedRanges(of ignored: Set<Int>, line: Int = 0, column: Int = 0) -> [[Int]] {
        var ranges: [[Int]] = []
        var start: (line: Int, column: Int)?
        func place(_ item: Mapping) -> (line: Int, column: Int) {
            (item.generatedLine + line, item.generatedLine == 0 ? item.generatedColumn + column : item.generatedColumn)
        }
        for item in mappings {
            if item.source.map(ignored.contains) == true {
                if start == nil { start = place(item) }
            } else if let from = start {
                let to = place(item)
                if (to.line, to.column) > (from.line, from.column) { ranges.append([from.line, from.column, to.line, to.column]) }
                start = nil
            }
        }
        if let from = start { ranges.append([from.line, from.column, Int(Int32.max), Int(Int32.max)]) }
        return ranges
    }
}

// MARK: - Addresses

/// The addresses around a source map: the comment that names it, data:
/// URLs, and how its `sources` resolve.
enum DeveloperSourceMapURL {
    /// The map a compiled file names in its last `//# sourceMappingURL=`
    /// (or a stylesheet's `/*# sourceMappingURL= */`), as Chrome reads it.
    static func comment(in text: String) -> String? {
        var searchEnd = text.endIndex
        while let found = text.range(of: "sourceMappingURL=", options: .backwards, range: text.startIndex..<searchEnd) {
            searchEnd = found.lowerBound
            // Preceded by //# or /*# (or the older @), and a space or so.
            var cursor = found.lowerBound
            while cursor > text.startIndex, [" ", "\t"].contains(text[text.index(before: cursor)]) {
                cursor = text.index(before: cursor)
            }
            guard let start = text.index(cursor, offsetBy: -3, limitedBy: text.startIndex),
                  ["//#", "//@", "/*#", "/*@"].contains(String(text[start..<cursor])) else { continue }
            var value = text[found.upperBound...].prefix { !$0.isWhitespace && !$0.isNewline }
            if let close = value.range(of: "*/") { value = value[..<close.lowerBound] }
            let address = value.trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
            return address.isEmpty ? nil : address
        }
        return nil
    }

    /// A data: URL's text: base64 or percent-encoded.
    static func decodeData(_ url: String) -> String? {
        // Only the scheme lowercased, not a copy of the whole map.
        guard url.prefix(5).lowercased() == "data:", let comma = url.firstIndex(of: ",") else { return nil }
        let header = url[url.index(url.startIndex, offsetBy: 5)..<comma].lowercased()
        let payload = String(url[url.index(after: comma)...])
        if header.split(separator: ";").contains("base64") {
            var encoded = (payload.removingPercentEncoding ?? payload).filter { !$0.isWhitespace }
            encoded += String(repeating: "=", count: (4 - encoded.count % 4) % 4)
            guard let data = Data(base64Encoded: encoded) else { return nil }
            return String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
        }
        return payload.removingPercentEncoding ?? payload
    }

    /// Whether an address names its scheme (https:, webpack:, data:).
    static func hasScheme(_ address: String) -> Bool {
        guard let colon = address.firstIndex(of: ":"), colon != address.startIndex else { return false }
        let scheme = address[..<colon]
        return scheme.first!.isLetter && scheme.allSatisfy { $0.isLetter || $0.isNumber || "+.-".contains($0) }
    }

    /// `reference` resolved against `base`, as a browser resolves a link.
    static func resolve(_ reference: String, against base: String?) -> String {
        if hasScheme(reference) { return normalize(reference) }
        guard let base, let baseURL = URL(string: base) else { return normalize(reference) }
        let allowed = CharacterSet.urlFragmentAllowed.union(CharacterSet(charactersIn: "#%"))
        let escaped = reference.addingPercentEncoding(withAllowedCharacters: allowed) ?? reference
        guard let url = URL(string: URL(string: reference) == nil ? escaped : reference, relativeTo: baseURL) else {
            return normalize(reference)
        }
        return normalize(url.absoluteString)
    }

    /// A map's `sources` entry as an address: after `sourceRoot`, then
    /// against the map's address, with ./ and ../ taken out.
    static func source(_ source: String, root: String?, base: String?) -> String {
        var path = source
        if let root, !root.isEmpty, !hasScheme(source) {
            if root.hasSuffix("/") && path.hasPrefix("/") { path.removeFirst() }
            path = root + (root.hasSuffix("/") || path.hasPrefix("/") ? "" : "/") + path
        }
        return resolve(path, against: base)
    }

    /// Takes ./ and ../ out of an address's path (webpack:///./src/a.ts
    /// to webpack:///src/a.ts), leaving its scheme, host and query.
    static func normalize(_ address: String) -> String {
        var prefix = ""
        var rest = Substring(address)
        if let scheme = address.range(of: "://") {
            let afterScheme = address[scheme.upperBound...]
            let slash = afterScheme.firstIndex(of: "/") ?? afterScheme.endIndex
            prefix = String(address[..<slash])
            rest = address[slash...]
        } else if hasScheme(address) {
            return address
        }
        let queryStart = rest.firstIndex { $0 == "?" || $0 == "#" } ?? rest.endIndex
        let path = rest[..<queryStart]
        let tail = rest[queryStart...]
        guard path.contains(".") else { return address }
        let absolute = path.hasPrefix("/")
        var output: [Substring] = []
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        for (index, part) in parts.enumerated() {
            let last = index == parts.count - 1
            switch part {
            case ".":
                if last { output.append("") }
            case "..":
                // An absolute path keeps its leading "" and can't climb above it.
                if output.count > (absolute ? 1 : 0), output.last != ".." { output.removeLast() }
                else if !absolute { output.append(part) }
                if last { output.append("") }
            default:
                output.append(part)
            }
        }
        return prefix + output.joined(separator: "/") + tail
    }

    /// The navigator's group for an authored file: "webpack://app" for a
    /// bundler's scheme, the host for one on the web.
    static func origin(of address: String) -> String {
        guard let scheme = address.range(of: "://") else { return "(no domain)" }
        let name = address[..<scheme.lowerBound].lowercased()
        let afterScheme = address[scheme.upperBound...]
        let host = afterScheme.prefix { $0 != "/" }
        if name == "http" || name == "https" { return host.isEmpty ? "(no domain)" : String(host) }
        return name + "://" + host
    }

    /// The folders an authored file sits in, under its origin.
    static func folders(of address: String) -> [String] {
        var path = Substring(address)
        if let scheme = address.range(of: "://") {
            let afterScheme = address[scheme.upperBound...]
            path = afterScheme[(afterScheme.firstIndex(of: "/") ?? afterScheme.endIndex)...]
        }
        path = path.prefix { $0 != "?" && $0 != "#" }
        return path.split(separator: "/").dropLast().filter { $0 != "." }.map(String.init)
    }
}
