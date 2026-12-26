import AppKit
import SwiftUI
import WebKit
import XCTest
@testable import Search

/// Watching an agent's page in your stage (AgentLab): the page drawn
/// smaller when it doesn't fit and still laid out, pictured and clicked at
/// its own size, and never Lun made active by an agent. LUN_PICTURES keeps
/// pictures of it, light and dark.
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
        try await super.tearDown()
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

    /// No agent's path makes Lun active: not show_tab, not a take-over, not
    /// a page watched. Only a click of yours on its notification does
    /// (SiteNotifications.clicked).
    func testNoAgentPathMakesLunActive() throws {
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/Search", isDirectory: true)
        let activate = try NSRegularExpression(pattern: #"(NSApp|NSApplication\.shared|NSRunningApplication\.current)\.activate|makeKeyAndOrderFront|requestUserAttention"#)
        var found: [String] = []
        for file in try FileManager.default.contentsOfDirectory(at: sources, includingPropertiesForKeys: nil)
        where file.pathExtension == "swift" && (file.lastPathComponent.hasPrefix("Agent") || file.lastPathComponent == "PageHands.swift") {
            for (number, line) in try String(contentsOf: file, encoding: .utf8).components(separatedBy: "\n").enumerated() {
                guard !line.trimmingCharacters(in: .whitespaces).hasPrefix("//"),
                      activate.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) != nil else { continue }
                found.append("\(file.lastPathComponent):\(number + 1)")
            }
        }
        XCTAssertEqual(found, [], found.joined(separator: "\n"))
    }

    /// Nothing comes up for an agent: its page shows in your window only
    /// once you pick it (AgentControl.look).
    func testNothingComesUpForAnAgent() throws {
        let path = #filePath.replacingOccurrences(of: "Tests/SearchTests/AgentLabTests.swift", with: "Sources/Search/AgentControl.swift")
        let source = try String(contentsOfFile: path, encoding: .utf8)
        XCTAssertFalse(source.contains("AgentLab.shared.open()"))
        XCTAssertEqual(source.components(separatedBy: "AgentLab.shared.watch(").count - 1, 1, "once, in look(at:of:)")
    }

    // MARK: - the stage

    /// The question over the page takes a click on its card alone: the rest
    /// is the page's.
    func testOnlyTheQuestionsCardTakesAClick() {
        _ = NSApplication.shared
        let around = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        let host = LabHost(rootView: Color.red)
        host.frame = around.bounds
        around.addSubview(host)
        host.takes = { CGRect(x: 100, y: 20, width: 200, height: 80) }
        XCTAssertNotNil(host.hitTest(NSPoint(x: 150, y: 250)), "50 from the top: on the card")
        XCTAssertNil(host.hitTest(NSPoint(x: 150, y: 50)), "50 from the foot: the page's")
        XCTAssertNil(host.hitTest(NSPoint(x: 50, y: 250)), "beside it")
        host.takes = { .zero }
        XCTAssertNil(host.hitTest(NSPoint(x: 150, y: 250)), "none up")
    }

    /// Taken over, a page the size of a window fills the stage as a tab of
    /// yours does; its agent has it back at its own size, at once. A phone's
    /// stays a phone.
    func testAPageOfYoursFillsTheStageAndGoesBackToItsSize() {
        _ = NSApplication.shared
        let lab = AgentLab.shared
        lab.openForTest()
        defer { lab.close() }
        for (size, fills) in [(NSSize(width: 1280, height: 800), true), (NSSize(width: 393, height: 852), false)] {
            let tab = Tab(bench: true)
            tab.agent = true
            PageRoom.headless.house(tab, size: size)
            XCTAssertTrue(lab.host(tab, client: "Claude Code", byYou: true))
            let stage = lab.stageView().stage
            lab.stageView().layoutSubtreeIfNeeded()
            stage.needsLayout = true
            stage.layoutSubtreeIfNeeded()
            XCTAssertEqual(tab.web.frame.size, size, "watched: at the agent's size")

            AgentWatch.shared.press(tab, client: "Claude Code")
            stage.layoutSubtreeIfNeeded()
            XCTAssertEqual(tab.web.frame.size, fills ? stage.bounds.size : size)
            XCTAssertEqual(stage.captionPill.isHidden, fills)
            XCTAssertTrue(stage.cover.isHidden, "yours to use")

            AgentWatch.shared.press(tab.id, take: false)
            XCTAssertEqual(tab.web.frame.size, size, "handed back: its own before the agent has it")

            AgentWatch.shared.press(tab, client: "Claude Code")
            stage.layoutSubtreeIfNeeded()
            lab.release(tab.id, staying: true)
            XCTAssertEqual(tab.web.frame.size, size, "left while yours: in the room at its own")
            AgentWatch.shared.hide(tab.id)
            tab.web.removeFromSuperview()
        }
    }

    func testAHeadlessPageIsShownInTheLabSeenAndPutBackAtItsSize() async throws {
        _ = NSApplication.shared
        let lab = AgentLab.shared
        lab.openForTest()
        let tab = Tab(bench: true)
        tab.agent = true
        let size = NSSize(width: 2560, height: 1440)
        PageRoom.headless.house(tab, size: size)
        XCTAssertTrue(lab.host(tab, client: "Claude Code"))
        XCTAssertTrue(lab.stages(tab.web))
        XCTAssertEqual(tab.web.frame.size, size, "laid out at its own size")
        XCTAssertFalse(Web.occlusionDetection(tab.web), "still seen, as in the room")
        XCTAssertEqual(lab.model?.client, "Claude Code")

        // Taken over: kept on the stage while the agent works elsewhere.
        AgentWatch.shared.press(tab, client: "Claude Code")
        XCTAssertTrue(AgentWatch.shared.held(tab.id))
        let other = Tab(bench: true)
        other.agent = true
        PageRoom.headless.house(other, size: NSSize(width: 800, height: 600))
        XCTAssertFalse(lab.host(other, client: "Claude Code"), "never taken from you")
        XCTAssertTrue(lab.hosted === tab)

        // Another agent asks for you meanwhile: its page comes up when you
        // pick it, and the one you hold is still yours.
        XCTAssertTrue(lab.host(other, client: "Codex", byYou: true), "picked by you")
        XCTAssertTrue(lab.hosted === other)
        XCTAssertEqual(lab.model?.client, "Codex")
        XCTAssertEqual(lab.model?.held, false, "that one is only watched")
        XCTAssertTrue(AgentWatch.shared.held(tab.id), "still held: its agent waits on")
        XCTAssertEqual(tab.web.frame.size, size, "back in the room at its size")
        XCTAssertTrue(lab.host(tab, client: "Claude Code", byYou: true), "and back to it")
        XCTAssertEqual(lab.model?.held, true)
        AgentWatch.shared.show(tab, client: "Claude Code", ask: "Sign in for me", offer: false)
        AgentWatch.shared.press(tab.id, take: false)
        XCTAssertNil(AgentWatch.shared.watch(for: tab.id)?.ask, "handed back: no longer asked")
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
