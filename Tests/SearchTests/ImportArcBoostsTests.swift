import XCTest
@testable import Search

/// Arc's Boosts, read from made-up caches: one the real LevelDB wrote, for
/// the format, and ones a small writer below makes, for the rest. No cache
/// of anybody's.
@MainActor
final class ImportArcBoostsTests: XCTestCase {
    private var folders: [URL] = []

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func tearDown() async throws {
        for host in SiteStyles.shared.hosts { SiteStyles.shared.remove(on: host) }
        for host in Array(Shared.curtain.byHost.keys) { Shared.curtain.restoreAll(on: host) }
        for folder in folders { try? FileManager.default.removeItem(at: folder) }
        folders.removeAll()
        try await super.tearDown()
    }

    // MARK: - a cache the real LevelDB wrote

    /// Made with classic-level 3.0.0 (LevelDB 1.20): a table packed with
    /// Snappy, then closed, opened again and written to, so what is newer is
    /// in a log. Beside the Boosts, documents of other collections.
    private static let real: [String: String] = [
        "000005.ldb": """
            tyLwaQAynAGFcmVtb3RlX2RvY3VtZW50AAG+Ym9vc3RTbmFwc2hvdHMAAb5hYmMAAYABBwAAAAAAABKZAQpJcHJvamVjdHMvYmNueS1hcmMtc2VydmVyL2Rh
            dGFiYXNlcy8oZGVmYXVsdCkvZG8JXARzLzZbAGAvYWJjEiIKC2hvc3RQYXR0ZXJuEhOKARBzDXzwQy5leGFtcGxlEhgKBGRhdGESEIoBDXsiY3NzIjoicHt9
            In0aBgigzarKBiIGCMDasMoGGDPGAnMAAb5CMDA1NzAwMC0wAQUANAEFADgBBQAwGQEAMQHTAAEF0hQAEsMCCmLu0wAIcy9CinIAiBIfCgljcmVhdG9ySUQS
            EooBD3NvbWVvbmUtbWFkZS11cBIdNg0BDA6KAQstBHguY29tEhIKBXRpdGxlEgmKAQZCZWZvcmUSEQoEdHlwCRPwRmVkaXRlZBITCghpc0FjdGl2ZRIHigEE
            dHJ1ZRInCgxsYXN0TW9kaWZpZWQSF4oBFDIwMjUtMDEtMDFUMTA6MDA6MDBaEigKKW0MIIoBHTFtRGJvZHkgeyBjb2xvcjogcmVkIEp9ARA/DM8CMiFWAAIt
            VgDM/lYBjlYBADKGVgEAITZWASF5GGRlbGV0ZWRVYgAaMVoQEYoBDkQJHRggaW4gQXJj/mIBRmIBACVNzwwdigEaMWIAcIpfAQjXAjMhXwADLV8A1P5fAY5f
            AQAz1l8BDHJvcHA9XwAiMV8QGYoBFkQJHTQgZnJvbSB0aGUgY2FjaP7JAkrJAt5nAQjVAjQhZwAELWcA0v5nAY5nAQA0hmcBAB82xgKhDAAqUcAULm9yZxIP
            MWUYBooBA09mZk65AgAUnRscCIoBBWZhbHNuHAQAMjYcBAA3TboML4oBLC66AnhtYXJnaW46IDAgfSIsInphcHMiOlsiI2Jhbm5lciJdQqgFED8MzgI1IWUA
            BS1lAMv+ZQGOZQEANYZlAQAgNmUBgQ4Qc2NyaXDZjAAZMWYhgRhPbmx5IGEgCSNOcAG6iwU6bwEAJi1vGB6KARt7ImrB9/GoAC7FCQwgPSAxRgYHED8M9wI2
            IV4ABi1eAPT+XgGOXgEANoZeAUqJBRhnYWxsZXJ5UckEEhgxXxAPigEMRoEi7SQEEhTN6RwMigEJaW5zdAE5wuwGOmEBAEwtYQxEigFBUdDN7HhiYWNrZ3Jv
            dW5kOiB1cmwoaHR0cHM6Ly90cmFja2VyEbEYL2EucG5nKU4QBzwTF/0Cc2lkZWJhcnMAAb4wIZIACS2SDPoCCkHacQgRUwwvMBIVMS0hFMBNYWRlIHVwIDAS
            jQIKBHRleHQShAKKAYACVGhlIHNhbWUgd29yZHMgYWdhaW4gYW5kCQoELiD+IAD+IAD+IAB+IAAAGjolCgweDP0CEv4JAAr+jQE9jQAxVo0BADH+jQH+jQH+
            jQH+jQF+jQEMHwz/AmUaABMtjQz8AgpC/hoDDDEwEhZxGwwNigEKcRsAMf4cA/4cA/4cA/4cA4IcAyGPZRwAFP6PAS6PAQAxWo8B/h4D/h4D/h4D/h4Dgh4D
            gasAMsE4AAstj/44BsE4ADJWqwQAMv6rBP6rBP6rBP6rBH6rBBwAAAAAAQAAAAGrov7qtBfwYQAq/QKFcmVtb3RlX2RvY3VtZW50AAG+c2lkZWJhcnMAAb4z
            AAGAAQwAAAAAAAAS+gIKQXByb2plY3RzL2JjbnktYXJjLXNlcnZlci9kYXRhYmFzZXMvKGRlZmF1bHQpL2RvCVQEcy8RU/BALzMSFQoFdGl0bGUSDIoBCU1h
            ZGUgdXAgMxKNAgoEdGV4dBKEAooBgAJUaGUgc2FtZSB3b3JkcyBhZ2FpbiBhbmQJCgQuIP4gAP4gAP4gAH4gAFAaBgigzarKBiIGCMDasMoGHgz9AjQhjQAN
            JYz+jQEpjQA0Vo0BADT+jQH+jQH+jQH+jQGOjQEANSGNAA7+jQE9jQA1Vo0BADX+jQH+jQH+jQH+jQGOjQEANiGNAA/+jQE9jQA2Vo0BADb+jQH+jQH+jQH+
            jQGOjQEANyGNABD+jQE9jQA3Vo0BADf+jQH+jQH+jQH+jQGOjQEAOCGNABH+jQE9jQA4Vo0BADj+jQH+jQH+jQH+jQGOjQEAOSGNABL+jQE9jQA5Vo0BADn+
            jQH+jQH+jQH+jQF+jQEYEyKNAXVzZRLjCjhzb21lb25lLW1hZGUtdXAhowAILaMMigEKTNrxCgVeAC86XAA0EhIKBG5hbWUSCooBB1MJeFwSFgoEbm90ZRIO
            igELbm90IGEgQm9vc3Q+AQocAAAAAAEAAAABhvnIvfZqFSo7sCZTcrCL0qsXRE6xQEOLpG2rMoYGAAAAABoAAAALAKala3IAIgNmaWx0ZXIubGV2ZWxkYi5C
            dWlsdGluQmxvb21GaWx0ZXIyzQ0jAAAAAAEAAAAAGUL+KwAqA4VyZW1vdGVfZG9jdW1lbnQAAb5zaWRlYmFycwABvjIAAYABCwAAAAAAAADACQAJBIYB////
            /////8UJgwQAAAAAMAAAAAIAAAAAxjE/5vUNMKoOTAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAABX+4CLJHVH2w==
            """,
        "000007.log": """
            e86tY+ECARUAAAAAAAAAAQAAAAFDhXJlbW90ZV9kb2N1bWVudAABvmJvb3N0cwABvkIwMDU3MDAwLTAwMDAtNDAwMC04MDAwLTAwMDAwMDAwMDAwMQABgI4F
            EosFCmJwcm9qZWN0cy9iY255LWFyYy1zZXJ2ZXIvZGF0YWJhc2VzLyhkZWZhdWx0KS9kb2N1bWVudHMvYm9vc3RzL0IwMDU3MDAwLTAwMDAtNDAwMC04MDAw
            LTAwMDAwMDAwMDAwMRIfCgljcmVhdG9ySUQSEooBD3NvbWVvbmUtbWFkZS11cBIhCgtob3N0UGF0dGVybhISigEPd3d3LmV4YW1wbGUuY29tEhkKBXRpdGxl
            EhCKAQ1NYXR0ZSBFeGFtcGxlEhEKBHR5cGUSCYoBBmVkaXRlZBITCghpc0FjdGl2ZRIHigEEdHJ1ZRInCgxsYXN0TW9kaWZpZWQSF4oBFDIwMjYtMDMtMDFU
            MTA6MDA6MDBaEuQCCgRkYXRhEtsCigHXAnsiY3NzIjoiYm9keSB7IGxpbmUtaGVpZ2h0OiAxLjcgfSIsImpzIjoiZG9jdW1lbnQudGl0bGUgPSAneCciLCJ6
            YXBzIjpbIiNwcm9tbyIsIi5hZCA+IGRpdiJdLCJmb250Ijp7ImZhbWlseSI6Ikdlb3JnaWEifSwidGV4dFRyYW5zZm9ybSI6InVwcGVyY2FzZSIsInRleHRa
            b29tIjp7ImxldmVsIjoxMjV9LCJjb2xvclNjaGVtZSI6eyJjb2xvcldoZWVsRHJpdmVuIjp7Il8wIjp7InByaW1hcnlIdWVEZWdyZWVzIjoyMDAsInByaW1h
            cnlTYXR1cmF0aW9uIjowLjYsInNlY29uZGFyeUh1ZU9mZnNldCI6NDUsImludmVydExpZ2h0bmVzcyI6dHJ1ZSwiYmFzZUFwcGVhcmFuY2UiOnsibGlnaHQi
            Ont9fX19fX0aBgigzarKBiIGCMDasMoGxmpFJcAAARYAAAAAAAAAAQAAAAFDhXJlbW90ZV9kb2N1bWVudAABvmJvb3N0cwABvkIwMDU3MDAwLTAwMDAtNDAw
            MC04MDAwLTAwMDAwMDAwMDAwMgABgG4KbApicHJvamVjdHMvYmNueS1hcmMtc2VydmVyL2RhdGFiYXNlcy8oZGVmYXVsdCkvZG9jdW1lbnRzL2Jvb3N0cy9C
            MDA1NzAwMC0wMDAwLTQwMDAtODAwMC0wMDAwMDAwMDAwMDISBgjA2rDKBn7K5R5RAAEXAAAAAAAAAAEAAAAAQ4VyZW1vdGVfZG9jdW1lbnQAAb5ib29zdHMA
            Ab5CMDA1NzAwMC0wMDAwLTQwMDAtODAwMC0wMDAwMDAwMDAwMDMAAYA=
            """,
        "CURRENT": """
            TUFOSUZFU1QtMDAwMDA2Cg==
            """,
        "MANIFEST-000006": """
            RSpgKYoAAQEabGV2ZWxkYi5CeXRld2lzZUNvbXBhcmF0b3IHAgWrDzKFcmVtb3RlX2RvY3VtZW50AAG+Ym9vc3RTbmFwc2hvdHMAAb5hYmMAAYABBwAAAAAA
            ADWFcmVtb3RlX2RvY3VtZW50AAG+dXNlcnMAAb5zb21lb25lLW1hZGUtdXAAAYABCAAAAAAAAHIDeKUIAAECBwkAAwgEFA==
            """,
    ]

