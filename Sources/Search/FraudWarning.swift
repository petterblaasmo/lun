import AppKit
import ObjectiveC
import WebKit

// WebKit checks every page against Apple's and Google's lists of fraudulent
// sites, as Safari does, and covers a page on them with a red warning of its
// own. Lun does nothing for that but leave it on.
//
// Its Go Back goes back in the page's history. With nothing before the page
// (a link from Mail or another app, an address typed in a new tab, a peek)
// WebKit only takes the warning away, and the page it warned about, loaded
// underneath meanwhile, is what "Go Back" shows: its password boxes and all.
// Safari closes the tab there. So does Lun: the page goes with the warning
// still over it, and is never uncovered.
//
// WebKit has no call for the press, only one for the warning coming up
// (`_webViewDidShowSafeBrowsingWarning:`), so the button is found then, by
// what it does rather than by its words, which are in the Mac's language.
// A WebKit that draws its warning another way is left as it is.

@MainActor
enum FraudWarning {
    private static let action = NSSelectorFromString("goBackClicked")

    /// The warning is up over `web`: its Go Back leaves the page, through
    /// `leave`, where there is nothing to go back to.
    static func shown(over web: WKWebView, leave: @escaping @MainActor (WKWebView) -> Void) {
        guard let button = goBack(in: web), let target = button.target as? NSObject else { return }
        let press = Press(web: web, target: target, leave: leave)
        button.target = press
        button.action = #selector(Press.pressed(_:))
        // A button doesn't hold on to its target.
        objc_setAssociatedObject(button, &Press.held, press, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
    }

    /// The warning's own Go Back. Only a button of WebKit's that does just
    /// that, in the view laid over the page.
    static func goBack(in view: NSView) -> NSButton? {
        for each in view.subviews {
            if let button = each as? NSButton, button.action == action { return button }
            if let found = goBack(in: each) { return found }
        }
        return nil
    }

    final class Press: NSObject {
        nonisolated(unsafe) fileprivate static var held: UInt8 = 0
        private weak var web: WKWebView?
        /// The warning, which holds the button, which holds this.
        private weak var target: NSObject?
        private let leave: @MainActor (WKWebView) -> Void

        init(web: WKWebView, target: NSObject, leave: @escaping @MainActor (WKWebView) -> Void) {
            self.web = web
            self.target = target
            self.leave = leave
        }

        @MainActor @objc func pressed(_ sender: NSButton) {
            if let web, !web.canGoBack { return leave(web) }
            _ = target?.perform(FraudWarning.action, with: sender)
        }
    }
}

extension Browser {
    /// WebKit's warning about a fraudulent site has come up over a page.
    @objc(_webViewDidShowSafeBrowsingWarning:)
    func webViewDidShowSafeBrowsingWarning(_ webView: WKWebView) {
        FraudWarning.shown(over: webView) { [weak self] in self?.leaveFraud($0) }
    }

    /// Go Back, on a page with nothing before it: whatever holds the page
    /// goes. A tab lands on the one viewed before it, as a swipe back from a
    /// link's first page does.
    func leaveFraud(_ webView: WKWebView) {
        if peekTab?.built === webView { return closePeek() }
        // A peek waiting on a tab that isn't in front.
        if let waiting = allPeekPages.first(where: { $0.built === webView }), closeParkedPeek(waiting) { return }
        if let little = LittleWindow.all.first(where: { $0.tab.built === webView }) { return little.close() }
        guard let tab = tabs.first(where: { $0.built === webView }) else {
            // In none of them, and still on screen: an empty page rather
            // than the one warned about.
            webView.load(URLRequest(url: URL(string: "about:blank")!))
            return
        }
        // A pop-up window is the one page it opened.
        if isPopup, tabs.count == 1 {
            window?.close()
            return
        }
        close(tab, goingBack: true)
    }
}
