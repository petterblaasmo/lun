import Foundation

// Arc's Boosts, as Lun's. Arc keeps them on its account and a copy on the
// Mac, in the cache Firestore (the database behind the account) leaves
// beside Arc's own folder: a LevelDB (LevelDBRead.swift) with a document
// for each Boost, `boosts/<id>`. Its StorableBoostsData.json only lists
// which are on. The copy goes when Arc's data does.
//
// That cache holds other things of the person's, which aren't looked at:
// only the documents under `boosts` are ever unpacked.
//
// A document's fields are text: the site (`hostPattern`), `title`, `type`
// (`edited`, made by the person, or `installed`, somebody else's),
// `isActive`, `lastModified`, and `data`, JSON with what the Boost changes:
// `css`, `js`, `zaps` (what it hides, as selectors), `font.family`,
// `textTransform`, `textZoom.level` and `colorScheme`. Written from what
// others read off real ones, Arc 1.170 to 1.175 (Cra's importer, crabrowser
// /cra#1858, and Open's notes).
//
// Lun has one Boost for a site and runs no script in it, so of several for
// one site one comes, and a Boost that is only a script doesn't; both are
// counted, to be said.

struct ArcBoosts: Equatable {
    /// One for each site, by its name, as a file with a Boost would hold it.
    var boosts: [BoostFile] = []
    /// How many had a script, with something else or alone.
    var scripts = 0
    /// More for a site that has one in `boosts`.
    var doubles = 0
    /// For no one site (`*`, an address with a path), or not written as
    /// Arc is known to write one.
    var strays = 0

    enum Read: Equatable {
        /// No cache: Arc was never here, or never signed in.
        case missing
        /// There, and not to be made sense of.
        case unreadable
        case found(ArcBoosts)

        /// What was found, when there was something.
        var held: ArcBoosts? {
            guard case .found(let found) = self, found != ArcBoosts() else { return nil }
            return found
        }
    }

    /// Beside Arc's own folder, under Chromium.base: a test run reads a
    /// made-up one from its own folder.
    static var folder: URL {
        Chromium.base.appendingPathComponent("firestore/Arc/bcny-arc-server/main", isDirectory: true)
    }

    /// From the files alone; not on the main thread, a cache can be large.
    static func read(_ folder: URL = folder) -> Read {
        let files = FileManager.default
        guard files.fileExists(atPath: folder.path),
              (try? files.contentsOfDirectory(atPath: folder.path))?.isEmpty != true else { return .missing }
        guard let documents = try? LevelDBRead.values(in: folder, prefix: prefix) else { return .unreadable }
        return .found(ArcBoosts(documents))
    }

    // MARK: - the documents

    /// How Firestore begins the key of a document in `boosts`: the table's
    /// name, then the path's parts, each ended by 0 1.
    static let prefix: [UInt8] = {
        var key: [UInt8] = [0x85]
        key += "remote_document".utf8
        key += [0, 1, 0xBE]
        key += "boosts".utf8
        key += [0, 1, 0xBE]
        return key
    }()

    /// More than this isn't a Boost: Firestore keeps no larger document.
    private static let mostBytes = 1 << 20

    init() {}

    init(_ documents: [[UInt8]: [UInt8]]) {
        var kept: [String: [(One, id: String)]] = [:]
        for (key, value) in documents {
            // `boosts/<id>` and no further: a part after it would begin
            // with BE again.
            let rest = key.dropFirst(Self.prefix.count)
            let id = rest.prefix { $0 != 0 }
            guard rest.dropFirst(id.count).starts(with: [0, 1]), rest.dropFirst(id.count + 2).first != 0xBE else { continue }
            let fields: [String: String]
            do {
                guard value.count <= Self.mostBytes else { throw LevelDBRead.Trouble.tooLarge }
                // Deleted in Arc: what is left is a note of that.
                guard let texts = try Self.texts(in: value) else { continue }
                fields = texts
            } catch { strays += 1; continue }
            guard let one = One(fields) else { strays += 1; continue }
            if one.script { scripts += 1 }
            guard !one.changesNothing else { continue }
            kept[one.file.site, default: []].append((one, id: String(decoding: id, as: UTF8.self)))
        }
        for (_, several) in kept.sorted(by: { $0.key < $1.key }) {
            // The one that was on, then the one last edited: dates written
            // the ISO way sort as text. The id settles the rest, so that
            // the same one comes each time.
            let best = several.max { ($0.0.file.boost.off ? 0 : 1, $0.0.edited, $0.id) < ($1.0.file.boost.off ? 0 : 1, $1.0.edited, $1.id) }
            if let best { boosts.append(best.0.file) }
            doubles += several.count - 1
        }
    }

