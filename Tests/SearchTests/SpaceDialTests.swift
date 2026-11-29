import AppKit
import SwiftUI
import XCTest
@testable import Search

/// The strength's dial and a space's colour of its own (SpaceGradient.swift):
/// the three steps there were sit on the dial and draw exactly as they did,
/// a list or a sync from before reads, a Search from before is told the
/// nearest step and the nearest plain colour, and what it changes there
/// wins over the newer field it can't see.
@MainActor
final class SpaceDialTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    // MARK: - the steps on the dial

    func testTheStepsSitOnTheDial() {
        XCTAssertEqual(StrengthStep.allCases.map(\.level), [0, 0.5, 0.75])
        XCTAssertEqual(SpaceStrength.subtle.level, 0)
        XCTAssertEqual(SpaceStrength.rich.level, 0.5)
        XCTAssertEqual(SpaceStrength.vivid.level, 0.75)
        XCTAssertEqual(SpaceStrength.most.level, 1)
        for step in StrengthStep.allCases {
            XCTAssertEqual(SpaceStrength(step).step, step)
            XCTAssertEqual(SpaceStrength(step).name, step.name)
        }
        // The nearest step, halfway the stronger.
        XCTAssertEqual(SpaceStrength(0.2499).step, .subtle)
        XCTAssertEqual(SpaceStrength(0.25).step, .rich)
        XCTAssertEqual(SpaceStrength(0.6249).step, .rich)
        XCTAssertEqual(SpaceStrength(0.625).step, .vivid)
        XCTAssertEqual(SpaceStrength(1).step, .vivid)
        // Outside, or no number: brought inside.
        XCTAssertEqual(SpaceStrength(4), .most)
        XCTAssertEqual(SpaceStrength(-1), .subtle)
        XCTAssertEqual(SpaceStrength(.nan), .subtle)
        XCTAssertEqual(SpaceStrength(.infinity), .subtle)
        XCTAssertEqual(SpaceStrength(0.9).name, "90%")
    }

    /// The knob let go a hair from a step lands on it; further, it stays.
    func testTheKnobLandsOnAStepNearIt() {
        XCTAssertEqual(SpaceStrength(snapping: 0.51), .rich)
        XCTAssertEqual(SpaceStrength(snapping: 0.74), .vivid)
        XCTAssertEqual(SpaceStrength(snapping: 0.01), .subtle)
        XCTAssertEqual(SpaceStrength(snapping: 0.53).level, 0.53)
        XCTAssertEqual(SpaceStrength(snapping: 0.9).level, 0.9)
    }

    /// The three steps as the code before the dial drew them, written out
    /// here: each draws exactly so on the dial, for every colour there is.
    func testTheStepsDrawExactlyAsTheyDid() {
        func opacity(_ step: StrengthStep, dark: Bool) -> Double {
            switch step {
            case .subtle: return dark ? Spaces.washDark : Spaces.washLight
            case .rich: return dark ? 0.22 : 0.18
            case .vivid: return dark ? 0.40 : 0.30
            }
        }
        func tone(_ step: StrengthStep, _ colour: OKLab, dark: Bool) -> OKLab {
            let (boost, band): (Double, ClosedRange<Double>) = {
                switch step {
                case .subtle: return (1, 0...1)
                case .rich: return (1.15, dark ? 0...0.72 : 0...1)
                case .vivid: return (1.3, dark ? 0.48...0.58 : 0.62...1)
                }
            }()
            let chroma = colour.chroma, wanted = min(chroma * boost, max(chroma, OKLab.mostChroma))
            let scale = chroma > 1e-9 ? wanted / chroma : 1
            return OKLab(L: min(max(colour.L, band.lowerBound), band.upperBound), a: colour.a * scale, b: colour.b * scale)
        }
        func grain(_ step: StrengthStep, dark: Bool) -> Double {
            let base = dark ? Grain.dark : Grain.light
            switch step {
            case .subtle: return base
            case .rich: return base * 1.25
            case .vivid: return base * 1.5
            }
        }
        var colours = SpaceGradient.swatches.map { OKLab(hex: $0.hex)! }
        for hue in stride(from: 0.0, to: 360, by: 20) {
            for lightness in [0.3, 0.56, 0.7, 0.8, 0.95] { colours.append(OKLab(lightness: lightness, chroma: 0.25, hue: hue)) }
        }
        for step in StrengthStep.allCases {
            let strength = SpaceStrength(step)
            for dark in [false, true] {
                XCTAssertEqual(strength.opacity(dark: dark), opacity(step, dark: dark), "\(step)")
                XCTAssertEqual(strength.grain(dark: dark), grain(step, dark: dark), "\(step)")
                for colour in colours {
                    XCTAssertEqual(strength.tone(colour, dark: dark), tone(step, colour, dark: dark), "\(step) \(colour)")
                }
                for (_, preset) in SpaceGradient.presets {
                    let old = preset.drawn.map { tone(step, $0, dark: dark) }
                    XCTAssertEqual(preset.stops(strength: strength, dark: dark).count, 24)
                    XCTAssertEqual(preset.drawn.map { strength.tone($0, dark: dark) }, old)
                }
            }
        }
    }

    /// One smooth run: never weaker further along, no jump between two
    /// places a hair apart, and the top far past Vivid.
    func testTheDialRunsSmoothlyAndPastVivid() {
        let blue = OKLab(hex: SpaceGradient.swatches[7].hex)!.held
        for dark in [false, true] {
            var last = SpaceStrength.subtle.opacity(dark: dark)
            var lastTone = SpaceStrength.subtle.tone(blue, dark: dark)
            for step in 1...200 {
                let strength = SpaceStrength(Double(step) / 200)
                let now = strength.opacity(dark: dark), tone = strength.tone(blue, dark: dark)
                XCTAssertGreaterThanOrEqual(now, last, "\(strength)")
                XCTAssertLessThan(now - last, 0.02, "no jump at \(strength)")
                XCTAssertLessThan(abs(tone.L - lastTone.L), 0.02, "no jump at \(strength)")
                XCTAssertGreaterThanOrEqual(strength.grain(dark: dark), SpaceStrength(Double(step - 1) / 200).grain(dark: dark))
                last = now
                lastTone = tone
            }
            XCTAssertGreaterThan(SpaceStrength.most.opacity(dark: dark), SpaceStrength.vivid.opacity(dark: dark) * 1.75)
            XCTAssertGreaterThanOrEqual(SpaceStrength.most.opacity(dark: dark), 0.7, "all but the colour whole")
        }
    }

    // MARK: - stored

    /// A list from before the dial reads its step as the dial's place; a
    /// space on a step writes as it did, with no "dial"; one off its step
    /// writes the step nearest it beside the dial, which a Search from
    /// before reads.
    func testOldStepsLoadAndAStepWritesAsBefore() throws {
        for step in StrengthStep.allCases {
            let text = #"[{"id":"00000000-0000-0000-0000-000000000001","name":"P","colour":1,"strength":"\#(step.rawValue)"}]"#
            let spaces = try JSONDecoder().decode([Space].self, from: Data(text.utf8))
            XCTAssertEqual(spaces[0].washStrength, SpaceStrength(step))
            XCTAssertNil(spaces[0].dial)
        }

        var space = Space(id: UUID(), name: "Studio", colour: 3)
        space.wear(.rich)
        XCTAssertEqual(space.strength, .rich)
        XCTAssertNil(space.dial)
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(space), as: UTF8.self).contains("dial"))
        space.wear(.subtle)
        XCTAssertNil(space.strength, "Subtle is kept as none")
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(space), as: UTF8.self).contains("strength"))

        space.wear(SpaceStrength(0.9))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(space)) as? [String: Any])
        XCTAssertEqual(object["strength"] as? String, "vivid", "the nearest step, for a Search from before")
        XCTAssertEqual(object["dial"] as? Double, 0.9)
        let back = try JSONDecoder().decode(Space.self, from: JSONEncoder().encode(space))
        XCTAssertEqual(back, space)
        XCTAssertEqual(back.washStrength.level, 0.9)

        // What a Search from before reads of it: the step, and nothing fails.
        struct Before: Decodable { var name: String; var colour: Int; var strength: String? }
        let before = try JSONDecoder().decode(Before.self, from: JSONEncoder().encode(space))
        XCTAssertEqual(before.strength, "vivid")
    }

    /// A Search from before the dial changes the step and leaves the dial
    /// as it was: the step is the newer word, and the dial gives way.
    func testAStepChangedByAnOlderSearchWins() {
        var space = Space(id: UUID(), name: "Studio", colour: 3)
        space.wear(SpaceStrength(0.95))
        space.strength = .rich
        XCTAssertEqual(space.washStrength, .rich)
        space.strength = nil
        XCTAssertEqual(space.washStrength, .subtle)
        // The same step again: the dial still near it stands.
        space.strength = .vivid
        XCTAssertEqual(space.washStrength.level, 0.95)
    }

    /// A dial that doesn't read is never the end of the list: the step stands.
    func testADamagedDialNeverCostsTheList() throws {
        for damaged in [#""loud""#, "null", "{}", "[]", "true"] {
            let text = #"[{"id":"00000000-0000-0000-0000-000000000001","name":"P","colour":4,"strength":"rich","dial":"# + damaged + "}]"
            let spaces = try JSONDecoder().decode([Space].self, from: Data(text.utf8))
            XCTAssertEqual(spaces.count, 1, damaged)
            XCTAssertEqual(spaces[0].washStrength, .rich, damaged)
        }
        let past = try JSONDecoder().decode([Space].self, from: Data(#"[{"id":"00000000-0000-0000-0000-000000000001","name":"P","colour":4,"strength":"vivid","dial":7}]"#.utf8))
        XCTAssertEqual(past[0].washStrength, .most, "past the top: the top")
    }

    func testTheDialIsSetAndWrittenWhenLetGo() throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let browser = Browser(record: WindowRecord())
        let old = (browser.prefs.usesSpaces, browser.spaces)
        defer {
            browser.closeAll()
            browser.prefs.usesSpaces = old.0
            browser.spaces = old.1
            Spaces.write(old.1, profile: browser.profileID)
        }
        browser.prefs.usesSpaces = true
        let first = browser.spaceID
        browser.spaces = [Space(id: first, name: "First", colour: 1)]
        browser.writeSpaces()
        func written() -> Space? { Spaces.read(profile: browser.profileID).first { $0.id == first } }

        browser.setSpaceStrength(first, to: SpaceStrength(0.62), writes: false)
        XCTAssertEqual(browser.washStrength.level, 0.62, "the window follows the knob")
        XCTAssertNil(written()?.dial, "not written while it is held")
        browser.writeSpaces()
        XCTAssertEqual(written()?.washStrength.level, 0.62)
        XCTAssertEqual(written()?.strength, .rich)
        browser.setSpaceStrength(first, to: .most)
        XCTAssertEqual(written()?.washStrength, .most)
        browser.restoreLook(first, colour: 1, gradient: nil, strength: SpaceStrength(0.62))
        XCTAssertEqual(browser.washStrength.level, 0.62, "Escape puts back the dial it had")
    }

    // MARK: - a colour of its own

    func testAColourOfItsOwn() throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let browser = Browser(record: WindowRecord())
        let old = (browser.prefs.usesSpaces, browser.spaces)
        defer {
            browser.closeAll()
            browser.prefs.usesSpaces = old.0
            browser.spaces = old.1
            Spaces.write(old.1, profile: browser.profileID)
        }
        browser.prefs.usesSpaces = true
        let first = browser.spaceID
        browser.spaces = [Space(id: first, name: "First", colour: 1, gradient: SpaceGradient(colours: ["#4285F5", "#F59E33"]))]

        browser.setSpaceOwnColour(first, to: "#1a7f5a")
        let lab = try XCTUnwrap(OKLab(hex: "#1A7F5A")).held
        XCTAssertEqual(browser.space.ownColour, "#1A7F5A")
        XCTAssertNil(browser.space.gradient, "in place of the gradient")
        XCTAssertEqual(browser.space.colour, 2, "the nearest plain colour beside it: green")
        XCTAssertEqual(browser.wash, .own(lab), "worn held to the wash's band")
        XCTAssertTrue(OKLab.lightnessBand.contains(lab.L))
        XCTAssertEqual(browser.space.lookChoice, .own)
        XCTAssertEqual(browser.space.lookName, "Custom colour")
        XCTAssertNotNil(browser.space.tint)
        let saved = try XCTUnwrap(Spaces.read(profile: browser.profileID).first { $0.id == first })
        XCTAssertEqual(saved.ownColour, "#1A7F5A")
        XCTAssertEqual(saved.look, .own(lab), "kept with the space")

        // At every strength, as any colour is.
        browser.setSpaceStrength(first, to: .most)
        XCTAssertEqual(browser.washStrength, .most)

        // A swatch picked: the own colour goes.
        browser.chooseLook(first, .colour(4))
        XCTAssertNil(browser.space.ownColour)
        XCTAssertEqual(browser.wash, .colour(4))
        browser.setSpaceOwnColour(first, to: "not a colour")
        XCTAssertEqual(browser.wash, .colour(4), "one that doesn't read changes nothing")

        // A gradient over it takes its place; the own colour stays beneath.
        browser.setSpaceOwnColour(first, to: "#1A7F5A")
        browser.chooseLook(first, .preset(1))
        XCTAssertEqual(browser.space.lookChoice, .preset(1))
        XCTAssertEqual(browser.space.ownColour, "#1A7F5A")
        browser.restoreLook(first, colour: 2, gradient: nil, own: "#1A7F5A", strength: .rich)
        XCTAssertEqual(browser.wash, .own(lab), "Escape puts back the colour it had")
        XCTAssertEqual(browser.washStrength, .rich)
    }

    /// A Search from before own colours shows the nearest plain colour, and
    /// one picked there wins over the own colour it can't see.
    func testAColourPickedByAnOlderSearchWins() throws {
        var space = Space(id: UUID(), name: "Studio", colour: 0)
        space.ownColour = "#E0457B"
        XCTAssertNil(space.own, "no colour beside it: none")
        space.colour = Spaces.nearest(OKLab(hex: "#E0457B")!.held)
        XCTAssertEqual(space.colour, 4, "red")
        XCTAssertNotNil(space.own)
        space.colour = 1
        XCTAssertNil(space.own)
        XCTAssertEqual(space.look, .colour(1))
        // Damaged: the plain colour stands, and the list reads.
        let text = ##"[{"id":"00000000-0000-0000-0000-000000000001","name":"P","colour":4,"ownColour":"#zz"}]"##
        XCTAssertEqual(try JSONDecoder().decode([Space].self, from: Data(text.utf8))[0].look, .colour(4))
    }

    /// Every colour has a plain colour nearest it, none never.
    func testEveryColourHasANearestPlainColour() {
        for hue in stride(from: 0.0, to: 360, by: 10) {
            for lightness in [0.2, 0.6, 0.9] {
                let near = Spaces.nearest(OKLab(lightness: lightness, chroma: 0.15, hue: hue).held)
                XCTAssertTrue((1..<Spaces.colours.count).contains(near))
            }
        }
        XCTAssertEqual(Spaces.nearest(OKLab(hex: "#3366FF")!.held), 1)
        XCTAssertEqual(Spaces.nearest(OKLab(hex: "#FF8800")!.held), 3)
        XCTAssertEqual(Spaces.nearest(OKLab(hex: "#8844DD")!.held), 5)
    }

    // MARK: - sync and the spaces file

    /// The dial and the own colour, each an item beside the space's: only
    /// when there is one, read back as they were, gone everywhere when gone
    /// on one Mac, and the space's own items as a Search from before has them.
    func testTheDialAndTheColourSyncAsItemsOfTheirOwn() throws {
        var studio = Space(id: UUID(), name: "Studio", colour: 2, sharesSignIns: true)
        studio.wear(.vivid)
        let plain = SyncItems.spaces([Space.first(), studio])
        XCTAssertFalse(plain.keys.contains { $0.hasPrefix("dial:") || $0.hasPrefix("owncolour:") }, "on a step, no new item")

        studio.wear(SpaceStrength(0.88))
        studio.ownColour = "#1A7F5A"
        studio.colour = Spaces.nearest(OKLab(hex: "#1A7F5A")!.held)
        let items = SyncItems.spaces([Space.first(), studio])
        XCTAssertEqual(items[SyncItems.strengthKey(studio.id)], #""vivid""#, "the step beside it")
        XCTAssertEqual(items[SyncItems.dialKey(studio.id)], "0.88")
        XCTAssertEqual(items[SyncItems.ownColourKey(studio.id)], ##""#1A7F5A""##)
        let back = try XCTUnwrap(SyncItems.applySpaces(items, to: [], profile: Profile.personalID, home: Space.firstID)
            .first { $0.id == studio.id })
        XCTAssertEqual(back.washStrength.level, 0.88)
        XCTAssertEqual(back.look, studio.look)
        XCTAssertEqual(SyncItems.spaces([Space.first(), back]), items)

        // Back on a step and to a plain colour on one Mac: so on the other.
        let gone = try XCTUnwrap(SyncItems.applySpaces(plain, to: [back], profile: Profile.personalID, home: Space.firstID)
            .first { $0.id == studio.id })
        XCTAssertNil(gone.dial)
        XCTAssertNil(gone.ownColour)
        XCTAssertEqual(gone.washStrength, .vivid)

        XCTAssertTrue(SyncItems.understood(SyncItems.dialKey(studio.id), "0.4"))
        XCTAssertFalse(SyncItems.understood(SyncItems.dialKey(studio.id), "4"), "a newer Search's, carried along")
        XCTAssertFalse(SyncItems.understood(SyncItems.dialKey(studio.id), #""loud""#))
        XCTAssertTrue(SyncItems.understood(SyncItems.ownColourKey(studio.id), ##""#102030""##))
        XCTAssertFalse(SyncItems.understood(SyncItems.ownColourKey(studio.id), #""blue""#))
    }

    /// A Search from before the dial carries its item along untouched; when
    /// it changes the step, the dial left behind gives way on this Mac.
    func testAnOlderSearchCarriesTheDialAlong() throws {
        var studio = Space(id: UUID(), name: "Studio", colour: 2, sharesSignIns: true)
        studio.wear(SpaceStrength(0.9))
        studio.ownColour = "#1A7F5A"
        let newer = SyncMerge.pass(current: SyncItems.spaces([Space.first(), studio]), base: nil, theirs: [],
                                   device: "new", now: 1000)
        // The older one's items: the same space, the step it reads, nothing else.
        var older = studio
        older.dial = nil
        older.ownColour = nil
        let olderUnderstood: (String, String) -> Bool = { key, text in
            key.hasPrefix("dial:") || key.hasPrefix("owncolour:") ? false : SyncItems.understood(key, text)
        }
        let after = SyncMerge.pass(current: SyncItems.spaces([Space.first(), older]), base: newer, theirs: [newer],
                                   device: "old", now: 2000, understood: olderUnderstood)
        XCTAssertEqual(after[SyncItems.dialKey(studio.id)]?.v, newer[SyncItems.dialKey(studio.id)]?.v)
        XCTAssertEqual(after[SyncItems.ownColourKey(studio.id)]?.v, newer[SyncItems.ownColourKey(studio.id)]?.v)
        XCTAssertEqual(after[SyncItems.spaceKey(studio.id)], newer[SyncItems.spaceKey(studio.id)], "nothing restamped")

        // There, Rich picked and Blue: here, the dial and the colour give way.
        older.strength = .rich
        older.colour = 1
        let changed = SyncMerge.pass(current: SyncItems.spaces([Space.first(), older]), base: after, theirs: [after],
                                     device: "old", now: 3000, understood: olderUnderstood)
        let live = changed.compactMapValues(\.v)
        let here = try XCTUnwrap(SyncItems.applySpaces(live, to: [studio], profile: Profile.personalID, home: Space.firstID)
            .first { $0.id == studio.id })
        XCTAssertEqual(here.washStrength, .rich)
        XCTAssertEqual(here.look, .colour(1))
    }

    /// iCloud keeps the space as its JSON: the dial and the own colour go
    /// up with it and come back as they were.
    func testTheDialAndTheColourGoToICloudWithTheSpace() throws {
        var studio = Space(id: UUID(), name: "Studio", colour: 2, sharesSignIns: true, downloads: "/d")
        studio.wear(SpaceStrength(0.3))
        studio.ownColour = "#1A7F5A"
        let up = try XCTUnwrap(ICloudMerge.encode(ICloudMerge.forCloud(studio)))
        let down = try JSONDecoder().decode(Space.self, from: up)
        XCTAssertEqual(down.washStrength.level, 0.3)
        XCTAssertEqual(down.strength, .rich)
        XCTAssertEqual(down.ownColour, "#1A7F5A")
        XCTAssertEqual(down.look, studio.look)
    }

    /// The spaces file keeps both, and a file from before reads without them.
    func testTheSpacesFileKeepsTheDialAndTheColour() throws {
        let space = SpacesExport.Space(name: "Studio", colour: 2, ownColour: "#1A7F5A", strength: SpaceStrength(0.9))
        let bundle = SpacesExport.Bundle(profiles: [SpacesExport.Profile(name: "Personal", spaces: [space])])
        let read = try XCTUnwrap(SpacesExport.bundle(SpacesExport.json(bundle)))
        XCTAssertEqual(read.profiles, bundle.profiles)
        let made = SpacesExport.sidebar(read).spaces[0]
        XCTAssertEqual(made.ownColour, "#1A7F5A")
        XCTAssertEqual(made.strength?.level, 0.9)
        var worn = Space(id: UUID(), name: made.name, colour: made.colour, ownColour: made.ownColour)
        worn.wear(made.strength)
        XCTAssertEqual(worn.washStrength.level, 0.9)
        XCTAssertNotNil(worn.own)

        let before = #"{"format":"search-spaces","version":1,"exported":"2026-01-01T00:00:00Z","profiles":[{"name":"P","everySpace":[],"spaces":[{"name":"S","colour":3,"pins":[],"folders":[],"tabs":[],"groups":[]}]}]}"#
        let old = try XCTUnwrap(SpacesExport.bundle(Data(before.utf8)))
        XCTAssertNil(old.profiles[0].spaces[0].ownColour)
        XCTAssertNil(old.profiles[0].spaces[0].strength)
    }

    func testFoundInSettings() {
        XCTAssertTrue(SettingsIndex.find("strength").contains { $0.id == "note.spaceStrength" })
        XCTAssertTrue(SettingsIndex.find("vivid").contains { $0.id == "note.spaceStrength" })
        XCTAssertTrue(SettingsIndex.find("custom colour").contains { $0.id == "note.spaceOwnColour" })
        XCTAssertTrue(SettingsIndex.find("color picker").contains { $0.id == "note.spaceOwnColour" })
        XCTAssertTrue(SettingsIndex.find("strength").contains { $0.id == "space.colour" })
        XCTAssertTrue(SettingsIndex.find("any colour").contains { $0.id == "space.colour" })
    }
}