    private func realCache() throws -> URL {
        try cache(Self.real.mapValues { try XCTUnwrap(Data(base64Encoded: $0, options: .ignoreUnknownCharacters)) })
    }

    func testACacheTheRealLevelDBWrote() throws {
        let folder = try realCache()
        let found = try XCTUnwrap(ArcBoosts.read(folder).held)
        XCTAssertEqual(found.boosts.map(\.site), ["example.com", "example.org", "gallery.example"],
                       "one deleted in Arc and one dropped from the cache stay away, though the table still has them")
        let matte = found.boosts[0]
        XCTAssertEqual(matte.boost.name, "Matte Example", "the newer one in the log, not the one in the table")
        XCTAssertEqual(matte.boost.css, "body { line-height: 1.7 }")
        XCTAssertEqual(matte.boost.font, .georgia)
        XCTAssertEqual(matte.boost.size, 125)
        XCTAssertEqual(matte.boost.textCase, .upper)
        XCTAssertTrue(matte.boost.dark)
        XCTAssertNotNil(matte.boost.colour)
        XCTAssertFalse(matte.boost.off)
        XCTAssertEqual(matte.hidden.map(\.selector), ["#promo", ".ad > div"])
        XCTAssertTrue(found.boosts[1].boost.off)
        XCTAssertEqual(found.boosts[1].hidden.map(\.selector), ["#banner"])
        XCTAssertEqual(found.boosts[2].boost.css, "body { background: none }")
        XCTAssertEqual(found.scripts, 2, "one with more, and one that was nothing else")
        XCTAssertEqual(found.doubles, 0)
        XCTAssertEqual(found.strays, 0)
    }

