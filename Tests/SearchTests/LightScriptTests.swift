import JavaScriptCore
import WebKit
import XCTest
@testable import Search

/// What Lun puts in every page goes in without its comments (LightScript),
/// says the same without them, and stays small.
@MainActor
final class LightScriptTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    func testOnlyCommentLinesAndLeadingBlanksGo() {
        XCTAssertEqual(LightScript.of("""
        // About it.
          var a = 1; // kept: not a line of its own

        \t// – and on
            return /\\/\\//.test('  // not a comment');
        """), "\nvar a = 1; // kept: not a line of its own\n\n\nreturn /\\/\\//.test('  // not a comment');")
        XCTAssertEqual(LightScript.of(""), "")
        XCTAssertEqual(LightScript.of("//"), "")
        XCTAssertEqual(LightScript.of("  a\n"), "a\n")
        XCTAssertEqual(LightScript.of("/ 2\n/* // */"), "/ 2\n/* // */")
        XCTAssertEqual(LightScript.of("  'å — ø'"), "'å — ø'")
    }

    /// The comparison below isn't blind: what a string in backticks loses
    /// when its lines are taken for code is seen.
    func testTheComparisonSeesAStringChange() {
        for source in ["var a = `x\n    y`;", "var a = `x\n// y`;", "var a = `${b('}')}\n  c`;"] {
            XCTAssertNotEqual(ScriptWords.of(source), ScriptWords.of(LightScript.of(source)))
        }
        for source in ["a // b\n  // c\n  /[/]  x/.test(d)", "/* ` */ var a = b / c;\n  // it's\n  d / e"] {
            XCTAssertEqual(ScriptWords.of(source), ScriptWords.of(LightScript.of(source)))
        }
    }

    /// Whole, as written: the ones `Tab.arm` adds on some pages, with some
    /// settings or for some extensions, and every heavy one, by name.
    private var sources: [(name: String, source: String)] {
        var all = [
            ("FormRelay.script", FormRelay.script), ("FormRelay.withoutPasskeys", FormRelay.withoutPasskeys),
            ("CardRelay.frameScript", CardRelay.frameScript),
            ("PasskeyRelay.page", PasskeyRelay.page), ("PasskeyRelay.keysOnly", PasskeyRelay.keysOnly),
            ("Veiling.picker", Veiling.picker), ("Veiling.style", Veiling.style(".ad { display: none }")),
            ("SiteStyles", SiteStyles.script("a { color: red }")),
            ("BoostColours", BoostColours.script(Tint.starting(hue: 200, saturation: 0.5)) ?? ""),
            ("Dusk", Dusk.shared.forced(for: "light.example", true)),
            ("YouTubeAds.page", YouTubeAds.page(hosts: YouTubeAds.hostsThisRun)),
            ("YouTubeAds.skipper", YouTubeAds.skipper(hosts: YouTubeAds.hostsThisRun)),
            ("MeetPiP.page", MeetPiP.page), ("ChromeOnlySites.page", ChromeOnlySites.page), ("DocsPaste.page", DocsPaste.page),
            ("LocalServers.page", LocalServers.page), ("AgentPicks.watch", AgentPicks.watch),
            ("ImageRelay.watch", ImageRelay.watch), ("StoreRelay.script", StoreRelay.script),
        ]
        if #available(macOS 15.4, *) {
            all += [("ExtensionExternal.page", ExtensionExternal.page), ("ExtensionPageScript.addresses", ExtensionPageScript.addresses)]
        }
        return all
    }

    /// What each may weigh in the page, in bytes: the heavy ones with a
    /// tenth or two to grow in, any other `rest`.
    private static let budgets = [
        "FormRelay.script": 57_000, "Dusk": 53_000, "BoostColours": 47_000, "Veiling.picker": 17_500,
        "YouTubeAds.page": 18_000, "PasskeyRelay.page": 13_500, "PasskeyRelay.keysOnly": 13_500,
        "CardRelay.frameScript": 13_000, "MeetPiP.page": 7_000,
    ]
    private static let rest = 5_000

    func testEveryScriptSaysTheSameWithoutItsComments() throws {
        let context = try XCTUnwrap(JSContext())
        for (name, source) in sources {
            try Self.check(name, source, in: context)
        }
    }

    /// `source` and what is left of it read as JavaScript, and are the same
    /// but for comments and blanks; no string in backticks runs over lines.
    static func check(_ name: String, _ source: String, in context: JSContext) throws {
        let light = LightScript.of(source)
        XCTAssertNil(fault(source, in: context), name)
        XCTAssertNil(fault(light, in: context), "\(name), without its comments")
        let words = ScriptWords.of(source)
        XCTAssertGreaterThan(words.count, 5, name)
        // By hand rather than XCTAssertEqual, which would print both whole.
        XCTAssertTrue(words == ScriptWords.of(light), "\(name) says something else without its comments")
        XCTAssertFalse(words.contains { $0.hasPrefix("`") && $0.contains("\n") },
                       "\(name) has a string in backticks over several lines: LightScript would take its indent and its // lines out")
    }

    /// What JavaScriptCore says is wrong with a script it only reads.
    private static func fault(_ source: String, in context: JSContext) -> String? {
        let text = JSStringCreateWithCFString(source as CFString)
        defer { JSStringRelease(text) }
        var error: JSValueRef?
        guard !JSCheckScriptSyntax(context.jsGlobalContextRef, text, nil, 1, &error) else { return nil }
        return error.flatMap { JSValue(jsValueRef: $0, in: context)?.toString() } ?? "not read"
    }

    /// Every script a tab gives its pages, with all there is to switch on
    /// switched on, at each kind of address that has one of its own, is at one
    /// byte a letter and within its budget.
    func testWhatATabGivesItsPagesIsLight() throws {
        let on = (FormRelay.contacts, FormRelay.cards, AutoScroll.on, VideoKeys.on, HoveredLink.on, MeetPiP.on,
                  FormRelay.passkeysOffered, Shield.shared.enabled, Autoconsent.on)
        defer {
            (FormRelay.contacts, FormRelay.cards, AutoScroll.on, VideoKeys.on, HoveredLink.on, MeetPiP.on) = (on.0, on.1, on.2, on.3, on.4, on.5)
            FormRelay.passkeysOffered = on.6
            Shield.shared.enabled = on.7
            Autoconsent.on = on.8
        }
        (FormRelay.contacts, FormRelay.cards, AutoScroll.on, VideoKeys.on, HoveredLink.on, MeetPiP.on) = (true, true, true, true, true, true)
        Shield.shared.enabled = true
        // A library of its own, which goes in as it comes (Autoconsent.swift).
        Autoconsent.on = false

        let names = Dictionary(sources.map { (LightScript.of($0.source), $0.name) }, uniquingKeysWith: { first, _ in first })
        var given = Set<String>(), seen = Set<String>()
        for offered in [true, false] {
            FormRelay.passkeysOffered = offered
            for address in ["https://example.com/", "https://meet.google.com/abc-defg-hij", "https://mail.superhuman.com/",
                            "https://docs.google.com/document/d/1/edit", "https://www.youtube.com/watch?v=1"] {
                let scripts = try armed(for: XCTUnwrap(URL(string: address)))
                XCTAssertGreaterThan(scripts.count, 20, address)
                given.formUnion(scripts.map(\.source))
            }
        }
        // And the ones no tab here is given: they need an extension, an
        // agent, or a site of the person's own.
        given.formUnion(names.keys)
        for source in given {
            let name = names[source] ?? "the script that starts \"\(source.trimmingCharacters(in: .whitespacesAndNewlines).prefix(120))\""
            seen.insert(name)
            XCTAssertNil(Self.wide(source), "\(name) has a letter outside Latin-1, which doubles it in memory: write it as \\u…")
            let budget = Self.budgets[name] ?? Self.rest
            XCTAssertLessThanOrEqual(source.unicodeScalars.count, budget, "\(name) is over its \(budget) bytes, and every page carries it")
            XCTAssertFalse(source.split(separator: "\n").contains { $0.hasPrefix("//") || $0.hasPrefix(" ") }, "\(name) went in whole")
        }
        XCTAssertTrue(Set(Self.budgets.keys).isSubset(of: seen), "a budget for a script no page gets")
    }

    /// The first line with a letter that takes two bytes, if there is one.
    static func wide(_ source: String) -> String? {
        source.split(separator: "\n").first { $0.unicodeScalars.contains { $0.value > 0xFF } }.map { String($0.prefix(200)) }
    }

    /// All of them together, as a page gets them with the settings as they
    /// come: 115 KB when this was written, 321 KB with their comments and
    /// the dashes in them.
    func testAPageAsLunComesIsGivenLittle() throws {
        let was = (Shield.shared.enabled, Autoconsent.on)
        defer { (Shield.shared.enabled, Autoconsent.on) = was }
        (Shield.shared.enabled, Autoconsent.on) = (true, false)
        let scripts = try armed(for: XCTUnwrap(URL(string: "https://example.com/")))
        let all = scripts.map(\.source.unicodeScalars.count).reduce(0, +)
        let everyFrame = scripts.filter { !$0.isForMainFrameOnly }.map(\.source.unicodeScalars.count).reduce(0, +)
        XCTAssertLessThanOrEqual(all, 135_000, "a page")
        XCTAssertLessThanOrEqual(everyFrame, 108_000, "every frame of it")
    }

    /// What an extension carries (ExtensionShims): its worker and pages the
    /// whole shim, every frame its content scripts run in the first part of
    /// it. Plain ASCII, since WebKit reads these from files.
    @available(macOS 15.4, *)
    func testWhatAnExtensionCarriesIsLightToo() throws {
        let context = try XCTUnwrap(JSContext())
        try Self.check("the shim", ExtensionShims.script, in: context)
        try Self.check("the passkey patch", PasskeyRelay.page, in: context)

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("light-shim-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let manifest: [String: Any] = ["manifest_version": 3, "name": "Made Up", "version": "1.0",
                                       "background": ["service_worker": "worker.js"], "content_scripts": [
            ["matches": ["https://example.com/*"], "js": ["page.js"]],
            ["matches": ["https://example.com/*"], "js": ["main.js"], "world": "MAIN"],
        ]]
        try JSONSerialization.data(withJSONObject: manifest).write(to: folder.appendingPathComponent("manifest.json"))
        for name in ["worker.js", "page.js", "main.js"] {
            try "void 0;\n".write(to: folder.appendingPathComponent(name), atomically: true, encoding: .utf8)
        }
        try ExtensionShims.prepare(folder, fresh: true)
        for (name, budget) in [(ExtensionShims.file, 246_000), ("worker.js", 246_000), (ExtensionShims.contentFile, 95_000), (ExtensionShims.passkeys, 15_000)] {
            let carried = try String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8)
            XCTAssertNil(carried.split(separator: "\n").first { !$0.utf8.allSatisfy { $0 < 0x80 } }.map(String.init), "\(name) is stored at two bytes a letter")
            XCTAssertLessThanOrEqual(carried.utf8.count, budget, name)
            XCTAssertFalse(carried.contains("\n//"), "\(name) went in with its comments")
        }
        // Where a content script's part ends is a comment too, and stays.
        XCTAssertTrue(ExtensionShims.light.contains(ExtensionShims.contentEnd))
        let part = try String(contentsOf: folder.appendingPathComponent(ExtensionShims.contentFile), encoding: .utf8)
        try Self.check("a content script's part", part, in: context)
        XCTAssertLessThan(part.utf8.count, ExtensionShims.light.utf8.count / 2)
        // The worker's own code is after it, whole.
        let worker = try String(contentsOf: folder.appendingPathComponent("worker.js"), encoding: .utf8)
        XCTAssertTrue(worker.hasPrefix(ExtensionShims.marker + "\n"))
        XCTAssertTrue(worker.hasSuffix(ExtensionShims.ender + "\nvoid 0;\n"))
        // Prepared once more, it carries one still.
        try "".write(to: folder.appendingPathComponent(ExtensionShims.stamp), atomically: true, encoding: .utf8)
        try ExtensionShims.prepare(folder)
        let again = try String(contentsOf: folder.appendingPathComponent("worker.js"), encoding: .utf8)
        XCTAssertEqual(again.components(separatedBy: ExtensionShims.marker).count, 2)
        XCTAssertTrue(again.hasSuffix(ExtensionShims.ender + "\nvoid 0;\n"))
    }

    private func armed(for url: URL) throws -> [WKUserScript] {
        _ = NSApplication.shared
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let controller = WKUserContentController()
        config.userContentController = controller
        let tab = Tab(bench: true, configuration: config)
        defer { tab.close() }
        _ = tab.web
        tab.arm(hiding: "", to: url)
        return controller.userScripts
    }
}