    /// The fields of a cached document that are text; nil for one that is
    /// only a note that it was deleted. Firestore's own shapes: what is
    /// cached (a document is part 2), the document (its fields are part 2,
    /// each a name and a value), the value (text is part 17).
    static func texts(in value: [UInt8]) throws -> [String: String]? {
        guard let document = try parts(of: value[...]).first(where: { $0.number == 2 })?.bytes else { return nil }
        var fields: [String: String] = [:]
        for field in try parts(of: document) where field.number == 2 {
            let pair = try parts(of: field.bytes)
            guard let name = pair.first(where: { $0.number == 1 })?.bytes,
                  let value = pair.first(where: { $0.number == 2 })?.bytes,
                  let text = try parts(of: value).first(where: { $0.number == 17 })?.bytes else { continue }
            fields[String(decoding: name, as: UTF8.self)] = String(decoding: text, as: UTF8.self)
        }
        return fields
    }

    /// The parts of a protobuf message that have a length: text, bytes and
    /// messages. Numbers are stepped over.
    private static func parts(of message: ArraySlice<UInt8>) throws -> [(number: UInt64, bytes: ArraySlice<UInt8>)] {
        var steps = LevelDBRead.Steps(message)
        var parts: [(number: UInt64, bytes: ArraySlice<UInt8>)] = []
        while !steps.done {
            let tag = try steps.number()
            switch tag & 7 {
            case 0: _ = try steps.number()
            case 1: _ = try steps.take(8)
            case 2: parts.append((tag >> 3, try steps.sized()))
            case 5: _ = try steps.take(4)
            default: throw LevelDBRead.Trouble.damaged
            }
        }
        return parts
    }

    // MARK: - one Boost

    /// A Boost of Arc's as Lun wears it.
    struct One {
        var file: BoostFile
        var edited = ""
        var script = false

        /// Nothing Lun has a place for: untouched in Arc, or only a script.
        var changesNothing: Bool {
            var boost = file.boost
            boost.off = false
            return boost.isEmpty && file.hidden.isEmpty
        }

        /// Nil for one that isn't for a plain host, or doesn't read.
        init?(_ fields: [String: String]) {
            guard var pattern = fields["hostPattern"], let text = fields["data"],
                  let data = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any] else { return nil }
            // `*.example.com` is the site and all under it; Lun keeps a
            // Boost by one host, so the site itself.
            if pattern.hasPrefix("*.") { pattern = String(pattern.dropFirst(2)) }
            guard let site = BoostFile.plainSite(pattern) else { return nil }