    func testReadingLeavesArcsFolderAsItWas() throws {
        let folder = try realCache()
        func state() throws -> [String: Data] {
            try Dictionary(uniqueKeysWithValues: FileManager.default.contentsOfDirectory(atPath: folder.path).map {
                ($0, try Data(contentsOf: folder.appendingPathComponent($0)))
            })
        }
        let before = try state()
        // Not even where nothing could be written.
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path) }
        XCTAssertNotNil(ArcBoosts.read(folder).held)
        XCTAssertEqual(try state(), before)
    }

    /// Every file of it cut short and with a byte turned over, all the way
    /// through: it can't be read, or what is read is a Boost that was once
    /// in it, whole.
    func testADamagedCacheNeitherCrashesNorInvents() throws {
        let folder = try realCache()
        let files = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        var real = try XCTUnwrap(ArcBoosts.read(folder).held).boosts
        let log = folder.appendingPathComponent(try XCTUnwrap(files.first { $0.hasSuffix(".log") }))
        let writes = try Data(contentsOf: log)
        try Data().write(to: log)
        let older = try XCTUnwrap(ArcBoosts.read(folder).held).boosts
        XCTAssertEqual(older.map(\.site), ["deleted.example", "dropped.example", "example.com", "example.org", "gallery.example"])
        real += older
        try writes.write(to: log)

        var unreadable = 0, tried = 0
        for name in files {
            let file = folder.appendingPathComponent(name)
            let whole = try Data(contentsOf: file)
            for at in stride(from: 0, to: whole.count, by: name == "CURRENT" ? 1 : 7) {
                var turned = whole
                turned[at] ^= 0xFF
                for damaged in [whole.prefix(at), turned] {
                    try damaged.write(to: file)
                    tried += 1
                    switch ArcBoosts.read(folder) {
                    case .missing: XCTFail("\(name) damaged at \(at): said to be no cache")
                    case .unreadable: unreadable += 1
                    case .found(let found):
                        for boost in found.boosts where !real.contains(boost) { XCTFail("\(name) damaged at \(at): made up \(boost)") }
                    }
                }
            }
            try whole.write(to: file)
        }
        XCTAssertGreaterThan(unreadable, tried / 2, "most of it is noticed")
        XCTAssertNotNil(ArcBoosts.read(folder).held)
    }

    // MARK: - three answers

    func testNoCacheAnEmptyOneAndOneThatCantBeRead() throws {
        let nowhere = FileManager.default.temporaryDirectory.appendingPathComponent("arc-boosts-none-\(UUID().uuidString)")
        XCTAssertEqual(ArcBoosts.read(nowhere), .missing)
        XCTAssertEqual(ArcBoosts.read(try cache([:])), .missing, "an empty folder holds no cache")

        let empty = ArcBoosts.read(try cache(Made().files))
        XCTAssertEqual(empty, .found(ArcBoosts()))
        XCTAssertNil(empty.held)

        var files = Made(table: [.put("boosts/a", boost("example.com", ["css": "p{}"]))]).files
        XCTAssertNotNil(ArcBoosts.read(try cache(files)).held)
        files["000005.ldb"] = nil
        XCTAssertEqual(ArcBoosts.read(try cache(files)), .unreadable, "a table the manifest names is gone")
        files = ["CURRENT": Data("../elsewhere\n".utf8)]
        XCTAssertEqual(ArcBoosts.read(try cache(files)), .unreadable)
        XCTAssertEqual(ArcBoosts.read(try cache(["000003.log": Data()])), .unreadable)
    }

    /// A file that is a link out of the folder is not followed.
    func testALinkOutOfTheFolderIsNotFollowed() throws {
        let made = Made(table: [.put("boosts/a", boost("example.com", ["css": "p{}"]))]).files
        let elsewhere = try cache(made), folder = try cache(made)
        let table = folder.appendingPathComponent("000005.ldb")
        try FileManager.default.removeItem(at: table)
        try FileManager.default.createSymbolicLink(at: table, withDestinationURL: elsewhere.appendingPathComponent("000005.ldb"))
        XCTAssertEqual(ArcBoosts.read(folder), .unreadable)
    }

    // MARK: - the files

    func testTheNewestWriteCountsWhicheverFileItIsIn() throws {
        func css(_ text: String) -> [UInt8] { boost("example.com", ["css": text]) }
        // Newer in the log; then newer in the table, by its number.
        var made = Made(table: [.put("boosts/a", css("old{}"))], log: [.put("boosts/a", css("new{}"))])
        XCTAssertEqual(try found(made).boosts.map(\.boost.css), ["new{}"])
        made.logStart = 1
        made.tableStart = 50
        XCTAssertEqual(try found(made).boosts.map(\.boost.css), ["old{}"])
        // Deleted and put again, and put and deleted.
        made = Made(table: [.put("boosts/a", css("1{}")), .put("boosts/b", boost("example.org", ["css": "2{}"]))],
                    log: [.delete("boosts/a"), .put("boosts/a", css("3{}")), .delete("boosts/b")])
        XCTAssertEqual(try found(made).boosts.map(\.boost.css), ["3{}"])
        // A log older than the tables say isn't read.
        made = Made(log: [.put("boosts/a", css("stale{}"))])
        made.logFrom = 99
        XCTAssertEqual(ArcBoosts.read(try cache(made.files)), .found(ArcBoosts()))
    }

    func testManyBoostsPackedAndNotAndAWriteInPieces() throws {
        // Larger than one 32 KB stretch of a log, so cut in pieces there,
        // and past what a block of the table holds.
        let long = "p { margin: 0 }\n" + String(repeating: "/* the same line again */\n", count: 3000)
        let table: [Made.Write] = (0..<60).map { .put(String(format: "boosts/%03d", $0), boost("site\($0).example", ["css": "p { order: \($0) }"])) }
        for packed in [true, false] {
            var made = Made(table: table, log: [.put("boosts/long", boost("long.example", ["css": long])), .delete("boosts/007")])
            made.packed = packed
            let got = try found(made)
            XCTAssertEqual(got.boosts.count, 60)
            XCTAssertEqual(got.boosts.first { $0.site == "long.example" }?.boost.css, long)
            XCTAssertEqual(got.boosts.first { $0.site == "site41.example" }?.boost.css, "p { order: 41 }")
            XCTAssertNil(got.boosts.first { $0.site == "site7.example" })
        }
    }

    /// Only what is a document in `boosts` itself is a Boost.
    func testOtherCollectionsArentBoosts() throws {
        let one = boost("example.com", ["css": "p{}"])
        let got = try found(Made(table: [
            .put("boost/a", one), .put("boostSnapshots/a", one), .put("boosts/a/older/b", one), .put("boosts/kept", one), .put("users/a", one),
        ]))
        XCTAssertEqual(got.boosts.count, 1)
        XCTAssertEqual(got.doubles, 0)
        XCTAssertEqual(got.strays, 0)
    }

    func testSnappyAndTheChecksum() throws {
        // CRC-32C's own check value is E3069283.
        XCTAssertEqual(LevelDBRead.checksum(Array("123456789".utf8)[...]), (0xE306_9283 >> 15 | 0xE306_9283 << 17) &+ 0xA282_EAD8)
        func open(_ bytes: [UInt8]) -> [UInt8]? { try? LevelDBRead.unsnappy(bytes[...], most: 1 << 20) }
        XCTAssertEqual(open([9, 0, 97, 0b001_1110, 1, 0]), Array(repeating: 97, count: 9), "a copy runs on into itself")
        XCTAssertEqual(open([5, 0, 97, 0b000_0001, 1]), Array(repeating: 97, count: 5))
        XCTAssertNil(open([4, 0, 97, 0b000_1010, 2, 0]), "a copy from before the start")
        XCTAssertNil(open([9, 0, 97]), "shorter than it says")
        XCTAssertNil(open([1, 4, 97, 98]), "longer than it says")
        XCTAssertNil(open([0xFF, 0xFF, 0xFF, 0xFF, 0x7F, 0, 97]), "far larger than anything is")
        XCTAssertNil(open([]))
        // Whatever it is given it answers, and never with more than it said.
        var dice = Dice(seed: 7)
        for _ in 0..<3000 {
            let bytes = (0..<Int.random(in: 1...40, using: &dice)).map { _ in UInt8.random(in: 0...255, using: &dice) }
            if let out = open(bytes) { XCTAssertLessThanOrEqual(out.count, 1 << 20) }
            _ = try? LevelDBRead.records(bytes)
            _ = try? ArcBoosts.texts(in: bytes)
        }
    }

    // MARK: - a Boost of Arc's as Lun's

    func testEverythingABoostChanges() throws {
        let wheel: [String: Any] = ["primaryHueDegrees": 0, "primarySaturation": 0.7, "secondaryHueOffset": 45, "invertLightness": true]
        let got = try only(boost("*.example.com", [
            "css": "a { color: red }", "zaps": ["#promo", ".ad > div", "", "a } body { display: none"], "font": ["family": "Hoefler Text"],
            "textTransform": "capitalize", "textZoom": ["level": 90],
            "colorScheme": ["colorWheelDriven": ["_0": wheel]],
        ], ["title": "  Mine  "]))
        XCTAssertEqual(got.site, "example.com")
        XCTAssertEqual(got.boost.name, "Mine")
        XCTAssertEqual(got.boost.css, "a { color: red }")
        XCTAssertEqual(got.boost.font, .hoefler)
        XCTAssertEqual(got.boost.textCase, .title)
        XCTAssertEqual(got.boost.size, 90)
        XCTAssertTrue(got.boost.dark)
        XCTAssertFalse(got.boost.off)
        XCTAssertEqual(got.boost.colour?.saturation, 0.7)
        XCTAssertEqual(got.hidden.map(\.selector), ["#promo", ".ad > div"], "one selector each, and nothing that is more")
        XCTAssertEqual(got, BoostFile(site: got.site, boost: got.boost.kept, hidden: got.hidden))
    }

    func testOffUnlessArcSaysItIsOn() throws {
        XCTAssertTrue(try only(boost("example.com", ["css": "p{}"], ["isActive": "false"])).boost.off)
        XCTAssertTrue(try only(boost("example.com", ["css": "p{}"], ["isActive": nil])).boost.off)
        XCTAssertFalse(try only(boost("example.com", ["css": "p{}"])).boost.off)
    }

    func testOnlyThePersonsOwnCSSIsKeptAsWritten() throws {
        let css = "@import 'x.css'; body { background: url(https://tracker.example/a.png) }"
        XCTAssertEqual(try only(boost("example.com", ["css": css])).boost.css, css)
        for type in ["installed", "something new", nil] {
            let taken = try only(boost("example.com", ["css": css, "textZoom": ["level": 110]], ["type": type])).boost
            XCTAssertFalse(taken.css.contains("tracker"), taken.css)
            XCTAssertFalse(taken.css.contains("@import"), taken.css)
            XCTAssertEqual(taken.size, 110)
        }
    }

    func testFonts() throws {
        func font(_ family: String, _ css: String = "", type: String = "edited") throws -> Boost {
            try only(boost("example.com", ["font": ["family": family], "css": css, "zaps": ["#x"]], ["type": type])).boost
        }
        for face in Boost.Face.tiles { XCTAssertEqual(Boost.face(face.title), face) }
        XCTAssertEqual(try font("georgia").font, .georgia)
        XCTAssertEqual(try font("SF Pro Rounded").font, .rounded)
        XCTAssertEqual(try font("-apple-system").font, .system)
        for type in ["edited", "installed"] {
            let other = try font("Comic Sans MS", "p { color: red }", type: type)
            XCTAssertEqual(other.font, .site)
            XCTAssertTrue(other.css.contains("font-family: \"Comic Sans MS\", sans-serif !important"), other.css)
            XCTAssertTrue(other.css.hasSuffix("\np { color: red }"), "the CSS after it, so it wins")
        }
        // Nothing a name could end the rule with.
        for bad in ["x\"; } body { display: none } a { b: \"", "a\\", "url(x)", "", "a\nb"] {
            let left = try font(bad)
            XCTAssertEqual(left.font, .site)
            XCTAssertEqual(left.css, "", bad)
        }
    }

    func testSizesStayInsideLuns() throws {
        func size(_ level: Any) throws -> Int {
            try only(boost("example.com", ["textZoom": ["level": level], "zaps": ["#x"]])).boost.size
        }
        XCTAssertEqual(try size(150), 150)
        XCTAssertEqual(try size(300), Boost.sizes.upperBound)
        XCTAssertEqual(try size(50), Boost.sizes.lowerBound)
        XCTAssertEqual(try size(0), 100)
        XCTAssertEqual(try size("large"), 100)
    }

    /// The colour under Arc's knob is the colour under Lun's.
    func testTheWheelsColour() throws {
        func tint(_ hue: Double, _ sliders: [String: Any]? = nil) throws -> Tint {
            var wheel: [String: Any] = ["primaryHueDegrees": hue, "primarySaturation": 0.8, "secondaryHueOffset": 45]
            wheel["advancedSettings"] = sliders
            return try XCTUnwrap(ArcBoosts.tint(wheel))
        }
        // The full colours' own hues in Oklab.
        for (hsb, oklab) in [(0.0, 29.23), (60, 109.77), (120, 142.5), (180, 194.77), (240, 264.05), (300, 328.36), (360, 29.23), (-120, 264.05)] {
            XCTAssertEqual(try tint(hsb).hue, oklab, accuracy: 0.05, "\(hsb)")
        }
        let blue = try tint(240).light.srgb
        XCTAssertGreaterThan(blue.2, max(blue.0, blue.1))
        XCTAssertEqual(try tint(0).turn, try tint(45).hue - tint(0).hue, accuracy: 0.01)

        let plain = try tint(0), first = Tint.starting(hue: 0, saturation: 0)
        XCTAssertEqual(plain.brightness, first.brightness)
        XCTAssertEqual(plain.contrast, first.contrast)
        XCTAssertEqual(try tint(0, ["lightnessShift": 1]).brightness, 1, accuracy: 0.001)
        XCTAssertLessThan(try tint(0, ["lightnessShift": -1]).brightness, 0.2)
        XCTAssertGreaterThan(try tint(0, ["preservedSaturation": 0]).contrast, first.contrast)
        let own = try tint(0, ["preservedSaturation": 1, "preservedLightness": 1]).contrast
        XCTAssertLessThan(own, first.contrast)
        XCTAssertGreaterThan(own, 0.1, "never no colour at all")
        XCTAssertNil(ArcBoosts.tint(["invertLightness": true]))
    }

    func testOneBoostForASiteTheOneOnAndLastEdited() throws {
        func one(_ name: String, _ edited: String, _ more: [String: String?] = [:]) -> [UInt8] {
            let fields: [String: String?] = ["title": name, "lastModified": edited]
            return boost(name == "Under" ? "*.example.com" : "www.example.com", ["css": "p{}"], fields.merging(more) { $1 })
        }
        let got = try found(Made(table: [
            .put("boosts/a", one("Older", "2025-01-01T10:00:00Z")),
            .put("boosts/b", one("Under", "2025-06-01T10:00:00Z")),
            .put("boosts/c", one("Newest, off", "2026-01-01T10:00:00Z", ["isActive": "false"])),
            // Only a script: no Boost to choose, however new.
            .put("boosts/d", boost("example.com", ["js": "1"], ["lastModified": "2026-02-01T10:00:00Z"])),
        ]))
        XCTAssertEqual(got.boosts.map(\.boost.name), ["Under"])
        XCTAssertEqual(got.doubles, 2)
        XCTAssertEqual(got.scripts, 1)
    }

    func testWhatIsForNoOneSiteIsCountedAndLeft() throws {
        var writes: [Made.Write] = ["*", "example.com/path", "localhost", "exa mple.com", "*://*/*", ""].enumerated().map {
            .put("boosts/\($0.offset)", boost($0.element, ["css": "p{}"]))
        }
        writes.append(.put("boosts/7", Firestore.document("boosts/7", ["hostPattern": "example.com", "data": "not JSON"])))
        writes.append(.put("boosts/8", [0xFF, 0xFF]))
        // Untouched in Arc: nothing to bring, nothing to say.
        writes.append(.put("boosts/9", boost("example.net", [:])))
        let got = try found(Made(table: writes))
        XCTAssertEqual(got, { var none = ArcBoosts(); none.strays = 8; return none }())
    }

    // MARK: - put on

    func testTheyArePutOnAndNothingHereIsChanged() throws {
        let browser = Browser(record: WindowRecord())
        defer { browser.closeAll() }
        browser.curtain.hide(Veil(selector: "#mine", label: "Mine", note: nil, date: Date()), on: "zapped.example")
        SiteStyles.shared.set(Boost(name: "Mine", css: "p{}"), on: "own.example")
        let read = ArcBoosts.Read.found(try found(Made(table: [
            .put("boosts/a", boost("example.com", ["css": "a{}", "js": "1", "zaps": ["#promo"]])),
            .put("boosts/b", boost("off.example", ["zaps": ["#gone"]], ["isActive": "false"])),
            .put("boosts/c", boost("own.example", ["css": "b{}", "zaps": ["#x"]])),
            .put("boosts/d", boost("zapped.example", ["css": "c{}"], ["isActive": "false"])),
        ])))

        var took = browser.takeBoosts(read)
        XCTAssertEqual(took, ArcBoosts.Took(brought: 2, kept: 2, scripts: 1))
        XCTAssertEqual(SiteStyles.shared.boost(on: "example.com").css, "a{}")
        XCTAssertEqual(browser.curtain.veils(on: "example.com").map(\.selector), ["#promo"])
        XCTAssertTrue(browser.curtain.css(on: "example.com").contains("#promo"))
        XCTAssertTrue(SiteStyles.shared.isOff("off.example"))
        XCTAssertEqual(browser.curtain.css(on: "off.example"), "", "kept, and not hidden while it is off")
        XCTAssertEqual(SiteStyles.shared.boost(on: "own.example").name, "Mine")
        XCTAssertTrue(browser.curtain.veils(on: "own.example").isEmpty)
        XCTAssertFalse(SiteStyles.shared.isOff("zapped.example"), "what the person hid there stays hidden")

        let styles = SiteStyles.shared.byHost, hidden = browser.curtain.byHost
        took = browser.takeBoosts(read)
        XCTAssertEqual(took.brought, 0)
        XCTAssertEqual(took.line, "No new Boosts: their sites have one here already")
        XCTAssertEqual(SiteStyles.shared.byHost, styles)
        XCTAssertEqual(browser.curtain.byHost, hidden)
    }

    func testAllOfItInOneCall() throws {
        let browser = Browser(record: WindowRecord())
        defer { browser.closeAll() }
        func take() -> ArcBoosts.Took? {
            let said = expectation(description: "said")
            var took: ArcBoosts.Took?
            browser.takeArcBoosts { took = $0; said.fulfill() }
            wait(for: [said], timeout: 20)
            return took
        }
        let folder = ArcBoosts.folder
        XCTAssertTrue(folder.path.hasPrefix(Chromium.base.path), "never the person's own from a test")
        XCTAssertEqual(take(), ArcBoosts.Took())
        XCTAssertNil(take()?.line, "no Arc cache, nothing said")

        folders.append(Chromium.base.appendingPathComponent("firestore"))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (name, data) in Made(table: [.put("boosts/a", boost("example.com", ["css": "a{}"]))]).files {
            try data.write(to: folder.appendingPathComponent(name))
        }
        XCTAssertEqual(take()?.line, "1 Boost")
        XCTAssertTrue(SiteStyles.shared.boosted("example.com"))

        try Data("no".utf8).write(to: folder.appendingPathComponent("000005.ldb"))
        XCTAssertEqual(take()?.line, "Arc's Boosts couldn't be read; the rest came over")
    }

    /// In the welcome they come with the spaces, and don't wait on them: here
    /// Arc's sidebar is the one that can't be read.
    func testTheWelcomeBringsThemThoughTheSpacesCantBeRead() async throws {
        try MadeUpArc.install(Data("no sidebar".utf8))
        defer { MadeUpArc.remove() }
        folders.append(Chromium.base.appendingPathComponent("firestore"))
        try FileManager.default.createDirectory(at: ArcBoosts.folder, withIntermediateDirectories: true)
        for (name, data) in Made(table: [.put("boosts/a", boost("example.com", ["css": "a{}", "js": "1"])), .put("boosts/b", boost("two.example", ["css": "b{}"]))]).files {
            try data.write(to: ArcBoosts.folder.appendingPathComponent(name))
        }
        let browser = Browser(record: WindowRecord())
        defer { browser.closeAll() }
        let source = try XCTUnwrap(MadeUpArc.source)
        let over = expectation(description: "brought over")
        var came: Haul?
        browser.bringOver([.init(source: source, profile: source.usual)], [.spaces], now: { _ in }, done: { came = $0; over.fulfill() })
        await fulfillment(of: [over], timeout: 20)
        XCTAssertEqual(came?.took, SidebarTook(boosts: 2))
        XCTAssertEqual(came?.lines[.spaces]?.stage, .here)
        XCTAssertEqual(came?.said, "2 Boosts\nArc's spaces: nothing readable.\nArc's Boosts: 1 had a script, which Lun leaves out.")
        XCTAssertTrue(SiteStyles.shared.boosted("two.example"))
    }

    func testWhatIsSaid() {
        XCTAssertNil(ArcBoosts.Took().line)
        XCTAssertEqual(ArcBoosts.Took(brought: 7, scripts: 2).line, "7 Boosts. 2 had a script, which Lun leaves out")
        XCTAssertEqual(ArcBoosts.Took(brought: 1, kept: 1, left: 3).line,
                       "1 Boost. 1 site kept the one it has here. 3 left behind: Lun has one for each site")
        XCTAssertEqual(ArcBoosts.Took(scripts: 1).line, "No Boosts. 1 had a script, which Lun leaves out")
        var found = ArcBoosts()
        found.scripts = 1
        XCTAssertEqual(found.detail, "None that Lun can wear. 1 has a script, which Lun leaves out")

        // In the welcome, only what didn't come.
        XCTAssertNil(ArcBoosts.Took().trouble)
        XCTAssertNil(ArcBoosts.Took(brought: 7).trouble)
        XCTAssertNil(ArcBoosts.Took(kept: 7, scripts: 2).trouble, "brought before")
        XCTAssertEqual(ArcBoosts.Took(unreadable: true).trouble, "Arc's Boosts: nothing readable.")
        XCTAssertEqual(ArcBoosts.Took(brought: 7, scripts: 2, left: 1).trouble,
                       "Arc's Boosts: 2 had a script, which Lun leaves out; 1 left behind, as Lun has one for each site.")
    }

    // MARK: - making a cache

    private func cache(_ files: [String: Data]) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("arc-boosts-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        folders.append(folder)
        for (name, data) in files { try data.write(to: folder.appendingPathComponent(name)) }
        return folder
    }

    private func found(_ made: Made) throws -> ArcBoosts { try XCTUnwrap(ArcBoosts.read(try cache(made.files)).held) }

    private func only(_ document: [UInt8]) throws -> BoostFile {
        let got = try found(Made(table: [.put("boosts/a", document)]))
        XCTAssertEqual(got.boosts.count, 1)
        return try XCTUnwrap(got.boosts.first)
    }

    /// A Boost's document as Arc keeps it: `fields` over the usual ones, nil
    /// for one that isn't there.
    private func boost(_ host: String, _ data: [String: Any], _ fields: [String: String?] = [:]) -> [UInt8] {
        let json = (try? JSONSerialization.data(withJSONObject: data)).map { String(decoding: $0, as: UTF8.self) } ?? ""
        let usual: [String: String?] = ["hostPattern": host, "data": json, "type": "edited", "isActive": "true",
                                        "title": "", "lastModified": "2026-01-01T10:00:00Z", "creatorID": "made-up"]
        return Firestore.document("boosts/made-up", usual.merging(fields) { $1 }.compactMapValues { $0 })
    }
}

