import JavaScriptCore
import XCTest
@testable import Search

final class PopupGestureTests: XCTestCase {
    func testLongLivedMenuPreservesFrameAndOneWindowLimit() {
        var permission = PopupGesture()
        permission.record(origin: "iframe", kind: "menu", now: 10)
        XCTAssertFalse(permission.take(origin: "iframe", now: 20))
        permission.menuClosed(now: 20)
        XCTAssertFalse(permission.take(origin: "sibling", now: 20.1))
        XCTAssertTrue(permission.take(origin: "iframe", now: 20.2))
        permission.menuClosed(now: 21)
        XCTAssertFalse(permission.take(origin: "iframe", now: 21.1))
    }

    func testMenuCannotCreateOrRearmAGesture() {
        var permission = PopupGesture()
        permission.menuClosed(now: 10)
        XCTAssertFalse(permission.take(origin: "same", now: 10.1))
        permission.record(origin: "same", kind: "input", now: 10)
        permission.menuClosed(now: 20)
        XCTAssertFalse(permission.take(origin: "same", now: 20.1))
        permission.record(origin: "same", kind: "input", now: 11)
        XCTAssertTrue(permission.take(origin: "same", now: 11.1))
        permission.record(origin: "same", kind: "menu", now: 11.2)
        permission.menuClosed(now: 20)
        XCTAssertFalse(permission.take(origin: "same", now: 20.1))
        permission.record(origin: "same", kind: "menu", now: 21)
        permission.clear()
        permission.menuClosed(now: 22)
        XCTAssertFalse(permission.take(origin: "same", now: 22.1))
    }

    /// Idea 1215: SharePoint's Excel frame hands "Open in Desktop App" over
    /// a moment after the click in it; once, from that frame only, and
    /// without spending the window the click grants.
    func testHandOffAfterAClickInTheSameFrameOnce() {
        var permission = PopupGesture()
        let frame = "https://excel.officeapps.live.com:443"
        XCTAssertFalse(permission.takeHandOff(origin: frame, now: 10))
        permission.record(origin: frame, kind: "input", now: 10)
        XCTAssertFalse(permission.takeHandOff(origin: "https://ads.example:443", now: 10.5))
        XCTAssertFalse(permission.takeHandOff(origin: nil, now: 10.5))
        XCTAssertTrue(permission.takeHandOff(origin: frame, now: 11))
        XCTAssertFalse(permission.takeHandOff(origin: frame, now: 11.1))
        XCTAssertTrue(permission.take(origin: frame, now: 11.2))
        permission.record(origin: frame, kind: "input", now: 20)
        XCTAssertFalse(permission.takeHandOff(origin: frame, now: 25.5))
    }

    /// Idea 1315: OneDrive's own Open in app, a click on the page itself,
    /// has Word's frame of another site hand the link over; once. A click
    /// in one frame still lets no other frame do it.
    func testHandOffFromAFrameAfterAClickOnThePageOnce() {
        var permission = PopupGesture()
        let page = "https://onedrive.live.com:443", frame = "https://word.cloud.microsoft:443"
        permission.record(origin: page, kind: "input", mainFrame: true, now: 10)
        XCTAssertTrue(permission.takeHandOff(origin: frame, now: 11))
        XCTAssertFalse(permission.takeHandOff(origin: frame, now: 11.1))
        permission.record(origin: page, kind: "input", mainFrame: true, now: 20)
        XCTAssertFalse(permission.takeHandOff(origin: frame, now: 25.5))
        permission.record(origin: frame, kind: "input", now: 30)
        XCTAssertFalse(permission.takeHandOff(origin: "https://ads.example:443", now: 30.5))
    }

    func testAsyncRequestCanOpenOnceWithinActivationWindow() {
        var permission = PopupGesture()
        XCTAssertFalse(permission.take(origin: "https://example.com:443", now: 10))
        permission.record(origin: "https://example.com:443", kind: "input", now: 10)
        XCTAssertTrue(permission.take(origin: "https://example.com:443", now: 12))
        XCTAssertFalse(permission.take(origin: "https://example.com:443", now: 12.1))
    }

