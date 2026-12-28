import Foundation

// Another app's LevelDB folder, read from its files alone: Arc keeps its
// Boosts in one (ImportArcBoosts.swift). It is never opened as a database:
// no lock is taken, nothing is written or tidied, and the app it belongs to
// may be running. Written from LevelDB's own description of its files
// (doc/table_format.md, doc/log_format.md).
//
// The files only mean something together. CURRENT names the manifest; the
// manifest says which tables are in use and from which log on the writes
// are newer than any table. A table is blocks of sorted keys, most of them
// packed with Snappy, each key without what it shares with the one before.
// A log is the last writes, in the order they were made. A key can be in
// several: the write with the highest sequence number counts, and it may
// be the one that deleted it.
//
// Every block and record is held against the checksum beside it. One that
// fails it, or a file that is gone, makes the whole folder unreadable and
// not a guess: half of it could bring back what was deleted since. Only
// the end of a log may be missing, as it may for LevelDB: the app was
// stopped in the middle of a write, or is in one now.
//
// Only the tables and blocks that can hold the keys asked for are read:
// the rest of the folder isn't looked at.

enum LevelDBRead {
    enum Trouble: Error, Equatable {
        /// A file that isn't what it should be, or isn't there.
        case damaged
        /// Past what is read of one folder (Most).
        case tooLarge
        /// The app it belongs to kept rewriting it.
        case busy
    }

    /// The most that is read of a folder, far past any real one's, so a
    /// made-up one can't take the Mac's memory or time.
    private enum Most {
        static let bytes = 256 << 20
        static let unpacked = 256 << 20
        static let block = 16 << 20
        static let key = 16 << 10
        static let keys = 10_000
    }

    /// The newest value of every key that starts with `prefix`, without the
    /// deleted ones.
    static func values(in folder: URL, prefix: [UInt8]) throws -> [[UInt8]: [UInt8]] {
        let root = folder.resolvingSymlinksInPath()
        var trouble: Error = Trouble.busy
        for _ in 0..<3 {
            let reading = Reading(root: root, prefix: prefix)
            do {
                let manifest = try reading.manifest()
                let outcome = Result { try reading.all(manifest) }
                // The app wrote a table meanwhile: what this manifest names
                // may be gone, a log with the last writes too. Once more.
                guard try reading.manifest() == manifest else { trouble = Trouble.busy; continue }
                return try outcome.get()
            } catch {
                // CURRENT can name a manifest that is gone a moment later.
                trouble = error
                if (error as? POSIXError)?.code != .ENOENT { break }
            }
        }
        throw trouble
    }

    // MARK: - one reading

    private final class Reading {
        private let root: URL
        private let prefix: [UInt8]
        private var read = 0
        private var unpacked = 0
        /// The newest write of each key; no value, it was deleted.
        private var newest: [[UInt8]: (sequence: UInt64, value: [UInt8]?)] = [:]

        init(root: URL, prefix: [UInt8]) {
            self.root = root
            self.prefix = prefix
        }

        private func file(_ name: String) throws -> [UInt8] {
            let data = try ImportRead.data(root.appendingPathComponent(name), inside: root)
            read += data.count
            guard read <= Most.bytes else { throw Trouble.tooLarge }
            return [UInt8](data)
        }

        /// The manifest CURRENT names.
        func manifest() throws -> [UInt8] {
            let name = String(decoding: try file("CURRENT"), as: UTF8.self).trimmingCharacters(in: .newlines)
            guard name.hasPrefix("MANIFEST-"), name.dropFirst(9).allSatisfy(\.isNumber) else { throw Trouble.damaged }
            return try file(name)
        }

        func all(_ manifest: [UInt8]) throws -> [[UInt8]: [UInt8]] {
            let live = try Live(manifest)
            for table in live.tables.values where mayHold(from: table.first, to: table.last) {
                let name = String(format: "%06llu", table.number)
                do { try take(table: file(name + ".ldb")) }
                // What LevelDB called its tables before 2012.
                catch let error as POSIXError where error.code == .ENOENT { try take(table: file(name + ".sst")) }
            }
            for name in try FileManager.default.contentsOfDirectory(atPath: root.path).sorted() where name.hasSuffix(".log") {
                guard let number = UInt64(name.dropLast(4)), number >= live.log || number == live.logBefore else { continue }
                for batch in try LevelDBRead.records(file(name)) { try take(batch: batch) }
            }
            return newest.compactMapValues(\.value)
        }