/// The same numbers each run.
private struct Dice: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return state ^ state >> 31
    }
}

/// Firestore's shapes, as far as a Boost's document goes.
private enum Firestore {
    static func varint(_ number: Int) -> [UInt8] {
        var bytes: [UInt8] = [], left = number
        while left > 0x7F { bytes.append(UInt8(left & 0x7F) | 0x80); left >>= 7 }
        return bytes + [UInt8(left)]
    }

    static func sized(_ bytes: [UInt8]) -> [UInt8] { varint(bytes.count) + bytes }

    private static func part(_ number: Int, _ bytes: [UInt8]) -> [UInt8] { varint(number << 3 | 2) + sized(bytes) }
    private static func part(_ number: Int, _ text: String) -> [UInt8] { part(number, Array(text.utf8)) }

    static func document(_ path: String, _ fields: [String: String]) -> [UInt8] {
        var all = part(1, "projects/bcny-arc-server/databases/(default)/documents/\(path)")
        for (name, text) in fields.sorted(by: { $0.key < $1.key }) {
            let value = part(2, part(17, text))
            all += part(2, part(1, name) + value)
        }
        // When it was made: a number inside, to be stepped over.
        var made: [UInt8] = [8]
        made += varint(1_766_500_000)
        all += part(3, made)
        return part(2, all)
    }

