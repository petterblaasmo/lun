import AppKit
import CryptoKit
import os
import WebKit

// The questions a page is allowed to ask, and the answers it gets.
//
// WebKit does nothing with alert(), confirm(), prompt(), a file input or a
// password-protected site unless somebody answers for them — and "nothing"
// means confirm() is always false, so "leave without saving?" leaves, and a
// file picker that never opens. Each one here is a sheet on the window the
// page is in, as every other browser on this Mac shows, drawn as Lun's own
// questions are (Question); a file is chosen in the system's own panel.

/// A question held for a tab in the background. WebKit wants every one of
/// them answered; one let go without being shown answers as dismissed.
@MainActor
final class HeldQuestion {
    private let show: () -> Void
    private var drop: (() -> Void)?

    init(show: @escaping () -> Void, drop: @escaping () -> Void) {
        self.show = show
        self.drop = drop
    }

    func present() {
        // A dismissed or already presented question must not be shown again.
        guard drop != nil else { return }
        drop = nil
        show()
    }

    func dismiss() {
        let drop = drop
        self.drop = nil
        drop?()
    }

    deinit { drop?() }
}

/// A page's question up over a window, or waiting there behind another
/// sheet, known by the tab that asked it so that it goes with the tab:
/// closed with ⌘W, the tab went and its question stayed, a page that was no
/// longer there asking. Held by whatever answers the question, and only
/// known of here: let go with that, it is up no more.
@MainActor
final class ShownQuestion {
    private struct Known { weak var question: ShownQuestion? }
    private static var known: [Known] = []

    private let tab: Tab.ID?
    private var takeDown: (() -> Void)?
    /// It went with its page, unanswered: no is not what the person said.
    private(set) var taken = false

    init(by tab: Tab.ID?, takeDown: @escaping () -> Void) {
        self.tab = tab
        self.takeDown = takeDown
        Self.known.removeAll { $0.question == nil }
        Self.known.append(Known(question: self))
    }

    func answered() { takeDown = nil }

    static func isUp(for tab: Tab.ID) -> Bool {
        known.contains { $0.question?.tab == tab && $0.question?.takeDown != nil }
    }

    /// Its page is gone: everything it has up. The newest first, or one
    /// waiting behind another would come up as that one goes.
    static func takeDown(for tab: Tab.ID) {
        for one in known.reversed() {
            guard let question = one.question, question.tab == tab, let takeDown = question.takeDown else { continue }
            question.takeDown = nil
            question.taken = true
            takeDown()
        }
    }
}

/// A page's file chooser, answered exactly once. WebKit raises, and takes Lun
/// with it, when the reply it hands over is let go without being called, and
/// AppKit can let go of a sheet's completion without calling it: that quit
/// Search on macOS 27.4. Let go unanswered, it answers as cancelled; a second
/// answer is ignored.
@MainActor
final class FileChoice {
    private var reply: (([URL]?) -> Void)?

    init(_ reply: @escaping ([URL]?) -> Void) { self.reply = reply }

    func answer(_ urls: [URL]?) {
        let reply = reply
        self.reply = nil
        reply?(urls)
    }

    deinit { reply?(nil) }
}

/// A question from a page of the pair on screen, drawn over that page alone
/// (see PaneQuestionCard), so the other page goes on working. Answered
/// exactly once, whatever happens to it: WebKit wants every one answered,
/// and answering twice would crash the page. Let go unanswered — the page
/// closed, gone elsewhere, Split View turned off — it answers as dismissed.
@MainActor
final class PaneQuestion: Identifiable {
    enum Kind: Equatable { case alert, confirm, prompt(String) }

    let id = UUID()
    let tab: Tab.ID
    /// The site asking: the frame's own origin, never the page's address,
    /// so a frame from another site is named as itself.
    let host: String
    let message: String
    let kind: Kind
    let asked = Date()
    private var reply: ((Bool, String?) -> Void)?

    init(tab: Tab.ID, host: String, message: String, kind: Kind, reply: @escaping (Bool, String?) -> Void) {
        self.tab = tab
        self.host = host
        self.message = message
        self.kind = kind
        self.reply = reply
    }

