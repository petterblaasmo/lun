import AppKit
import WebKit

// A file asked for when it is here already.
//
// A slow link clicked twice came in twice, and one clicked again a week later
// was "report 2.pdf" beside the one already there. Now the one coming in is
// shown in Downloads instead, and the one that is here is asked about: show
// it, or download it again.
//
// "The same" is narrow, since a wrong yes keeps a file from you: the same
// address, asked for plainly, by a page and not by an extension, an agent or
// Lun itself, and a file that is still there and still as large as the
// server's. An address signed anew each time is never the same, so a file
// from such a site just comes in.
//
// From upstream Search 15f766f (#2340). There WebKit's download is held
// while the question is up, which a server gives up on (#1749); here it is
// let go at once and asked for anew.

enum SameDownload {
    /// What two downloads are compared by, or nil for one that never is: a
    /// form's answer (a POST, a body) can be another file at the same
    /// address, and a blob: or data: address is no address (Keep.address).
    static func address(of request: URLRequest?) -> String? {
        guard let request, (request.httpMethod ?? "GET").uppercased() == "GET",
              request.httpBody == nil, request.httpBodyStream == nil else { return nil }
        return plain(Keep.address(of: request.url))
    }

    /// The part after # is a place in the file, and the server never sees it.
    private static func plain(_ address: String?) -> String? {
        address.map { String($0.prefix { $0 != "#" }) }
    }

    // MARK: still coming in

    /// The download that is bringing it in, asked for with the same cookies:
    /// another space's is another person's to the site. A paused one counts,
    /// with Resume on its row; one that has failed or stalled doesn't, for
    /// clicking again is what you do about that.
    @MainActor static func comingIn(_ address: String, on store: WKWebsiteDataStore, among entries: [FetchEntry]) -> FetchEntry? {
        entries.first { entry in
            guard entry.store === store, !entry.addressForgotten, self.address(of: entry.request) == address else { return false }
            return switch entry.state {
            case .downloading: !entry.stalled
            case .resuming: true
            case .pausing: entry.pendingStop != .cancel
            case .paused: entry.canResume
            case .failed: false
            }
        }
    }

    // MARK: here since before

    /// The finished file it would be a second copy of. The server's word for
    /// its size decides, where it gives one; where it doesn't, `name`, the
    /// one the server suggests, has to be the file's too: today's report is
    /// often at yesterday's address.
    static func finished(_ address: String, named name: String, bytes: Int64?, among kept: [Keep],
                         size: (Keep) -> Int64? = SameDownload.size) -> Keep? {
        kept.first { keep in
            guard plain(keep.address) == address, let here = size(keep) else { return false }
            return bytes.map { $0 == here } ?? isName(DownloadNames.clean(keep.name), of: name)
        }
    }

    /// Whether it may be asked about, once the server has answered.
    static func isListed(_ request: URLRequest?, in kept: [Keep]) -> Bool {
        guard let address = address(of: request) else { return false }
        return kept.contains { plain($0.address) == address }
    }

    /// Nil when it is no longer there, or no file any more.
    static func size(_ keep: Keep) -> Int64? {
        let values = try? keep.url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard values?.isRegularFile == true else { return nil }
        return values?.fileSize.map { Int64($0) }
    }

    /// How large the file will be, where the server says. One it packs on
    /// the way says how large it is packed.
    static func bytes(of response: URLResponse) -> Int64? {
        let packed = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Encoding")
        guard response.expectedContentLength >= 0, packed == nil || packed?.lowercased() == "identity" else { return nil }
        return response.expectedContentLength
    }

    /// `kept` is `name`, or `name` with the number it got beside another.
    static func isName(_ kept: String, of name: String) -> Bool {
        if kept == name { return true }
        let (stem, ext) = DownloadNames.parts(name), (other, itsExt) = DownloadNames.parts(kept)
        guard ext == itsExt, other.hasPrefix(stem + " ") else { return false }
        return Int(other.dropFirst(stem.count + 1)).map { $0 > 1 } ?? false
    }

    // MARK: the question

    /// Return shows the file: it is there, and nothing is lost by looking.
    @MainActor static func question(about keep: Keep, now: Date = Date()) -> Question {
        let said = When.said(keep.date, now: now)
        // "17 November" is a day; the others say how long ago.
        let isDay = said.first?.isNumber == true && !said.hasSuffix("ago")
        let when = isDay ? "on \(said)" : said.prefix(1).lowercased() + said.dropFirst()
        return Question("Download “\(keep.name)” again?",
                        detail: "Downloaded \(when), and still in \(keep.url.deletingLastPathComponent().lastPathComponent).",
                        confirm: "Show in Finder", other: "Download Again")
    }

    /// A question asked and not yet answered. Held weakly: a window closed
    /// under one takes it along, and its address can be asked about again.
    private struct Asking {
        weak var question: Question?
        weak var browser: Browser?
        /// On screen, rather than waiting for its tab to be.
        var isUp = false
    }
    @MainActor private static var asking: [String: Asking] = [:]

