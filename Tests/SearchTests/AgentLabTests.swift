import AppKit
import WebKit
import XCTest
@testable import Search

/// The Agent Lab: which display it goes on and whether in front, what it
/// remembers, the page drawn smaller when it doesn't fit and still laid
/// out, pictured and clicked at its own size, and never Lun made active
/// by an agent. LUN_PICTURES keeps pictures of it, light and dark.
@MainActor
final class AgentLabTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    private var windows: [NSWindow] = []

    override func tearDown() async throws {
        for window in windows { window.contentView = nil; window.orderOut(nil) }
        windows.removeAll()
        AgentLab.shared.close()
        AgentLab.memory = [:]
        try await super.tearDown()
    }

    // MARK: - placement

    private func display(_ id: String, x: CGFloat, windows: Int = 0) -> LabDisplay {
        let frame = CGRect(x: x, y: 0, width: 1000, height: 800)
        return LabDisplay(id: id, frame: frame, visibleFrame: CGRect(x: x, y: 0, width: 1000, height: 775), windows: windows)
    }

    func testOneDisplayFillsItBehindYourWindows() throws {
        let only = display("A", x: 0)
        let place = try XCTUnwrap(LabPlacement.place([only], working: "A", memory: [:]))
        XCTAssertEqual(place, LabPlace(display: only, front: false), "one screen is yours: behind, never over it")
        // Even remembered: with one display there is nothing to choose.
        XCTAssertEqual(LabPlacement.place([only], working: "A", memory: ["A": "A"])?.front, false)
        XCTAssertNil(LabPlacement.place([], working: nil, memory: [:]))
    }

    func testTwoDisplaysTheOneYouArentOnBehindItsWindows() throws {
        let a = display("A", x: 0), b = display("B", x: 1000)
        XCTAssertEqual(LabPlacement.place([a, b], working: "A", memory: [:]), LabPlace(display: b, front: false),
                       "never over anything by itself, even on a spare display")
        XCTAssertEqual(LabPlacement.place([a, b], working: "B", memory: [:]), LabPlace(display: a, front: false))
        // Nothing known of where you are: the first is taken as yours.
        XCTAssertEqual(LabPlacement.place([a, b], working: nil, memory: [:]), LabPlace(display: b, front: false))
    }

    func testThreeDisplaysTheQuietestSpare() throws {
        let a = display("A", x: 0, windows: 0), b = display("B", x: 1000, windows: 5), c = display("C", x: 2000, windows: 1)
        XCTAssertEqual(LabPlacement.place([a, b, c], working: "A", memory: [:])?.display.id, "C",
                       "the spare one with the fewest windows, never yours even if yours is emptier")
        let even = [a, display("B", x: 1000, windows: 2), display("C", x: 2000, windows: 2)]
        XCTAssertEqual(LabPlacement.place(even, working: "A", memory: [:])?.display.id, "B", "even: the first")
    }

    func testTheChoiceIsKeptForEachSetOfDisplays() throws {
        let a = display("A", x: 0), b = display("B", x: 1000), c = display("C", x: 2000)
        XCTAssertEqual(LabPlacement.setKey([c, a, b]), LabPlacement.setKey([a, b, c]), "in any order")
        var memory: [String: String] = [:]
        memory = LabPlacement.remember(memory, displays: [a, b, c], landedOn: "A", byLun: false)
        XCTAssertEqual(LabPlacement.place([a, b, c], working: "A", memory: memory), LabPlace(display: a, front: false),
                       "where you put it, behind, even on the display you're on")
        // Home: another set, its own answer.
        XCTAssertEqual(LabPlacement.place([a, b], working: "A", memory: memory), LabPlace(display: b, front: false))
        memory = LabPlacement.remember(memory, displays: [a, b], landedOn: "A", byLun: false)
        XCTAssertEqual(memory.count, 2)
        XCTAssertEqual(LabPlacement.place([b, a], working: "B", memory: memory)?.display.id, "A")
        XCTAssertEqual(LabPlacement.place([a, b, c], working: "B", memory: memory)?.display.id, "A")
    }

    func testItsDisplayUnpluggedItGoesBehind() throws {
        let a = display("A", x: 0), b = display("B", x: 1000), c = display("C", x: 2000)
        // On B, B unplugged: onto yours, behind.
        XCTAssertEqual(LabPlacement.place([a, c], working: "A", memory: [:], previous: "B"), LabPlace(display: a, front: false))
        // And it stays behind while the displays change, until you bring it forward.
        XCTAssertEqual(LabPlacement.place([a, c], working: "C", memory: [:], previous: "A", behind: true), LabPlace(display: a, front: false))
        XCTAssertEqual(LabPlacement.place([a, c], working: "C", memory: [:], previous: "A", behind: false), LabPlace(display: a, front: true))
        // A remembered display that isn't there is the same.
        let set = LabPlacement.setKey([a, c])
        XCTAssertEqual(LabPlacement.place([a, c], working: "C", memory: [set: "B"]), LabPlace(display: c, front: false))
        // Plugged back in: where you put it for that set, still behind.
        let memory = LabPlacement.remember([:], displays: [a, b, c], landedOn: "B", byLun: false)
        XCTAssertEqual(LabPlacement.place([a, b, c], working: "A", memory: memory, previous: "A", behind: true), LabPlace(display: b, front: false))
    }

    func testOnlyYourMovesAreRemembered() throws {
        let a = display("A", x: 0), b = display("B", x: 1000)
        XCTAssertEqual(LabPlacement.remember([:], displays: [a, b], landedOn: "B", byLun: true), [:], "Lun's own placing is not a choice")
        XCTAssertEqual(LabPlacement.remember([:], displays: [a], landedOn: "A", byLun: false), [:], "one display: nothing to choose")
        XCTAssertEqual(LabPlacement.remember([:], displays: [a, b], landedOn: "Z", byLun: false), [:], "not a display there is")
        XCTAssertEqual(LabPlacement.remember([:], displays: [a, b], landedOn: "B", byLun: false), [LabPlacement.setKey([a, b]): "B"])
        // Landed: the display most of it is on.
        XCTAssertEqual(LabPlacement.display(under: CGRect(x: 600, y: 0, width: 1000, height: 800), in: [a, b])?.id, "B")
        XCTAssertEqual(LabPlacement.display(under: CGRect(x: 300, y: 0, width: 1000, height: 800), in: [a, b])?.id, "A")
        XCTAssertNil(LabPlacement.display(under: CGRect(x: -9000, y: 0, width: 10, height: 10), in: [a, b]))
    }

    // MARK: - the stage's sums

    func testAPageThatFitsIsShownAsItIs() {
        let stage = CGSize(width: 1440, height: 848)
        let phone = CGSize(width: 390, height: 844)
        XCTAssertLessThan(LabFit.scale(phone, in: stage), 1, "844 tall doesn't fit 848 with the frame round it")
        let roomy = CGSize(width: 1920, height: 1100)
        XCTAssertEqual(LabFit.scale(phone, in: roomy), 1)
        XCTAssertEqual(LabFit.caption(phone, scale: 1), "390×844")
        XCTAssertEqual(LabFit.shown(phone, scale: 1), phone)
    }

    func testAPageTooBigIsShownSmallerAndSaysHowMuch() {
        let page = CGSize(width: 2560, height: 1440)
        let stage = CGSize(width: 1920, height: 1300)
        let scale = LabFit.scale(page, in: stage)
        let across = (stage.width - 2 * (LabFit.padding + LabFit.bezel)) / page.width
        let down = (stage.height - 2 * (LabFit.padding + LabFit.bezel) - LabFit.caption) / page.height
        XCTAssertEqual(scale, min(across, down), accuracy: 0.0001, "the tighter of the two, so all of it shows")
        XCTAssertEqual(LabFit.caption(page, scale: 0.7109), "2560×1440 · 71%")
        XCTAssertEqual(LabFit.caption(page, scale: 0.999), "2560×1440 · 99%", "a little too big never says 100%")
        XCTAssertEqual(LabFit.caption(page, scale: 0.001), "2560×1440 · 1%")
        let shown = LabFit.shown(page, scale: scale)
        XCTAssertLessThanOrEqual(shown.width, stage.width - 2 * (LabFit.padding + LabFit.bezel))
        XCTAssertEqual(shown.width, shown.width.rounded(), "whole points")
        XCTAssertEqual(LabFit.scale(.zero, in: stage), 1)
        XCTAssertGreaterThan(LabFit.scale(page, in: CGSize(width: 10, height: 10)), 0)
    }

    // MARK: - focus

    /// Only Window › Agent Lab makes Lun active: not show_tab, not a
    /// take-over, not the Lab opening for an agent.
    func testNoAgentPathMakesLunActiveButTheMenu() throws {
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/Search", isDirectory: true)
        let activate = try NSRegularExpression(pattern: #"(NSApp|NSApplication\.shared|NSRunningApplication\.current)\.activate|makeKeyAndOrderFront"#)
        var found: [String] = []
        for file in try FileManager.default.contentsOfDirectory(at: sources, includingPropertiesForKeys: nil)
        where file.pathExtension == "swift" && (file.lastPathComponent.hasPrefix("Agent") || file.lastPathComponent == "PageHands.swift") {
            var inside = ""
            for (number, line) in try String(contentsOf: file, encoding: .utf8).components(separatedBy: "\n").enumerated() {
                if let range = line.range(of: #"func \w+"#, options: .regularExpression) { inside = String(line[range]) }
                guard !line.trimmingCharacters(in: .whitespaces).hasPrefix("//"),
                      activate.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) != nil else { continue }
                found.append("\(file.lastPathComponent) \(inside):\(number + 1)")
            }
        }
        XCTAssertFalse(found.isEmpty, "the menu's own")
        XCTAssertEqual(Set(found.map { $0.components(separatedBy: ":")[0] }), ["AgentLab.swift func bringForward"], found.joined(separator: "\n"))
    }

    /// The Lab comes up for an agent's headless pages only: an agent that
    /// works in your dev tabs works where you are, and none comes up.
    func testItOpensOnlyForAHeadlessPage() throws {
        let path = #filePath.replacingOccurrences(of: "Tests/SearchTests/AgentLabTests.swift", with: "Sources/Search/AgentControl.swift")
        let lines = try String(contentsOfFile: path, encoding: .utf8).components(separatedBy: "\n")
        let opens = lines.indices.filter { lines[$0].contains("AgentLab.shared.open()") }
        XCTAssertEqual(opens.count, 2, "once with the hub's pages at the start, once at its first headless page")
        for at in opens {
            let before = lines[max(0, at - 3)..<at].joined(separator: "\n")
            XCTAssertTrue(before.contains("agentPages.contains"), "line \(at + 1) opens it for a headless page only")
        }
    }

    // MARK: - the window

    func testATestRunsLabIsOffEveryScreenAndRemembersNothing() throws {
        _ = NSApplication.shared
        let lab = AgentLab.shared
        lab.open()
        let panel = try XCTUnwrap(lab.panel)
        XCTAssertTrue(panel.isVisible)
        XCTAssertEqual(panel.frame.origin, PageRoom.far, "never on a screen of yours")
        XCTAssertFalse(NSScreen.screens.contains { $0.frame.intersects(panel.frame) })
        XCTAssertTrue(panel.styleMask.contains(.nonactivatingPanel))
        XCTAssertFalse(panel.styleMask.contains(.fullScreen))
        XCTAssertFalse(panel.isKeyWindow, "opened, never key")
        XCTAssertFalse(panel.hidesOnDeactivate)
        if let place = lab.place { XCTAssertEqual(panel.frame.size, place.display.visibleFrame.size, "the size of the display it would fill") }
        XCTAssertEqual(AgentLab.memory, [:], "where Lun put it is not remembered")
        lab.sessionsEnded()
        XCTAssertFalse(panel.isVisible, "the last agent done, it goes")
    }

    func testAHeadlessPageIsShownInTheLabSeenAndPutBackAtItsSize() async throws {
        _ = NSApplication.shared
        let lab = AgentLab.shared
        lab.open()
        let tab = Tab(bench: true)
        tab.agent = true
        let size = NSSize(width: 2560, height: 1440)
        PageRoom.headless.house(tab, size: size)
        XCTAssertTrue(lab.host(tab, client: "Claude Code"))
        XCTAssertTrue(tab.web.window === lab.panel)
        XCTAssertEqual(tab.web.frame.size, size, "laid out at its own size")
        XCTAssertFalse(Web.occlusionDetection(tab.web), "still seen, as in the room")
        XCTAssertEqual(lab.panel?.title, "Agent Lab — Claude Code")

        // Taken over: kept on the stage while the agent works elsewhere.
        AgentWatch.shared.press(tab, client: "Claude Code")
        XCTAssertTrue(AgentWatch.shared.held(tab.id))
        let other = Tab(bench: true)
        other.agent = true
        PageRoom.headless.house(other, size: NSSize(width: 800, height: 600))
        XCTAssertFalse(lab.host(other, client: "Claude Code"), "never taken from you")
        AgentWatch.shared.press(tab.id, take: false)
        XCTAssertTrue(lab.host(other, client: "Claude Code"))
        XCTAssertTrue(PageRoom.headless.window === tab.web.window, "the one before back in the room")
        XCTAssertEqual(tab.web.frame.size, size, "at its size")

        lab.close()
        XCTAssertTrue(PageRoom.headless.window === other.web.window)
        XCTAssertEqual(other.web.frame.size, NSSize(width: 800, height: 600))
        XCTAssertFalse(Web.occlusionDetection(other.web))
        XCTAssertFalse(AgentWatch.shared.shown(tab.id))
        tab.web.removeFromSuperview()
        other.web.removeFromSuperview()
    }

    // MARK: - the page drawn smaller

    private static let page = """
        <!doctype html><meta name=viewport content="width=device-width"><style>
        html,body{margin:0;height:100%;font:600 48px -apple-system;background:linear-gradient(135deg,#f5f1ea,#dfe8f5)}
        #hit{position:absolute;left:SPOTXpx;top:SPOTYpx;width:200px;height:100px;background:#1d6ef2;color:white;border:0;font:inherit}
        h1{margin:40px}
        </style><h1>Agent Lab</h1><button id=hit onclick="this.textContent=++window.count">0</button>
        <script>window.count=0</script>
        """

    /// A Lab's content in a window far off every screen, a page of
    /// `viewport` on its stage.
    private func staged(_ viewport: NSSize, spot: NSPoint, window size: NSSize, dark: Bool) async throws -> (LabView, WKWebView) {
        let window = NSWindow(contentRect: NSRect(origin: PageRoom.far, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        windows.append(window)
        let root = LabView(frame: NSRect(origin: .zero, size: size))
        window.contentView = root
        window.orderFrontRegardless()
        let web = WKWebView(frame: NSRect(origin: .zero, size: viewport))
        root.stage.show(web)
        root.say(client: "Claude Code", ask: nil, held: false, hasPage: true)
        root.layoutSubtreeIfNeeded()
        let html = Self.page.replacingOccurrences(of: "SPOTX", with: "\(Int(spot.x))").replacingOccurrences(of: "SPOTY", with: "\(Int(spot.y))")
        web.loadHTMLString(html, baseURL: URL(string: "https://lab.invalid/"))
        for _ in 0..<100 where web.isLoading || web.url == nil { try await Task.sleep(for: .milliseconds(50)) }
        try await Task.sleep(for: .milliseconds(300))
        return (root, web)
    }

    private func count(_ web: WKWebView) async throws -> Int {
        try await web.evaluateJavaScript("window.count") as? Int ?? -1
    }

    func testAPageTooBigIsLaidOutPicturedAndClickedAtItsOwnSize() async throws {
        _ = NSApplication.shared
        let viewport = NSSize(width: 2560, height: 1440)
        let spot = NSPoint(x: 2000, y: 1100)
        let (root, web) = try await staged(viewport, spot: spot, window: NSSize(width: 1440, height: 900), dark: false)
        let stage = root.stage
        let scale = LabFit.scale(viewport, in: stage.bounds.size)
        XCTAssertLessThan(scale, 1)
        XCTAssertEqual(stage.holder.frame.size, LabFit.shown(viewport, scale: scale), "drawn smaller")
        XCTAssertEqual(stage.holder.bounds.width, viewport.width, accuracy: 0.01, "but its own size inside")
        XCTAssertEqual(stage.holder.bounds.height, viewport.height, accuracy: 0.01)
        XCTAssertEqual(web.frame.size, viewport)
        XCTAssertEqual(stage.caption.stringValue, LabFit.caption(viewport, scale: scale, device: "1440p"))
        let width = try await web.evaluateJavaScript("innerWidth") as? Int
        XCTAssertEqual(width, 2560, "laid out at its own width")

        // Pictured at its own size, as screenshot and the shots take it.
        let shot = try await web.takeSnapshot(configuration: nil)
        XCTAssertEqual(shot.size.width, viewport.width, accuracy: 1)
        XCTAssertEqual(shot.size.height, viewport.height, accuracy: 1)

        // The agent's click, at the page's own coordinates.
        let centre = [Double(spot.x + 100), Double(spot.y + 50)]
        XCTAssertTrue(PageHands.click(web, at: centre))
        try await Task.sleep(for: .milliseconds(200))
        let clicked = try await count(web)
        XCTAssertEqual(clicked, 1, "the agent's click lands on the button")

        // Yours: where it is drawn on the stage, the cover while watched,
        // the page once taken over.
        let window = try XCTUnwrap(web.window)
        let local = NSPoint(x: centre[0], y: web.isFlipped ? centre[1] : web.bounds.height - centre[1])
        let spotted = web.convert(local, to: nil)
        let drawn = stage.screen.convert(stage.screen.bounds, to: nil)
        XCTAssertTrue(drawn.contains(spotted), "the button is where it is drawn")
        XCTAssertEqual(spotted.x - drawn.minX, CGFloat(centre[0]) * stage.holder.frame.width / viewport.width, accuracy: 1)
        let content = try XCTUnwrap(window.contentView)
        XCTAssertTrue(content.hitTest(content.convert(spotted, from: nil)) is AgentWatch.Cover, "watched: nothing of yours reaches it")
        root.say(client: "Claude Code", ask: nil, held: true, hasPage: true)
        let hit = try XCTUnwrap(content.hitTest(content.convert(spotted, from: nil)))
        XCTAssertTrue(hit === web || hit.isDescendant(of: web), "taken over: the page")
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: spotted, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                         windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                                                         pressure: type == .leftMouseDown ? 1 : 0))
            if type == .leftMouseDown { hit.mouseDown(with: event) } else { hit.mouseUp(with: event) }
        }
        try await Task.sleep(for: .milliseconds(200))
        let yours = try await count(web)
        XCTAssertEqual(yours, 2, "your click lands on the button too")
    }

    func testAPhonePageIsShownAsItIs() async throws {
        _ = NSApplication.shared
        let viewport = NSSize(width: 390, height: 844)
        let (root, web) = try await staged(viewport, spot: NSPoint(x: 95, y: 600), window: NSSize(width: 1440, height: 1100), dark: false)
        XCTAssertEqual(root.stage.holder.frame.size, viewport, "1:1")
        XCTAssertEqual(root.stage.caption.stringValue, "390×844")
        let width = try await web.evaluateJavaScript("innerWidth") as? Int
        XCTAssertEqual(width, 390)
    }

    // MARK: - pictures

    private func picture(_ root: LabView, _ web: WKWebView) async throws -> NSBitmapImageRep {
        root.layoutSubtreeIfNeeded()
        root.display()
        let chrome = try XCTUnwrap(root.bitmapImageRepForCachingDisplay(in: root.bounds))
        root.cacheDisplay(in: root.bounds, to: chrome)
        // WebKit draws out of process: its own picture, put where it shows.
        let page = try await web.takeSnapshot(configuration: nil)
        let rect = web.convert(web.bounds, to: root)
        let rep = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: chrome.pixelsWide, pixelsHigh: chrome.pixelsHigh,
                                                 bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                 colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        rep.size = root.bounds.size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        chrome.draw(in: root.bounds)
        let corner = root.stage.screen.layer?.cornerRadius ?? Radius.control
        let clip = NSBezierPath(roundedRect: root.stage.convert(root.stage.screen.frame, to: root), xRadius: corner, yRadius: corner)
        clip.addClip()
        page.draw(in: rect)
        NSGraphicsContext.restoreGraphicsState()
        return rep
    }

    func testPictures() async throws {
        _ = NSApplication.shared
        let folder = ProcessInfo.processInfo.environment["LUN_PICTURES"]
        for dark in [false, true] {
            for (name, viewport) in [("phone", NSSize(width: 390, height: 844)), ("oversized", NSSize(width: 2560, height: 1440))] {
                let (root, web) = try await staged(viewport, spot: NSPoint(x: 40, y: 200), window: NSSize(width: 1440, height: 1100), dark: dark)
                root.say(client: "Claude Code", ask: name == "phone" ? "Sign in to staging, then hand it back" : nil, held: false, hasPage: true)
                let rep = try await picture(root, web)
                XCTAssertGreaterThan(rep.pixelsWide, 0)
                if let folder, let png = rep.representation(using: .png, properties: [:]) {
                    try png.write(to: URL(fileURLWithPath: folder).appendingPathComponent("agent-lab-\(name)-\(dark ? "dark" : "light").png"))
                }
            }
        }
    }
}
