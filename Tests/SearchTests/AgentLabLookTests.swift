import AppKit
import SwiftUI
import WebKit
import XCTest
@testable import Search

/// The Agent Lab's look: its steps (secrets never shown, the last 200
/// kept, how long each took), the agent's marks put where the page is
/// drawn however small, the device by its size, the steps under the stage
/// in a narrow Lab, and the bar following a live tab you pick at once.
/// LUN_PICTURES keeps pictures of it, light and dark.
@MainActor
final class AgentLabLookTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    private var windows: [NSWindow] = []

    override func tearDown() async throws {
        for window in windows { window.contentView = nil; window.orderOut(nil) }
        windows.removeAll()
        AgentLab.shared.close()
        Motion.testReduceMotion = nil
        try await super.tearDown()
    }

    // MARK: - steps

    func testASecretFieldsTextIsNeverShown() {
        var steps = LabSteps()
        let email = steps.begin("type", target: "", tab: nil, at: 0)
        XCTAssertEqual(steps.step(email)?.target, "", "nothing of the text before the field is known")
        steps.located(email, role: "textbox", name: "Email", secret: false, typed: "petter@fjord.example")
        XCTAssertEqual(steps.step(email)?.target, "textbox \u{201C}Email\u{201D} \u{201C}petter@fjord.example\u{201D}")
        XCTAssertEqual(steps.step(email)?.keys, "petter@fjord.example")
        for typed in ["hunter2", "a much longer password than eight letters"] {
            let password = steps.begin("type", target: "", tab: nil, at: 0)
            steps.located(password, role: "textbox", name: "Password", secret: true, typed: typed)
            XCTAssertEqual(steps.step(password)?.target, "textbox \u{201C}Password\u{201D} \(LabSteps.bullets)")
            XCTAssertEqual(steps.step(password)?.keys, LabSteps.bullets, "nor how long it is")
            XCTAssertFalse(steps.all.contains { $0.target.contains(typed) || ($0.keys ?? "").contains(typed) })
        }
        let click = steps.begin("click", target: "p1", tab: nil, at: 0)
        steps.located(click, role: "button", name: "Sign in", secret: false, typed: nil)
        XCTAssertEqual(steps.step(click)?.target, "button \u{201C}Sign in\u{201D}")
        XCTAssertEqual(LabSteps.element(role: "generic", name: ""), "element")
    }

    func testTheLastTwoHundredAreKept() {
        var steps = LabSteps()
        for n in 0..<250 { steps.begin("click", target: "\(n)", tab: nil, at: Double(n)) }
        XCTAssertEqual(steps.all.count, LabSteps.most)
        XCTAssertEqual(LabSteps.most, 200)
        XCTAssertEqual(steps.all.first?.target, "50", "the oldest go first")
        XCTAssertEqual(steps.all.last?.target, "249")
        XCTAssertEqual(Set(steps.all.map(\.id)).count, 200, "each its own id")
    }

    func testEachStepSaysHowLongItTookAndWhetherItFailed() {
        var steps = LabSteps()
        let go = steps.begin("go", target: LabSteps.target("go", ["url": "https://fjord.example/sign-in"]), tab: nil, at: 10)
        XCTAssertEqual(steps.step(go)?.verb, "navigate", "the tool's name, as the agent called it")
        XCTAssertEqual(steps.step(go)?.target, "fjord.example/sign-in")
        XCTAssertNil(steps.step(go)?.took)
        steps.end(go, error: nil, at: 10.12)
        XCTAssertEqual(steps.step(go)?.took ?? 0, 0.12, accuracy: 0.0001)
        steps.end(go, error: "late", at: 99)
        XCTAssertEqual(steps.step(go)?.took ?? 0, 0.12, accuracy: 0.0001, "ended once")
        XCTAssertNil(steps.step(go)?.error)
        let wait = steps.begin("wait_for", target: LabSteps.target("wait_for", ["text": "Your trips"]), tab: nil, at: 0)
        steps.end(wait, error: "timeout", at: 1.2)
        XCTAssertEqual(steps.step(wait)?.error, "timeout")
        XCTAssertEqual(steps.step(wait)?.target, "text \u{201C}Your trips\u{201D}")
        XCTAssertEqual(LabSteps.duration(0.038), "38 ms")
        XCTAssertEqual(LabSteps.duration(1.2), "1.2 s")
        XCTAssertEqual(LabSteps.duration(14.4), "14 s")
        XCTAssertEqual(LabSteps.target("press", ["key": "shift+Tab"]), "\u{21E7}\u{21E5}", "keys as glyphs")
        XCTAssertEqual(LabSteps.target("press", ["key": "Enter"]), "\u{23CE}")
        XCTAssertEqual(LabSteps.tool("shot"), "screenshot")
    }

    /// An agent may ask for any number, and Lun writes the step before it
    /// looks at it: one past Int stopped the app.
    func testAScrollPastWhatAnIntegerHoldsIsStillWritten() {
        func scroll(_ dy: Double, _ dx: Double = 0) -> String { LabSteps.target("scroll", ["dy": dy, "dx": dx]) }
        XCTAssertEqual(scroll(600.9), "600 down")
        XCTAssertEqual(scroll(-40, 12), "12 across, -40 down")
        XCTAssertEqual(scroll(1e20), "1e+20 down")
        XCTAssertEqual(scroll(-1e20, 1e21), "1e+21 across, -1e+20 down")
        XCTAssertEqual(scroll(1.7e308), "1.7e+308 down")
        XCTAssertEqual(scroll(.nan), "nan down")
        XCTAssertEqual(scroll(.infinity), "inf down")
    }

    // MARK: - devices

    func testADeviceIsNamedBySizeAndFramedAsOne() {
        XCTAssertEqual(LabDevices.chip(CGSize(width: 393, height: 852)), "393×852 · iPhone")
        XCTAssertEqual(LabDevices.chip(CGSize(width: 1280, height: 800)), "1280×800 · Laptop")
        XCTAssertEqual(LabDevices.chip(CGSize(width: 1000, height: 700)), "1000×700", "no name, the size alone")
        XCTAssertEqual(LabDevices.kind(CGSize(width: 393, height: 852)), .phone)
        XCTAssertEqual(LabDevices.kind(CGSize(width: 852, height: 393)), .phone)
        XCTAssertEqual(LabDevices.kind(CGSize(width: 820, height: 1180)), .tablet)
        XCTAssertEqual(LabDevices.kind(CGSize(width: 1180, height: 820)), .tablet)
        XCTAssertEqual(LabDevices.kind(CGSize(width: 1280, height: 800)), .desktop)
        XCTAssertEqual(LabDevices.kind(CGSize(width: 2560, height: 1440)), .desktop)
        let phone = LabDevices.frame(CGSize(width: 393, height: 852), scale: 1)
        XCTAssertGreaterThan(phone.corner, Radius.panel, "a phone's corners")
        XCTAssertEqual(phone.border, 10)
        XCTAssertLessThan(LabDevices.frame(CGSize(width: 393, height: 852), scale: 0.5).corner, phone.corner, "smaller with the page")
        XCTAssertEqual(LabDevices.frame(CGSize(width: 1280, height: 800), scale: 1).border, 1, "a desktop's plain, a ring round it")
        XCTAssertEqual(LabFit.caption(CGSize(width: 393, height: 852), scale: 1, device: "iPhone"), "393×852 · iPhone")
        XCTAssertEqual(LabFit.caption(CGSize(width: 2560, height: 1440), scale: 0.5, device: "1440p"), "2560×1440 · 1440p · 50%")
    }

    // MARK: - the marks

    func testAMarkIsWhereThePageDrawsIt() {
        let viewport = CGSize(width: 2560, height: 1440)
        let screen = CGRect(x: 100, y: 50, width: 1280, height: 720)
        XCTAssertEqual(LabGeometry.point(CGPoint(x: 2000, y: 1100), zoom: 1, viewport: viewport, screen: screen), CGPoint(x: 1100, y: 600))
        XCTAssertEqual(LabGeometry.box(CGRect(x: 200, y: 100, width: 400, height: 80), zoom: 1, viewport: viewport, screen: screen),
                       CGRect(x: 200, y: 100, width: 200, height: 40))
        // Zoomed 125%: each CSS pixel is that many of the page's points.
        XCTAssertEqual(LabGeometry.point(CGPoint(x: 400, y: 200), zoom: 1.25, viewport: viewport, screen: screen), CGPoint(x: 350, y: 175))
        // At 1:1, where it is.
        let phone = CGSize(width: 393, height: 852)
        XCTAssertEqual(LabGeometry.point(CGPoint(x: 10, y: 20), zoom: 1, viewport: phone, screen: CGRect(origin: CGPoint(x: 5, y: 7), size: phone)),
                       CGPoint(x: 15, y: 27))
        XCTAssertEqual(LabGeometry.fromTop(CGRect(x: 10, y: 20, width: 30, height: 40), height: 100), CGRect(x: 10, y: 40, width: 30, height: 40))
        XCTAssertEqual(LabGeometry.box([1.0, 2.0, 3.0, 4.0]), CGRect(x: 1, y: 2, width: 3, height: 4))
        XCTAssertNil(LabGeometry.box([1.0, 2.0, 0.0, 4.0]), "nothing to light")
    }

    /// On a real stage, a page drawn smaller: a point of the page put
    /// where the view itself draws it.
    func testAMarkFollowsTheScaleOnTheStage() async throws {
        _ = NSApplication.shared
        let viewport = NSSize(width: 2560, height: 1440)
        let (root, web) = try await staged(viewport, window: NSSize(width: 1440, height: 900))
        try await settle()
        let model = root.model
        XCTAssertLessThan(model.scale, 1)
        XCTAssertEqual(model.viewport, viewport)
        let css = CGPoint(x: 2100, y: 1150)
        let local = NSPoint(x: css.x, y: web.isFlipped ? css.y : web.bounds.height - css.y)
        let drawn = web.convert(local, to: root.stage)
        let fromTop = CGPoint(x: drawn.x, y: root.stage.bounds.height - drawn.y)
        let marked = LabGeometry.point(css, zoom: 1, viewport: model.viewport, screen: model.screen)
        XCTAssertEqual(marked.x, fromTop.x, accuracy: 1)
        XCTAssertEqual(marked.y, fromTop.y, accuracy: 1)
        XCTAssertEqual(root.stage.caption.stringValue, LabFit.caption(viewport, scale: model.scale, device: "1440p"))
    }

    /// Reduce Motion: the pointer, a drag's far end and the ripple, there
    /// at once.
    func testUnderReduceMotionTheMarksAreThereAtOnce() throws {
        _ = NSApplication.shared
        Motion.testReduceMotion = true
        let lab = AgentLab.shared
        lab.openForTest()
        let tab = Tab(bench: true)
        tab.agent = true
        PageRoom.headless.house(tab, size: NSSize(width: 800, height: 600))
        XCTAssertTrue(lab.host(tab, client: "Claude Code"))
        let model = try XCTUnwrap(lab.model)
        lab.mark(.click, on: tab, at: CGPoint(x: 10, y: 20), box: CGRect(x: 0, y: 0, width: 40, height: 40))
        XCTAssertEqual(model.marks.pointer, CGPoint(x: 10, y: 20))
        XCTAssertEqual(model.marks.clicks, 1, "the ripple at once")
        lab.mark(.drag, on: tab, at: CGPoint(x: 1, y: 2), to: CGPoint(x: 300, y: 400))
        XCTAssertEqual(model.marks.pointer, CGPoint(x: 300, y: 400), "the far end at once")
        // Typing into a secret field: bullets in the bubble.
        let step = try XCTUnwrap(lab.began("type", ["element": "p1.s1.e2"], tab: tab.id))
        lab.located(step, ["role": "textbox", "name": "Password", "secret": true], typed: "hunter2")
        lab.mark(.type, on: tab, box: CGRect(x: 0, y: 0, width: 100, height: 30), step: step)
        XCTAssertEqual(model.marks.keys, LabSteps.bullets)
        XCTAssertEqual(model.marks.box, CGRect(x: 0, y: 0, width: 100, height: 30))
        _ = lab.began("click", [:], tab: tab.id)
        XCTAssertNil(model.marks.box, "gone with the next step")
        XCTAssertNil(model.marks.keys)
        lab.close()
        tab.web.removeFromSuperview()
    }

    // MARK: - the Lab

    /// One bar over the page, the stage under it, the window's whole width.
    func testTheBarIsOverTheStage() {
        let view = LabView(frame: NSRect(x: 0, y: 0, width: 900, height: 700))
        view.layoutSubtreeIfNeeded()
        XCTAssertEqual(view.bar.frame, NSRect(x: 0, y: 700 - LabView.barHeight, width: 900, height: LabView.barHeight))
        XCTAssertEqual(view.stage.frame, NSRect(x: 0, y: 0, width: 900, height: 700 - LabView.barHeight))
    }

    /// A page on the stage and taken by a window of yours: the bar says so
    /// at once, not at the agent's next step.
    func testALiveTabYouPickIsSaidAtOnce() throws {
        _ = NSApplication.shared
        let lab = AgentLab.shared
        lab.openForTest()
        let tab = Tab(bench: true)
        PageRoom.headless.house(tab)
        XCTAssertTrue(lab.host(tab, client: "Claude Code"))
        let model = try XCTUnwrap(lab.model)
        XCTAssertTrue(model.hasPage)
        XCTAssertFalse(model.away)
        let yours = NSWindow(contentRect: NSRect(origin: PageRoom.far, size: NSSize(width: 800, height: 600)),
                             styleMask: .borderless, backing: .buffered, defer: false)
        yours.isReleasedWhenClosed = false
        windows.append(yours)
        yours.contentView?.addSubview(tab.web)
        XCTAssertFalse(model.hasPage, "taken by your window")
        XCTAssertTrue(model.away)
        tab.web.removeFromSuperview()
    }

    // MARK: - pictures

    private static let page = """
        <!doctype html><meta name=viewport content="width=device-width"><style>
        body{margin:0;font:16px/1.5 -apple-system;color:#171717;background:#fff}
        nav{display:flex;justify-content:space-between;padding:18px 28px;border-bottom:1px solid #eee}
        .hero{display:grid;grid-template-columns:1.1fr 1fr;gap:40px;padding:56px 28px;align-items:center}
        h1{font-size:44px;line-height:1.05;letter-spacing:-.03em;margin:0 0 14px}
        form{background:#f6f6f6;border-radius:14px;padding:22px;display:grid;gap:12px}
        label{font-size:13px;color:#555;display:grid;gap:5px}
        input{height:42px;border-radius:9px;border:1px solid #ddd;padding:0 12px;font-size:15px}
        button{height:44px;border-radius:999px;background:#171717;color:#fff;border:0;font:600 15px -apple-system}
        @media (max-width:700px){.hero{grid-template-columns:1fr;padding:32px 20px}h1{font-size:34px}}
        </style><nav><b>Fjord</b><span>Product · Pricing · Docs</span></nav>
        <div class=hero><div><h1>Plan trips that hold together.</h1><p>Routes, ferries and cabins in one place.</p></div>
        <form><label>Email<input id=email value="petter@fjord.example"></label><label>Password<input id=pass type=password value="hunter22"></label>
        <button id=go type=button>Sign in</button></form></div>
        """

    private func staged(_ viewport: NSSize, window size: NSSize, dark: Bool = false) async throws -> (LabView, WKWebView) {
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
        web.loadHTMLString(Self.page, baseURL: URL(string: "https://fjord.example/sign-in"))
        for _ in 0..<100 where web.isLoading || web.url == nil { try await Task.sleep(for: .milliseconds(50)) }
        try await Task.sleep(for: .milliseconds(300))
        return (root, web)
    }

    /// What the stage handed the model after layout.
    private func settle() async throws {
        try await Task.sleep(for: .milliseconds(100))
    }

    private func box(_ web: WKWebView, _ id: String) async throws -> CGRect {
        let numbers = try await web.evaluateJavaScript(
            "(function(){var b=document.getElementById('\(id)').getBoundingClientRect();return [b.left,b.top,b.width,b.height]})()") as? [Double]
        return try XCTUnwrap(LabGeometry.box(numbers))
    }

    private func picture(_ root: LabView, _ web: WKWebView) async throws -> NSBitmapImageRep {
        root.layoutSubtreeIfNeeded()
        root.display()
        try await waitToLookRight(.milliseconds(400), keptIn: "LUN_PICTURES")
        // The marks drawn last, over the page as on screen: SwiftUI's own
        // picture of them, which keeps what is clear clear.
        root.marks.isHidden = true
        let chrome = try XCTUnwrap(root.bitmapImageRepForCachingDisplay(in: root.bounds))
        root.cacheDisplay(in: root.bounds, to: chrome)
        root.marks.isHidden = false
        let renderer = ImageRenderer(content: LabMarksView(model: root.model)
            .frame(width: root.marks.bounds.width, height: root.marks.bounds.height)
            .environment(\.colorScheme, .dark))
        renderer.scale = CGFloat(chrome.pixelsWide) / root.bounds.width
        let marks = try XCTUnwrap(renderer.nsImage)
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
        NSGraphicsContext.saveGraphicsState()
        let corner = root.stage.screen.layer?.cornerRadius ?? Radius.control
        NSBezierPath(roundedRect: root.stage.convert(root.stage.screen.frame, to: root), xRadius: corner, yRadius: corner).addClip()
        page.draw(in: rect)
        NSGraphicsContext.restoreGraphicsState()
        marks.draw(in: root.stage.convert(root.marks.frame, to: root))
        NSGraphicsContext.restoreGraphicsState()
        return rep
    }

    func testPictures() async throws {
        _ = NSApplication.shared
        Motion.testReduceMotion = true
        let folder = ProcessInfo.processInfo.environment["LUN_PICTURES"]
        let shots: [(String, NSSize, NSSize)] = [
            ("phone", NSSize(width: 393, height: 852), NSSize(width: 1440, height: 1120)),
            ("laptop", NSSize(width: 1280, height: 800), NSSize(width: 1600, height: 1000)),
            ("oversized", NSSize(width: 2560, height: 1440), NSSize(width: 1440, height: 900)),
            ("free", NSSize(width: 1280, height: 800), NSSize(width: 1600, height: 1000)),
        ]
        for dark in [false, true] {
            for (name, viewport, size) in shots {
                let (root, web) = try await staged(viewport, window: size, dark: dark)
                let model = root.model
                let tab = UUID()
                model.busy = true
                model.shownTab = tab
                model.address = URL(string: "https://fjord.example/sign-in")
                model.display = "Studio Display"
                model.tally = LabTally(errors: 0, failed: 1, total: 23)
                model.tabs = [LabModel.TabItem(id: tab, title: "Sign in · Fjord", icon: nil, shown: true),
                              LabModel.TabItem(id: UUID(), title: "Pricing", icon: nil, shown: false)]
                var steps = LabSteps()
                let go = steps.begin("go", target: "fjord.example/sign-in", tab: tab, at: 0)
                steps.end(go, error: nil, at: 0.12)
                let email = steps.begin("type", target: "", tab: tab, at: 1)
                steps.located(email, role: "textbox", name: "Email", secret: false, typed: "petter@fjord.example")
                steps.end(email, error: nil, at: 1.21)
                let pass = steps.begin("type", target: "", tab: tab, at: 2)
                steps.located(pass, role: "textbox", name: "Password", secret: true, typed: "hunter22")
                steps.end(pass, error: nil, at: 2.16)
                let wait = steps.begin("wait_for", target: "text \u{201C}Your trips\u{201D}", tab: tab, at: 3)
                steps.end(wait, error: "timeout", at: 4.2)
                let click = steps.begin("click", target: "", tab: tab, at: 5)
                steps.located(click, role: "button", name: "Sign in", secret: false, typed: nil)
                model.steps = steps
                let button = try await box(web, name == "phone" ? "pass" : "go")
                var marks = LabMarks(tab: tab)
                marks.box = button
                marks.pointer = CGPoint(x: button.midX + 12, y: button.midY + 4)
                marks.keys = name == "phone" ? LabSteps.bullets : nil
                model.marks = marks
                if name == "oversized" { root.say(client: "Claude Code", ask: "Sign in to staging, then hand it back", held: false, hasPage: true) }
                if name == "free" {
                    // Left under Done, no agent's: you browsing a dev server.
                    model.busy = false
                    model.free = true
                    model.address = URL(string: "http://localhost:5173/sign-in")
                    model.marks = LabMarks(tab: tab)
                    let email = try await box(web, "email")
                    model.you = LabYou(tab: tab, point: CGPoint(x: email.minX + 60, y: email.midY))
                }
                try await settle()
                let rep = try await picture(root, web)
                XCTAssertGreaterThan(rep.pixelsWide, 0)
                if let folder, let png = rep.representation(using: .png, properties: [:]) {
                    try png.write(to: URL(fileURLWithPath: folder).appendingPathComponent("agent-lab-look-\(name)-\(dark ? "dark" : "light").png"))
                }
            }
        }
    }
}