    func answer(ok: Bool, text: String? = nil) {
        let reply = reply
        self.reply = nil
        reply?(ok, text)
    }

    deinit { reply?(false, nil) }
}

extension Browser {
    // MARK: - asked over one page of a pair

    /// The tab asking, when it is a page of the pair on screen: its question
    /// goes over it, not over the window.
    private func paneAsking(_ webView: WKWebView) -> Tab? {
        guard let pair = activeSplit,
              let tab = tabs.first(where: { $0.built === webView }), pair.contains(tab.id) else { return nil }
        return tab
    }

    private func askInPane(_ tab: Tab, frame: WKFrameInfo, message: String, kind: PaneQuestion.Kind,
                           reply: @escaping (Bool, String?) -> Void) {
        let host = frame.securityOrigin.host
        paneQuestions.append(PaneQuestion(tab: tab.id, host: host, message: message, kind: kind, reply: reply))
    }

    /// The card's buttons, and the bench.
    func answer(_ question: PaneQuestion, ok: Bool, text: String? = nil) {
        question.answer(ok: ok, text: text)
        paneQuestions.removeAll { $0.id == question.id }
    }

    /// A page closed or put away, or its process gone: what it asked, over
    /// itself or over the window, is answered as dismissed.
    func dropQuestions(for tab: Tab.ID) {
        dropPaneQuestions(for: tab)
        ShownQuestion.takeDown(for: tab)
    }

    /// A page gone to another address, or out of Split View: what it asked
    /// over itself is answered as dismissed.
    func dropPaneQuestions(for tab: Tab.ID? = nil) {
        let dropping = paneQuestions.filter { tab == nil || $0.tab == tab }
        guard !dropping.isEmpty else { return }
        paneQuestions.removeAll { question in dropping.contains { $0.id == question.id } }
        for question in dropping { question.answer(ok: false) }
    }

    // MARK: - alert, confirm, prompt

    /// A page's question goes over its own page only. One from a tab in the
    /// background — or in another space — waits until you go to that tab, as
    /// in Safari and Chrome: over the tab in front, a prompt() asking for a
    /// password would pass for that page's. A tab closed first gets the
    /// answer a dismissed dialog gives. A peek hidden behind another tab
    /// (see peekInFront) waits the same way, until it is in front again.
    @discardableResult
    func ask(from webView: WKWebView, show: @escaping () -> Void, drop: @escaping () -> Void) -> HeldQuestion? {
        let known = tabs + parkedTabs + [peekTab].compactMap { $0 }
        // Questions from tabs that have gone some other way than close(_:).
        for id in heldDialogs.keys where !known.contains(where: { $0.id == id }) {
            heldDialogs.removeValue(forKey: id)?.forEach { $0.dismiss() }
        }
        guard let tab = known.first(where: { $0.built === webView }), tab.id != activeID,
              tab.id != peekTab?.id || !peekInFront else {
            show()
            return nil
        }
        let question = HeldQuestion(show: show, drop: drop)
        heldDialogs[tab.id, default: []].append(question)
        return question
    }

    /// Puts a page's question up over the window, to go with the tab that
    /// asked (ShownQuestion). Taken down with it, `drop`, as for one that
    /// was held and never came up.
    func put(_ question: Question, over webView: WKWebView, drop: @escaping () -> Void, then finish: @escaping (Bool) -> Void) {
        let shown = ShownQuestion(by: certificateTab(for: webView)?.id) { [weak question] in question?.dismiss() }
        Dialogs.show(question, over: webView) { ok in
            shown.answered()
            shown.taken ? drop() : finish(ok)
        }
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptAlertPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping () -> Void
    ) {
        // A coding agent's headless page: its agent answers (handle_dialog).
        if let page = agentPages.first(where: { $0.built === webView }) {
            return AgentControl.shared.hold(page, kind: "alert", message: message) { _, _ in completionHandler() }
        }
        // WebKit runs a page and the pages it opened in one process, and an
        // alert waiting for its answer stops them all: Google Meet, joined
        // from Calendar, froze at Calendar's reminder until you went to its
        // tab (#1559). An alert has no answer to give, so with a call in its
        // process the page goes on at once, and the message is shown as before.
        let answered = Dialogs.stopsCall(process: Stuck.process(of: webView), calls: Self.callProcesses)
        if answered { completionHandler() }
        let done: () -> Void = answered ? {} : completionHandler
        if let tab = paneAsking(webView) {
            return askInPane(tab, frame: frame, message: message, kind: .alert) { _, _ in done() }
        }
        ask(from: webView, show: { [weak self] in
            guard let self else { return done() }
            put(Dialogs.question(from: frame, saying: message, cancel: nil), over: webView, drop: done) { _ in done() }
        }, drop: done)
    }