            var boost = Boost(name: fields["title"] ?? "", css: data["css"] as? String ?? "")
            if let family = (data["font"] as? [String: Any])?["family"] as? String { boost.wear(family: family) }
            // Lun's own names for these are CSS's, as Arc's are.
            boost.textCase = (data["textTransform"] as? String).flatMap(Boost.TextCase.init) ?? Boost.TextCase.none
            // The size itself, in per cent. Lun's sizes stop sooner than a
            // Boost's might, and `kept` brings one in to the nearest.
            if let level = ArcBoosts.number((data["textZoom"] as? [String: Any])?["level"]), (10...1000).contains(level) {
                boost.size = Int(level.rounded())
            }
            // A Boost coloured by the space's theme (`themeDriven`) has no
            // colour of its own to bring.
            if let wheel = ((data["colorScheme"] as? [String: Any])?["colorWheelDriven"] as? [String: Any])?["_0"] as? [String: Any] {
                boost.colour = ArcBoosts.tint(wheel)
                boost.dark = wheel["invertLightness"] as? Bool ?? false
            }
            // All there is to call a thing by is the selector Arc kept.
            let zaps = (data["zaps"] as? [Any] ?? []).compactMap { $0 as? String }
            var file = BoostFile(site: site, boost: boost.kept, hidden: BoostFile.plain(zaps.map { .init(selector: $0, label: $0) }))
            // One the person made keeps their CSS as they wrote it, as
            // Lun's own Code does. Anything else is somebody else's, and
            // is taken in as a shared Boost is: it can load nothing.
            if fields["type"] != "edited" { file = file.safe ?? BoostFile(site: site, boost: Boost()) }
            file.boost.off = fields["isActive"] != "true"
            self.file = file
            edited = fields["lastModified"] ?? ""
            script = (data["js"] as? String)?.contains { !$0.isWhitespace } ?? false
        }
    }

    private static func number(_ value: Any?) -> Double? {
        (value as? NSNumber).map(\.doubleValue).flatMap { $0.isFinite ? $0 : nil }
    }

    // MARK: - its colour

    /// Arc's colour pad as Lun's.
    ///
    /// Known, from pressing Arc's pad and reading what it kept:
    /// - `primaryHueDegrees` is the knob's way round the pad, from the
    ///   right, clockwise; `primarySaturation` grows from 0 to 1 with how
    ///   far out it is.
    /// - `secondaryHueOffset` turns the second colour from the first, and
    ///   has only been seen as 45.
    /// - `advancedSettings` is there once a slider was moved, each in the
    ///   middle at first: Brightness as `lightnessShift`, -1 to 1; Contrast
    ///   as `preservedLightness` and Original Saturation as
    ///   `preservedSaturation`, 0 to 1.
    ///
    /// Assumed:
    /// - The knob's angle is a hue as HSB counts them, red at 0, which is
    ///   how a colour wheel that starts at the right is drawn. Lun's pad
    ///   goes by Oklab's hue, where red is 29, so each is turned into the
    ///   other by way of the full colour.
    /// - Both pads' middles look alike: Arc's sliders move Lun's from where
    ///   a first press on its pad leaves them. More of the site's own
    ///   colour kept is Lun's colour laid on less strongly, though never
    ///   gone. Contrast has no match: Lun always keeps most of the site's
    ///   own light and dark.
    static func tint(_ wheel: [String: Any]) -> Tint? {
        guard let hue = number(wheel["primaryHueDegrees"]), let saturation = number(wheel["primarySaturation"]) else { return nil }
        let sliders = wheel["advancedSettings"] as? [String: Any] ?? [:]
        func slider(_ key: String, _ middle: Double, _ range: ClosedRange<Double>) -> Double {
            min(max(number(sliders[key]) ?? middle, range.lowerBound), range.upperBound)
        }
        let first = oklabHue(hue)
        var tint = Tint.starting(hue: first, saturation: saturation)
        tint.turn = oklabHue(hue + (number(wheel["secondaryHueOffset"]) ?? 45)) - first
        tint.brightness += 0.45 * slider("lightnessShift", 0, -1...1)
        tint.contrast += 0.6 * (0.5 - slider("preservedSaturation", 0.5, 0...1))
        return tint.kept
    }

    /// The hue in Oklab, in degrees, of the full colour at an HSB hue.
    static func oklabHue(_ degrees: Double) -> Double {
        let sixth = (degrees.truncatingRemainder(dividingBy: 360) + 360) / 60
        func channel(_ from: Double) -> Double {
            let k = (from + sixth).truncatingRemainder(dividingBy: 6)
            return 1 - max(0, min(k, 4 - k, 1))
        }
        let colour = OKLab(r: channel(5), g: channel(3), b: channel(1))
        return atan2(colour.b, colour.a) * 180 / .pi
    }
}

extension Boost {
    /// A font by its family's name: one of the grid's faces where it is the
    /// same font, else a rule before the CSS there is.
    mutating func wear(family: String) {
        let family = family.trimmingCharacters(in: .whitespacesAndNewlines)
        if let face = Self.face(family) { font = face; return }
        // A name and nothing that could end the quotes round it: no font's
        // has more in it than this.
        guard !family.isEmpty, family.count <= 100, family.allSatisfy({ $0.isLetter || $0.isNumber || " -_.'&+".contains($0) }) else { return }
        css = Self.fontCSS(stack: "\"\(family)\", sans-serif") + (css.isEmpty ? "" : "\n" + css)
    }

    /// The grid's face with this family, by what its tile says or by the
    /// other names the Mac's own fonts go by.
    static func face(_ family: String) -> Face? {
        switch family.lowercased() {
        case "-apple-system", "blinkmacsystemfont", "system-ui", "ui-sans-serif", "sf pro", "sf pro text", "sf pro display": return .system
        case "sf pro rounded", "ui-rounded": return .rounded
        case "ui-serif": return .serif
        case "ui-monospace": return .mono
        case let name: return Face.tiles.first { $0.title.lowercased() == name }
        }
    }
}