        /// Whether a table with these for its first and last key can hold
        /// one with the prefix.
        private func mayHold(from first: [UInt8], to last: [UInt8]) -> Bool {
            !last.lexicographicallyPrecedes(prefix) && (first.lexicographicallyPrecedes(prefix) || first.starts(with: prefix))
        }

        private func keep(_ key: ArraySlice<UInt8>, _ sequence: UInt64, _ value: ArraySlice<UInt8>?) throws {
            guard key.starts(with: prefix) else { return }
            let key = Array(key)
            if let known = newest[key] {
                if known.sequence > sequence { return }
            } else if newest.count >= Most.keys {
                throw Trouble.tooLarge
            }
            newest[key] = (sequence, value.map(Array.init))
        }

        /// One write to the log: a number, and what was put and deleted in it.
        private func take(batch: [UInt8]) throws {
            var steps = Steps(batch[...])
            var sequence = try steps.fixed(8)
            let count = try steps.fixed(4)
            var seen: UInt64 = 0
            while !steps.done {
                switch try steps.byte() {
                case 0: try keep(steps.sized(), sequence, nil)
                case 1:
                    let key = try steps.sized()
                    try keep(key, sequence, steps.sized())
                default: throw Trouble.damaged
                }
                sequence &+= 1
                seen += 1
            }
            guard seen == count else { throw Trouble.damaged }
        }

        // MARK: tables

        private static let magic: [UInt8] = [0x57, 0xFB, 0x80, 0x8B, 0x24, 0x75, 0x47, 0xDB]

        private func take(table: [UInt8]) throws {
            guard table.count >= 48, table.suffix(8).elementsEqual(Self.magic) else { throw Trouble.damaged }
            var footer = Steps(table.suffix(48).dropLast(8))
            // Past the block of blocks about blocks: the filters, not needed.
            _ = try footer.number()
            _ = try footer.number()
            // The index: for each block a key at or past its last, and short
            // of the next one's first.
            try entries(of: block(of: table, at: &footer)) { key, place in
                guard key.count >= 8 else { throw Trouble.damaged }
                let last = key.dropLast(8)
                if last.lexicographicallyPrecedes(prefix) { return true }
                var place = Steps(place)
                try entries(of: block(of: table, at: &place)) { key, value in
                    guard key.count >= 8 else { throw Trouble.damaged }
                    // After the key itself: its sequence number, and in the
                    // lowest byte whether it was put (1) or deleted (0).
                    var tail = Steps(key.suffix(8))
                    let tag = try tail.fixed(8)
                    guard tag & 0xFF <= 1 else { throw Trouble.damaged }
                    try keep(key.dropLast(8), tag >> 8, tag & 0xFF == 1 ? value : nil)
                    return true
                }
                return last.starts(with: prefix)
            }
        }

        /// The block a place and a size point at, unpacked: its bytes, how
        /// they are packed, and the checksum of both.
        private func block(of table: [UInt8], at place: inout Steps) throws -> [UInt8] {
            let start = try place.count(), size = try place.count()
            guard size <= Most.block, start <= table.count, size + 5 <= table.count - start else { throw Trouble.damaged }
            let end = start + size
            var beside = Steps(table[(end + 1)..<(end + 5)])
            guard try beside.fixed(4) == UInt64(LevelDBRead.checksum(table[start...end])) else { throw Trouble.damaged }
            let block: [UInt8]
            switch table[end] {
            case 0: block = Array(table[start..<end])
            case 1: block = try LevelDBRead.unsnappy(table[start..<end], most: Most.block)
            default: throw Trouble.damaged
            }
            unpacked += block.count
            guard unpacked <= Most.unpacked else { throw Trouble.tooLarge }
            return block
        }