    func testOneClickOneTabWhicheverOpensFirst() {
        // The page's window.open first (Gmail's handler), then ⌘-click's own tab.
        var permission = PopupGesture()
        let made = UUID()
        permission.record(origin: "same", kind: "input", now: 10)
        permission.record(origin: "same", kind: "click", now: 10.05)
        XCTAssertTrue(permission.take(origin: "same", now: 10.1))
        permission.opened(made)
        XCTAssertEqual(permission.claim(now: 10.2), made)

        // ⌘-click's own tab first: the page's window.open after it is refused.
        permission.record(origin: "same", kind: "input", now: 20)
        XCTAssertNil(permission.claim(now: 20.1))
        XCTAssertFalse(permission.take(origin: "same", now: 20.2))

        // A window from an earlier click is not this click's.
        permission.record(origin: "same", kind: "input", now: 30)
        XCTAssertTrue(permission.take(origin: "same", now: 30.1))
        permission.opened(made)
        permission.record(origin: "same", kind: "input", now: 31)
        XCTAssertNil(permission.claim(now: 31.1))
        XCTAssertFalse(permission.take(origin: "same", now: 31.2))

        // Nor one from before the page changed (clear keeps the count going).
        permission.record(origin: "same", kind: "input", now: 40)
        XCTAssertTrue(permission.take(origin: "same", now: 40.1))
        permission.opened(made)
        permission.clear()
        permission.record(origin: "same", kind: "input", now: 41)
        XCTAssertNil(permission.claim(now: 41.1))

        // No recent interaction: Search's own tab opens, nothing is spent.
        var idle = PopupGesture()
        XCTAssertNil(idle.claim(now: 50))
        idle.record(origin: "same", kind: "input", now: 50)
        XCTAssertNil(idle.claim(now: 56))
    }

    func testClickDoesNotRearmConsumedMousedown() {
        var permission = PopupGesture()
        permission.record(origin: "same", kind: "input", now: 10)
        XCTAssertTrue(permission.take(origin: "same", now: 10.01))
        permission.record(origin: "same", kind: "click", now: 10.1)
        XCTAssertFalse(permission.take(origin: "same", now: 10.2))
        permission.record(origin: "same", kind: "input", now: 10.3)
        XCTAssertTrue(permission.take(origin: "same", now: 10.4))
    }

    func testUnrelatedFrameExpiredGestureAndNewDocumentCannotOpen() {
        var permission = PopupGesture()
        permission.record(origin: "first", kind: "input", now: 10)
        XCTAssertFalse(permission.take(origin: "third-party", now: 11))
        XCTAssertFalse(permission.take(origin: "first", now: 15.01))
        permission.record(origin: "first", kind: "input", now: 20)
        permission.clear()
        XCTAssertFalse(permission.take(origin: "first", now: 20.1))
    }

    func testAssistiveClickCanOpenWithoutMousedown() {
        var permission = PopupGesture()
        permission.record(origin: "same", kind: "click", now: 10)
        XCTAssertTrue(permission.take(origin: "same", now: 10.1))
        permission.record(origin: "same", kind: "click", now: 10.2)
        XCTAssertTrue(permission.take(origin: "same", now: 10.3))
    }

    func testIframeInteractionAlsoActivatesItsTopLevelPage() {
        var permission = PopupGesture()
        permission.record(origin: "iframe", kind: "input", now: 10)
        XCTAssertFalse(permission.take(origin: "sibling", now: 10.1))
        XCTAssertTrue(permission.take(origin: "parent", mainFrame: true, now: 10.2))
        XCTAssertFalse(permission.take(origin: "iframe", now: 10.3))
    }

