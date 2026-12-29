import XCTest
@testable import Search

/// Settings' rows (SettingsIndex): merged controls write the keys the two
/// switches did, new defaults reach only keys never touched, and an
/// explicit off on a switch that left Settings stays off.
@MainActor
final class SettingsIndexTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    private let touched = ["sidebar", "sidebar.position", "tabs.sleep", SleepPace.key, "float.leave", "float.away",
                           "pins.home", "pins.peek", "links.peek", "links.peekClick", "pages.120", "pages.120.mode",
                           "swipe.history", "tabs.address", "links.show", "float.flicks", "spaces", "pins.list", "pins.favorites",
                           "newtab.floating", "search.shift", "search.shiftCustom", "tabs.swipeBackCloses", SpaceRoutes.key,
                           Preferences.waitsKey, Preferences.soundKey]

    private func fresh(_ body: () -> Void) {
        let saved = touched.map { ($0, Store.settings.object(forKey: $0)) }
        defer { for (key, value) in saved { Store.settings.set(value, forKey: key) } }
        touched.forEach(Store.settings.removeObject(forKey:))
        body()
    }

    func testIdsAreUniqueAndEveryGroupIsReal() {
        XCTAssertEqual(Set(SettingsIndex.items.map(\.id)).count, SettingsIndex.items.count)
        for item in SettingsIndex.items {
            XCTAssertNotNil(SettingsIndex.group(item.group), item.id)
            XCTAssertLessThanOrEqual(item.detail.count, 90, item.id)
            if let parent = item.parent { XCTAssertNotNil(SettingsIndex.item(parent), item.id) }
        }
    }

    func testOldSectionNames() {
        XCTAssertEqual(SettingsPanel.Page.named("shortcuts"), .keyboard)
        XCTAssertEqual(SettingsPanel.Page.named("downloads"), .general)
        XCTAssertEqual(SettingsPanel.Page.named("privacy"), .privacy)
    }

    func testDefaultsForUntouchedKeys() {
        fresh {
            let prefs = Preferences()
            XCTAssertTrue(prefs.pinsKeepSite)
            XCTAssertEqual(prefs.fastPages, .never)
            XCTAssertTrue(prefs.holdsHistory)
            XCTAssertTrue(prefs.showsAddress)
            XCTAssertEqual(prefs.sleepChoice, .normal)
            XCTAssertEqual(prefs.floatOwn, .tabs)
            XCTAssertEqual(prefs.peekChoice, .shift)
            // Nothing written just for reading them.
            for key in ["pins.home", "pins.peek", "pages.120.mode", "swipe.history", "tabs.address"] {
                XCTAssertNil(Store.settings.object(forKey: key), key)
            }
        }
    }

    /// The loading line (27 Nov 2026): off, however 1.0.21 or 1.0.22 left
    /// things; only a switch turned on by hand counts.
    func testLoadingLineOffUnlessTurnedOn() {
        fresh {
            XCTAssertFalse(Preferences().showsLoadingLine)
            XCTAssertNil(Store.settings.object(forKey: "fold.loadingLine"), "nothing written for the default")
            Store.settings.set(false, forKey: "fold.loadingLine")
            XCTAssertFalse(Preferences().showsLoadingLine)
            Store.settings.set(true, forKey: "fold.loadingLine")
            XCTAssertTrue(Preferences().showsLoadingLine, "turned on by hand, it stays on")
        }
    }

    func testExplicitChoicesStand() {
        fresh {
            Store.settings.set(false, forKey: "pages.120")
            Store.settings.set(false, forKey: "swipe.history")
            Store.settings.set(false, forKey: "tabs.address")
            Store.settings.set(false, forKey: "links.show")
            Store.settings.set(false, forKey: "float.flicks")
            Store.settings.set(false, forKey: "pins.home")
            let prefs = Preferences()
            XCTAssertEqual(prefs.fastPages, .never)
            XCTAssertFalse(prefs.holdsHistory)
            XCTAssertFalse(prefs.showsAddress)
            XCTAssertFalse(prefs.showsLinks)
            XCTAssertFalse(prefs.floatFlicks)
            XCTAssertFalse(prefs.pinsKeepSite, "one off, the other never set: off")
            Store.settings.set(true, forKey: "pins.peek")
            XCTAssertTrue(Preferences().pinsKeepSite, "either on: on")
            Store.settings.set(true, forKey: "pages.120")
            XCTAssertEqual(Preferences().fastPages, .always)
        }
    }

    func testMergedControlsWriteTheOldKeys() {
        fresh {
            let prefs = Preferences()
            prefs.tabsLayout = .right
            XCTAssertEqual(Store.settings.object(forKey: "sidebar") as? Bool, true)
            XCTAssertEqual(Store.settings.string(forKey: "sidebar.position"), "right")
            prefs.tabsLayout = .top
            XCTAssertEqual(Store.settings.object(forKey: "sidebar") as? Bool, false)
            prefs.sleepChoice = .never
            XCTAssertEqual(Store.settings.object(forKey: "tabs.sleep") as? Bool, false)
            prefs.sleepChoice = .sooner
            XCTAssertEqual(Store.settings.object(forKey: "tabs.sleep") as? Bool, true)
            XCTAssertEqual(Store.settings.string(forKey: SleepPace.key), "sooner")
            prefs.floatOwn = .tabsOrApps
            XCTAssertEqual(Store.settings.object(forKey: "float.leave") as? Bool, true)
            XCTAssertEqual(Store.settings.object(forKey: "float.away") as? Bool, true)
            prefs.floatOwn = .never
            XCTAssertEqual(Store.settings.object(forKey: "float.leave") as? Bool, false)
            XCTAssertEqual(Store.settings.object(forKey: "float.away") as? Bool, false)
            prefs.pinsKeepSite = false
            XCTAssertEqual(Store.settings.object(forKey: "pins.home") as? Bool, false)
            XCTAssertEqual(Store.settings.object(forKey: "pins.peek") as? Bool, false)
            prefs.peekChoice = .off
            XCTAssertEqual(Store.settings.object(forKey: "links.peek") as? Bool, false)
            prefs.peekChoice = .optionCommand
            XCTAssertEqual(Store.settings.object(forKey: "links.peek") as? Bool, true)
            XCTAssertEqual(Store.settings.string(forKey: "links.peekClick"), "optionCommand")
        }
    }

    func testSetUpLikeArcAndUndo() {
        fresh {
            let prefs = Preferences()
            prefs.pinsKeepSite = false
            // On by default since a35ea540: written off so Set Up has it
            // to turn on, and Undo to put back.
            prefs.swipeBackCloses = false
            let before = prefs.arcSnapshot
            let layout = prefs.tabsLayout
            XCTAssertFalse(prefs.looksLikeArc)
            // The five from 1.0.7, closing tabs after 12 hours, swipe back
            // closing a link's tab and Favorites; float and peek are on
            // already. And Send links to a space and the same tabs in every
            // window, off by default.
            XCTAssertEqual(prefs.setUpLikeArc().count, 10)
            XCTAssertTrue(prefs.looksLikeArc)
            prefs.restore(before)
            XCTAssertEqual(prefs.tabsLayout, layout)
            XCTAssertFalse(prefs.usesSpaces || prefs.listsPins || prefs.favorites || prefs.pinsKeepSite || prefs.floatingNewTab)
            XCTAssertEqual(prefs.tabLife, .never)
            XCTAssertFalse(prefs.swipeBackCloses)
            XCTAssertFalse(prefs.sendsLinksToSpaces)
            XCTAssertFalse(prefs.mirrorsTabs)
        }
    }

    /// Auto-play (#1147): Safari's three, Stop Media with Sound at first;
    /// the old Videos wait for a click switch turned on reads as Never, and
    /// what WebKit holds back follows the choice.
    func testAutoplayChoice() {
        fresh {
            let prefs = Preferences()
            XCTAssertEqual(prefs.autoplay, .muted)
            XCTAssertEqual(Web.playback, .audio)
            Store.settings.set(true, forKey: Preferences.waitsKey)
            XCTAssertEqual(Preferences().autoplay, .never, "the old switch carries over")
            XCTAssertEqual(Web.playback, .all)
            prefs.autoplay = .all
            XCTAssertFalse(Store.settings.bool(forKey: Preferences.waitsKey))
            XCTAssertTrue(Store.settings.bool(forKey: Preferences.soundKey))
            XCTAssertEqual(Preferences().autoplay, .all)
            XCTAssertEqual(Web.playback, [])
            XCTAssertTrue(SettingsIndex.apply("media.click", "never", to: prefs))
            XCTAssertEqual(SettingsIndex.values(prefs)["media.click"] as? String, "never")
            XCTAssertFalse(Store.settings.bool(forKey: Preferences.soundKey))
            XCTAssertFalse(SettingsIndex.apply("media.click", true, to: prefs), "a switch's value is no choice now")
            for words in ["videos wait for a click", "allow all", "never auto-play"] {
                XCTAssertTrue(SettingsIndex.find(words).contains { $0.id == "media.click" }, words)
            }
        }
    }

    /// Shift-Return's engine (#848): off until picked, kept when picked,
    /// and Off takes the key away again rather than writing an empty one.
    func testShiftEngineOffUntilPicked() {
        fresh {
            XCTAssertNil(Preferences().shiftEngine)
            XCTAssertNil(Store.settings.object(forKey: "search.shift"), "nothing written just for reading it")
            let prefs = Preferences()
            prefs.shiftEngine = .google
            XCTAssertEqual(Store.settings.string(forKey: "search.shift"), "google")
            XCTAssertEqual(Preferences().shiftEngine, .google)
            prefs.shiftEngine = .custom
            prefs.shiftCustom = "https://example.com/?q=%s"
            let again = Preferences()
            XCTAssertEqual(again.shiftEngine, .custom)
            XCTAssertEqual(again.shiftCustom, "https://example.com/?q=%s")
            prefs.shiftEngine = nil
            XCTAssertNil(Store.settings.object(forKey: "search.shift"))
            XCTAssertNil(Preferences().shiftEngine)
            Store.settings.set("not-an-engine", forKey: "search.shift")
            XCTAssertNil(Preferences().shiftEngine, "an unknown name reads as off")
        }
    }

    func testFindByWords() {
        XCTAssertTrue(SettingsIndex.find("vertical tabs").contains { $0.id == "tabs.layout" })
        XCTAssertTrue(SettingsIndex.find("suggestions").contains { $0.id == "search.engine" })
        XCTAssertTrue(SettingsIndex.find("autoplay").contains { $0.id == "media.click" })
        XCTAssertTrue(SettingsIndex.find("spelling").contains { $0.id == "autocorrect" })
        XCTAssertTrue(SettingsIndex.find("split").contains { $0.id == "note.split" })
        // Its switch is gone (RetiredSettings), and the click has to be
        // found somewhere: said, in no row on the page.
        for words in ["peek", "shift click", "force click", "preview"] {
            XCTAssertTrue(SettingsIndex.find(words).contains { $0.id == "note.peek" && $0.findOnly && $0.kind == .note }, words)
        }
        XCTAssertFalse(SettingsIndex.find("peek").contains { $0.id == "links.peek" })
        // Taken out of Settings in Lun (RetiredSettings): not found either.
        XCTAssertFalse(SettingsIndex.find("shift enter").contains { $0.id == "search.shift" })
        // The loading line is Lun's call now: no row, found by no words.
        XCTAssertFalse(SettingsIndex.find("loading line").contains { $0.id == "fold.loadingLine" })
        // The address bar's old switches are found as the one choice.
        for words in ["address bar", "always show", "above the page"] {
            XCTAssertTrue(SettingsIndex.find(words).contains { $0.id == "address.shown" }, words)
        }
        let bar = SettingsIndex.items.first { $0.id == "address.shown" }
        XCTAssertEqual(bar?.page, .appearance)
        XCTAssertEqual(bar?.findOnly, false, "a row drawn on the page")
        XCTAssertTrue(SettingsIndex.find("").isEmpty)
        XCTAssertTrue(SettingsIndex.find("zzzz nothing").isEmpty)
    }

    /// A row given a new name is still found by the one people learned.
    func testARenamedRowIsFoundByItsOldName() {
        for (old, id) in [("bring things over", "general.import"), ("little lun", "links.little"),
                          ("peek into folded folders", "pins.folderPeek")] {
            XCTAssertTrue(SettingsIndex.find(old).contains { $0.id == id }, old)
        }
    }

    /// No row speaks as Search, which Lun was forked from: not of its menu,
    /// nor of its makers' signature, which nothing here is checked against.
    func testNoTextSpeaksAsSearch() {
        for item in SettingsIndex.items {
            for text in [item.title, item.detail, item.more ?? ""] {
                for old in ["Search ›", "Office Commun"] {
                    XCTAssertFalse(text.contains(old), "\(item.id): \(text)")
                }
            }
        }
    }

    /// What is always on and has no switch is found by the words someone
    /// would type for it, said to be there, and in no row on a page.
    func testWhatIsAlwaysOnIsFoundByItsWords() throws {
        let asked: [String: [String]] = [
            "note.optionLink": ["option click", "split", "open beside"],
            "note.rename": ["rename", "double click"],
            "note.sleep": ["sleep", "memory", "suspend"],
            "note.float": ["picture in picture", "pip", "floating"],
            "note.topSuggestion": ["return", "top hit", "first suggestion"],
            "note.closeBack": ["previous tab", "goes back"],
        ]
        for (id, searches) in asked {
            let item = try XCTUnwrap(SettingsIndex.item(id), id)
            XCTAssertTrue(item.kind == .note && item.findOnly && item.keys.isEmpty, id)
            XCTAssertTrue(item.detail.hasPrefix("Always there: "), item.detail)
            for words in searches {
                XCTAssertTrue(SettingsIndex.find(words).contains { $0.id == id }, "\(words) finds \(id)")
            }
        }
    }

    /// Each says only what Lun is fixed at, or does at its default: change
    /// one of those, and its line here is no longer true.
    func testWhatIsSaidToBeAlwaysThereIs() {
        let fixed = Dictionary(uniqueKeysWithValues: RetiredSettings.fixed.map { ($0.key, $0.value) })
        for key in ["links.optionSplit", "tabs.clickRenames", "field.top", "tabs.closeGoesBack"] {
            XCTAssertEqual(fixed[key] as? Bool, true, key)
        }
        // At their default, a choice from before put aside.
        for key in ["links.peek", "links.peekClick", "tabs.sleep", SleepPace.key, "float.leave"] {
            XCTAssertTrue(RetiredSettings.keys.contains(key), key)
        }
        fresh {
            let prefs = Preferences()
            XCTAssertTrue(prefs.peeksLinks && prefs.sleepsTabs && prefs.floatsOnLeave)
            XCTAssertEqual(prefs.peekClick, .shift)
            XCTAssertEqual(SleepPace.normal.wait, 30 * 60)
        }
    }
}