        /// A block's keys and values in order, until `each` says no more.
        /// After them stand the places where a key is written whole, for
        /// looking one up, and how many those are.
        private func entries(of block: [UInt8], _ each: (ArraySlice<UInt8>, ArraySlice<UInt8>) throws -> Bool) throws {
            guard block.count >= 4 else { throw Trouble.damaged }
            var foot = Steps(block.suffix(4))
            let whole = Int(try foot.fixed(4))
            guard whole <= (block.count - 4) / 4 else { throw Trouble.damaged }
            var steps = Steps(block[..<(block.count - 4 - whole * 4)])
            var key: [UInt8] = []
            while !steps.done {
                let shared = try steps.count(), own = try steps.count(), length = try steps.count()
                guard shared <= key.count, own <= Most.key, shared + own <= Most.key else { throw Trouble.damaged }
                key.removeLast(key.count - shared)
                key.append(contentsOf: try steps.take(own))
                guard try each(key[...], steps.take(length)) else { return }
            }
        }
    }

    // MARK: - the manifest

    /// What is in use: the manifest is a log of changes to it.
    private struct Live {
        struct Table {
            var number: UInt64
            var first: [UInt8]
            var last: [UInt8]
        }
        /// By level and number: a table moved down a level is taken off one
        /// and put on the other in the same change.
        var tables: [[UInt64]: Table] = [:]
        /// The oldest log not yet in a table, and one being put in one.
        var log: UInt64 = 0
        var logBefore: UInt64 = 0

        init(_ manifest: [UInt8]) throws {
            for change in try LevelDBRead.records(manifest) {
                var steps = Steps(change[...])
                while !steps.done {
                    switch try steps.number() {
                    case 1:
                        // Any other order than the plain one of bytes, and
                        // nothing here would hold.
                        guard try steps.sized().elementsEqual("leveldb.BytewiseComparator".utf8) else { throw Trouble.damaged }
                    case 2: log = try steps.number()
                    case 3, 4: _ = try steps.number()
                    case 5:
                        _ = try steps.number()
                        _ = try steps.sized()
                    case 6:
                        let level = try steps.number(), number = try steps.number()
                        tables[[level, number]] = nil
                    case 7:
                        let level = try steps.number(), number = try steps.number()
                        _ = try steps.number()
                        let first = try steps.sized(), last = try steps.sized()
                        guard first.count >= 8, last.count >= 8 else { throw Trouble.damaged }
                        tables[[level, number]] = Table(number: number, first: Array(first.dropLast(8)), last: Array(last.dropLast(8)))
                    case 9: logBefore = try steps.number()
                    default: throw Trouble.damaged
                    }
                }
            }
        }
    }

    // MARK: - logs

    /// A log's records: each whole, or in pieces, as none crosses from one
    /// 32 KB stretch of the file into the next.
    static func records(_ log: [UInt8]) throws -> [[UInt8]] {
        let stretch = 32 << 10
        var records: [[UInt8]] = []
        var open: [UInt8]?
        var at = 0
        while at < log.count {
            let left = stretch - at % stretch
            // Too little for a header, left empty.
            if left < 7 { at += left; continue }
            // The file ends in the middle of a write.
            guard log.count - at >= 7 else { break }
            let length = Int(log[at + 4]) | Int(log[at + 5]) << 8
            let kind = log[at + 6]
            // Room set aside for the log and never written in.
            if kind == 0, length == 0 { at += left; continue }
            guard length <= left - 7, length <= log.count - at - 7 else {
                if log.count - at < left { break }
                throw Trouble.damaged
            }
            let end = at + 7 + length
            var sum = Steps(log[at..<(at + 4)])
            guard try sum.fixed(4) == UInt64(checksum(log[(at + 6)..<end])) else { throw Trouble.damaged }
            let piece = log[(at + 7)..<end]
            switch (kind, open) {
            case (1, nil): records.append(Array(piece))
            case (2, nil): open = Array(piece)
            case (3, _?): open?.append(contentsOf: piece)
            case (4, var whole?):
                open = nil
                whole.append(contentsOf: piece)
                records.append(whole)
            default: throw Trouble.damaged
            }
            at = end
        }
        return records
    }

