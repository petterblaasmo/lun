import JavaScriptCore
import WebKit
import XCTest
@testable import Search

/// YouTubeAds' page script run in JavaScriptCore over a stand-in window (a
/// location, a Response with json()), its rules matched and compiled. No
/// page, no network, nothing started.
@MainActor
final class YouTubeAdsTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    /// A context where `location.hostname` is `host`, `window` is the global
    /// object, and Response.prototype.json parses a stored text. A Response
    /// has the address it was fetched from, or none when the page made it.
    private func context(host: String) -> JSContext {
        let context = JSContext()!
        context.exceptionHandler = { _, error in XCTFail("JS: \(error?.toString() ?? "?")") }
        context.evaluateScript("""
        var window = this;
        var location = { hostname: \(YouTubeAds.hostList([host]).dropFirst().dropLast()) };
        var nativeParse = JSON.parse, nativeStringify = JSON.stringify;
        function Response(text, from) { this.text_ = text; this.from_ = from || ''; }
        Response.prototype.json = function () { var t = this.text_; return Promise.resolve().then(function () { return nativeParse.call(JSON, t); }); };
        Object.defineProperty(Response.prototype, 'url', { get: function () { return this.from_; }, configurable: true });
        """)
        return context
    }

    private let answer = """
    {"responseContext":{},"playabilityStatus":{"status":"OK"},
     "streamingData":{"formats":[{"itag":18}]},"videoDetails":{"videoId":"x"},
     "adPlacements":[{"a":1}],"playerAds":[{"b":2}],"adSlots":[{"c":3}],"adBreakHeartbeatParams":"h",
     "captions":{"k":1}}
    """

    private func run(_ context: JSContext, _ js: String) -> JSValue {
        context.evaluateScript(js)!
    }

    func testPlayerAnswerLosesItsAdsAndKeepsEverythingElse() {
        let c = context(host: "www.youtube.com")
        c.evaluateScript(YouTubeAds.page(hosts: YouTubeAds.hosts))
        c.setObject(answer, forKeyedSubscript: "answer" as NSString)
        let keys = run(c, "Object.keys(JSON.parse(answer)).sort().join(',')").toString()
        XCTAssertEqual(keys, "captions,playabilityStatus,responseContext,streamingData,videoDetails")
        XCTAssertEqual(run(c, "JSON.parse(answer).streamingData.formats[0].itag").toInt32(), 18)
    }

    func testResponseJsonIsPrunedToo() {
        let c = context(host: "music.youtube.com")
        c.evaluateScript(YouTubeAds.page(hosts: YouTubeAds.hosts))
        c.setObject(answer, forKeyedSubscript: "answer" as NSString)
        c.evaluateScript("var got; new Response(answer, 'https://music.youtube.com/youtubei/v1/player?prettyPrint=false').json().then(function (v) { got = v; });")
        // JSC drains its microtasks once the evaluation returns.
        XCTAssertEqual(run(c, "typeof got").toString(), "object")
        XCTAssertEqual(run(c, "'adPlacements' in got || 'playerAds' in got").toBool(), false)
        XCTAssertEqual(run(c, "got.videoDetails.videoId").toString(), "x")
    }

    /// YouTube's own test for a blocker (#243): an answer it makes up
    /// itself, with an ad schedule, written out and read back, must come
    /// back as it was written. One from its servers is still cut.
    func testAnAnswerThePageWroteOutItselfComesBackWhole() {
        let c = context(host: "www.youtube.com")
        c.evaluateScript(YouTubeAds.page(hosts: YouTubeAds.hosts))
        c.setObject(answer, forKeyedSubscript: "answer" as NSString)
        c.evaluateScript("""
        var made = nativeParse(answer);
        made.videoDetails.videoId = 'made-up';
        var text = JSON.stringify(made);
        var back = JSON.parse(text);
        """)
        XCTAssertEqual(run(c, "nativeStringify(back) === nativeStringify(made)").toBool(), true, "the page's own answer came back cut")
        XCTAssertEqual(run(c, "back.adPlacements.length + back.playerAds.length + back.adSlots.length").toInt32(), 3)
        XCTAssertEqual(run(c, "back.adBreakHeartbeatParams").toString(), "h")
        // Written out inside another answer, as a page's navigation data
        // carries it.
        XCTAssertEqual(run(c, "'adPlacements' in JSON.parse(JSON.stringify({ playerResponse: made })).playerResponse").toBool(), true)
        // The one from YouTube's servers, a different text, is cut as before:
        // so is the made-up one's text once enough others have been written.
        XCTAssertEqual(run(c, "'adPlacements' in JSON.parse(answer)").toBool(), false)
        c.evaluateScript("for (var i = 0; i < 4; i++) { made.videoDetails.videoId = 'other' + i; JSON.stringify(made); }")
        XCTAssertEqual(run(c, "'adPlacements' in JSON.parse(text)").toBool(), false, "only the last few are kept")
        // Writing out is otherwise as it was, and keeps a native one's shape.
        XCTAssertEqual(run(c, "JSON.stringify({ a: [1, 'b'] }, null, 1) === nativeStringify({ a: [1, 'b'] }, null, 1)").toBool(), true)
        XCTAssertEqual(run(c, "JSON.stringify(undefined)").isUndefined, true)
        XCTAssertEqual(run(c, "JSON.stringify.name + JSON.stringify.length").toString(), "stringify3")
    }

    /// The same test through fetch: the made-up answer is fetched from a
    /// data: address, or read from a Response the page made itself.
    func testOnlyAnAnswerFetchedOverHTTPIsCutByResponseJson() {
        let c = context(host: "www.youtube.com")
        c.evaluateScript(YouTubeAds.page(hosts: YouTubeAds.hosts))
        c.setObject(answer, forKeyedSubscript: "answer" as NSString)
        c.evaluateScript("""
        var whole = {};
        ['', 'data:application/json;base64,e30=', 'blob:https://www.youtube.com/1b2c'].forEach(function (from) {
          new Response(answer, from).json().then(function (v) { whole[from] = 'adPlacements' in v && 'playerAds' in v; });
        });
        var cut;
        new Response(answer, 'https://www.youtube.com/youtubei/v1/player?prettyPrint=false').json().then(function (v) { cut = !('adPlacements' in v); });
        """)
        XCTAssertEqual(run(c, "whole[''] && whole['data:application/json;base64,e30='] && whole['blob:https://www.youtube.com/1b2c']").toBool(), true)
        XCTAssertEqual(run(c, "cut").toBool(), true)
    }

    func testNestedPlayerResponseAndArraysOfThem() {
        let c = context(host: "m.youtube.com")
        c.evaluateScript(YouTubeAds.page(hosts: YouTubeAds.hosts))
        c.setObject("[{\"playerResponse\":\(answer)},{\"response\":{\"responseContext\":{},\"adSlots\":[1]}}]",
                    forKeyedSubscript: "answer" as NSString)
        XCTAssertEqual(run(c, "'adPlacements' in JSON.parse(answer)[0].playerResponse").toBool(), false)
        XCTAssertEqual(run(c, "'streamingData' in JSON.parse(answer)[0].playerResponse").toBool(), true)
    }

    func testInlineInitialPlayerResponseGoesThroughTheSetter() {
        let c = context(host: "www.youtube-nocookie.com")
        c.evaluateScript(YouTubeAds.page(hosts: YouTubeAds.hosts))
        // As YouTube's own page script writes it.
        c.evaluateScript("var ytInitialPlayerResponse = \(answer);")
        XCTAssertEqual(run(c, "'adPlacements' in ytInitialPlayerResponse").toBool(), false)
        XCTAssertEqual(run(c, "window.ytInitialPlayerResponse.streamingData.formats.length").toInt32(), 1)
    }

    func testOtherShapesAndOtherSitesAreUntouched() {
        // Not YouTube's shape: a key named adSlots elsewhere is the page's own.
        let c = context(host: "www.youtube.com")
        c.evaluateScript(YouTubeAds.page(hosts: YouTubeAds.hosts))
        XCTAssertEqual(run(c, "JSON.parse('{\"adSlots\":[1],\"x\":1}').adSlots.length").toInt32(), 1)
        XCTAssertEqual(run(c, "JSON.parse('[1,2]').length").toInt32(), 2)
        XCTAssertEqual(run(c, "JSON.parse('\"s\"')").toString(), "s")
        XCTAssertEqual(run(c, "JSON.parse('{\"a\":2}', function (k, v) { return k === 'a' ? v * 2 : v; }).a").toInt32(), 4)
        var threw = run(c, "try { JSON.parse('{'); false } catch (e) { e instanceof SyntaxError }").toBool()
        XCTAssertTrue(threw)
        // The function keeps a native one's shape.
        XCTAssertEqual(run(c, "JSON.parse.name + JSON.parse.length").toString(), "parse2")
        threw = run(c, "try { new JSON.parse('1'); false } catch (e) { e instanceof TypeError }").toBool()
        XCTAssertTrue(threw)

        let other = context(host: "example.com")
        other.evaluateScript(YouTubeAds.page(hosts: YouTubeAds.hosts))
        XCTAssertEqual(run(other, "JSON.parse === nativeParse && JSON.stringify === nativeStringify").toBool(), true)
        XCTAssertEqual(run(other, "Object.getOwnPropertyDescriptor(window, 'ytInitialPlayerResponse') === undefined").toBool(), true)
        let lookalike = context(host: "accounts.youtube.com")
        lookalike.evaluateScript(YouTubeAds.page(hosts: YouTubeAds.hosts))
        XCTAssertEqual(run(lookalike, "JSON.parse === nativeParse").toBool(), true)
    }

    func testTheScriptLeavesNoNameBehind() {
        let c = context(host: "www.youtube.com")
        let before = Set(run(c, "Object.getOwnPropertyNames(this)").toArray().compactMap { $0 as? String })
        c.evaluateScript(YouTubeAds.page(hosts: YouTubeAds.hosts))
        let after = Set(run(c, "Object.getOwnPropertyNames(this)").toArray().compactMap { $0 as? String })
        XCTAssertEqual(after.subtracting(before), ["ytInitialPlayerResponse", "ytInitialData", "ytcfg"])
        XCTAssertFalse(YouTubeAds.page(hosts: YouTubeAds.hosts).contains("eval"))
        XCTAssertFalse(YouTubeAds.page(hosts: YouTubeAds.hosts).contains("Function("))
        XCTAssertFalse(YouTubeAds.page(hosts: YouTubeAds.hosts).contains("webkit"))
    }

    func testSkipperMutesAnAdAtItsOwnSpeedThenPutsTheSoundBack() {
        let c = context(host: "www.youtube.com")
        c.evaluateScript("""
        function HTMLVideoElement() { this.muted = false; this.playbackRate = 1.5; this.player = null; }
        HTMLVideoElement.prototype.closest = function () { return this.player; };
        var heard = {};
        var document = { addEventListener: function (t, f, capture) { (heard[t] = heard[t] || []).push(f); } };
        function fire(t, v) { (heard[t] || []).forEach(function (f) { f({ target: v }); }); }
        var shown = {};
        var player = { classList: { contains: function (c) { return !!shown[c]; } } };
        var v = new HTMLVideoElement(); v.player = player;
        """)
        c.evaluateScript(YouTubeAds.skipper(hosts: YouTubeAds.hosts))
        c.evaluateScript("fire('playing', v)")
        XCTAssertEqual(run(c, "v.muted + ' ' + v.playbackRate").toString(), "false 1.5", "no ad: untouched")
        // Muted, never sped up: the player counts an ad over in less than
        // 40% of its length as a blocker's doing.
        c.evaluateScript("shown['ad-showing'] = true; v.playbackRate = 1; fire('timeupdate', v)")
        XCTAssertEqual(run(c, "v.muted + ' ' + v.playbackRate").toString(), "true 1")
        c.evaluateScript("fire('timeupdate', v); fire('durationchange', v)")
        XCTAssertEqual(run(c, "v.playbackRate").toInt32(), 1, "the player's own speed stands while the ad lasts")
        c.evaluateScript("shown['ad-showing'] = false; v.playbackRate = 1.5; fire('playing', v)")
        XCTAssertEqual(run(c, "v.muted + ' ' + v.playbackRate").toString(), "false 1.5", "the video's own sound, the player's own speed")
        // Muted before the ad: still muted after.
        c.evaluateScript("v.muted = true; shown['ad-showing'] = true; fire('playing', v); shown['ad-showing'] = false; fire('playing', v)")
        XCTAssertEqual(run(c, "v.muted").toBool(), true)
        // A video outside YouTube's player is never touched.
        c.evaluateScript("var w = new HTMLVideoElement(); fire('playing', w)")
        XCTAssertEqual(run(c, "w.muted + ' ' + w.playbackRate").toString(), "false 1.5")
        XCTAssertFalse(YouTubeAds.skipper(hosts: YouTubeAds.hosts).contains("playbackRate"))
    }

    /// A video opened inside the page (idea 1487): its player answer loses
    /// its pre-roll, and the stream then held it black for the ad's length.
    /// Once the page is that video's and the player has it, a video not
    /// playing yet is started again through the player, once; one playing,
    /// one with no ad taken out, and a playlist's are left alone.
    func testVideoOpenedInsideThePageIsStartedAgainOnce() {
        let c = context(host: "www.youtube.com")
        c.evaluateScript("""
        location.pathname = '/results'; location.search = '?search_query=a';
        function URLSearchParams(q) { var m = {}; String(q).replace(/^\\?/, '').split('&').forEach(function (kv) { var p = kv.split('='); if (p[0]) m[p[0]] = p[1] || ''; }); this.m = m; }
        URLSearchParams.prototype.get = function (k) { return k in this.m ? this.m[k] : null; };
        var timers = [], clock = 1e12;
        Date.now = function () { return clock; };
        function setTimeout(f) { timers.push(f); }
        function tick() { clock += 100; var now = timers; timers = []; now.forEach(function (f) { f(); }); }
        function wait(ms) { for (var i = 0; i < ms / 100; i++) tick(); }
        var loads = [];
        var video = { paused: false, readyState: 0, currentTime: 0 };
        var shown = null;
        var player = {
          getVideoData: function () { return { video_id: shown }; },
          loadVideoById: function (id, at) { loads.push(id + '@' + at); },
          querySelector: function () { return video; }
        };
        var document = { getElementById: function (id) { return id === 'movie_player' ? player : null; },
                         addEventListener: function () {} };
        function answer(id, ads) {
          var a = { responseContext: {}, playabilityStatus: { status: 'OK' }, videoDetails: { videoId: id } };
          if (ads) a.adPlacements = [{ a: 1 }];
          return nativeStringify.call(JSON, a);
        }
        """)
        c.evaluateScript(YouTubeAds.page(hosts: YouTubeAds.hosts))
        // The answer comes while the page still shows the results.
        c.evaluateScript("new Response(answer('x', true), 'https://www.youtube.com/youtubei/v1/player').json(); tick();")
        XCTAssertEqual(run(c, "loads.length").toInt32(), 0, "not that video's page yet")
        c.evaluateScript("location.pathname = '/watch'; location.search = '?v=x&t=7'; tick();")
        XCTAssertEqual(run(c, "loads.length").toInt32(), 0, "the player doesn't have it yet")
        c.evaluateScript("shown = 'x'; wait(700);")
        XCTAssertEqual(run(c, "loads.length").toInt32(), 0, "given a second to start on its own")
        c.evaluateScript("wait(400);")
        XCTAssertEqual(run(c, "loads.join()").toString(), "x@7", "held: started again, at the page's own t")
        // The player's own answer for the video started again: left alone.
        c.evaluateScript("JSON.parse(answer('x', true)); tick(); tick();")
        XCTAssertEqual(run(c, "loads.length").toInt32(), 1)

        // Already playing: nothing held.
        c.evaluateScript("""
        location.search = '?v=y'; shown = 'y'; video = { paused: false, readyState: 4, currentTime: 3 };
        JSON.parse(answer('y', true)); wait(3000);
        """)
        XCTAssertEqual(run(c, "loads.length").toInt32(), 1)
        // No pre-roll taken out: nothing to start again.
        c.evaluateScript("location.search = '?v=z'; shown = 'z'; video = { paused: false, readyState: 0, currentTime: 0 }; JSON.parse(answer('z', false)); wait(3000);")
        XCTAssertEqual(run(c, "loads.length").toInt32(), 1)
        // A playlist's video in a player with no playVideoAt: loadVideoById
        // would lose the list.
        c.evaluateScript("location.search = '?v=w&list=PL1'; shown = 'w'; JSON.parse(answer('w', true)); wait(3000);")
        XCTAssertEqual(run(c, "loads.length").toInt32(), 1)
        // Never there: the watch gives up, nothing left running.
        c.evaluateScript("JSON.parse(answer('q', true)); tick();")
        XCTAssertEqual(run(c, "timers.length").toInt32(), 1)
        c.evaluateScript("clock += 16000; tick();")
        XCTAssertEqual(run(c, "timers.length + loads.length").toInt32(), 1)

        // Starting on its own within the second: left alone.
        c.evaluateScript("""
        location.search = '?v=s'; shown = 's'; video = { paused: false, readyState: 0, currentTime: 0 };
        JSON.parse(answer('s', true)); wait(600);
        video = { paused: false, readyState: 4, currentTime: 0.5 }; wait(3000);
        """)
        XCTAssertEqual(run(c, "loads.length").toInt32(), 1)
        // Held, no t: started where YouTube would start it, not at 0.
        c.evaluateScript("location.search = '?v=r'; shown = 'r'; video = { paused: false, readyState: 0, currentTime: 0 }; loads2 = []; player.loadVideoById = function (a) { loads2.push(typeof a === 'object' ? 'obj:' + a.videoId : a); }; JSON.parse(answer('r', true)); wait(2500);")
        XCTAssertEqual(run(c, "loads2.join()").toString(), "obj:r")
        // A live stream is never started again.
        c.evaluateScript("location.search = '?v=l'; shown = 'l'; loads2 = []; JSON.parse(nativeStringify.call(JSON, { responseContext: {}, adPlacements: [1], videoDetails: { videoId: 'l', isLive: true } })); wait(3000);")
        XCTAssertEqual(run(c, "loads2.length").toInt32(), 0)
        // A throw from the player mid-way doesn't end the watch.
        c.evaluateScript("location.search = '?v=e'; shown = 'e'; var flaky = 3; var good = player.getVideoData; player.getVideoData = function () { if (flaky-- > 0) throw 1; return { video_id: 'e' }; }; JSON.parse(answer('e', true)); wait(3000); player.getVideoData = good;")
        XCTAssertEqual(run(c, "loads2.join()").toString(), "obj:e")

        // The restart can also throw while the player finishes binding the new video.
        c.evaluateScript("""
        location.search = '?v=retry&t=7'; shown = 'retry'; var attempts = 0;
        player.loadVideoById = function (id, at) {
          if (++attempts === 1) throw new Error('player not ready');
          JSON.parse(answer(id, true));
          loads2.push(id + '@' + at);
        };
        JSON.parse(answer('retry', true)); wait(1200);
        """)
        XCTAssertEqual(run(c, "attempts").toInt32(), 1, "the retry waits for the player")
        c.evaluateScript("wait(4000);")
        XCTAssertEqual(run(c, "attempts").toInt32(), 2)
        XCTAssertEqual(run(c, "loads2.join()").toString(), "obj:e,retry@7")

        // A permanently failing player gets one retry, then the watch stops.
        c.evaluateScript("""
        location.search = '?v=broken'; shown = 'broken'; attempts = 0;
        player.loadVideoById = function () { attempts++; throw new Error('player not ready'); };
        JSON.parse(answer('broken', true)); wait(6000);
        JSON.parse(answer('broken', true)); wait(3000);
        """)
        XCTAssertEqual(run(c, "attempts").toInt32(), 2)
        XCTAssertEqual(run(c, "timers.length").toInt32(), 0)

        // Pausing before the retry cancels it.
        c.evaluateScript("""
        location.search = '?v=paused'; shown = 'paused'; attempts = 0;
        JSON.parse(answer('paused', true)); wait(1200);
        video.paused = true; wait(4000);
        """)
        XCTAssertEqual(run(c, "attempts").toInt32(), 1)
        XCTAssertEqual(run(c, "timers.length").toInt32(), 0)

        // Going back to the results cancels the retry for the departed video.
        c.evaluateScript("""
        location.search = '?v=left'; shown = 'left'; attempts = 0; video.paused = false;
        JSON.parse(answer('left', true)); wait(1200);
        location.pathname = '/results'; tick();
        """)
        XCTAssertEqual(run(c, "attempts").toInt32(), 1)
        XCTAssertEqual(run(c, "timers.length").toInt32(), 0)
    }

    /// Prefetched thumbnails filling the watch cap, a reused <video> briefly
    /// holding the previous video's currentTime on a related click, and a
    /// cached prefetch navigated to >15s later via yt-navigate-finish all
    /// still restart a video held black (#2028).
    func testPrefetchCapReusedVideoAndLateNavigateStillRestartHeldVideo() {
        let c = context(host: "www.youtube.com")
        c.evaluateScript("""
        location.pathname = '/'; location.search = '';
        function URLSearchParams(q) { var m = {}; String(q).replace(/^\\?/, '').split('&').forEach(function (kv) { var p = kv.split('='); if (p[0]) m[p[0]] = p[1] || ''; }); this.m = m; }
        URLSearchParams.prototype.get = function (k) { return k in this.m ? this.m[k] : null; };
        var timers = [], clock = 1e12, listeners = {};
        Date.now = function () { return clock; };
        function setTimeout(f) { timers.push(f); }
        function tick() { clock += 100; var now = timers; timers = []; now.forEach(function (f) { f(); }); }
        function wait(ms) { for (var i = 0; i < ms / 100; i++) tick(); }
        var loads = [], shown = null;
        var video = { paused: false, readyState: 0, currentTime: 0, videoWidth: 0 };
        var player = {
          getVideoData: function () { return { video_id: shown }; },
          loadVideoById: function (a) { loads.push(typeof a === 'object' ? a.videoId : a); },
          querySelector: function () { return video; }
        };
        var document = {
          getElementById: function (id) { return id === 'movie_player' ? player : null; },
          addEventListener: function (n, f) { (listeners[n] = listeners[n] || []).push(f); }
        };
        window.addEventListener = function (n, f) { (listeners[n] = listeners[n] || []).push(f); };
        function emit(n) { (listeners[n] || []).forEach(function (f) { f(); }); }
        function answer(id) {
          return nativeStringify.call(JSON, { responseContext: {}, playabilityStatus: { status: 'OK' },
                                  adPlacements: [{ a: 1 }], videoDetails: { videoId: id } });
        }
        """)
        c.evaluateScript(YouTubeAds.page(hosts: YouTubeAds.hosts))

        // 1. Three prefetched Home thumbnails fill watching; clicking a 4th must evict a stale prefetch and kick.
        c.evaluateScript("""
        JSON.parse(answer('p1')); JSON.parse(answer('p2')); JSON.parse(answer('p3'));
        location.pathname = '/watch'; location.search = '?v=clicked4'; shown = 'clicked4';
        JSON.parse(answer('clicked4'));
        wait(1500);
        """)
        XCTAssertEqual(run(c, "loads.join()").toString(), "clicked4", "4th video clicked past 3 prefetches must not be dropped")

        // 2. Related click reuses <video>: briefly holds previous video's readyState=4 & currentTime=12 before emptying to black.
        c.evaluateScript("""
        loads = [];
        location.search = '?v=rel1'; shown = 'rel1';
        video = { paused: false, readyState: 4, currentTime: 12, videoWidth: 1280 };
        JSON.parse(answer('rel1'));
        wait(200);
        video = { paused: false, readyState: 0, currentTime: 0, videoWidth: 0 };
        wait(1500);
        """)
        XCTAssertEqual(run(c, "loads.join()").toString(), "rel1", "transient previous-video state on related click must not abort watch")

        // 3. Video prefetched 20s ago (past the 15s watch window), then clicked via SPA navigation (yt-navigate-finish).
        c.evaluateScript("""
        loads = [];
        location.pathname = '/'; location.search = ''; shown = null;
        JSON.parse(answer('cached1'));
        clock += 20000; tick();
        location.pathname = '/watch'; location.search = '?v=cached1'; shown = 'cached1';
        video = { paused: false, readyState: 0, currentTime: 0, videoWidth: 0 };
        emit('yt-navigate-finish');
        wait(1500);
        """)
        XCTAssertEqual(run(c, "loads.join()").toString(), "cached1", "cached prefetch navigated to >15s later must still restart")

        // 4. Black video with readyState=4 & currentTime>0 but videoWidth===0 (no decoded picture) still restarts.
        c.evaluateScript("""
        loads = [];
        location.search = '?v=blackpic'; shown = 'blackpic';
        video = { paused: false, readyState: 4, currentTime: 1.2, videoWidth: 0 };
        JSON.parse(answer('blackpic'));
        wait(1500);
        """)
        XCTAssertEqual(run(c, "loads.join()").toString(), "blackpic", "zero-width black video must not count as playing")
    }

    /// A video the person paused is theirs: neither the watch after a click
    /// nor the full load's retry starts it again (#2051 review).
    func testAVideoThePersonPausedIsNeverRestarted() {
        let c = context(host: "www.youtube.com")
        c.evaluateScript("""
        location.pathname = '/'; location.search = '';
        function URLSearchParams(q) { var m = {}; String(q).replace(/^\\?/, '').split('&').forEach(function (kv) { var p = kv.split('='); if (p[0]) m[p[0]] = p[1] || ''; }); this.m = m; }
        URLSearchParams.prototype.get = function (k) { return k in this.m ? this.m[k] : null; };
        var timers = [], clock = 1e12, listeners = {};
        Date.now = function () { return clock; };
        function setTimeout(f) { timers.push(f); }
        function tick() { clock += 100; var now = timers; timers = []; now.forEach(function (f) { f(); }); }
        function wait(ms) { for (var i = 0; i < ms / 100; i++) tick(); }
        var loads = [], shown = null;
        var video = { paused: false, readyState: 0, currentTime: 0, videoWidth: 0 };
        var player = {
          getVideoData: function () { return { video_id: shown }; },
          loadVideoById: function (a) { loads.push(typeof a === 'object' ? a.videoId : a); },
          querySelector: function () { return video; }
        };
        var document = {
          getElementById: function (id) { return id === 'movie_player' ? player : null; },
          addEventListener: function (n, f) { (listeners[n] = listeners[n] || []).push(f); }
        };
        window.addEventListener = function (n, f) { (listeners[n] = listeners[n] || []).push(f); };
        function emit(n) { (listeners[n] || []).forEach(function (f) { f(); }); }
        function answer(id) {
          return nativeStringify.call(JSON, { responseContext: {}, playabilityStatus: { status: 'OK' },
                                  adPlacements: [{ a: 1 }], videoDetails: { videoId: id } });
        }
        """)
        c.evaluateScript(YouTubeAds.page(hosts: YouTubeAds.hosts))

        // Clicked, played a moment, then paused: no restart.
        c.evaluateScript("""
        location.pathname = '/watch'; location.search = '?v=paused1'; shown = 'paused1';
        video = { paused: false, readyState: 4, currentTime: 0.1, videoWidth: 1280 };
        JSON.parse(answer('paused1'));
        wait(200);
        video = { paused: true, readyState: 4, currentTime: 0.2, videoWidth: 1280 };
        wait(3000);
        """)
        XCTAssertEqual(run(c, "loads.join()").toString(), "", "paused after playing briefly: not restarted")

        // A full load kicked once, then paused before the retry: no second kick.
        c.evaluateScript("""
        loads = [];
        location.search = '?v=full1'; shown = 'full1';
        video = { paused: false, readyState: 0, currentTime: 0, videoWidth: 0 };
        JSON.parse(answer('full1'));
        emit('DOMContentLoaded');
        wait(300);
        video = { paused: true, readyState: 4, currentTime: 5, videoWidth: 1280 };
        wait(4000);
        """)
        XCTAssertEqual(run(c, "loads.join()").toString(), "full1", "kicked once, then left paused")
    }

    /// A page with a player and a clock of its own, for the restart: `video`
    /// is held until a test says otherwise, `loads` and `places` are what the
    /// player was asked to open.
    private func heldContext(path: String, search: String = "") -> JSContext {
        let c = context(host: "www.youtube.com")
        c.evaluateScript("""
        location.pathname = '\(path)'; location.search = '\(search)'; location.href = '\(path)\(search)';
        function URLSearchParams(q) { var m = {}; String(q).replace(/^\\?/, '').split('&').forEach(function (kv) { var p = kv.split('='); if (p[0]) m[p[0]] = p[1] || ''; }); this.m = m; }
        URLSearchParams.prototype.get = function (k) { return k in this.m ? this.m[k] : null; };
        var timers = [], clock = 1e12, listeners = {};
        Date.now = function () { return clock; };
        function setTimeout(f) { timers.push(f); }
        function tick() { clock += 100; var now = timers; timers = []; now.forEach(function (f) { f(); }); }
        function wait(ms) { for (var i = 0; i < ms / 100; i++) tick(); }
        var loads = [], places = [], shown = null, list = null, at = -1;
        var held = { paused: false, readyState: 0, currentTime: 0, videoWidth: 0 };
        var plays = { paused: false, readyState: 4, currentTime: 2, videoWidth: 1280 };
        var video = held;
        var player = {
          getVideoData: function () { return { video_id: shown }; },
          loadVideoById: function (a) { loads.push(typeof a === 'object' ? a.videoId : a); },
          getPlaylist: function () { return list; },
          getPlaylistIndex: function () { return at; },
          playVideoAt: function (i) { places.push(i); },
          querySelector: function () { return video; }
        };
        var players = { movie_player: player };
        var document = {
          getElementById: function (id) { return players[id] || null; },
          addEventListener: function (n, f) { (listeners[n] = listeners[n] || []).push(f); }
        };
        window.addEventListener = document.addEventListener;
        function emit(n) { (listeners[n] || []).forEach(function (f) { f(); }); }
        function answer(id) {
          return nativeStringify.call(JSON, { responseContext: {}, playabilityStatus: { status: 'OK' },
                                              adPlacements: [{ a: 1 }], videoDetails: { videoId: id } });
        }
        """)
        c.evaluateScript(YouTubeAds.page(hosts: YouTubeAds.hosts))
        return c
    }

    /// The next in a playlist, held: opened again at its place in the list,
    /// never through loadVideoById, which drops the queue.
    func testAPlaylistsHeldVideoIsStartedAgainInItsPlace() {
        let c = heldContext(path: "/watch", search: "?v=p1&list=PL1")
        c.evaluateScript("list = ['p1', 'p2', 'p3']; at = 0; shown = 'p1'; location.search = '?v=p2&list=PL1&index=2'; JSON.parse(answer('p2')); wait(500);")
        c.evaluateScript("shown = 'p2'; at = 1; wait(900);")
        XCTAssertEqual(run(c, "places.length").toInt32(), 0, "given a second to start on its own")
        c.evaluateScript("wait(600);")
        XCTAssertEqual(run(c, "places.join() + '|' + loads.length").toString(), "1|0")
        // The list elsewhere than at this video: waited for, never guessed.
        c.evaluateScript("places = []; location.search = '?v=p3&list=PL1&index=3'; shown = 'p3'; JSON.parse(answer('p3')); wait(2000);")
        XCTAssertEqual(run(c, "places.length + loads.length").toInt32(), 0)
        c.evaluateScript("at = 2; wait(200);")
        XCTAssertEqual(run(c, "places.join() + '|' + loads.length").toString(), "2|0")
        // With a time to start at, playVideoAt would lose it: left alone.
        c.evaluateScript("places = []; location.search = '?v=p1&list=PL1&t=30'; shown = 'p1'; at = 0; JSON.parse(answer('p1')); wait(3000);")
        XCTAssertEqual(run(c, "places.length + loads.length + timers.length").toInt32(), 0)
    }

    /// The first page of a playlist, its pre-roll taken out: the same.
    func testAPlaylistsFirstPageIsStartedAgainInItsPlace() {
        let c = heldContext(path: "/watch", search: "?v=p2&list=PL1&index=2")
        c.evaluateScript("var ytInitialPlayerResponse = nativeParse(answer('p2')); shown = 'p2'; emit('DOMContentLoaded'); wait(300);")
        XCTAssertEqual(run(c, "places.length").toInt32(), 0, "the player has no list yet")
        c.evaluateScript("list = ['p1', 'p2']; at = 1; wait(100);")
        XCTAssertEqual(run(c, "places.join() + '|' + loads.length").toString(), "1|0")
        c.evaluateScript("video = plays; wait(5000);")
        XCTAssertEqual(run(c, "places.length + timers.length").toInt32(), 1)

        let timed = heldContext(path: "/watch", search: "?v=p2&list=PL1&t=40")
        timed.evaluateScript("var ytInitialPlayerResponse = nativeParse(answer('p2')); shown = 'p2'; list = ['p2']; at = 0; emit('DOMContentLoaded'); wait(5000);")
        XCTAssertEqual(run(timed, "places.length + loads.length").toInt32(), 0)
    }

    /// A Short has a player of its own (upstream #2278).
    func testAHeldShortIsStartedAgainInTheShortsPlayer() {
        let c = heldContext(path: "/shorts/first")
        c.evaluateScript("""
        var shorts = []; players['shorts-player'] = Object.assign({}, player, { loadVideoById: function (a) { shorts.push(a.videoId); } });
        JSON.parse(answer('next')); wait(500);
        """)
        XCTAssertEqual(run(c, "shorts.length").toInt32(), 0, "not that Short's page yet")
        c.evaluateScript("location.pathname = '/shorts/next'; shown = 'next'; wait(800);")
        XCTAssertEqual(run(c, "shorts.length").toInt32(), 0)
        c.evaluateScript("wait(500);")
        XCTAssertEqual(run(c, "shorts.join() + '|' + loads.length").toString(), "next|0")
        // One that plays is left alone; one fetched long before it is come
        // to is looked at when the page gets there.
        c.evaluateScript("shorts = []; video = plays; location.pathname = '/shorts/fine'; shown = 'fine'; JSON.parse(answer('fine')); wait(3000);")
        c.evaluateScript("JSON.parse(answer('early')); clock += 20000; tick(); video = held; location.pathname = '/shorts/early'; shown = 'early'; emit('yt-navigate-finish'); wait(1300);")
        XCTAssertEqual(run(c, "shorts.join() + '|' + loads.length").toString(), "early|0")
    }

    /// YouTube's own `var ytcfg = {d, get, set}`, as its watch page writes
    /// it: the flag for counting an unannounced pre-roll goes off wherever
    /// set() puts it, and everything else stays as it was set.
    func testTheUnannouncedPreRollCheckIsTurnedOffInYouTubesConfig() {
        let c = context(host: "www.youtube.com")
        c.evaluateScript(YouTubeAds.page(hosts: YouTubeAds.hosts))
        c.evaluateScript("""
        var ytcfg={d:function(){return window.yt&&yt.config_||ytcfg.data_||(ytcfg.data_={})},get:function(k,o){return k in ytcfg.d()?ytcfg.d()[k]:o},set:function(){var a=arguments;if(a.length>1)ytcfg.d()[a[0]]=a[1];else{var k;for(k in a[0])ytcfg.d()[k]=a[0][k]}}};
        window.ytcfg.set('EMERGENCY_BASE_URL', '/error_204');
        ytcfg.set({"WEB_PLAYER_CONTEXT_CONFIGS":{"WATCH":{"serializedExperimentFlags":"a=true&html5_enable_t1_enf_on_sabr=true&b=1","jsUrl":"/s/player/x/base.js"}},"EXPERIMENT_FLAGS":{"html5_enable_t1_enf_on_sabr":true,"kept":true}});
        """)
        XCTAssertEqual(run(c, "nativeStringify(ytcfg.get('WEB_PLAYER_CONTEXT_CONFIGS'))").toString(),
                       #"{"WATCH":{"serializedExperimentFlags":"a=true&html5_enable_t1_enf_on_sabr=false&b=1","jsUrl":"/s/player/x/base.js"}}"#)
        XCTAssertEqual(run(c, "nativeStringify(ytcfg.get('EXPERIMENT_FLAGS'))").toString(), #"{"html5_enable_t1_enf_on_sabr":false,"kept":true}"#)
        XCTAssertEqual(run(c, "ytcfg.get('EMERGENCY_BASE_URL') + ytcfg.get('missing', 7)").toString(), "/error_2047")

        let other = context(host: "example.com")
        other.evaluateScript(YouTubeAds.page(hosts: YouTubeAds.hosts))
        XCTAssertEqual(run(other, "Object.getOwnPropertyDescriptor(window, 'ytcfg') === undefined").toBool(), true)
    }

    /// A page whose fetch is recorded: `sent` is what went out, `answers`
    /// what comes back (in parts, as get_watch does), `got` what the page
    /// was given, `read` how many parts were looked at.
    private func askingContext(asks: Bool = true) -> JSContext {
        let c = context(host: "www.youtube.com")
        c.evaluateScript("""
        function URL(u, base) {
          var s = String(u); if (s[0] === '/') s = base.split('/').slice(0, 3).join('/') + s;
          var parts = /^[a-z]+:\\/\\/([^\\/]*)([^?]*)/.exec(s) || [s, '', s];
          this.hostname = parts[1]; this.pathname = parts[2]; this.toString = function () { return s; };
        }
        window.TextDecoder = function () {}; TextDecoder.prototype.decode = function (v) { return typeof v === 'string' ? v : String.fromCharCode.apply(null, v); };
        window.TextEncoder = function () {}; TextEncoder.prototype.encode = function (t) { return Uint8Array.from(t.split('').map(function (x) { return x.charCodeAt(0); })); };
        location.href = 'https://www.youtube.com/watch?v=a';
        var sent = [], answers = [], got, read = 0;
        function reply(status, parts) {
          return { status: status, ok: status >= 200 && status < 300, clone: function () {
            var left = [].concat(parts);
            return { body: { getReader: function () { return {
              read: function () { if (!left.length) return Promise.resolve({ done: true }); read++; return Promise.resolve({ done: false, value: left.shift() }); },
              cancel: function () { return Promise.resolve(); } }; } } };
          } };
        }
        function says(status) { return '{"responseContext":{"a":{"status":"x"}},"playabilityStatus":{"playableInEmbed":true,"status":"' + status + '"},"adPlacements":[]}'; }
        window.fetch = function (input, init) {
          sent.push({ url: String(input), init: init, body: init && init.body });
          return Promise.resolve(answers.length ? answers.shift() : reply(200, says('OK')));
        };
        function ask(body, url) { got = undefined; window.fetch(url || '/youtubei/v1/player?prettyPrint=false', { method: 'POST', body: body, signal: 's' }).then(function (r) { got = r; }); }
        function text(o) { return nativeStringify.call(JSON, o); }
        function request(client, id) {
          return { context: { client: { clientName: client, clientVersion: '2.2' }, user: { lockedSafetyMode: false } }, videoId: id, params: '8gEDYWJj',
            playbackContext: { contentPlaybackContext: { referer: 'https://www.youtube.com/watch?v=a', vis: 0, lactMilliseconds: '-1' } }, racyCheckOk: true };
        }
        function visOf(body) { var o = nativeParse(body); return (o.playerRequest || o).playbackContext.contentPlaybackContext.vis; }
        """)
        c.evaluateScript(YouTubeAds.page(hosts: YouTubeAds.hosts, asks: asks))
        return c
    }

    /// The player's request for a video goes out as from a tab behind
    /// another, where YouTube schedules no pre-roll: that one number, and
    /// nothing else in the request or beside it.
    func testThePlayersRequestAsksForAVideoWithoutAPreRoll() {
        let c = askingContext()
        c.evaluateScript("ask(text(request('WEB', 'v1')));")
        XCTAssertEqual(run(c, "sent.length + ' ' + visOf(sent[0].body)").toString(), "1 3")
        XCTAssertEqual(run(c, "sent[0].body.replace('\"vis\":3', '\"vis\":0') === text(request('WEB', 'v1'))").toBool(), true)
        XCTAssertEqual(run(c, "sent[0].init.method + sent[0].init.signal + ' ' + got.status").toString(), "POSTs 200")
        // As bytes: bytes again. (gzip needs a page: Tests/youtube_ads.py.)
        c.evaluateScript("ask(new TextEncoder().encode(text(request('MWEB', 'v2'))));")
        XCTAssertEqual(run(c, "(sent[1].body instanceof Uint8Array) + ' ' + visOf(new TextDecoder().decode(sent[1].body))").toString(), "true 3")
        // A click's and a playlist's next: the player's request in get_watch's.
        c.evaluateScript("""
        var inner = request('WEB', 'gw'), outer = { context: inner.context, playerRequest: inner, watchNextRequest: { videoId: 'gw' } }; delete inner.context;
        ask(text(outer), 'https://www.youtube.com/youtubei/v1/get_watch?prettyPrint=false');
        """)
        XCTAssertEqual(run(c, "visOf(sent[2].body)").toInt32(), 3)
        XCTAssertEqual(run(c, "sent[2].body.replace('\"vis\":3', '\"vis\":0') === text(outer)").toBool(), true)
    }

    /// Music, an embed, another path or site, a request already asking so,
    /// one that isn't a player's or can't be read, and any at all with the
    /// hidden setting off: sent as they came, the very same body.
    func testEveryOtherRequestGoesAsItCame() {
        let c = askingContext()
        c.evaluateScript("""
        var hidden = request('WEB', 'h'); hidden.playbackContext.contentPlaybackContext.vis = 3;
        var bare = request('WEB', 'b'); delete bare.playbackContext;
        var bodies = [text(request('WEB', 'n')), text(request('WEB', 'x')), text(request('WEB_REMIX', 'm')), text(request('WEB_EMBEDDED_PLAYER', 'e')), text(hidden), text(bare), '{}', 'not json'];
        var urls = ['/youtubei/v1/next', 'https://example.com/youtubei/v1/player'];
        bodies.forEach(function (b, i) { ask(b, urls[i]); });
        """)
        XCTAssertEqual(run(c, "sent.length + ' ' + bodies.every(function (b) { return sent.some(function (s) { return s.body === b; }); })").toString(), "8 true")
        let off = askingContext(asks: false)
        off.evaluateScript("var plain = text(request('WEB', 'v3')); ask(plain);")
        XCTAssertEqual(run(off, "sent.length === 1 && sent[0].body === plain").toBool(), true)
    }

    /// An answer that isn't OK (an age gate, a refusal): the same request as
    /// it came, and its answer is the page's. The next is asked for again;
    /// after an HTTP 4xx, no more on the page.
    func testARefusedAnswerIsAskedForAgainAsItCame() {
        let c = askingContext()
        c.evaluateScript("answers = [reply(200, says('LOGIN_REQUIRED')), reply(200, says('LOGIN_REQUIRED'))]; var second = answers[1], gated = text(request('WEB', 'g')); ask(gated);")
        XCTAssertEqual(run(c, "sent.length + ' ' + visOf(sent[0].body) + ' ' + (sent[1].body === gated) + ' ' + (got === second)").toString(), "2 3 true true")
        c.evaluateScript("ask(text(request('WEB', 'v')));")
        XCTAssertEqual(run(c, "sent.length + ' ' + visOf(sent[2].body)").toString(), "3 3", "per request, not per page")
        // A server that fails says nothing about how it was asked: kept.
        c.evaluateScript("answers = [reply(503, '')]; ask(text(request('WEB', 'f')));")
        XCTAssertEqual(run(c, "sent.length + ' ' + got.status").toString(), "4 503")
        c.evaluateScript("answers = [reply(400, '')]; var first = text(request('WEB', 'y')); ask(first);")
        XCTAssertEqual(run(c, "sent.length + ' ' + (sent[5].body === first) + ' ' + got.status").toString(), "6 true 200")
        c.evaluateScript("var after = text(request('WEB', 'z')); ask(after);")
        XCTAssertEqual(run(c, "sent.length + ' ' + (sent[6].body === after)").toString(), "7 true")
    }

    /// get_watch sends the player's part first and the page's later: the
    /// answer is handed on once the first says OK, not when all is in.
    func testAnAnswerIsReadOnlyAsFarAsItsStatus() {
        let c = askingContext()
        c.evaluateScript("""
        var whole = '[{"playerResponse":' + says('OK') + '},', cut = whole.indexOf('"status":"OK"') + 5;
        answers = [reply(200, [whole.slice(0, cut), whole.slice(cut), '{"watchNextResponse":{}}]'])]; var first = answers[0];
        ask(text(request('WEB', 'v')));
        """)
        XCTAssertEqual(run(c, "sent.length + ' ' + (got === first) + ' ' + read").toString(), "1 true 2")
        // One that never says is kept.
        c.evaluateScript("answers = [reply(200, ['[1,', '2]'])]; first = answers[0]; ask(text(request('WEB', 'w')));")
        XCTAssertEqual(run(c, "sent.length + ' ' + (got === first)").toString(), "2 true")
    }

    func testRulesBlockAdPathsAndNeverTheVideo() throws {
        // The page's hiding rule matches every address; it blocks none.
        let filters = YouTubeAds.rules
            .filter { ($0["action"] as? [String: Any])?["type"] as? String != "css-display-none" }
            .compactMap { ($0["trigger"] as? [String: Any])?["url-filter"] as? String }
        let patterns = try filters.map { try NSRegularExpression(pattern: $0) }
        func blocked(_ url: String) -> Bool {
            patterns.contains { $0.firstMatch(in: url, range: NSRange(url.startIndex..., in: url)) != nil }
        }
        for url in ["https://www.youtube.com/api/stats/ads?ver=2", "https://www.youtube.com/pagead/adview?x",
                    "https://www.youtube.com/ptracking?pltype=adhost", "https://www.youtube.com/get_midroll_info?ei=1",
                    "https://www.youtube.com/youtubei/v1/player/ad_break?key=1", "https://www.youtube.com/pcs/activeview?x",
                    "https://s.youtube.com/api/stats/qoe?event=streamingstats&adformat=15_2",
                    "https://www.google.com/pagead/lvz?x", "https://imasdk.googleapis.com/js/sdkloader/ima3.js"] {
            XCTAssertTrue(blocked(url), url)
        }
        for url in ["https://rr1---sn-abc.googlevideo.com/videoplayback?expire=1&itag=18",
                    "https://www.youtube.com/youtubei/v1/player?key=1", "https://www.youtube.com/youtubei/v1/next?key=1",
                    "https://www.youtube.com/api/stats/watchtime?x", "https://www.youtube.com/api/stats/playback?x",
                    "https://s.youtube.com/api/stats/qoe?event=streamingstats&fmt=18",
                    "https://www.youtube.com/watch?v=pagead", "https://i.ytimg.com/vi/x/hqdefault.jpg",
                    "https://example.com/api/stats/ads", "https://notyoutube.com/pagead/x"] {
            XCTAssertFalse(blocked(url), url)
        }
    }

    /// Search's sponsored products and the feed's ad tiles are hidden on
    /// YouTube only (#1491), and never a plain video tile.
    func testAdSlotsOutsideThePlayerAreHiddenOnYouTubeOnly() throws {
        let hiding = YouTubeAds.rules.filter { ($0["action"] as? [String: Any])?["type"] as? String == "css-display-none" }
        XCTAssertEqual(hiding.count, 1)
        let rule = try XCTUnwrap(hiding.first)
        let trigger = try XCTUnwrap(rule["trigger"] as? [String: Any])
        XCTAssertEqual(trigger["if-domain"] as? [String], ["*youtube.com", "*youtube-nocookie.com"])
        let selectors = try XCTUnwrap((rule["action"] as? [String: Any])?["selector"] as? String)
            .components(separatedBy: ", ")
        for slot in ["ytd-ad-slot-renderer", "ytd-display-ad-renderer", "ytd-in-feed-ad-layout-renderer",
                     "ytd-rich-item-renderer:has(ytd-ad-slot-renderer)"] {
            XCTAssertTrue(selectors.contains(slot), slot)
        }
        for tile in ["ytd-rich-item-renderer", "ytd-video-renderer", "ytd-compact-video-renderer", "ytd-item-section-renderer"] {
            XCTAssertFalse(selectors.contains(tile), tile)
        }
    }

    /// YouTube's blocker test runs in its player's frame, which may be on
    /// another site's page: the exception goes by the frame's own address
    /// (upstream #2520), and by its host alone.
    func testTheBlockerTestIsLetThroughInYouTubesOwnFrames() throws {
        let rule = try XCTUnwrap(YouTubeAds.rules.first { ($0["action"] as? [String: Any])?["type"] as? String == "ignore-previous-rules" })
        let trigger = try XCTUnwrap(rule["trigger"] as? [String: Any])
        XCTAssertEqual(trigger["url-filter"] as? String, "^https?://static\\.doubleclick\\.net/instream/ad_status\\.js")
        XCTAssertNil(trigger["if-domain"], "if-domain goes by the page's address, not the frame's")
        let frames = try XCTUnwrap(trigger["if-frame-url"] as? [String]).map { try NSRegularExpression(pattern: $0) }
        func through(_ url: String) -> Bool {
            frames.contains { $0.firstMatch(in: url, range: NSRange(url.startIndex..., in: url)) != nil }
        }
        for url in ["https://www.youtube.com/watch?v=x", "https://youtube.com/watch?v=x", "https://m.youtube.com/watch?v=x",
                    "https://www.youtube.com/embed/x", "https://www.youtube-nocookie.com/embed/x", "https://www.youtube.com:443/embed/x"] {
            XCTAssertTrue(through(url), url)
        }
        for url in ["https://example.com/?url=https://www.youtube.com/embed/x", "https://notyoutube.com/embed/x",
                    "https://youtube.com.example.com/embed/x", "https://youtube.com:x@example.com/embed/x",
                    "https://www.youtube.com:1@example.com/embed/x", "https://example.com/?.youtube.com/embed/x",
                    "https://example.com/#.youtube.com/", "https://example.com/youtube.com/embed/x"] {
            XCTAssertFalse(through(url), url)
        }
    }

    func testShieldListWithYouTubeRulesCompilesInWebKit() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ytads-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try XCTUnwrap(WKContentRuleListStore(url: folder))
        let data = try JSONSerialization.data(withJSONObject: YouTubeAds.rules)
        let json = try XCTUnwrap(String(data: data, encoding: .utf8))
        let list = try await store.compileContentRuleList(forIdentifier: "fixture", encodedContentRuleList: json)
        XCTAssertNotNil(list)
    }

    func testScriptsFollowShieldAndItsPause() {
        let shield = Shield.shared
        let was = shield.enabled
        let paused = shield.isPaused(on: "youtube.com")
        defer { shield.enabled = was; shield.pause("youtube.com", paused) }
        shield.enabled = true
        shield.pause("youtube.com", false)
        XCTAssertEqual(YouTubeAds.scripts(for: "youtube.com").count, 2)
        shield.pause("youtube.com", true)
        XCTAssertEqual(YouTubeAds.scripts(for: "youtube.com").count, 0)
        XCTAssertEqual(YouTubeAds.scripts(for: "example.com").count, 2)
        shield.enabled = false
        XCTAssertEqual(YouTubeAds.scripts(for: "example.com").count, 0)
    }
}