    /// The WebKit processes of the pages on a call (Tab.onCall), in every
    /// window: a page opened from another window's tab can share its process.
    private static var callProcesses: [pid_t] {
        let tabs = Browsers.all.flatMap { $0.tabs + $0.parkedTabs + [$0.peekTab].compactMap { $0 } }
        return (tabs + LittleWindow.all.map(\.tab)).filter(\.onCall).compactMap { $0.built.flatMap(Stuck.process) }
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptConfirmPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping (Bool) -> Void
    ) {
        if let page = agentPages.first(where: { $0.built === webView }) {
            return AgentControl.shared.hold(page, kind: "confirm", message: message) { ok, _ in completionHandler(ok) }
        }
        if let tab = paneAsking(webView) {
            return askInPane(tab, frame: frame, message: message, kind: .confirm) { ok, _ in completionHandler(ok) }
        }
        let drop = { completionHandler(false) }
        ask(from: webView, show: { [weak self] in
            guard let self else { return drop() }
            put(Dialogs.question(from: frame, saying: message), over: webView, drop: drop) { ok in completionHandler(ok) }
        }, drop: drop)
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptTextInputPanelWithPrompt prompt: String,
        defaultText: String?,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping (String?) -> Void
    ) {
        if let page = agentPages.first(where: { $0.built === webView }) {
            return AgentControl.shared.hold(page, kind: "prompt", message: prompt, initial: defaultText ?? "") { ok, text in
                completionHandler(ok ? (text ?? "") : nil)
            }
        }
        if let tab = paneAsking(webView) {
            return askInPane(tab, frame: frame, message: prompt, kind: .prompt(defaultText ?? "")) { ok, text in
                completionHandler(ok ? (text ?? "") : nil)
            }
        }
        let drop = { completionHandler(nil) }
        ask(from: webView, show: { [weak self] in
            guard let self else { return drop() }
            let question = Dialogs.question(from: frame, saying: prompt, fields: [.init(initial: defaultText ?? "")])
            put(question, over: webView, drop: drop) { ok in
                completionHandler(ok ? question.text : nil)
            }
        }, drop: drop)
    }

    // MARK: - choosing a file