    static func key(_ path: String) -> [UInt8] {
        var key: [UInt8] = [0x85]
        key += Array("remote_document".utf8)
        key += [0, 1]
        for part in path.split(separator: "/") {
            key.append(0xBE)
            key += Array(part.utf8)
            key += [0, 1]
        }
        key.append(0x80)
        return key
    }
}

/// A LevelDB folder with one table and one log.
private struct Made {
    enum Write {
        case put(String, [UInt8])
        case delete(String)

        var key: [UInt8] {
            switch self {
            case .put(let path, _), .delete(let path): return Firestore.key(path)
            }
        }
        var value: [UInt8]? {
            if case .put(_, let value) = self { return value }
            return nil
        }
    }

    var table: [Write] = []
    var log: [Write] = []
    var packed = true
    /// The sequence numbers each begins at, and the oldest log in use.
    var tableStart = 1
    var logStart = 1000
    var logFrom = 3

    init(table: [Write] = [], log: [Write] = []) {
        self.table = table
        self.log = log
    }

    var files: [String: Data] {
        var change: [UInt8] = [1]
        change += Firestore.sized(Array("leveldb.BytewiseComparator".utf8))
        change.append(2)
        change += Firestore.varint(logFrom)
        change += [3, 9, 4, 0x7F]
        var files = ["CURRENT": Data("MANIFEST-000002\n".utf8), "000003.log": Data(Self.framed(log.isEmpty ? [] : [batch]))]
        if !table.isEmpty {
            // In the order of the keys, each with its number and kind after it.
            var rows: [Row] = []
            for (at, write) in table.enumerated() {
                let kind: UInt64 = write.value == nil ? 0 : 1
                rows.append((write.key + Self.fixed(UInt64(tableStart + at) << 8 | kind, 8), write.value ?? []))
            }
            rows.sort { $0.key.lexicographicallyPrecedes($1.key) }
            let bytes = Self.table(rows, packed: packed)
            files["000005.ldb"] = Data(bytes)
            change += [7, 0, 5]
            change += Firestore.varint(bytes.count)
            change += Firestore.sized(rows[0].key)
            change += Firestore.sized(rows[rows.count - 1].key)
        }
        files["MANIFEST-000002"] = Data(Self.framed([change]))
        return files
    }

