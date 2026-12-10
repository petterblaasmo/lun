import AppKit
import SwiftUI
import XCTest
@testable import Search

/// The Colour… picker's field and what came with it (SpaceField.swift,
/// SpaceGradient.swift): where a colour lies on the wheel and back, the
/// points' limits, the presets setting them, the grain as an amount beside
/// the gradient's old switch, and a space's own light or dark window, kept,
/// synced and exported, and worn when the space is on screen.
@MainActor
final class SpaceFieldTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    private func fresh() -> (Browser, UUID, UUID, () -> Void) {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let browser = Browser(record: WindowRecord())
        let old = (browser.prefs.usesSpaces, browser.spaces)
        browser.prefs.usesSpaces = true
        let first = browser.spaceID, second = UUID()
        browser.spaces = [Space(id: first, name: "First", colour: 1), Space(id: second, name: "Second", colour: 2)]
        browser.closeAll()
        browser.showRow([], active: nil, blank: true)
        return (browser, first, second, {
            browser.window = nil
            browser.closeAll()
            browser.prefs.usesSpaces = old.0
            browser.spaces = old.1
            Spaces.write(old.1, profile: browser.profileID)
        })
    }

    // MARK: - the direction

    /// Another browser's space can hold any angle (Zen's "rotation"), and
    /// one past Int stopped the app when its direction was read out.
    func testAnyAngleHasADirection() {
        XCTAssertEqual(SpaceColourField.direction(45), SpaceColourField.direction(405))
        XCTAssertEqual(SpaceColourField.direction(10.4), "10 degrees")
        XCTAssertEqual(SpaceColourField.direction(-30), "-30 degrees")
        XCTAssertEqual(SpaceColourField.direction(1e20), "280 degrees")
        XCTAssertEqual(SpaceColourField.direction(-1e20), "-280 degrees")
        XCTAssertFalse(SpaceColourField.direction(1.7e308).isEmpty)
    }

    // MARK: - the wheel

    /// A place gives a colour and the colour lies at that place again, all
    /// over the wheel and at every lightness the wash keeps.
    func testAPlaceAndItsColourAgree() {
        for lightness in [0.58, 0.70, 0.78] {
            for degrees in stride(from: 0.0, to: 360, by: 15) {
                for out in [0.15, 0.5, 0.85, 1.0] {
                    let radians = degrees * .pi / 180
                    let place = CGPoint(x: out * sin(radians), y: -out * cos(radians))
                    let colour = ColourField.colour(at: place, lightness: lightness)
                    XCTAssertTrue(colour.inGamut, "\(degrees)°, \(out)")
                    XCTAssertEqual(colour.L, lightness, accuracy: 1e-9)
                    let back = ColourField.place(of: colour)
                    let what = "\(lightness), \(degrees)°, \(out)"
                    XCTAssertEqual(back.x, place.x, accuracy: 0.002, what)
                    XCTAssertEqual(back.y, place.y, accuracy: 0.002, what)
                }
            }
        }
        // Grey in the middle; past the rim, the rim.
        XCTAssertEqual(ColourField.colour(at: .zero, lightness: 0.7).chroma, 0, accuracy: 1e-9)
        XCTAssertEqual(ColourField.colour(at: CGPoint(x: 3, y: 0), lightness: 0.7),
                       ColourField.colour(at: CGPoint(x: 1, y: 0), lightness: 0.7))
        // A colour the wash holds lighter lies where its held colour does.
        let pale = OKLab(lightness: 0.95, chroma: 0.05, hue: 250)
        XCTAssertEqual(ColourField.place(of: pale), ColourField.place(of: pale.held))
    }

    /// The same place is the same colour every time, and the swatches lie
    /// round the wheel in the order of their hues.
    func testTheWheelIsStable() {
        let place = CGPoint(x: 0.4, y: -0.3)
        XCTAssertEqual(ColourField.colour(at: place, lightness: 0.7).hex, ColourField.colour(at: place, lightness: 0.7).hex)
        let turns = SpaceGradient.swatches.prefix(12).compactMap { OKLab(hex: $0.hex) }.map { ColourField.degrees(ColourField.place(of: $0)) }
        XCTAssertEqual(turns, turns.sorted(), "Red to Pink, clockwise")
        XCTAssertEqual(ColourField.describe(OKLab(hex: SpaceGradient.swatches[7].hex)!), "Blue, full")
        XCTAssertEqual(ColourField.describe(OKLab(lightness: 0.7, chroma: 0.002, hue: 10)), "Grey")
    }

    // MARK: - points

    func testOneToThreePoints() {
        let one = ColourField.adding(to: [])
        XCTAssertEqual(one, [SpaceGradient.swatches[7].hex], "a first point is blue")
        let two = ColourField.adding(to: one)
        let three = ColourField.adding(to: two)
        XCTAssertEqual(three.count, 3)
        XCTAssertEqual(Set(three).count, 3, "each a colour of its own")
        XCTAssertEqual(ColourField.adding(to: three), three, "never more than three")
        XCTAssertEqual(ColourField.removing(1, from: three), [three[0], three[2]])
        XCTAssertEqual(ColourField.removing(0, from: one), one, "never fewer than one")
        XCTAssertEqual(ColourField.removing(5, from: two), two)
    }

    /// One point is a colour of the space's own, two or three a gradient
    /// in the direction it had, none no colour; a preset is its points.
    func testThePointsAreWhatTheSpaceWears() throws {
        let (browser, first, _, done) = fresh()
        defer { done() }
        XCTAssertEqual(browser.space.fieldColours.count, 1, "the plain colour is a point")

        browser.setSpacePoints(first, to: ["#1A7F5A"])
        XCTAssertEqual(browser.space.lookChoice, .own)
        XCTAssertEqual(browser.space.fieldColours, ["#1A7F5A"])

        browser.setSpacePoints(first, to: ["#1A7F5A", "#F59E33"])
        XCTAssertEqual(browser.space.gradient?.colours, ["#1A7F5A", "#F59E33"])
        browser.setSpaceAngle(first, to: 405)
        XCTAssertEqual(browser.space.gradient?.angle, 45)
        browser.setSpacePoints(first, to: ["#1A7F5A", "#F59E33", "#8844DD", "#000000"])
        XCTAssertEqual(browser.space.gradient?.colours.count, 3, "three at most")
        XCTAssertEqual(browser.space.gradient?.angle, 45, "the direction it had")

        browser.setSpacePoints(first, to: ["#F59E33"])
        XCTAssertNil(browser.space.gradient)
        XCTAssertEqual(browser.space.fieldColours, ["#F59E33"])
        browser.setSpacePoints(first, to: [])
        XCTAssertNil(browser.wash)
        XCTAssertEqual(browser.space.fieldColours, [])

        for at in SpaceGradient.presets.indices {
            browser.chooseLook(first, .preset(at))
            XCTAssertEqual(browser.space.fieldColours, SpaceGradient.presets[at].gradient.colours, SpaceGradient.presets[at].name)
            XCTAssertEqual(browser.space.lookChoice, .preset(at))
        }
        browser.chooseLook(first, .colour(3))
        XCTAssertEqual(browser.space.fieldColours.count, 1)

        // A point dragged, the list written once it is let go.
        func written() -> Space? { Spaces.read(profile: browser.profileID).first { $0.id == first } }
        browser.setSpacePoints(first, to: ["#1A7F5A", "#336699"], writes: false)
        XCTAssertNotNil(browser.space.gradient, "the window follows")
        XCTAssertNil(written()?.gradient, "not written while held")
        browser.writeSpaces()
        XCTAssertEqual(written()?.gradient?.colours, ["#1A7F5A", "#336699"])
    }

    /// Every look is a chip, in full rows: None, the colours, the gradients.
    func testEveryLookIsAChip() {
        XCTAssertEqual(SpaceLookPicker.looks.count, Spaces.colours.count + SpaceGradient.presets.count)
        XCTAssertEqual(SpaceLookPicker.looks.first, SpaceLookChoice.none)
        XCTAssertEqual(SpaceLookPicker.looks.count % SpaceLookPicker.chipsAcross, 0, "no row left short")
        XCTAssertEqual(Set(SpaceGradient.presets.map(\.name)).count, SpaceGradient.presets.count)
        XCTAssertEqual(SpaceGradient.presets[1].name, "Lagoon", "the first six keep their places")
    }

    // MARK: - grain

    /// A gradient from before the amount reads its switch as the grain it
    /// was, drawn exactly as it was; an amount writes the switch beside
    /// it; and the switch turned by a Search from before wins.
    func testTheGrainAndTheGradientsSwitch() throws {
        let old = ##"[{"id":"00000000-0000-0000-0000-000000000001","name":"P","colour":1,"gradient":{"colours":["#4285F5","#F59E33"],"angle":90,"grain":true}}]"##
        var space = try JSONDecoder().decode([Space].self, from: Data(old.utf8))[0]
        XCTAssertEqual(space.washGrain, SpaceGrain.legacy)
        XCTAssertNil(space.grain)
        XCTAssertEqual(Grain.share(SpaceGrain.legacy), 1, "the switch's grain, as it drew")
        XCTAssertEqual(Grain.scale(SpaceGrain.legacy), 1)
        XCTAssertEqual(Grain.share(0), 0)
        XCTAssertGreaterThan(Grain.share(1), Grain.share(0.6))
        XCTAssertGreaterThan(Grain.scale(1), Grain.scale(0.6))

        space.wearGrain(0.8)
        XCTAssertEqual(space.washGrain, 0.8)
        XCTAssertEqual(space.gradient?.grain, true)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(space)) as? [String: Any])
        XCTAssertEqual(object["grain"] as? Double, 0.8)
        XCTAssertEqual((object["gradient"] as? [String: Any])?["grain"] as? Bool, true, "the switch, for a Search from before")

        // There the switch is turned off: none here.
        space.gradient?.grain = false
        XCTAssertEqual(space.washGrain, 0)
        // And on again, the amount left behind stands.
        space.gradient?.grain = true
        XCTAssertEqual(space.washGrain, 0.8)

        space.wearGrain(0)
        XCTAssertNil(space.grain, "none is kept as none")
        XCTAssertEqual(space.gradient?.grain, false)

        // A plain colour keeps its amount: no switch to hear.
        var plain = Space(id: UUID(), name: "S", colour: 2)
        plain.wearGrain(0.5)
        XCTAssertEqual(plain.washGrain, 0.5)

        for damaged in [#""coarse""#, "null", "{}", "-3", "9"] {
            let text = #"[{"id":"00000000-0000-0000-0000-000000000001","name":"P","colour":4,"grain":"# + damaged + "}]"
            let spaces = try JSONDecoder().decode([Space].self, from: Data(text.utf8))
            XCTAssertEqual(spaces.count, 1, damaged)
            XCTAssertTrue((0...1).contains(spaces[0].washGrain), damaged)
        }
    }

    /// The grain stays the space's whatever it goes on to wear: from a
    /// gradient's switch to one colour, a colour to a gradient.
    func testTheGrainStaysWithTheSpace() throws {
        let (browser, first, _, done) = fresh()
        defer { done() }
        browser.setSpaceGradient(first, to: SpaceGradient(colours: ["#4285F5", "#F59E33"], grain: true))
        XCTAssertEqual(browser.washGrain, SpaceGrain.legacy)
        browser.setSpacePoints(first, to: ["#4285F5"])
        XCTAssertEqual(browser.washGrain, SpaceGrain.legacy, "one colour keeps the gradient's grain")
        browser.setSpaceGrain(first, to: 0.9)
        browser.chooseLook(first, .preset(2))
        XCTAssertEqual(browser.washGrain, 0.9)
        XCTAssertEqual(browser.space.gradient?.grain, true)
        browser.chooseLook(first, .colour(4))
        XCTAssertEqual(browser.washGrain, 0.9)
        browser.restoreLook(first, colour: 1, gradient: nil)
        XCTAssertEqual(browser.washGrain, 0, "Escape puts back no grain")
        XCTAssertEqual(SpaceLookPicker.grainName(0), "None")
        XCTAssertEqual(SpaceLookPicker.grainName(SpaceGrain.legacy), "Fine")
        XCTAssertEqual(SpaceLookPicker.grainName(0.64), "64%")
    }

    // MARK: - light, dark or as the app is

    /// The window wears the appearance of the space on screen, from the
    /// moment it is headed for, and gives it back when the space has none.
    func testTheWindowWearsItsSpacesAppearance() throws {
        let (browser, first, second, done) = fresh()
        defer { done() }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        browser.window = window
        XCTAssertNil(window.appearance, "Auto: as the app is")

        browser.setSpaceAppearance(second, to: .dark)
        XCTAssertNil(window.appearance, "the space on screen is still Auto")
        browser.switchSpace(to: second)
        XCTAssertEqual(browser.spaceID, second)
        XCTAssertEqual(window.appearance?.name, .darkAqua)
        browser.setSpaceAppearance(second, to: .light)
        XCTAssertEqual(window.appearance?.name, .aqua, "changed in the picker, at once")
        browser.switchSpace(to: first)
        XCTAssertNil(window.appearance, "back to the app's")

        browser.setSpaceAppearance(first, to: .dark)
        XCTAssertEqual(window.appearance?.name, .darkAqua)
        browser.makingSpace = true
        XCTAssertNil(window.appearance, "the card for a new space is as the app is")
        browser.makingSpace = false
        XCTAssertEqual(window.appearance?.name, .darkAqua)
        // Spaces off: back to the one space, first, and its dark window.
        browser.prefs.usesSpaces = false
        browser.wearSpaceAppearance()
        XCTAssertEqual(browser.spaceID, first)
        XCTAssertEqual(window.appearance?.name, .darkAqua, "spaces off, the one space's")
        browser.prefs.usesSpaces = true
        browser.wearSpaceAppearance()

        // What something else set on the window stands while no space asks.
        browser.setSpaceAppearance(first, to: .auto)
        window.appearance = NSAppearance(named: .darkAqua)
        browser.spaces = browser.spaces
        XCTAssertEqual(window.appearance?.name, .darkAqua)

        browser.restoreLook(first, colour: 1, gradient: nil, appearance: .light)
        XCTAssertEqual(window.appearance?.name, .aqua, "Escape puts back the appearance it had")
        XCTAssertEqual(Spaces.read(profile: browser.profileID).first { $0.id == first }?.appearance, .light, "kept with the space")
    }

    /// Kept only when it isn't Auto, and one that doesn't read is Auto.
    func testTheAppearanceIsKept() throws {
        var space = Space(id: UUID(), name: "S", colour: 1)
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(space), as: UTF8.self).contains("appearance"))
        space.appearance = .dark
        let back = try JSONDecoder().decode(Space.self, from: JSONEncoder().encode(space))
        XCTAssertEqual(back.windowAppearance, .dark)
        for damaged in [#""sepia""#, "4", "null", "{}"] {
            let text = #"[{"id":"00000000-0000-0000-0000-000000000001","name":"P","colour":4,"appearance":"# + damaged + "}]"
            let spaces = try JSONDecoder().decode([Space].self, from: Data(text.utf8))
            XCTAssertEqual(spaces.count, 1, damaged)
            XCTAssertEqual(spaces[0].windowAppearance, .auto, damaged)
        }
    }

    // MARK: - sync and the spaces file

    /// The grain and the appearance each an item beside the space's: only
    /// when there is one, back as they were, gone everywhere when gone.
    func testTheGrainAndTheAppearanceSyncAsItemsOfTheirOwn() throws {
        var studio = Space(id: UUID(), name: "Studio", colour: 2, sharesSignIns: true)
        let plain = SyncItems.spaces([Space.first(), studio])
        XCTAssertFalse(plain.keys.contains { $0.hasPrefix("grain:") || $0.hasPrefix("appearance:") })

        studio.gradient = SpaceGradient(colours: ["#4285F5", "#F59E33"])
        studio.wearGrain(0.7)
        studio.appearance = .dark
        let items = SyncItems.spaces([Space.first(), studio])
        XCTAssertEqual(items[SyncItems.grainKey(studio.id)], "0.7")
        XCTAssertEqual(items[SyncItems.appearanceKey(studio.id)], #""dark""#)
        let back = try XCTUnwrap(SyncItems.applySpaces(items, to: [], profile: Profile.personalID, home: Space.firstID)
            .first { $0.id == studio.id })
        XCTAssertEqual(back.washGrain, 0.7)
        XCTAssertEqual(back.windowAppearance, .dark)
        XCTAssertEqual(SyncItems.spaces([Space.first(), back]), items)

        let gone = try XCTUnwrap(SyncItems.applySpaces(plain, to: [back], profile: Profile.personalID, home: Space.firstID)
            .first { $0.id == studio.id })
        XCTAssertNil(gone.grain)
        XCTAssertEqual(gone.windowAppearance, .auto)

        XCTAssertTrue(SyncItems.understood(SyncItems.grainKey(studio.id), "0.4"))
        XCTAssertFalse(SyncItems.understood(SyncItems.grainKey(studio.id), "0"))
        XCTAssertFalse(SyncItems.understood(SyncItems.grainKey(studio.id), "3"))
        XCTAssertTrue(SyncItems.understood(SyncItems.appearanceKey(studio.id), #""light""#))
        XCTAssertFalse(SyncItems.understood(SyncItems.appearanceKey(studio.id), #""sepia""#), "a newer Search's, carried along")
        XCTAssertFalse(SyncItems.understood(SyncItems.appearanceKey(studio.id), #""auto""#))
    }

    /// A Search from before carries both items along untouched; when it
    /// turns the gradient's grain off, the amount gives way here.
    func testAnOlderSearchCarriesThemAlong() throws {
        var studio = Space(id: UUID(), name: "Studio", colour: 2, sharesSignIns: true)
        studio.gradient = SpaceGradient(colours: ["#4285F5", "#F59E33"])
        studio.wearGrain(0.9)
        studio.appearance = .light
        let newer = SyncMerge.pass(current: SyncItems.spaces([Space.first(), studio]), base: nil, theirs: [],
                                   device: "new", now: 1000)
        var older = studio
        older.grain = nil
        older.appearance = nil
        let olderUnderstood: (String, String) -> Bool = { key, text in
            key.hasPrefix("grain:") || key.hasPrefix("appearance:") ? false : SyncItems.understood(key, text)
        }
        let after = SyncMerge.pass(current: SyncItems.spaces([Space.first(), older]), base: newer, theirs: [newer],
                                   device: "old", now: 2000, understood: olderUnderstood)
        XCTAssertEqual(after[SyncItems.grainKey(studio.id)]?.v, newer[SyncItems.grainKey(studio.id)]?.v)
        XCTAssertEqual(after[SyncItems.appearanceKey(studio.id)]?.v, newer[SyncItems.appearanceKey(studio.id)]?.v)

        older.gradient?.grain = false
        let changed = SyncMerge.pass(current: SyncItems.spaces([Space.first(), older]), base: after, theirs: [after],
                                     device: "old", now: 3000, understood: olderUnderstood)
        let here = try XCTUnwrap(SyncItems.applySpaces(changed.compactMapValues(\.v), to: [studio], profile: Profile.personalID,
                                                       home: Space.firstID).first { $0.id == studio.id })
        XCTAssertEqual(here.washGrain, 0, "the switch turned off there")
        XCTAssertEqual(here.windowAppearance, .light)
    }

    func testTheyGoToICloudAndTheSpacesFile() throws {
        var studio = Space(id: UUID(), name: "Studio", colour: 2, sharesSignIns: true)
        studio.wearGrain(0.45)
        studio.appearance = .dark
        let up = try XCTUnwrap(ICloudMerge.encode(ICloudMerge.forCloud(studio)))
        let down = try JSONDecoder().decode(Space.self, from: up)
        XCTAssertEqual(down.washGrain, 0.45)
        XCTAssertEqual(down.windowAppearance, .dark)

        let space = SpacesExport.Space(name: "Studio", colour: 2, grain: SpaceGrain(0.45), appearance: .dark)
        let bundle = SpacesExport.Bundle(profiles: [SpacesExport.Profile(name: "Personal", spaces: [space])])
        let read = try XCTUnwrap(SpacesExport.bundle(SpacesExport.json(bundle)))
        XCTAssertEqual(read.profiles, bundle.profiles)
        let made = SpacesExport.sidebar(read).spaces[0]
        XCTAssertEqual(made.grain?.amount, 0.45)
        XCTAssertEqual(made.appearance, .dark)

        let before = #"{"format":"search-spaces","version":1,"exported":"2026-01-01T00:00:00Z","profiles":[{"name":"P","everySpace":[],"spaces":[{"name":"S","colour":3,"pins":[],"folders":[],"tabs":[],"groups":[]}]}]}"#
        let old = try XCTUnwrap(SpacesExport.bundle(Data(before.utf8)))
        XCTAssertNil(old.profiles[0].spaces[0].grain)
        XCTAssertNil(old.profiles[0].spaces[0].appearance)
    }

    /// With spaces off the window still has its one space (the profile's
    /// home): This space's colour is on Appearance, and what it sets is
    /// what the window wears, its colour, strength, grain and light or dark.
    func testWithSpacesOffTheCardColoursTheOneSpace() throws {
        let (browser, first, _, done) = fresh()
        defer { done() }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        browser.window = window
        let glass = browser.prefs.glass
        defer { browser.prefs.glass = glass }
        browser.prefs.glass = false
        browser.prefs.usesSpaces = false
        XCTAssertEqual(browser.spaceID, browser.homeSpaceID)
        XCTAssertEqual(browser.space.id, first)

        let card = try XCTUnwrap(SettingsIndex.item(SettingsPanel.spaceColour))
        XCTAssertTrue(SettingsIndex.applies(card, browser.layout), "shown with spaces off")
        XCTAssertEqual(card.page, .appearance)

        XCTAssertEqual(browser.wash, .colour(1), "the one space's colour, worn")
        browser.chooseLook(browser.space.id, .colour(4))
        XCTAssertEqual(browser.wash, .colour(4))
        XCTAssertEqual(browser.washColour, 4)
        browser.setSpaceStrength(browser.space.id, to: .vivid)
        XCTAssertEqual(browser.washStrength, .vivid)
        browser.setSpaceGrain(browser.space.id, to: 0.5)
        XCTAssertEqual(browser.washGrain, 0.5, accuracy: 0.01)
        browser.setSpaceAppearance(browser.space.id, to: .dark)
        XCTAssertEqual(window.appearance?.name, .darkAqua)
        browser.setSpaceAppearance(browser.space.id, to: .auto)
        XCTAssertNil(window.appearance)

        // As glass: Transparency and Grain are in the card, over the one
        // space's colour.
        browser.prefs.glass = true
        XCTAssertEqual(GlassGround(browser).look, .colour(4))

        // Kept with the space, so the window wears it again next time.
        XCTAssertEqual(Spaces.read(profile: browser.profileID).first { $0.id == first }?.colour, 4)
    }

    func testFoundInSettings() {
        XCTAssertTrue(SettingsIndex.find("grain").contains { $0.id == "note.spaceGrain" })
        XCTAssertTrue(SettingsIndex.find("noise").contains { $0.id == "note.spaceGrain" })
        XCTAssertTrue(SettingsIndex.find("dark space").contains { $0.id == "note.spaceAppearance" })
        XCTAssertTrue(SettingsIndex.find("light mode").contains { $0.id == "note.spaceAppearance" })
        XCTAssertTrue(SettingsIndex.find("colour wheel").contains { $0.id == "space.colour" })
        XCTAssertTrue(SettingsIndex.find("grain").contains { $0.id == "space.colour" })
    }
}