    @MainActor static func isAsking(_ address: String) -> Bool { asking[address]?.question != nil }

    @MainActor static func hasOneUp(in browser: Browser) -> Bool {
        asking.values.contains { $0.question != nil && $0.isUp && $0.browser === browser }
    }

    @MainActor static func asks(_ question: Question, about address: String, in browser: Browser) {
        asking = asking.filter { $0.value.question != nil }
        asking[address] = Asking(question: question, browser: browser)
    }

    @MainActor static func isUp(_ address: String) { asking[address]?.isUp = true }
    @MainActor static func isAnswered(_ address: String) { asking[address] = nil }

    /// A test run is shown no card, and has no Finder to show a file in: the
    /// question comes here, to be answered by pressing its buttons and
    /// saying so; cancelled while nobody listens. `Dialogs.askedInTest` has
    /// its title.
    @MainActor static var asksInTest: ((Question, @escaping (Bool) -> Void) -> Void)?
    @MainActor static var shownInTest: [String] = []
}

extension Browser {
    /// Asked by `keep` before a download is anything yet: the same file is
    /// on its way, so this one is called off, and Downloads opens on the row
    /// that has it, lit for a moment.
    func showComingIn(insteadOf download: WKDownload, from webView: WKWebView) -> Bool {
        guard let address = SameDownload.address(of: download.originalRequest),
              let entry = SameDownload.comingIn(address, on: webView.configuration.websiteDataStore, among: fetches.entries)
        else { return false }
        download.cancel { _ in }
        let little = popupTab(for: webView).flatMap { LittleWindow.holding($0.id) }
        let said = entry.state == .paused ? "\(entry.name) is paused in Downloads" : "Already downloading \(entry.name)"
        // Once WebKit is done handing it over: a tab opened for the file
        // closes first (dropEmpty).
        DispatchQueue.main.async { [weak self] in
            entry.light()
            // A small window has this one behind it, and a pop-up has no
            // Downloads: there it is said and no more.
            if let little { return little.say(said) }
            guard let self else { return }
            if !isPopup { showDownloads() }
            announce(said)
        }
        return true
    }

    /// Asked before a download has a place to go. Nil: it goes on. Otherwise
    /// its file is here already; the download is to be let go, and what
    /// comes back puts the question up.
    func asksBeforeAgain(_ download: WKDownload, _ response: URLResponse, named name: String) -> (() -> Void)? {
        // With the save panel on, that is the question.
        guard let entry = fetches.entry(for: download), entry.byHand, entry.listed, entry.destination == nil,
              !prefs.asksWhereToSave, let request = entry.request, let address = SameDownload.address(of: request),
              let keep = SameDownload.finished(address, named: DownloadNames.clean(name), bytes: SameDownload.bytes(of: response), among: loot.kept)
        else { return nil }
        // Clicked again behind its own question.
        if SameDownload.isAsking(address) { return {} }
        // A page that sends ten at once gets one question, not ten in a row:
        // the others come in as they did.
        guard entry.webView?.window ?? window != nil || Store.testing, !SameDownload.hasOneUp(in: self) else { return nil }

        let question = SameDownload.question(about: keep)
        SameDownload.asks(question, about: address, in: self)
        let answered: (Bool) -> Void = { [weak self, weak question, weak page = entry.webView, weak store = entry.store] yes in
            SameDownload.isAnswered(address)
            guard yes, let self, let question else { return }
            guard question.tookOther else { return reveal(keep) }
            if let store { downloadAgain(request, on: store, from: page) }
        }
        let show: () -> Void = { [weak self, weak page = entry.webView] in
            SameDownload.isUp(address)
            guard Store.testing else {
                guard let over = page?.window ?? self?.window else { return answered(false) }
                return question.ask(over: over, then: answered)
            }
            Dialogs.askedInTest.append(question.title)
            if let asks = SameDownload.asksInTest { asks(question, answered) } else { answered(false) }
        }
        return { [weak self, weak page = entry.webView] in
            DispatchQueue.main.async {
                // A tab behind asks when you go to it, as for all it asks.
                guard let self, let page else { return show() }
                self.ask(from: page, show: show, drop: { answered(false) })
            }
        }
    }

    private func reveal(_ keep: Keep) {
        if Store.testing { SameDownload.shownInTest.append(keep.path) } else { loot.reveal(keep) }
    }

    /// The same request, with the same cookies, though its tab has closed.
    /// Nothing about it is asked a second time.
    private func downloadAgain(_ request: URLRequest, on store: WKWebsiteDataStore, from page: WKWebView?) {
        let (webView, helper) = Fetches.view(on: page, store: store)
        webView.startDownload(using: request) { download in
            self.keep(download, from: webView, helper: helper ? webView : nil)
        }
    }
}