    private typealias Row = (key: [UInt8], value: [UInt8])

    private var batch: [UInt8] {
        var batch = Self.fixed(UInt64(logStart), 8)
        batch += Self.fixed(UInt64(log.count), 4)
        for write in log {
            batch.append(write.value == nil ? 0 : 1)
            batch += Firestore.sized(write.key)
            if let value = write.value { batch += Firestore.sized(value) }
        }
        return batch
    }

    private static func fixed(_ number: UInt64, _ width: Int) -> [UInt8] {
        (0..<width).map { UInt8(truncatingIfNeeded: number >> UInt64($0 * 8)) }
    }

    /// Records as a log keeps them, in pieces where they pass 32 KB.
    private static func framed(_ records: [[UInt8]]) -> [UInt8] {
        var out: [UInt8] = []
        for record in records {
            var rest = record[...], first = true
            repeat {
                var left = 32_768 - out.count % 32_768
                if left < 7 { out += [UInt8](repeating: 0, count: left); left = 32_768 }
                var piece = Array(rest.prefix(left - 7))
                rest = rest.dropFirst(piece.count)
                let size = fixed(UInt64(piece.count), 2)
                let kind: UInt8 = first ? (rest.isEmpty ? 1 : 2) : (rest.isEmpty ? 4 : 3)
                piece.insert(kind, at: 0)
                out += fixed(UInt64(LevelDBRead.checksum(piece[...])), 4)
                out += size
                out += piece
                first = false
            } while !rest.isEmpty
        }
        return out
    }