    func testOpaqueOriginsCannotAuthorizeEachOther() {
        var permission = PopupGesture()
        permission.record(origin: nil, kind: "input", now: 10)
        XCTAssertFalse(permission.take(origin: nil, now: 11), "another opaque frame has no matching origin")
        XCTAssertFalse(permission.take(origin: "https://ads.example:443", now: 11))
        XCTAssertTrue(permission.take(origin: "https://parent.example:443", mainFrame: true, now: 12))
        XCTAssertFalse(permission.take(origin: nil, mainFrame: true, now: 12.1))
    }

    func testOpaqueMainFrameCanUseItsOwnGestureOnce() {
        var permission = PopupGesture()
        permission.record(origin: nil, kind: "click", now: 10)
        XCTAssertTrue(permission.take(origin: nil, mainFrame: true, now: 12))
        XCTAssertFalse(permission.take(origin: nil, mainFrame: true, now: 12.1))
    }

    func testEmptyOriginComponentsNeverMakeASharedKey() {
        XCTAssertNil(PopupGesture.originKey(scheme: "", host: "", port: 0))
        XCTAssertNil(PopupGesture.originKey(scheme: "data", host: "", port: 0))
        XCTAssertNil(PopupGesture.originKey(scheme: "file", host: "", port: 0))
        XCTAssertEqual(PopupGesture.originKey(scheme: "https", host: "example.com", port: 443), "https://example.com:443")
        XCTAssertNotEqual(PopupGesture.originKey(scheme: "http", host: "example.com", port: 80),
                          PopupGesture.originKey(scheme: "http", host: "example.com", port: 8080))
    }

    func testDelayedClickDoesNotRearmConsumedMousedown() {
        for delay in [1.01, 2, 4.99, 5] {
            var permission = PopupGesture()
            permission.record(origin: "same", kind: "input", now: 10)
            XCTAssertTrue(permission.take(origin: "same", now: 10.01))
            permission.record(origin: "same", kind: "click", now: 10 + delay)
            XCTAssertFalse(permission.take(origin: "same", now: 10 + delay))
        }
    }

    func testDelayedClickDoesNotExtendUnusedMousedown() {
        var permission = PopupGesture()
        permission.record(origin: "same", kind: "input", now: 10)
        permission.record(origin: "same", kind: "click", now: 14.9)
        XCTAssertFalse(permission.take(origin: "same", now: 15.01))
        permission.record(origin: "same", kind: "click", now: 15.1)
        XCTAssertTrue(permission.take(origin: "same", now: 15.2), "a later assistive click is still supported")
    }

    func testRepeatedAdRequestsCannotStealOrRearmPageGesture() {
        var permission = PopupGesture()
        permission.record(origin: "page", kind: "input", now: 10)
        for offset in 1...20 {
            XCTAssertFalse(permission.take(origin: "ad", now: 10 + Double(offset) / 10))
        }
        XCTAssertTrue(permission.take(origin: "page", mainFrame: true, now: 12))
        XCTAssertFalse(permission.take(origin: "page", mainFrame: true, now: 12.1))
    }

    func testNavigationRevokesGestureBeforeUnloadAndMenuClose() {
        var permission = PopupGesture()
        permission.record(origin: "same", kind: "menu", now: 10)
        permission.clear() // The main-frame policy clears before answering .allow.
        XCTAssertFalse(permission.take(origin: "same", mainFrame: true, now: 10.1))
        permission.menuClosed(now: 20)
        XCTAssertFalse(permission.take(origin: "same", mainFrame: true, now: 20.1))
    }