    func webView(
        _ webView: WKWebView,
        runOpenPanelWith parameters: WKOpenPanelParameters,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping ([URL]?) -> Void
    ) {
        // Once on every way out of here, whatever becomes of the panel.
        let choice = FileChoice(completionHandler)
        // A coding agent's page never has a file chosen for it by a panel:
        // only the files its attach names, from the folder you gave it
        // (AgentFiles); otherwise nothing.
        if let tab = tab(for: webView), tab.agent {
            if let files = AgentControl.shared.filesForChooser(in: tab, multiple: parameters.allowsMultipleSelection) {
                return choice.answer(files)
            }
            AgentControl.log.notice("a file chooser in an agent's tab was refused")
            return choice.answer(nil)
        }
        // Over its own page only, as its other questions are (see ask): a
        // page behind, or the other page of a pair, choosing a file would
        // have it chosen under the page you are looking at. A test run never
        // shows one — it would be a window on the screen of whoever is
        // working beside it — and is answered as cancelled.
        // One in its place, so a test sees it go with its tab too.
        if Store.testing {
            return put(Question("Choose a file (\(frame.securityOrigin.host))", confirm: "Open"), over: webView,
                       drop: { choice.answer(nil) }) { _ in choice.answer(nil) }
        }
        ask(from: webView, show: { [weak self] in
            let panel = NSOpenPanel()
            panel.canChooseFiles = true
            panel.canChooseDirectories = parameters.allowsDirectories
            panel.allowsMultipleSelection = parameters.allowsMultipleSelection
            panel.resolvesAliases = true
            // The site the file goes to, named.
            let host = frame.securityOrigin.host
            panel.message = host.isEmpty ? "Choose a file for this page" : "Choose a file for \(host)"
            let window = Dialogs.window(for: webView)
            // Its tab gone: the page has its answer first, so the panel's
            // own ending finds nothing to answer. Up, it is cancelled as by
            // its own button; one waiting behind another sheet has no
            // button yet, and is taken out of the line.
            let shown = ShownQuestion(by: self?.certificateTab(for: webView)?.id) { [weak choice, weak panel, weak window] in
                choice?.answer(nil)
                guard let panel else { return }
                if let window, !panel.isVisible { window.endSheet(panel, returnCode: .cancel) } else { panel.cancel(nil) }
            }
            let finish: (NSApplication.ModalResponse) -> Void = { answer in
                shown.answered()
                choice.answer(answer == .OK ? panel.urls : nil)
            }
            if let window {
                panel.beginSheetModal(for: window, completionHandler: finish)
            } else {
                finish(panel.runModal())
            }
        }, drop: { choice.answer(nil) })
    }

    // MARK: - a site that asks who you are, or can't prove who it is

    func webView(
        _ webView: WKWebView,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        let space = challenge.protectionSpace
        switch space.authenticationMethod {
        case NSURLAuthenticationMethodServerTrust:
            trust(webView, challenge, completionHandler)
        case NSURLAuthenticationMethodHTTPBasic,
             NSURLAuthenticationMethodHTTPDigest,
             NSURLAuthenticationMethodNTLM:
            signIn(webView, challenge, completionHandler)
        case NSURLAuthenticationMethodClientCertificate:
            // Page loads and what they pull in alike (ClientCertificates.swift).
            clientCertificate(webView, challenge, completionHandler)
        default:
            completionHandler(.performDefaultHandling, nil)
        }
    }

    /// Every https connection comes through here, not only the broken ones,
    /// so the certificate is checked first and the system is left to it when
    /// it holds up. When it doesn't: this Mac itself — localhost and its
    /// loopback addresses, which nothing on the network can stand in for —
    /// is taken on trust; anything else, a .local name or a private address
    /// on the same Wi-Fi included, is asked about, once per site per launch,
    /// and only for the page itself, never for something a page pulled in.
    ///
    /// The check is made away from the main thread (CertificateCheck). Until
    /// it is done WebKit's handler hasn't been called at all, so nothing is
    /// sent or shown; and the handler is called once on every path
    /// (ChallengeReply), a no where nobody is left to ask.
    private func trust(
        _ webView: WKWebView,
        _ challenge: URLAuthenticationChallenge,
        _ completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        let reply = ChallengeReply(completionHandler)
        guard let trust = challenge.protectionSpace.serverTrust else {
            reply.answer(.performDefaultHandling)
            return
        }
        let host = challenge.protectionSpace.host.lowercased()
        CertificateCheck.shared.ask(trust) { [weak self, weak webView] verdict in
            switch verdict {
            case .trusted:
                reply.answer(.performDefaultHandling)
            case .untrusted(let trouble):
                guard let self, let webView else { return reply.answer(.cancelAuthenticationChallenge) }
                self.untrusted(webView, host, trust, trouble, reply)
            }
        }
    }

