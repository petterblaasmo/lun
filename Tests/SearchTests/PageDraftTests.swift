import WebKit
import XCTest
@testable import Search

@MainActor
final class PageDraftTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    /// Whether the tab holds something typed: as a person is asked about it,
    /// and as the clock takes it.
    private func answers(_ tab: Tab) async -> (asked: Bool, clock: Bool) {
        let asked = await withCheckedContinuation { c in tab.unsaved(onPage: true) { c.resume(returning: $0) } }
        let clock = await withCheckedContinuation { c in tab.unsaved { c.resume(returning: $0) } }
        return (asked, clock)
    }

    /// A page with `html` in it, and `type(field)` for its scripts: words put
    /// in as the keyboard puts them, so WebKit says a person did.
    private func page(_ html: String) async throws -> Tab {
        _ = NSApplication.shared
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let tab = Tab(configuration: configuration)
        let web = tab.web
        let url = try XCTUnwrap(URL(string: "https://draft.example/"))
        tab.setAddressOptimistically(url)
        web.loadHTMLString("""
            <title>Ready</title><section>\(html)</section><script>
            function type(field) {
              field.focus();
              document.execCommand('insertText', false, 'draft');
              return (field.value ?? field.textContent) === 'draft';
            }
            </script>
            """, baseURL: url)
        let deadline = Date().addingTimeInterval(10)
        while (web.title != "Ready" || web.isLoading) && Date() < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(web.title, "Ready")
        return tab
    }

    /// An editor inside a web component, as many comment boxes are: the
    /// event says the component at the document, not the box (#2503).
    func testADraftInsideAWebComponentCounts() async throws {
        let tab = try await page("")
        defer { tab.close() }
        for html in ["<textarea></textarea>", "<input>", "<div contenteditable></div>"] {
            for deep in [1, 3] {
                let said = "\(html), \(deep) deep"
                let typed = try await tab.web.callAsyncJavaScript("""
                    let place = document.querySelector('section');
                    for (let i = 0; i < deep; i++) {
                      const host = document.createElement('x-editor');
                      place.append(host);
                      place = host.attachShadow({mode: 'open'});
                    }
                    place.innerHTML = html;
                    return type(place.firstElementChild);
                    """, arguments: ["html": html, "deep": deep], in: nil, contentWorld: .page)
                XCTAssertEqual(typed as? Bool, true, said)
                let there = await answers(tab)
                XCTAssertTrue(there.asked && there.clock, said)
                _ = try await tab.web.evaluateJavaScript("document.querySelector('section').replaceChildren(); 0")
                let gone = await answers(tab)
                XCTAssertFalse(gone.asked, said)
            }
        }
    }

    /// An editor the page takes out and holds on to, as a site swapping its
    /// views does: it may come back with no word of it, so the tab stays
    /// awake, but nobody is asked about a field that isn't there (#2508).
    func testAnEditorTakenOutKeepsTheTabAwakeUntilItIsEmpty() async throws {
        let browser = Browser(record: WindowRecord())
        defer { browser.closeAll() }
        for html in ["<textarea></textarea>", "<input>", "<div contenteditable></div>"] {
            let tab = try await page(html)
            defer { tab.close() }
            let web = tab.web
            func run(_ js: String) async throws { _ = try await web.evaluateJavaScript(js + "; 0") }

            try await run("window.editor = document.querySelector('section').firstElementChild; type(editor)")
            var now = await answers(tab)
            XCTAssertTrue(now.asked && now.clock, html)
            try await run("editor.remove()")
            now = await answers(tab)
            XCTAssertFalse(now.asked, "\(html): not there to ask about")
            XCTAssertTrue(now.clock, "\(html): may come back")
            let kept = await withCheckedContinuation { c in browser.sleep(tab) { c.resume(returning: $0) } }
            XCTAssertEqual(kept, "holding something typed", html)
            XCTAssertNotNil(tab.built, html)
            try await run("document.querySelector('section').append(editor)")
            now = await answers(tab)
            XCTAssertTrue(now.asked && now.clock, "\(html): back, with what was typed")
            // Taken out again, and emptied there, as an editor used again
            // for the next comment is.
            try await run("editor.remove(); 'value' in editor ? editor.value = '' : editor.textContent = ''")
            now = await answers(tab)
            XCTAssertFalse(now.asked || now.clock, "\(html): nothing in it")
            XCTAssertTrue(web.draftFrames.isEmpty, html)
        }
    }

    /// Something typed elsewhere while one editor is out doesn't lose it.
    func testAnotherFieldTypedInDoesNotForgetTheOneTakenOut() async throws {
        let tab = try await page("<textarea></textarea><input>")
        defer { tab.close() }
        _ = try await tab.web.evaluateJavaScript("""
            window.editor = document.querySelector('textarea');
            window.other = document.querySelector('input');
            type(editor);
            editor.remove();
            type(other);
            other.value = '';
            0
            """)
        let out = await answers(tab)
        XCTAssertFalse(out.asked)
        XCTAssertTrue(out.clock)
        _ = try await tab.web.evaluateJavaScript("document.body.append(editor); 0")
        let back = await answers(tab)
        XCTAssertTrue(back.asked && back.clock)
    }

    /// A form sent, and its boxes taken off the page for good: nobody is
    /// asked about it, and nothing of Lun's keeps a box, so the tab sleeps.
    /// The form script used to: the box the caret was in last, the last
    /// password box typed in, the box a code was offered under. The same
    /// form, put aside by a page that still has it, counts.
    func testAFormSentAndGoneLetsTheTabSleep() async throws {
        let comment = "<form><textarea></textarea></form>"
        let signIn = "<form><input type=email autocomplete=username><input type=password></form>"
        let code = "<form><label>Verification code <input autocomplete=one-time-code></label></form>"
        // Where the caret goes after: nowhere, or on to another box.
        for (html, on) in [(comment, false), (comment, true), (signIn, true), (code, true)] {
            for kept in [false, true] {
                let said = "\(html), caret \(on ? "elsewhere" : "left where it was"), \(kept ? "put aside" : "gone")"
                let tab = try await page(html + "<input id=next>")
                defer { tab.close() }
                let web = tab.web
                _ = try await web.evaluateJavaScript("for (const f of document.querySelectorAll('form :is(input, textarea)')) type(f); 0")
                let typed = await answers(tab)
                XCTAssertTrue(typed.asked && typed.clock, said)
                _ = try await web.evaluateJavaScript("""
                    \(kept ? "window.aside = document.querySelector('form');" : "")
                    document.querySelector('form').remove();
                    \(on ? "document.querySelector('#next').focus();" : "")
                    0
                    """)
                var now = await answers(tab)
                XCTAssertFalse(now.asked, said)
                // WebKit is told to let go of what nothing holds, rather than
                // waited for. More than once: a timer of the page's scripts
                // may still have the box in hand.
                for _ in 0..<10 where kept || now.clock {
                    try collect(in: web)
                    try await Task.sleep(for: .milliseconds(50))
                    now = await answers(tab)
                }
                XCTAssertEqual(now.clock, kept, said)
            }
        }
    }

    /// WebKit's own way, for its tests, to collect in every page at once.
    private func collect(in web: WKWebView) throws {
        let now = NSSelectorFromString("_garbageCollectJavaScriptObjectsForTesting")
        let pool = web.configuration.processPool
        try XCTSkipUnless(pool.responds(to: now), "this WebKit can't be told to collect")
        pool.perform(now)
    }

    /// Fields are held weakly (the view one went with has to be able to
    /// go): a draft is asked about for as long as it is on the page.
    func testReplacingAnEditorKeepsOnlyTheDraftStillOnThePage() async throws {
        _ = NSApplication.shared
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let tab = Tab(configuration: configuration)
        defer { tab.close() }
        let web = tab.web
        let url = try XCTUnwrap(URL(string: "https://draft.example/"))
        tab.setAddressOptimistically(url)
        web.loadHTMLString("<title>Editors</title><main><div contenteditable></div></main><textarea></textarea>", baseURL: url)
        let deadline = Date().addingTimeInterval(5)
        while (web.title != "Editors" || web.isLoading) && Date() < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }

        func check(_ js: String, unsaved expected: Bool, line: UInt = #line) async throws {
            _ = try await web.evaluateJavaScript(js + "; 0")
            let draft = await withCheckedContinuation { c in tab.unsaved(onPage: true) { c.resume(returning: $0) } }
            XCTAssertEqual(draft, expected, line: line)
        }

        try await check("""
            function edit(selector) {
              document.querySelector(selector).focus();
              document.execCommand('insertText', false, 'draft');
            }
            edit('div');
            edit('textarea');
            """, unsaved: true)
        try await check("document.querySelector('main').remove()", unsaved: true)
        try await check("document.querySelector('textarea').value = ''", unsaved: false)
        // The check before found no draft and forgot its fields: the same
        // one, typed in again, counts again.
        try await check("edit('textarea')", unsaved: true)
        try await check("document.body.replaceChildren()", unsaved: false)
    }

    func testEmbeddedDraftsKeepTabAwakeUntilClearedOrRemoved() async throws {
        _ = NSApplication.shared
        let browser = Browser(record: WindowRecord())
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let tab = Tab(configuration: configuration)
        defer { tab.close(); browser.closeAll() }
        let web = tab.web
        let url = try XCTUnwrap(URL(string: "https://draft.example/"))
        tab.setAddressOptimistically(url)
        web.loadHTMLString("<title>Drafts</title><textarea></textarea>", baseURL: url)
        let deadline = Date().addingTimeInterval(5)
        while (web.title != "Drafts" || web.isLoading) && Date() < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        let made = try await web.callAsyncJavaScript("""
            const child = `
              <form><textarea></textarea></form><script>
              const box = document.querySelector('textarea');
              onmessage = e => {
                if (e.data === 'edit') {
                  box.focus();
                  document.execCommand('insertText', false, 'draft');
                } else { document.forms[0].reset(); }
                parent.postMessage(Boolean(box.value), '*');
              };
              </script>`;
            for (const sandbox of ['', 'allow-scripts']) {
              const frame = document.createElement('iframe');
              if (sandbox) frame.setAttribute('sandbox', sandbox);
              frame.srcdoc = child;
              await new Promise(ok => { frame.onload = ok; document.body.append(frame); });
            }
            window.ask = (i, command) => new Promise(ok => {
              window.addEventListener('message', e => ok([e.origin, e.data]), {once:true});
              frames[i].postMessage(command, '*');
            });
            return frames.length;
            """, in: nil, contentWorld: .page)
        XCTAssertEqual(made as? Int, 2)

        func edit(_ frame: Int, _ command: String) async throws -> [Any] {
            let result = try await web.callAsyncJavaScript("return await ask(i, command);",
                arguments: ["i": frame, "command": command], in: nil, contentWorld: .page)
            return try XCTUnwrap(result as? [Any])
        }
        func unsaved() async -> Bool {
            await withCheckedContinuation { c in tab.unsaved { c.resume(returning: $0) } }
        }

        let clean = await unsaved()
        XCTAssertFalse(clean)
        let same = try await edit(0, "edit")
        XCTAssertEqual(same.last as? Bool, true)
        let cross = try await edit(1, "edit")
        XCTAssertEqual(cross.first as? String, "null", "The sandboxed sibling has an opaque origin")
        XCTAssertEqual(cross.last as? Bool, true)
        _ = try await edit(0, "reset")
        let reason = await withCheckedContinuation { c in browser.sleep(tab) { c.resume(returning: $0) } }
        XCTAssertEqual(reason, "holding something typed")
        XCTAssertNotNil(tab.built)
        // The tab's menu says so, for as long as the draft is there (#47).
        XCTAssertEqual(browser.awakeLine(for: tab), "Awake: holding something typed")
        _ = try await edit(1, "reset")
        let cleared = await unsaved()
        XCTAssertFalse(cleared)
        _ = try await edit(1, "edit")
        let again = await unsaved()
        XCTAssertTrue(again)
        _ = try await web.evaluateJavaScript("document.querySelectorAll('iframe')[1].remove()")
        let afterRemoval = await unsaved()
        XCTAssertFalse(afterRemoval)
        _ = try await web.evaluateJavaScript("sessionStorage.setItem('step', 'review')", contentWorld: .page)
        let afterDraft = await withCheckedContinuation { c in browser.sleep(tab) { c.resume(returning: $0) } }
        XCTAssertEqual(afterDraft, "asleep")
        XCTAssertNil(tab.built)
        XCTAssertNil(browser.awakeLine(for: tab))
        XCTAssertTrue(try XCTUnwrap(KeptSession.script(for: tab)).contains("review"))
    }
}