    /// #392: a window a page opens for a press with ⌘ held — a
    /// palette's ⌘↵, a row's ⌘-click — goes behind, as a ⌘-clicked link's
    /// tab does; ⇧ as well brings it forward, for the middle button too.
    func testCommandSendsTheWindowBehindUnlessShift() {
        var gesture = PopupGesture()
        gesture.record(origin: "a", kind: "input", now: 1)
        XCTAssertFalse(gesture.behind)
        gesture.record(origin: "a", kind: "input", command: true, now: 2)
        XCTAssertTrue(gesture.behind)
        // The click that follows the ⌘ press is the same interaction.
        gesture.record(origin: "a", kind: "click", now: 2.1)
        XCTAssertTrue(gesture.behind)
        gesture.record(origin: "a", kind: "input", command: true, shift: true, now: 3)
        XCTAssertFalse(gesture.behind)
        gesture.record(origin: "a", kind: "middle", now: 4)
        XCTAssertTrue(gesture.behind)
        gesture.record(origin: "a", kind: "middle", shift: true, now: 5)
        XCTAssertFalse(gesture.behind)
        // An assistive click on its own, with ⌘: behind as well.
        gesture.record(origin: "b", kind: "click", command: true, now: 9)
        XCTAssertTrue(gesture.behind)
    }

    func testRelayReadsTheKeysHeldFromItsMessage() {
        func read(_ body: String) -> String? {
            PopupGestureRelay.read(body).map { "\($0.kind) \($0.command) \($0.shift)" }
        }
        XCTAssertEqual(read("input"), "input false false")
        XCTAssertEqual(read("input+cmd"), "input true false")
        XCTAssertEqual(read("middle+cmd+shift"), "middle true true")
        XCTAssertEqual(read("click+shift"), "click false true")
        XCTAssertNil(read("other+cmd"))
        XCTAssertNil(read("input+opt"))
    }

    func testRelayReadsAPressAndTheLinkUnderIt() {
        let press = PopupGestureRelay.read("input+cmd+press\nhttps://shop.example/a+b?c=1")
        XCTAssertEqual(press?.kind, "input")
        XCTAssertEqual(press?.command, true)
        XCTAssertEqual(press?.press, true)
        XCTAssertEqual(press?.link?.absoluteString, "https://shop.example/a+b?c=1")
        XCTAssertEqual(PopupGestureRelay.read("middle+press")?.press, true)
        XCTAssertNil(PopupGestureRelay.read("middle+press")?.link)
        XCTAssertEqual(PopupGestureRelay.read("input")?.press, false)
        XCTAssertNil(PopupGestureRelay.read("input+press+opt\nhttps://a.example"))
        // A press on a button; "control" without a press says nothing.
        XCTAssertEqual(PopupGestureRelay.read("input+press+control")?.control, true)
        XCTAssertEqual(PopupGestureRelay.read("input+press+control\nhttps://a.example")?.link?.absoluteString,
                       "https://a.example")
        XCTAssertEqual(PopupGestureRelay.read("input+press")?.control, false)
        XCTAssertEqual(PopupGestureRelay.read("input+control")?.control, false)
        // A press in a frame with a video, on the player or on something shown on it.
        XCTAssertNil(PopupGestureRelay.read("input+press")?.player)
        XCTAssertNil(PopupGestureRelay.read("input+player+shown")?.player)
        XCTAssertEqual(PopupGestureRelay.read("input+press+player")?.player, .bare)
        XCTAssertEqual(PopupGestureRelay.read("input+press+player+shown\nhttps://a.example")?.player, .shown)
    }