    /// A certificate that doesn't hold up (see `trust`). The excuses, the tab
    /// and its address are looked at here, once the check is done, and not
    /// before: any of them may have changed while it ran.
    private func untrusted(
        _ webView: WKWebView,
        _ host: String,
        _ trust: SecTrust,
        _ trouble: CertificateTrouble,
        _ reply: ChallengeReply
    ) {
        // The exact certificate that was shown, not the site: another bad one
        // on the same name asks again.
        let excuse = Dialogs.excuse(host, trust)
        if Dialogs.isLoopback(host) || Dialogs.excused.contains(excuse) {
            reply.answer(.useCredential, URLCredential(trust: trust))
            return
        }
        guard let tab = askingForItself(webView, host) else {
            reply.answer(.performDefaultHandling)
            return
        }
        // One question for all the page's connections meeting this
        // certificate at once: the others wait on it (TrustAnswers).
        let id = tab.id
        let settle: (TrustAnswers.Answer) -> Void = { TrustAnswers.shared.answer(excuse, site: host, tab: id, $0) }
        guard TrustAnswers.shared.join(excuse, site: host, tab: id, then: { answer in
            switch answer {
            case .goOn: reply.answer(.useCredential, URLCredential(trust: trust))
            case .goBack, .dropped: reply.answer(.cancelAuthenticationChallenge)
            case .leftToWebKit: reply.answer(.performDefaultHandling)
            }
        }) else { return }
        // Wi-Fi that wants a sign-in answers for every site with a
        // certificate of its own, and asking whether to trust it is the wrong
        // question (#508). One look first: held, the page fails as untrusted,
        // as it would have, and says to sign in instead.
        guard CaptivePortal.mayBeHeld(host), !tab.forWiFiSignIn else {
            askTrust(webView, host, trust, trouble, excuse, settle)
            return
        }
        let route = BrowserProxy.shared.route(of: tab.store)
        Task { @MainActor [weak self, weak webView] in
            let verdict = await CaptivePortal.look(route: route)
            // The look can take seconds. The tab closed or gone elsewhere
            // meanwhile, there is no page left to ask about.
            guard let self, let webView, let tab = self.askingForItself(webView, host), tab.id == id else {
                return settle(.leftToWebKit)
            }
            if case .signIn(let page) = verdict {
                tab.wifiSignIn = CaptivePortal.signInPage(page)
                return settle(.leftToWebKit)
            }
            tab.wifiSignIn = nil
            self.askTrust(webView, host, trust, trouble, excuse, settle)
        }
    }

    /// The tab a site is asked about over: only the page you asked for is
    /// worth a question. A picture, a script, a font from a site with a bad
    /// certificate is simply not loaded. A small window's page as well:
    /// unasked, it failed as not secure with no way on, where a tab asks.
    private func askingForItself(_ webView: WKWebView, _ host: String) -> Tab? {
        guard let tab = ownTab(for: webView),
              (tab.address?.host() ?? tab.pending?.host())?.lowercased() == host
        else { return nil }
        return tab
    }

    private func askTrust(
        _ webView: WKWebView,
        _ host: String,
        _ trust: SecTrust,
        _ trouble: CertificateTrouble,
        _ excuse: String,
        _ settle: @escaping (TrustAnswers.Answer) -> Void
    ) {
        let drop = { settle(.dropped) }
        // Over its own tab only, as a page's own questions are (see ask).
        ask(from: webView, show: { [weak self] in
            guard let self else { return drop() }
            // Go Back is the answer Return gives; Continue Anyway is the
            // one that takes the risk, in the warning's colour. Looking at
            // the certificate answers nothing.
            let question = Question("\(host) can't prove who it is",
                                    detail: trouble.says + " Someone could be reading what you send. Continue only if you know why it looks like this.",
                                    confirm: "Continue Anyway", cancel: "Go Back", destructive: true, returnCancels: true,
                                    aside: .init(title: "Show Certificate") { SiteCard.show(trust, over: $0) })
            put(question, over: webView, drop: drop) { ok in
                guard ok else { return settle(.goBack) }
                Dialogs.excused.insert(excuse)
                settle(.goOn)
            }
        }, drop: drop)
    }

