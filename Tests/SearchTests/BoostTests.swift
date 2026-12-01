import AppKit
import XCTest
@testable import Search

/// Boost: what each control writes into the page's sheet, how a site's
/// Boost is kept, styles.json read into it, and which tabs have the button.
@MainActor
final class BoostTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    private func folder() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("boost-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    // MARK: - the CSS each control writes

    func testTheColourIsALayerMultipliedOverThePage() throws {
        XCTAssertNil(Boost.tintCSS(nil))
        XCTAssertNil(Boost.tintCSS("Chartreuse"), "not one Lun offers")
        let css = try XCTUnwrap(Boost.tintCSS("Blue"))
        let wash = try XCTUnwrap(Boost.wash("Blue"))
        XCTAssertTrue(css.hasPrefix("html::after {"), css)
        for part in ["position: fixed !important", "inset: 0 !important", "pointer-events: none !important",
                     "z-index: 2147483647 !important", "mix-blend-mode: multiply !important",
                     "background: \(wash) !important"] {
            XCTAssertTrue(css.contains(part), part)
        }
        XCTAssertFalse(css.contains("filter"), "nothing on the page itself")
        // Pale: white comes out near white, so text on it keeps its contrast.
        let lab = try XCTUnwrap(OKLab(hex: wash))
        XCTAssertGreaterThan(lab.L, 0.93)
        XCTAssertLessThan(lab.chroma, 0.06)
        // Each of the eight is a space colour, and a different one.
        XCTAssertEqual(Boost.tints.count, 8)
        XCTAssertEqual(Set(Boost.tints.compactMap(Boost.swatch)).count, 8)
        for name in Boost.tints {
            XCTAssertEqual(Boost.swatch(name), SpaceGradient.swatches.first { $0.name == name }?.hex, name)
        }
    }

    func testBrightnessAndContrastFilterTheBackdrop() throws {
        XCTAssertNil(Boost.lightCSS(brightness: 1, contrast: 1))
        let brighter = try XCTUnwrap(Boost.lightCSS(brightness: 1.2, contrast: 1))
        XCTAssertTrue(brighter.hasPrefix("html::before {"), brighter)
        XCTAssertTrue(brighter.contains("backdrop-filter: brightness(1.2) !important"), brighter)
        XCTAssertTrue(brighter.contains("-webkit-backdrop-filter: brightness(1.2) !important"), brighter)
        XCTAssertFalse(brighter.contains("contrast("))
        XCTAssertTrue(brighter.contains("pointer-events: none !important"))
        let both = try XCTUnwrap(Boost.lightCSS(brightness: 0.8, contrast: 1.1))
        XCTAssertTrue(both.contains("backdrop-filter: brightness(0.8) contrast(1.1) !important"), both)
    }

    func testAFaceIsForcedOnTextButNotOnIcons() throws {
        XCTAssertNil(Boost.fontCSS(.site), "the site's own: nothing")
        for face in Boost.Face.allCases where face != .site {
            let css = try XCTUnwrap(Boost.fontCSS(face))
            XCTAssertTrue(css.hasPrefix("body, body :not("), css)
            XCTAssertTrue(css.contains("font-family: \(try XCTUnwrap(face.stack)) !important"), css)
        }
        XCTAssertTrue(try XCTUnwrap(Boost.Face.serif.stack).hasPrefix("ui-serif"))
        XCTAssertTrue(try XCTUnwrap(Boost.Face.rounded.stack).hasPrefix("ui-rounded"))
        XCTAssertTrue(try XCTUnwrap(Boost.Face.mono.stack).hasPrefix("ui-monospace"))
        for spared in ["i", "svg *", "code", "pre *", "[class*=\"icon\" i]", "[class^=\"fa\" i]", "[class*=\"material\" i]"] {
            XCTAssertTrue(Boost.spared.contains(spared), spared)
        }
    }

    func testTextSizeZoomsTheOutermostTextBlocks() throws {
        XCTAssertNil(Boost.sizeCSS(0))
        let larger = try XCTUnwrap(Boost.sizeCSS(1))
        XCTAssertTrue(larger.contains("zoom: 1.1 !important"), larger)
        XCTAssertTrue(larger.hasPrefix(":is(\(Boost.blocks)):not(:is(\(Boost.blocks)) *)"), larger)
        XCTAssertTrue(try XCTUnwrap(Boost.sizeCSS(-2)).contains("zoom: 0.8 !important"))
        XCTAssertTrue(try XCTUnwrap(Boost.sizeCSS(4)).contains("zoom: 1.4 !important"))
        XCTAssertEqual(Boost.percent(-2), 80)
        XCTAssertEqual(Boost.percent(4), 140)
    }

    func testTheSheetIsTheControlsThenYourCSS() {
        XCTAssertEqual(Boost().sheet, "")
        XCTAssertEqual(Boost(css: "p { color: red }").sheet, "p { color: red }", "CSS alone is the sheet as written")
        let boost = Boost(tint: "Teal", brightness: 1.1, contrast: 1, font: .serif, size: 1, css: "p { color: red }")
        let lines = boost.sheet.components(separatedBy: "\n")
        XCTAssertEqual(lines.count, 5)
        XCTAssertTrue(lines[0].hasPrefix("html::after"))
        XCTAssertTrue(lines[1].hasPrefix("html::before"))
        XCTAssertTrue(lines[2].hasPrefix("body, body :not("))
        XCTAssertTrue(lines[3].hasPrefix(":is("))
        XCTAssertEqual(lines[4], "p { color: red }", "yours last, so it wins")
    }

    func testAmountsNearNoneAreNoneAndTheRestIsHeldInRange() {
        let near = Boost(brightness: 1.02, contrast: 0.98)
        XCTAssertTrue(near.isEmpty, "a slider let go by its middle")
        XCTAssertEqual(near.generated, "")
        let far = Boost(tint: "Plaid", brightness: 3, contrast: 0.1, size: 12, css: " \n ").kept
        XCTAssertNil(far.tint)
        XCTAssertEqual(far.brightness, Boost.levels.upperBound)
        XCTAssertEqual(far.contrast, Boost.levels.lowerBound)
        XCTAssertEqual(far.size, Boost.sizes.upperBound)
        XCTAssertEqual(far.css, "")
    }

    // MARK: - kept by site

    func testABoostIsKeptAndReadBack() throws {
        let file = folder().appendingPathComponent("boosts.json")
        let styles = SiteStyles(file: file)
        styles.on = true
        let boost = Boost(tint: "Pink", brightness: 0.9, contrast: 1.2, font: .rounded, size: -1, css: "a { color: red }")
        styles.set(boost, on: "example.com")
        styles.set(Boost(brightness: 1.01), on: "nothing.example")
        XCTAssertEqual(styles.hosts, ["example.com"], "a Boost that changes nothing is none")
        XCTAssertTrue(styles.boosted("example.com"))
        XCTAssertFalse(styles.boosted("nothing.example"))
        XCTAssertFalse(styles.boosted(nil))
        styles.writeNow()

        let again = SiteStyles(file: file)
        XCTAssertEqual(again.boost(on: "example.com"), boost)
        XCTAssertEqual(again.written(on: "example.com"), "a { color: red }")
        XCTAssertNil(again.css(on: "example.com"), "off, no page wears it")
        again.on = true
        XCTAssertEqual(again.css(on: "example.com"), boost.sheet)

        // Your CSS changed alone keeps the rest.
        again.set("b { color: blue }", on: "example.com")
        XCTAssertEqual(again.boost(on: "example.com").tint, "Pink")
        XCTAssertEqual(again.written(on: "example.com"), "b { color: blue }")

        again.remove(on: "example.com")
        XCTAssertTrue(again.hosts.isEmpty, "Reset forgets the site")
        XCTAssertEqual(again.boost(on: "example.com"), Boost())
    }

    func testStylesJsonBecomesEachSitesOwnCSS() throws {
        let here = folder()
        let legacy = here.appendingPathComponent("styles.json")
        let file = here.appendingPathComponent("boosts.json")
        let old = ["example.com": "p { color: red }", "blank.example": "  \n"]
        let written = try JSONEncoder().encode(old)
        try written.write(to: legacy)

        let styles = SiteStyles(file: file, legacy: legacy)
        styles.on = true
        XCTAssertEqual(styles.hosts, ["example.com"])
        XCTAssertEqual(styles.written(on: "example.com"), "p { color: red }")
        XCTAssertEqual(styles.css(on: "example.com"), "p { color: red }", "worn exactly as before")
        XCTAssertEqual(styles.boost(on: "example.com").tint, nil)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path), "written out as Boosts at once")
        XCTAssertEqual(try Data(contentsOf: legacy), written, "styles.json left as it was")

        // Once there is boosts.json, styles.json is not read again.
        try JSONEncoder().encode(["other.example": "a {}"]).write(to: legacy)
        let again = SiteStyles(file: file, legacy: legacy)
        XCTAssertEqual(again.hosts, ["example.com"])

        // A boosts.json in styles.json's shape (a build between) reads too.
        let shaped = here.appendingPathComponent("shaped.json")
        try JSONEncoder().encode(["x.example": "i {}"]).write(to: shaped)
        XCTAssertEqual(SiteStyles(file: shaped).written(on: "x.example"), "i {}")
    }

    func testAFileFromAnotherVersionStillOpens() throws {
        let json = #"{"a.example": {"css": "p {}", "font": "comic-sans", "future": 1}, "b.example": {"tint": "Teal"}}"#
        let found = try XCTUnwrap(SiteStyles.decode(Data(json.utf8)))
        XCTAssertEqual(found["a.example"], Boost(css: "p {}"), "a face Lun doesn't know is the site's own")
        XCTAssertEqual(found["b.example"], Boost(tint: "Teal"))
    }

    // MARK: - the button

    func testOnlyAWebsiteInATabThatKeepsThingsHasTheButton() throws {
        XCTAssertNil(BoostDoor.host(for: nil))
        let web = Tab(bench: true)
        web.restore(url: try XCTUnwrap(URL(string: "https://www.example.com/a")), title: "A")
        XCTAssertEqual(BoostDoor.host(for: web), "example.com")

        let shy = Tab(shy: true, bench: true)
        shy.restore(url: try XCTUnwrap(URL(string: "https://www.example.com/a")), title: "A")
        XCTAssertNil(BoostDoor.host(for: shy), "a private tab keeps nothing")

        let own = Tab(bench: true)
        own.show(InternalPage(.history))
        XCTAssertNil(BoostDoor.host(for: own), "one of Lun's own pages")

        let file = Tab(bench: true)
        file.restore(url: URL(fileURLWithPath: "/tmp/page.html"), title: "Page")
        XCTAssertNil(BoostDoor.host(for: file), "a file is no site")
    }

    func testTheButtonCountsWhatIsHiddenAndStandsOut() {
        let curtain = Shared.curtain
        let styles = SiteStyles(file: folder().appendingPathComponent("boosts.json"))
        let host = "boost-count.example"
        curtain.restoreAll(on: host)
        defer { curtain.restoreAll(on: host) }

        XCTAssertEqual(BoostDoor.count(host, curtain: curtain), 0)
        XCTAssertFalse(BoostDoor.strong(host, curtain: curtain, styles: styles), "quiet at rest")
        curtain.hide(Veil(selector: "#a", label: "A", note: nil, date: Date()), on: host)
        curtain.hide(Veil(selector: "#b", label: "B", note: nil, date: Date()), on: host)
        XCTAssertEqual(BoostDoor.count(host, curtain: curtain), 2)
        XCTAssertTrue(BoostDoor.strong(host, curtain: curtain, styles: styles), "something hidden")
        curtain.restoreAll(on: host)
        XCTAssertFalse(BoostDoor.strong(host, curtain: curtain, styles: styles))
        styles.set(Boost(font: .serif), on: host)
        XCTAssertTrue(BoostDoor.strong(host, curtain: curtain, styles: styles), "a Boost")
        XCTAssertEqual(BoostDoor.count(nil, curtain: curtain), 0)

        XCTAssertNil(BoostDoor.said(0))
        XCTAssertEqual(BoostDoor.said(3), "3")
        XCTAssertEqual(BoostDoor.said(120), "99+")
    }
}