    func testRelaySaysAPressWasOnAButtonThePageMade() throws {
        let context = try XCTUnwrap(JSContext())
        context.evaluateScript("""
        var sent = [], listeners = {}, videos = false, innerWidth = 1000, innerHeight = 800;
        var window = { webkit: { messageHandlers: { officePopupGesture: {
          postMessage: function (kind) { sent.push(kind); }
        } } } };
        var document = { querySelector: function (s) { return s === 'video' && videos ? {} : null; } };
        function addEventListener(type, callback) { listeners[type] = callback; }
        function Element(name, attrs, size) {
          this.localName = name; this.attrs = attrs || {}; this.size = size || [80, 30];
          this.type = this.attrs.type; this.disabled = !!this.attrs.disabled;
        }
        Element.prototype.getAttribute = function (n) { return n in this.attrs ? this.attrs[n] : null; };
        Element.prototype.getBoundingClientRect = function () { return { width: this.size[0], height: this.size[1] }; };
        function press(path) {
          listeners.mousedown({ type: 'mousedown', button: 0, isTrusted: true, composedPath: function () { return path; } });
        }
        var body = new Element('body', {}, [1000, 800]);
        """)
        context.evaluateScript(PopupGestureRelay.script)
        context.evaluateScript("""
        press([new Element('span'), new Element('button'), body]);
        press([new Element('input', { type: 'submit' }), body]);
        press([new Element('div', { role: 'button' }), body]);
        press([new Element('input', { type: 'text' }), body]);
        press([new Element('div'), body]);
        press([new Element('button', { disabled: true }), body]);
        press([new Element('div', { role: 'button', 'aria-disabled': 'true' }), body]);
        press([new Element('div', { role: 'button' }, [1000, 700]), body]);
        videos = true;
        press([new Element('button'), body]);
        """)
        // A button, a submit, role=button; not a text field, a box, a
        // disabled one, one laid over most of the page, or any on a page
        // with a video.
        XCTAssertEqual(context.evaluateScript("sent.join(' ')")?.toString(),
                       "input+press+control input+press+control input+press+control input+press input+press "
                       + "input+press input+press input+press input+press")
        XCTAssertNil(context.exception)
    }