    /// A site behind a name and a password — a staging server, a router. One
    /// wrong answer gets another go; the second is taken as "not for me".
    /// WebKit is answered once on every path (ChallengeReply), a no where
    /// nobody pressed Sign In.
    private func signIn(
        _ webView: WKWebView,
        _ challenge: URLAuthenticationChallenge,
        _ completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        let reply = ChallengeReply(completionHandler)
        var refused: SentSignIn?
        if challenge.previousFailureCount > 0, let tab = certificateTab(for: webView), let sent = tab.signInSent,
           sent.space == HTTPAuthSpace(challenge.protectionSpace) {
            tab.signInSent = nil
            refused = sent
            sent.takeBack()
        }
        guard challenge.previousFailureCount < 2 else { return reply.answer(.cancelAuthenticationChallenge) }
        // A tab behind yours asking for a name and a password would put the
        // question over the page you are looking at, where it would pass for
        // that page's. It waits for its own tab, as a page's questions do.
        let drop = { reply.answer(.cancelAuthenticationChallenge) }
        ask(from: webView, show: { [weak self] in
            guard let self else { return drop() }
            askSignIn(webView, challenge, refused: refused, reply)
        }, drop: drop)
    }

    /// The server asking, where a sign-in may be kept for it and filled in
    /// for it: the page of a tab of yours and nothing else, as `trust` judges
    /// it (HTTPAuthentication.forPage). Never a proxy, a private tab, or a
    /// tab a coding agent opened or is working in.
    private func signInKept(for webView: WKWebView, _ space: URLProtectionSpace) -> HTTPAuthSpace? {
        guard webView.configuration.websiteDataStore.isPersistent,
              let tab = certificateTab(for: webView), !tab.shy, !tab.agent, !tab.agentWorking,
              HTTPAuthentication.forPage(tab.address?.host() ?? tab.pending?.host(), asking: space.host)
        else { return nil }
        return HTTPAuthSpace(space)
    }

    /// Whether Remember is offered at all: not where you said Lun doesn't
    /// keep passwords, for this site or for any, nor where an extension has
    /// taken that over, as for a page's own sign-in (onCredentials).
    private func offersToRemember(_ host: String) -> Bool {
        guard prefs.savesPasswords, !Vault.isNever(host.lowercased()) else { return false }
        if #available(macOS 15.4, *), Extensions.of(profileID).passwordSavingTakenBy != nil { return false }
        return true
    }

    /// `refused`: what was just sent, when it wasn't accepted. What is kept
    /// goes into the boxes, for the person to send or not; one refused a
    /// moment ago doesn't, or Return would send it again.
    private func askSignIn(
        _ webView: WKWebView,
        _ challenge: URLAuthenticationChallenge,
        refused: SentSignIn?,
        _ reply: ChallengeReply
    ) {
        let space = challenge.protectionSpace
        let server = signInKept(for: webView, space)
        let kept = server.flatMap { Vault.kept(for: $0).first }
        let inTheClear = HTTPAuthSpace(space)?.inTheClear == true
        var detail = space.realm.flatMap { $0.isEmpty ? nil : "“\($0)”" } ?? "The site wants a name and a password."
        if challenge.previousFailureCount > 0 {
            detail += "\nThat wasn't accepted — try again."
        }
        // In the site card's words for the same thing (SiteCard).
        if inTheClear {
            detail += "\nThe connection isn't secure: anything sent to this site can be read on the way."
        }
        let question = Question("\(space.host) asks you to sign in", detail: detail, confirm: "Sign In",
                                fields: [.init(placeholder: "Name", initial: refused?.user ?? (prefs.fillsPasswords ? kept?.user : nil) ?? ""),
                                         .init(placeholder: "Password", secret: true)],
                                check: server != nil && (kept != nil || offersToRemember(space.host)) ? "Remember this sign-in" : nil)
        // Ticked, but for what anyone on the way can read: that is yours to
        // say. One kept already is ticked as it is, and unticking forgets it.
        question.checked = question.check != nil && (refused?.remember ?? (kept != nil || !inTheClear))
        if challenge.previousFailureCount == 0, prefs.fillsPasswords, let kept { fill(question, with: kept, from: webView, space) }
        let drop = { reply.answer(.cancelAuthenticationChallenge) }
        put(question, over: webView, drop: drop) { [weak self] ok in
            guard ok else { return drop() }
            let (user, password) = (question.texts[0], question.texts[1])
            self?.signInSent(user, password, by: webView, space, remember: question.check == nil ? nil : question.checked, filled: kept)
            reply.answer(.useCredential, URLCredential(user: user, password: password, persistence: .forSession))
        }
    }