// MARK: - put on

extension ArcBoosts {
    /// What came of bringing them over.
    struct Took: Equatable {
        /// Sites that have a Boost from Arc now.
        var brought = 0
        /// Sites that had one here, and keep it.
        var kept = 0
        /// Found with it: see ArcBoosts.
        var scripts = 0
        var left = 0
        /// The cache is there and couldn't be read: nothing came.
        var unreadable = false

        /// To say with the rest of what came; nil when there is nothing to.
        var line: String? {
            if unreadable { return "Arc's Boosts couldn't be read; the rest came over" }
            guard brought + kept + scripts + left > 0 else { return nil }
            if brought == 0, kept > 0 { return "No new Boosts: their sites have one here already" }
            var parts = [brought == 0 ? "No Boosts" : ArcBoosts.counted(brought)]
            if scripts > 0 { parts.append("\(scripts.formatted()) had a script, which Lun leaves out") }
            if kept > 0 { parts.append(kept == 1 ? "1 site kept the one it has here" : "\(kept.formatted()) sites kept the ones they have here") }
            if left > 0 { parts.append("\(left.formatted()) left behind: Lun has one for each site") }
            return parts.joined(separator: ". ")
        }

        /// In the welcome, where what came is on the spaces' row: only what
        /// didn't, under the rows with what else went wrong. Brought before,
        /// it was said then.
        var trouble: String? {
            if unreadable { return "Arc's Boosts: nothing readable." }
            guard brought > 0 || kept == 0, scripts + left > 0 else { return nil }
            let parts = [scripts > 0 ? "\(scripts.formatted()) had a script, which Lun leaves out" : nil,
                         left > 0 ? "\(left.formatted()) left behind, as Lun has one for each site" : nil]
            return "Arc's Boosts: " + parts.compactMap { $0 }.joined(separator: "; ") + "."
        }
    }

    static func counted(_ n: Int) -> String { n == 1 ? "1 Boost" : "\(n.formatted()) Boosts" }

    /// Beside the spaces, pins and tabs in the welcome, a sentence of its
    /// own: nothing when there are none.
    static func also(_ n: Int, after others: Bool) -> [String] {
        n == 0 ? [] : [(others ? "And " : "") + counted(n)]
    }

    /// What comes and what doesn't, before it does.
    var detail: String {
        var parts = [boosts.isEmpty ? "None that Lun can wear" : "Colours, fonts, sizes, CSS and what they hide, each on its site"]
        if scripts > 0 { parts.append(scripts == 1 ? "1 has a script, which Lun leaves out" : "\(scripts.formatted()) have a script, which Lun leaves out") }
        if doubles + strays > 0 { parts.append("\((doubles + strays).formatted()) left behind: Lun has one for each site") }
        return parts.joined(separator: ". ")
    }
}

extension Browser {
    /// Arc's Boosts, the whole of it in one call: read off the main thread,
    /// put on their sites, and what came of it handed over on the main one.
    func takeArcBoosts(_ done: @escaping (ArcBoosts.Took) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let read = ArcBoosts.read()
            DispatchQueue.main.async { done(self.takeBoosts(read)) }
        }
    }

    /// The Boosts found, each put on its site. A site with one here keeps
    /// it, and what is hidden on a site is its Boost too: nothing of the
    /// person's is changed, and brought twice, nothing more comes.
    @discardableResult
    func takeBoosts(_ read: ArcBoosts.Read) -> ArcBoosts.Took {
        guard let found = read.held else { return ArcBoosts.Took(unreadable: read == .unreadable) }
        var took = ArcBoosts.Took(scripts: found.scripts, left: found.doubles + found.strays)
        for file in found.boosts {
            if SiteStyles.shared.byHost[file.site] != nil || !curtain.veils(on: file.site).isEmpty {
                took.kept += 1
            } else {
                wear(file, note: "Hidden in Arc")
                took.brought += 1
            }
        }
        return took
    }
}

extension ImportSource {
    /// Whether it has Boosts to bring: Arc.
    var keepsBoosts: Bool {
        if case .chromium(let source) = self { return source.name == "Arc" }
        return false
    }
}