    private static func table(_ rows: [Row], packed: Bool) -> [UInt8] {
        var out: [UInt8] = []
        func add(_ block: [UInt8]) -> [UInt8] {
            var body = packed ? snappy(block) : block
            let place = Firestore.varint(out.count) + Firestore.varint(body.count)
            body.append(packed ? 1 : 0)
            out += body
            out += fixed(UInt64(LevelDBRead.checksum(body[...])), 4)
            return place
        }
        var index: [Row] = []
        for start in stride(from: 0, to: rows.count, by: 9) {
            let some = Array(rows[start..<min(start + 9, rows.count)])
            index.append((some[some.count - 1].key, add(block(some))))
        }
        var footer = add(block([]))
        footer += add(block(index))
        footer += [UInt8](repeating: 0, count: 40 - footer.count)
        out += footer
        out += [0x57, 0xFB, 0x80, 0x8B, 0x24, 0x75, 0x47, 0xDB]
        return out
    }

    /// Each key without what it shares with the one before.
    private static func block(_ rows: [Row]) -> [UInt8] {
        var out: [UInt8] = [], before: [UInt8] = []
        for row in rows {
            let shared = zip(before, row.key).prefix { $0 == $1 }.count
            out += Firestore.varint(shared)
            out += Firestore.varint(row.key.count - shared)
            out += Firestore.varint(row.value.count)
            out += row.key.dropFirst(shared)
            out += row.value
            before = row.key
        }
        out += fixed(0, 4)
        out += fixed(1, 4)
        return out
    }

    /// Bytes as they are, and a copy wherever four of them came before.
    private static func snappy(_ bytes: [UInt8]) -> [UInt8] {
        var out = Firestore.varint(bytes.count), seen: [ArraySlice<UInt8>: Int] = [:], plain: [UInt8] = [], at = 0
        func flush() {
            guard !plain.isEmpty else { return }
            if plain.count <= 60 {
                out.append(UInt8(plain.count - 1) << 2)
            } else {
                out.append(61 << 2)
                out += fixed(UInt64(plain.count - 1), 2)
            }
            out += plain
            plain = []
        }
        while at < bytes.count {
            let four = bytes[at..<min(at + 4, bytes.count)]
            if four.count == 4, let from = seen[four], at - from < 65_536 {
                var length = 4
                while length < 64, at + length < bytes.count, bytes[from + length] == bytes[at + length] { length += 1 }
                flush()
                out.append(UInt8(length - 1) << 2 | 2)
                out += fixed(UInt64(at - from), 2)
                at += length
            } else {
                if four.count == 4 { seen[four] = at }
                plain.append(bytes[at])
                at += 1
                if plain.count == 60_000 { flush() }
            }
        }
        flush()
        return out
    }
}