    /// The kept password into its box, once the Mac's owner has said so where
    /// that is asked (Vault.FillProof), and not over anything typed
    /// meanwhile. The question is up while the Mac asks, so you can see what
    /// for; a no leaves the box empty.
    private func fill(_ question: Question, with kept: Kept, from webView: WKWebView, _ space: URLProtectionSpace) {
        let fill: (Bool) -> Void = { [weak self, weak question, weak webView] ok in
            guard ok, let self, let question, let webView, question.answered == nil,
                  question.texts[0] == kept.user, question.texts[1].isEmpty,
                  let server = kept.http, signInKept(for: webView, space) == server,
                  let password = Vault.secret(of: kept)
            else { return }
            question.texts[1] = password
        }
        guard prefs.asksBeforeFilling else { return fill(true) }
        Vault.FillProof.ask(space.host.lowercased(), shy: false, fill)
    }

    /// Sign In was pressed. `remember`: how the tick was left, nil when there
    /// was none. Judged again whose page it is: the question may have stood
    /// a while.
    private func signInSent(_ user: String, _ password: String, by webView: WKWebView, _ space: URLProtectionSpace,
                            remember: Bool?, filled: Kept?) {
        guard let tab = certificateTab(for: webView), let asking = HTTPAuthSpace(space) else { return }
        var takeBack = {}
        if let remember, let server = signInKept(for: webView, space) {
            let kept = HTTPAuthentication.submit(user: user, password: password, for: server, remember: remember, filled: filled)
            takeBack = { [weak self] in
                kept.takeBack()
                self?.relist()
            }
            if !kept.done { announce("The keychain refused it") }
            if remember || filled != nil { relist() }
        }
        tab.signInSent = SentSignIn(space: asking, user: user, remember: remember, takeBack: takeBack)
    }

    // MARK: - a page whose process went away

    /// WebKit runs each page in a process of its own, and the system kills
    /// those under memory pressure — background tabs first. Left alone, the
    /// tab shows white until somebody thinks to reload. Saying so, with the
    /// one thing worth offering, is what the failure view is for.
    ///
    /// WebKit's private form of the callback, which says why the process
    /// went (see PageEnd). Answered, WebKit calls it in place of the public
    /// one below, which stays for a WebKit that doesn't know this one.
    @objc(_webView:webContentProcessDidTerminateWithReason:)
    func webView(_ webView: WKWebView, webContentProcessDidTerminateWithReason reason: Int) {
        pageProcessEnded(webView, PageEnd(webKit: reason))
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        pageProcessEnded(webView, .unknown)
    }

    /// Said in the system log, so a page that kept reloading or went white
    /// can be traced afterwards to why: the reason, and what was done about
    /// it. The site stays private there; the reason doesn't.
    private static let pageLog = Logger(subsystem: "com.lunbrowser.lun", category: "Pages")

    private func pageProcessEnded(_ webView: WKWebView, _ end: PageEnd) {
        cancelDisplay(for: webView)
        if let asking = certificateTab(for: webView) { dropCertificateAsks(for: asking.id) }
        // A peek's and another space's page too (popupTab), not only the
        // row's and the small windows': those stayed white (#1561).
        guard let tab = popupTab(for: webView) else { return }
        dropQuestions(for: tab.id)
        // Questions held for when it's shown went with the page: shown later,
        // they would come up over the one loaded again.
        heldDialogs.removeValue(forKey: tab.id)?.forEach { $0.dismiss() }
        let host = tab.address?.host() ?? ""
        // An extension's page shares its process with the extension's
        // worker: its ports to apps on the Mac went with it.
        if #available(macOS 15.4, *), tab.address?.scheme == "chrome-extension", !host.isEmpty {
            ExtensionNative.processEnded(of: host, end.name)
        }
        // On screen, either half of a pair: straight back, a reload beats a
        // white page with a button on it — unless it keeps dying (see
        // recoverFromCrash). Behind another tab: the moment you come back to it.
        // A small window in view is on screen too; one that isn't loads
        // again as it comes forward (LittleWindow.lookedAt). So is a peek,
        // unless it is hidden behind another tab (followPeek).
        let onScreen = visibleTabIDs.contains(tab.id) || LittleWindow.holding(tab.id)?.inView == true
            || (tab === peekTab && peekInFront)
        let outcome: String
        if onScreen, !tab.isBlank {
            outcome = tab.recoverFromCrash(end) ? "loaded again" : "kept dying, left for Try again"
        } else {
            tab.stale = true
            outcome = "loaded again when shown"
        }
        Self.pageLog.error("A page's process ended (\(end.name, privacy: .public)) on \(host, privacy: .private): \(outcome, privacy: .public)")
    }
}

