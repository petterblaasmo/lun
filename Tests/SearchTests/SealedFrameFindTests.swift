import AppKit
import WebKit
import XCTest
@testable import Search

/// ⌘F and an agent's find_in_page in a frame the page can't read: sandboxed
/// without allow-same-origin, as Claude's artifacts are.
@MainActor
final class SealedFrameFindTests: XCTestCase {
    private var web: WKWebView!
    private var window: NSWindow!
    private let finder = PageFind()
    private var generation: UInt64 = 0
    private var asked = ""

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() async throws {
        _ = NSApplication.shared
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        web = WKWebView(frame: NSRect(x: 0, y: 0, width: 460, height: 380), configuration: configuration)
        window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 460, height: 380),
                          styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = web
        window.orderFrontRegardless()
        // The word is in the page and in the frame, as an artifact's title is
        // in the bar over it. The frame holds a readable one of its own, and
        // beside it is one that isn't shown.
        web.loadHTMLString("""
            <!doctype html><body><p>outsideword</p><p>bothword</p>
            <iframe id=sealed sandbox="allow-scripts" style="width:300px;height:120px" srcdoc="<p>sealedword bothword</p><p>Bothword</p><iframe srcdoc='<p>bothword</p>'></iframe><p style='margin-top:900px'>deepword</p><script>window.addEventListener('message', e => e.source.postMessage([String(getSelection()), scrollY], '*'))</script>"></iframe>
            <iframe sandbox style="display:none" srcdoc="<p>bothword unseenword</p>"></iframe>
            </body>
            """, baseURL: URL(string: "https://find-tests.invalid/sealed")!)
        for _ in 0..<400 {
            if await inside() != nil, await PageFind.frames(of: web).count >= 3 { return }
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTFail("the page and its frames load")
    }

    override func tearDown() async throws {
        window.contentView = nil
        window.close()
        web = nil
    }

    /// Asked again with the same words, Next.
    private func find(_ words: String, matchCase: Bool = false, wholeWords: Bool = false, steps: Int = 1) async -> PageFind.Result {
        let spec = "\(words) \(matchCase) \(wholeWords)"
        let fresh = asked != spec
        if fresh { generation += 1; asked = spec }
        return await finder.update(on: web, query: words, matchCase: matchCase, wholeWords: wholeWords,
                                   steps: fresh ? 0 : steps, generation: generation)
    }

    /// What the frame has selected and how far it has scrolled, by its own
    /// word: nothing else can look in it. How many matches are lit is asked
    /// in the world that lights them: WebKit keeps a copy of the set for each
    /// world that has read it, and the page's went on saying 2 once they
    /// were out.
    private func inside() async -> (selected: String, scrolled: Double, lit: Int)? {
        let said = await withCheckedContinuation { (continuation: CheckedContinuation<[Any]?, Never>) in
            web.callAsyncJavaScript("""
                return await new Promise(done => {
                    addEventListener('message', event => done(event.data), { once: true });
                    setTimeout(() => done(null), 500);
                    document.querySelector('iframe')?.contentWindow.postMessage('?', '*');
                });
                """, arguments: [:], in: nil, in: .page) { continuation.resume(returning: (try? $0.get()) as? [Any]) }
        }
        guard let said, said.count == 2, let selected = said[0] as? String,
              let frame = await PageFind.frames(of: web).first else { return nil }
        let lit = await withCheckedContinuation { (continuation: CheckedContinuation<Int, Never>) in
            web.callAsyncJavaScript("return CSS.highlights.get('search-find-match')?.size ?? 0",
                                    arguments: [:], in: frame.info, in: Web.world) {
                continuation.resume(returning: ((try? $0.get()) as? NSNumber)?.intValue ?? -1)
            }
        }
        return (selected, (said[1] as? NSNumber)?.doubleValue ?? 0, lit)
    }

    func testTheWordsInTheFrameAreCountedWithThePages() async throws {
        let outside = await find("outsideword")
        XCTAssertEqual(outside.count, 1)
        XCTAssertEqual(outside.index, 1)
        let sealed = await find("sealedword")
        XCTAssertEqual(sealed.count, 1)
        XCTAssertFalse(sealed.nativeFallback)

        // One list, both ways round.
        for index in [1, 2, 3, 4, 1] {
            let both = await find("bothword")
            XCTAssertEqual(both.count, 4)
            XCTAssertEqual(both.index, index)
            let frame = await inside()
            XCTAssertEqual(frame?.selected.lowercased(), index == 2 || index == 3 ? "bothword" : "", "at \(index) of 4")
            XCTAssertEqual(frame?.lit, 2, "both of its own are lit, at \(index) of 4")
        }
        let back = await find("bothword", steps: -1)
        XCTAssertEqual(back.index, 4)

        let cased = await find("bothword", matchCase: true)
        XCTAssertEqual(cased.count, 3)
        let whole = await find("both", wholeWords: true)
        XCTAssertEqual(whole.count, 0)
        XCTAssertFalse(whole.found)
        let unseen = await find("unseenword")
        XCTAssertFalse(unseen.found, "a frame that isn't shown counts for nothing")
        let absent = await find("nowhereword")
        XCTAssertTrue(absent.available)
        XCTAssertFalse(absent.found)
    }

    func testAMatchInTheFrameIsBroughtIntoView() async throws {
        let deep = await find("deepword")
        XCTAssertEqual(deep.count, 1)
        let frame = await inside()
        XCTAssertGreaterThan(frame?.scrolled ?? 0, 100, "the frame scrolls to it")

        // The frame itself out of sight: the page goes to it.
        _ = try await web.evaluateJavaScript("document.getElementById('sealed').style.marginTop = '2000px'; scrollTo(0, 0); 1")
        _ = await find("bothword")
        _ = await find("bothword")
        let top = try await web.evaluateJavaScript("document.getElementById('sealed').getBoundingClientRect().top") as? Double
        XCTAssertLessThan(top ?? 9999, 380)
    }

    func testClosingFindClearsTheFrameToo() async throws {
        _ = await find("bothword")
        _ = await find("bothword")
        let lit = await inside()
        XCTAssertEqual(lit?.lit, 2)
        generation += 1
        _ = await finder.clear(on: web, generation: generation)
        let cleared = await inside()
        XCTAssertEqual(cleared?.lit, 0)
        XCTAssertEqual(cleared?.selected, "")
    }

    /// The outline asked of a frame for itself, as find_in_page does in an
    /// agent's headless page: a line for each place, nothing numbered.
    func testAnAgentsSeekInAFrameNamesThePlaces() async throws {
        let options: [String: Any] = ["mode": "seek", "open": [String](), "want": "sealedword", "most": 60, "depth": 1, "chars": 4000,
                                      "mark": "m:", "framed": true]
        var said: [String] = []
        for frame in await PageFind.frames(of: web) {
            let text = await withCheckedContinuation { (continuation: CheckedContinuation<String?, Never>) in
                web.evaluateJavaScript(PageScripts.outline(key: "frameTest", snap: 0, options: options), in: frame.info, in: Web.world) {
                    continuation.resume(returning: (try? $0.get()) as? String)
                }
            }
            let out = try JSONSerialization.jsonObject(with: Data(XCTUnwrap(text).utf8)) as? [String: Any]
            if let line = out?["text"] as? String, !line.isEmpty { said.append(line) }
        }
        XCTAssertEqual(said, ["in the frame: \"sealedword bothword\""])
    }
}
