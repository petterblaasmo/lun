import AppKit
import Combine
import WebKit

// A page pulled down past its top is loaded again, as in Safari on macOS 27.
// The pull, its spinner and its spring are the Mac's own: AppKit's
// NSRefreshController, which WKWebView takes since macOS 27.0. The SDK shows
// that property only to an app that needs macOS 27, and an older SDK has no
// such class at all, so both are asked for by name; anywhere else there is
// nothing here. (macOS 27.0.1: it asks once the page is some 100 points down.)
// Pages bounce at their top for everyone (`pages.bounce`, RetiredSettings);
// where they didn't, there would be nothing to pull.
//
// The page is asked once the pull is far enough, not before: nothing listens in it
// meanwhile, and a page changes what it wants as it goes.

@MainActor
final class PullToRefresh: NSObject {
    weak var tab: Tab?
    private weak var page: PageView?
    /// The Mac's controller, while the page is on show.
    private(set) var control: NSObject?
    private var load: AnyCancellable?
    /// Fingers are on the trackpad, over the page.
    private var held = false
    /// The spinner has nothing more to wait for but them.
    private var over = false

    /// A test puts its own two in place of the Mac's.
    static var kind = NSClassFromString("NSRefreshController") as? NSObject.Type
    static var give: (PageView, NSObject?) -> Void = { page, control in
        guard page.responds(to: NSSelectorFromString("setRefreshController:")) else { return }
        page.setValue(control, forKey: "refreshController")
    }
    /// Where the pointer is in the window. A pull made by a test has none.
    static var pointer: (PageView) -> NSPoint = { $0.window?.mouseLocationOutsideOfEventStream ?? .zero }

    init(_ page: PageView) {
        self.page = page
        super.init()
    }

    /// A website or a file in a window's stage: the tab in front, both of a
    /// split, a peek and a small window, which ⌘R reloads too. Not a PDF,
    /// which WebKit scrolls in a way of its own, nor one of Lun's pages.
    static func offered(onStage: Bool, web: Bool, own: Bool, pdf: Bool) -> Bool {
        onStage && web && !own && !pdf
    }

    /// The page came on show or left it, or another one came into it.
    func offer() {
        guard let kind = Self.kind, let page else { return }
        guard let tab, Self.offered(onStage: page.window != nil && page.superview is StageView, web: tab.isWeb,
                                    own: tab.page != nil, pdf: page.showsPDF) else { return takeOff() }
        guard control == nil else { return }
        let made = kind.init()
        made.setValue(self, forKey: "target")
        let action = NSSelectorFromString("setAction:")
        typealias Setter = @convention(c) (AnyObject, Selector, Selector) -> Void
        unsafeBitCast(made.method(for: action), to: Setter.self)(made, action, #selector(pulled))
        control = made
        Self.give(page, made)
    }

    private func takeOff() {
        guard control != nil else { return }
        end()
        control = nil
        if let page { Self.give(page, nil) }
    }

    /// Pulled far enough. The Mac's spinner turns until it is told to stop.
    @objc private func pulled() {
        // Fingers on their way back a page, or to another space, that pulled
        // the page along; or a PDF in a peek, come since this was given.
        guard let page, let tab, !page.showsPDF, tab.pull == nil, (Browsers.browser(for: page.window)?.spaceSwipe ?? 0) == 0 else { return finish() }
        let at = page.convert(Self.pointer(page), from: nil)
        let scale = page.pageZoom * page.magnification
        var said = false
        let answer = { [weak self] (keeps: Bool) in
            guard let self, !said else { return }
            said = true
            guard !keeps, control != nil else { return finish() }
            reload()
        }
        page.evaluateJavaScript(Self.keeps(x: at.x / scale, y: at.y / scale), in: nil, in: Web.world) { result in
            MainActor.assumeIsolated { answer((try? result.get()) as? Bool ?? false) }
        }
        // A page that is stuck is what one reloads.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { answer(false) }
    }

    /// As ⌘R does it, with the spinner until the load is over: there, failed
    /// or stopped.
    private func reload() {
        guard let tab else { return finish() }
        var began = false
        tab.reload()
        load = tab.nav.$loading.sink { [weak self] loading in
            if loading { began = true } else if began { self?.finish() }
        }
        // One that never began: the page asked whether to leave, say.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            if !began { self?.finish() }
        }
    }

    /// What the trackpad says over the page (PageView.scrollWheel).
    func felt(_ phase: NSEvent.Phase) {
        guard control != nil else { return }
        if phase == .began || phase == .changed { held = true }
        guard phase == .ended || phase == .cancelled else { return }
        held = false
        // Once WebKit has heard of it too.
        if over { DispatchQueue.main.async { [weak self] in if self?.over == true { self?.end() } } }
    }

    /// The spinner stops, once the fingers have let go: stopped under fingers
    /// that still pull, the Mac asks again, and a page that came at once was
    /// loaded twice (macOS 27.0.1).
    private func finish() {
        load = nil
        if held { over = true } else { end() }
    }

    private func end() {
        load = nil
        over = false
        let stop = NSSelectorFromString("endRefreshing")
        if let control, control.responds(to: stop) { control.perform(stop) }
    }

    /// Whether the pull was the page's: one that keeps its overscroll to
    /// itself, or a list in it under the pointer that scrolls by itself, as
    /// mail and chats have. (Whether WebKit asks the page the first of these
    /// itself can't be read from its headers; asked twice, it is the same.)
    static func keeps(x: CGFloat, y: CGFloat) -> String {
        """
        (function (x, y) {
          var root = document.documentElement, body = document.body;
          function held(el) { return el && /^(none|contain)$/.test(getComputedStyle(el).overscrollBehaviorY); }
          if (held(root) || held(body)) return true;
          for (var el = document.elementFromPoint(x, y); el && el !== body && el !== root;) {
            var way = getComputedStyle(el).overflowY;
            if ((way === 'auto' || way === 'scroll') && el.scrollHeight > el.clientHeight + 1) return true;
            el = el.parentElement || el.getRootNode().host;
          }
          return false;
        })(\(x), \(y))
        """
    }
}