enum Dialogs {
    /// Whether a page waiting on an alert would stop a call: one of the
    /// pages on a call runs in its WebKit process.
    static func stopsCall(process: pid_t?, calls: [pid_t]) -> Bool {
        guard let process else { return false }
        return calls.contains(process)
    }

    /// Bad certificates that were accepted, each with its site, for this
    /// launch only. See `excuse`.
    static var excused = Set<String>()

    /// A site and the SHA-256 of the leaf certificate it showed.
    static func excuse(_ host: String, _ trust: SecTrust) -> String {
        let leaf = (SecTrustCopyCertificateChain(trust) as? [SecCertificate])?.first
        let der = leaf.map { SecCertificateCopyData($0) as Data } ?? Data()
        return host + "|" + SHA256.hash(data: der).map { String(format: "%02x", $0) }.joined()
    }

    @MainActor static func question(from frame: WKFrameInfo, saying message: String, cancel: String? = "Cancel",
                         fields: [Question.Field] = []) -> Question {
        // The site's name as the title, so a page can't dress its message up
        // as one from the system or from the browser.
        let host = frame.securityOrigin.host
        return Question(host.isEmpty ? "This page says" : host, detail: message, confirm: "OK", cancel: cancel, fields: fields)
    }

    /// The window the page is in, or the browser's window for a tab that
    /// isn't on stage right now.
    static func window(for webView: WKWebView) -> NSWindow? {
        webView.window ?? NSApp.mainWindow ?? NSApp.windows.first { $0.contentView != nil && $0.isVisible }
    }

    /// A test run's questions, in the order they would have been shown.
    static var askedInTest: [String] = []
    /// The last of them, for the bench to read and to draw (`question`).
    static var lastInTest: Question?
    /// Titles a test run answers with the confirm button, each once (bench
    /// `agree`); every other question is answered as cancelled.
    static var agreesInTest: [String] = []
    /// What such a run types in one first (bench `agree`).
    static var typesInTest: [String: (Question) -> Void] = [:]
    /// A test of what takes a question down: left unanswered, for the test
    /// to answer (lastInTest).
    static var leavesUpInTest = false

    @MainActor static func show(
        _ question: Question,
        over webView: WKWebView,
        then finish: @escaping (Bool) -> Void
    ) {
        // A test run never shows one — a sheet, or a window of its own for a
        // page without one, would be on the screen of whoever is working
        // beside it. What it would have asked is written down (bench probe),
        // and it is answered as if cancelled, unless the run said to agree
        // to it (agreesInTest).
        if Store.testing {
            askedInTest.append(question.title)
            lastInTest = question
            if leavesUpInTest { return question.wait(finish) }
            let agreed = agreesInTest.firstIndex(of: question.title).map { agreesInTest.remove(at: $0) } != nil
            if agreed { typesInTest.removeValue(forKey: question.title)?(question) }
            finish(agreed)
            return
        }
        question.ask(over: window(for: webView), then: finish)
    }

    /// This Mac itself: a certificate here can only have been made here.
    /// Only the names that can't mean anything else: localhost, and the
    /// loopback addresses written as addresses — four numbers and nothing
    /// more, so 127.0.0.1.example.com is a website like any other.
    static func isLoopback(_ host: String) -> Bool {
        if host == "localhost" || host == "::1" || host == "[::1]" { return true }
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4, parts.allSatisfy({ UInt8($0) != nil }) else { return false }
        return parts[0] == "127"
    }
}