    func testRelaySaysWhichLinkWasPressed() throws {
        let context = try XCTUnwrap(JSContext())
        context.evaluateScript("""
        var sent = [], listeners = {};
        var window = { webkit: { messageHandlers: { officePopupGesture: {
          postMessage: function (kind) { sent.push(kind); }
        } } } };
        function addEventListener(type, callback) { listeners[type] = callback; }
        function Element(name, href) { this.localName = name; this.href = href; }
        function press(path) {
          listeners.mousedown({ type: 'mousedown', button: 0, isTrusted: true, composedPath: function () { return path; } });
        }
        """)
        context.evaluateScript(PopupGestureRelay.script)
        context.evaluateScript("""
        press([new Element('span'), new Element('a', 'https://shop.example/x'), new Element('body')]);
        press([new Element('div'), new Element('a', ''), new Element('body')]);
        press([new Element('a', { animVal: 'https://svg.example/' })]);
        press([{ localName: 'a', href: 'https://not-an-element.example/' }]);
        """)
        XCTAssertEqual(context.evaluateScript("JSON.stringify(sent)")?.toString(),
                       #"["input+press\nhttps://shop.example/x","input+press","input+press\nhttps://svg.example/","input+press"]"#)
        XCTAssertNil(context.exception)
    }

    func testAPressIsKeptUntilAKey() {
        var gesture = PopupGesture()
        // Lun's world, before AppKit had a press: nothing to say it of.
        gesture.pressed(on: "shop.example")
        XCTAssertNil(gesture.press)
        gesture.pressed(now: 3)
        XCTAssertEqual(gesture.press, PagePress(time: 3, link: nil))
        gesture.pressed(on: "shop.example")
        XCTAssertEqual(gesture.press, PagePress(time: 3, link: "shop.example"))
        gesture.pressed(on: nil, control: true)
        XCTAssertEqual(gesture.press, PagePress(time: 3, link: nil, control: true))
        gesture.keyed()
        XCTAssertNil(gesture.press)
        gesture.pressed(now: 4)
        gesture.clear()
        XCTAssertNil(gesture.press)
    }

    func testAPopUnderIsATabForAnotherSiteAfterAPressNotOnItsLink() {
        let page = URL(string: "https://stream.example/watch/1")
        func refuses(_ target: String?, frame: String? = "stream.example", press: PagePress? = PagePress(time: 10),
                     sized: Bool = false, now: TimeInterval = 10.2) -> Bool {
            PopUnders.refuses(target.flatMap(URL.init(string:)), page: page, frame: frame, press: press, sized: sized, now: now)
        }
        // A press on the video, on blank space: the ad's tab is refused.
        XCTAssertTrue(refuses("https://routhssortly.com/r?z=1"))
        // Its own site, a subdomain of it, the frame's site: allowed.
        XCTAssertFalse(refuses("https://stream.example/next"))
        XCTAssertFalse(refuses("https://cdn.stream.example/next"))
        XCTAssertFalse(refuses("https://player.example/full", frame: "player.example"))
        // The link pressed, or its site.
        XCTAssertFalse(refuses("https://shop.example/x", press: PagePress(time: 10, link: "shop.example")))
        XCTAssertTrue(refuses("https://ads.example/x", press: PagePress(time: 10, link: "shop.example")))
        // A button the page made: an admin console's Open, to another
        // site (#1643).
        XCTAssertFalse(refuses("https://app.other.example/x", press: PagePress(time: 10, control: true)))
        XCTAssertFalse(refuses("https://app.other.example/x", press: PagePress(time: 10, link: "shop.example", control: true)))
        // A window the page sizes: Sign in with…, a payment.
        XCTAssertFalse(refuses("https://accounts.google.com/o/oauth2", sized: true))
        // No press just before: a key, or long ago.
        XCTAssertFalse(refuses("https://routhssortly.com/", press: nil))
        XCTAssertFalse(refuses("https://routhssortly.com/", now: 15.5))
        // Nothing to judge: about:blank, data:.
        XCTAssertFalse(refuses("about:blank"))
        XCTAssertFalse(refuses(nil))
        XCTAssertFalse(refuses("data:text/html,hi"))
    }

    func testAFramedPlayerIsTrustedLess() {
        let page = URL(string: "https://stream.example/watch/1")
        func answer(_ target: String, on player: PagePress.Player?, link: String? = nil, sized: Bool = false,
                    now: TimeInterval = 10.2) -> String {
            switch PopUnders.player(URL(string: target), page: page, frame: "player.example",
                                    press: PagePress(time: 10, link: link, player: player), sized: sized, now: now) {
            case nil: "not one"
            case .open: "open"
            case .refuse: "refuse"
            case .watch(let trip): trip.once ? "once" : "watch"
            }
        }
        let ad = "https://ads.example/x"
        XCTAssertEqual(answer(ad, on: nil), "not one")
        XCTAssertEqual(answer(ad, on: .bare, now: 15.5), "not one")
        // On the player itself: no other site, no blank tab, sized or not,
        // and a link laid over it changes nothing.
        XCTAssertEqual(answer(ad, on: .bare), "refuse")
        XCTAssertEqual(answer(ad, on: .bare, sized: true), "refuse")
        XCTAssertEqual(answer(ad, on: .bare, link: "ads.example"), "refuse")
        XCTAssertEqual(answer("about:blank", on: .bare), "refuse")
        XCTAssertEqual(answer("about:blank", on: .bare, sized: true), "refuse")
        XCTAssertEqual(answer("https://stream.example/2", on: .bare), "open")
        XCTAssertEqual(answer("https://player.example/out", on: .bare), "watch")
        // On something shown on it: its link, a window with a size, its own site.
        XCTAssertEqual(answer(ad, on: .shown, link: "ads.example"), "open")
        XCTAssertEqual(answer(ad, on: .shown, sized: true), "open")
        XCTAssertEqual(answer("about:blank", on: .shown, sized: true), "open")
        XCTAssertEqual(answer("https://player.example/login", on: .shown), "open")
        XCTAssertEqual(answer(ad, on: .shown), "refuse")
        XCTAssertEqual(answer("about:blank", on: .shown), "once")
    }

    func testAPlayersPageMayNotLeadOnToAThirdSite() {
        let trip = PlayerTrip(sites: ["stream.example", "player.example"], until: 15, once: false)
        XCTAssertTrue(trip.refuses(URL(string: "https://ads.example/x"), now: 11))
        XCTAssertFalse(trip.refuses(URL(string: "https://www.player.example/x"), now: 11))
        XCTAssertFalse(trip.refuses(URL(string: "about:blank"), now: 11))
        XCTAssertFalse(trip.refuses(URL(string: "https://ads.example/x"), now: 16))
    }

    func testRelaySaysWhatWasPressedInAFrameWithAVideo() throws {
        let context = try XCTUnwrap(JSContext())
        context.evaluateScript("""
        var sent = [], listeners = {}, videos = true, innerWidth = 600, innerHeight = 400;
        var window = { parent: {}, webkit: { messageHandlers: { officePopupGesture: {
          postMessage: function (kind) { sent.push(kind); }
        } } } };
        var place = [0, 0, 600, 400], visible = true;
        var video = {
          getBoundingClientRect: function () {
            return { left: place[0], top: place[1], width: place[2], height: place[3],
                     right: place[0] + place[2], bottom: place[1] + place[3] };
          },
          checkVisibility: function () { return visible; }
        };
        var document = { querySelector: function () { return videos ? video : null; },
                         querySelectorAll: function () { return videos ? [video] : []; } };
        function addEventListener(type, callback) { listeners[type] = callback; }
        function Element(name, size, href) { this.localName = name; this.size = size; this.href = href; }
        Element.prototype.getBoundingClientRect = function () { return { width: this.size[0], height: this.size[1] }; };
        function press(node) {
          listeners.mousedown({ type: 'mousedown', button: 0, isTrusted: true, clientX: 300, clientY: 200,
                                composedPath: function () { return [node]; } });
        }
        """)
        context.evaluateScript(PopupGestureRelay.script)
        context.evaluateScript("""
        press(new Element('div', [600, 400]));
        press(new Element('button', [80, 30]));
        press(new Element('button', [600, 400]));
        press(new Element('a', [80, 30], 'https://a.example/'));
        press(new Element('a', [600, 400], 'https://a.example/'));
        videos = false;
        press(new Element('button', [80, 30]));
        """)
        // A box as small as a button, a sign-in made of a <div>; one a third
        // of the player; the video itself; and a video hidden, elsewhere or tiny.
        context.evaluateScript("""
        var first = sent; sent = []; videos = true;
        press(new Element('div', [80, 30]));
        press(new Element('div', [300, 270]));
        press(new Element('video', [80, 30]));
        visible = false; press(new Element('div', [80, 30]));
        visible = true; place = [0, 300, 300, 150]; press(new Element('div', [80, 30]));
        place = [280, 180, 80, 40]; press(new Element('div', [80, 30]));
        """)
        XCTAssertEqual(context.evaluateScript("sent.join(' ')")?.toString(),
                       "input+press+player+shown input+press+player input+press+player input+press input+press input+press")
        XCTAssertEqual(context.evaluateScript("JSON.stringify(first)")?.toString(),
                       #"["input+press+player","input+press+player+shown","input+press+player","# +
                       #""input+press+player+shown\nhttps://a.example/","input+press+player\nhttps://a.example/","input+press+control"]"#)
        XCTAssertNil(context.exception)
    }

    func testRelaySaysWhichKeysWereHeld() throws {
        let context = try XCTUnwrap(JSContext())
        context.evaluateScript("""
        var sent = [], listeners = {};
        var window = { webkit: { messageHandlers: { officePopupGesture: {
          postMessage: function (kind) { sent.push(kind); }
        } } } };
        function addEventListener(type, callback) { listeners[type] = callback; }
        """)
        context.evaluateScript(PopupGestureRelay.script)
        context.evaluateScript("""
        listeners.keydown({ type: 'keydown', key: 'Meta', metaKey: true, isTrusted: true });
        listeners.keydown({ type: 'keydown', key: 'Enter', metaKey: true, isTrusted: true });
        listeners.keyup({ type: 'keyup', key: 'Enter', isTrusted: true });
        listeners.keydown({ type: 'keydown', key: 'Enter', metaKey: true, shiftKey: true, isTrusted: true });
        listeners.keyup({ type: 'keyup', key: 'Enter', isTrusted: true });
        listeners.mousedown({ type: 'mousedown', button: 0, metaKey: true, isTrusted: true });
        listeners.mousedown({ type: 'mousedown', button: 1, shiftKey: true, isTrusted: true });
        listeners.mousedown({ type: 'mousedown', button: 0, metaKey: true, isTrusted: false });
        """)
        XCTAssertEqual(context.evaluateScript("JSON.stringify(sent)")?.toString(),
                       #"["input+cmd","input+cmd+shift","input+cmd+press","middle+shift+press"]"#)
        XCTAssertNil(context.exception)
    }

    func testRelayIgnoresRepeatedKeysAndSyntheticEvents() throws {
        let context = try XCTUnwrap(JSContext())
        context.evaluateScript("""
        var sent = [], listeners = {};
        var window = { webkit: { messageHandlers: { officePopupGesture: {
          postMessage: function (kind) { sent.push(kind); }
        } } } };
        function addEventListener(type, callback) { listeners[type] = callback; }
        function key(name, repeat, trusted) {
          listeners.keydown({ type: 'keydown', key: name, repeat: repeat, isTrusted: trusted });
        }
        """)
        context.evaluateScript(PopupGestureRelay.script)
        context.evaluateScript("""
        key('Enter', false, true); key('Enter', true, true); key('Enter', true, true);
        listeners.click({ type: 'click', isTrusted: true, detail: 0 });
        """)
        XCTAssertEqual(context.evaluateScript("JSON.stringify(sent)")?.toString(), "[\"input\"]")
        context.evaluateScript("""
        key('Escape', false, true); key('Shift', false, true); key('Enter', false, false);
        listeners.click({ type: 'click', isTrusted: false });
        listeners.mousedown({ type: 'mousedown', isTrusted: false });
        listeners.contextmenu({ type: 'contextmenu', isTrusted: false });
        """)
        XCTAssertEqual(context.evaluateScript("sent.length")?.toInt32(), 1)
        context.evaluateScript("""
        listeners.keyup({ type: 'keyup', key: 'Enter', isTrusted: true });
        listeners.click({ type: 'click', isTrusted: true, detail: 0 });
        """)
        XCTAssertEqual(context.evaluateScript("JSON.stringify(sent)")?.toString(), "[\"input\",\"click\"]")
        XCTAssertNil(context.exception)
    }

    /// A #fragment jump on the same page keeps the click; leaving the
    /// document does not (idea 1200).
    func testFragmentJumpKeepsTheDocument() {
        let page = URL(string: "https://teams.example/v2/")!
        let leaves = { (to: String, reload: Bool, method: String?) in
            PopupGesture.leavesDocument(to: URL(string: to), from: page, reload: reload, method: method)
        }
        XCTAssertFalse(leaves("https://teams.example/v2/#signin", false, "GET"))
        XCTAssertFalse(leaves("https://teams.example/v2/#signin", false, nil))
        XCTAssertTrue(leaves("https://teams.example/v2/#signin", true, "GET"), "a reload is a new document")
        XCTAssertTrue(leaves("https://teams.example/v2/#signin", false, "POST"), "a POST is a new document")
        XCTAssertTrue(leaves("https://teams.example/v2/", false, "GET"), "the same address without a fragment loads it again")
        XCTAssertTrue(leaves("https://teams.example/other#signin", false, "GET"))
        XCTAssertTrue(leaves("https://login.example/#signin", false, "GET"))
        XCTAssertTrue(PopupGesture.leavesDocument(to: URL(string: "https://teams.example/v2/#a"), from: nil, reload: false, method: "GET"))
    }

}