    // MARK: - Snappy and the checksum

    /// Snappy's block format: how long it will be, then bytes as they are
    /// and copies of what is already written.
    static func unsnappy(_ packed: ArraySlice<UInt8>, most: Int) throws -> [UInt8] {
        var steps = Steps(packed)
        let size = try steps.count()
        guard size <= most else { throw Trouble.tooLarge }
        var out: [UInt8] = []
        out.reserveCapacity(size)
        while !steps.done {
            let tag = Int(try steps.byte())
            var length = tag >> 2 + 1
            let back: Int
            switch tag & 3 {
            case 0:
                // Past sixty, the length stands in the next one to four bytes.
                if length > 60 { length = Int(try steps.fixed(length - 60)) + 1 }
                guard length <= size - out.count else { throw Trouble.damaged }
                out.append(contentsOf: try steps.take(length))
                continue
            case 1:
                length = tag >> 2 & 7 + 4
                back = (tag & 0xE0) << 3 | Int(try steps.byte())
            case 2: back = Int(try steps.fixed(2))
            default: back = Int(try steps.fixed(4))
            }
            guard back > 0, back <= out.count, length <= size - out.count else { throw Trouble.damaged }
            // Byte by byte: a copy may run on into what it is writing.
            for _ in 0..<length { out.append(out[out.count - back]) }
        }
        guard out.count == size else { throw Trouble.damaged }
        return out
    }

    private static let crc: [UInt32] = (0..<256).map { byte in
        (0..<8).reduce(UInt32(byte)) { value, _ in value & 1 == 1 ? value >> 1 ^ 0x82F6_3B78 : value >> 1 }
    }

    /// CRC-32C, turned and moved as LevelDB keeps it.
    static func checksum(_ bytes: ArraySlice<UInt8>) -> UInt32 {
        var sum: UInt32 = 0xFFFF_FFFF
        for byte in bytes { sum = crc[Int(UInt8(truncatingIfNeeded: sum) ^ byte)] ^ sum >> 8 }
        sum = ~sum
        return (sum >> 15 | sum << 17) &+ 0xA282_EAD8
    }

    // MARK: - bytes

    /// Goes through bytes from the front, and throws at their end rather
    /// than read past it.
    struct Steps {
        private let bytes: ArraySlice<UInt8>
        private var at: Int

        init(_ bytes: ArraySlice<UInt8>) {
            self.bytes = bytes
            at = bytes.startIndex
        }

        var done: Bool { at >= bytes.endIndex }

        mutating func byte() throws -> UInt8 {
            guard at < bytes.endIndex else { throw Trouble.damaged }
            defer { at += 1 }
            return bytes[at]
        }

        mutating func take(_ count: Int) throws -> ArraySlice<UInt8> {
            guard count >= 0, count <= bytes.endIndex - at else { throw Trouble.damaged }
            defer { at += count }
            return bytes[at..<(at + count)]
        }

        /// A number in `width` bytes, the lowest first.
        mutating func fixed(_ width: Int) throws -> UInt64 {
            try take(width).reversed().reduce(0) { $0 << 8 | UInt64($1) }
        }

        /// A number seven bits to a byte, the lowest first, the top bit
        /// saying there is more.
        mutating func number() throws -> UInt64 {
            var value: UInt64 = 0
            for shift in stride(from: 0, to: 64, by: 7) {
                let next = try self.byte()
                value |= UInt64(next & 0x7F) << UInt64(shift)
                if next < 0x80 { return value }
            }
            throw Trouble.damaged
        }

        /// The same, for a size or a place in a file: small enough to add
        /// two of without a thought.
        mutating func count() throws -> Int {
            let value = try number()
            guard value <= 1 << 40 else { throw Trouble.damaged }
            return Int(value)
        }

        /// A size, then that many bytes.
        mutating func sized() throws -> ArraySlice<UInt8> { try take(count()) }
    }
}
