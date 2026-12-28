import AuthenticationServices
import CryptoKit
import OSLog
import WebKit

// Passkeys and security keys, for a browser that isn't Safari.
//
// Left to WebKit, a sign-in page that offers your passkey under its name
// field (conditional mediation) has WebKit open an AutoFill operation with
// macOS's AuthenticationServicesAgent, held for as long as the page waits.
// If Search dies meanwhile — quit, crash, killed — the agent never lets go of
// it, and refuses every passkey request Search makes after that, before any
// sheet: "Request already in progress for specified application identifier"
// (AuthenticationServicesCore.AuthorizationError 1). "Authentication failed"
// on every site, until the agent restarts with the Mac. Found 24 Sep 2026 on
// an agent that had held one for a day.
//
// So Search carries the ceremony itself, as Chrome and Firefox do on the Mac,
// and never opens that operation: it takes the request from the page, checks
// it against the frame it came from, and hands it to AuthenticationServices
// through the API made for browsers, with client data it writes — the origin
// in it is the one WebKit reports for the frame, never one the page states.
// A page's navigator.credentials answers any request for a public key from
// here: the Mac's own sheet, with Touch ID and the passkeys in iCloud Keychain
// or a password app, an iPhone nearby over the QR code, or a security key.
// What comes back goes to the page as the credential WebKit would have made.
//
// A sign-in page that offers your passkey under its name field (conditional
// mediation) gets the same, carried the same way: the request is checked and
// kept, waiting, and the Mac is asked only which passkeys it holds for the
// site — a question with no sheet, no operation left open. They are offered
// in the list under the field, beside the passwords, and nothing reaches the
// page until you pick one: then the Mac's sheet, for that passkey alone, and
// the page's waiting request is answered with it. A new page, the page
// letting it go, or the page asking again ends the wait.
@MainActor
final class Passkeys: NSObject {
    static let shared = Passkeys()

    private static let log = Logger(subsystem: "com.lunbrowser.lun", category: "Passkeys")

    // MARK: - the Mac's permission

    /// Whether this Mac lets Search use its passkeys at all: a question
    /// macOS puts once to a browser other than Safari, the answer kept in
    /// System Settings › Privacy & Security.
    static var access: ASAuthorizationWebBrowserPublicKeyCredentialManager.AuthorizationState {
        ASAuthorizationWebBrowserPublicKeyCredentialManager().authorizationStateForPlatformCredentials
    }

    /// Everyone waiting on that question while it is on screen.
    private static var waiting: [() -> Void]?

    /// Asked before the first ceremony, where it makes sense — a site has
    /// just asked for a passkey — and then never again.
    private static func ensure(_ then: @escaping () -> Void) {
        guard Preferences.entitledToPasskeys, access == .notDetermined else { return then() }
        if waiting != nil {
            waiting?.append(then)
            return
        }
        waiting = [then]
        ASAuthorizationWebBrowserPublicKeyCredentialManager().requestAuthorizationForPublicKeyCredentials { _ in
            DispatchQueue.main.async {
                let everyone = waiting ?? []
                waiting = nil
                everyone.forEach { $0() }
            }
        }
    }

    /// The same question, put from Settings › Privacy & Passwords. The
    /// field never puts it (see wait), so without this a Mac that has never
    /// been asked offers no passkeys under any field until some site's own
    /// passkey button happens to be pressed.
    static func ask(_ then: @escaping () -> Void) { ensure(then) }

    /// Whether Settings shows the row that puts it: only while macOS has
    /// never been asked, with passkeys on and a build that may use them.
    static func asksInSettings(possible: Bool, on: Bool,
                               access: ASAuthorizationWebBrowserPublicKeyCredentialManager.AuthorizationState) -> Bool {
        possible && on && access == .notDetermined
    }

    // MARK: - a ceremony

    /// How many a page has asked for, and the last as it was checked — for
    /// the bench.
    private(set) static var asked = 0
    private(set) static var last: [String: Any] = [:]

    /// The one on screen, and whom to answer when it ends. A new request
    /// ends the one before, as a page asking twice gets in any browser.
    private var controller: ASAuthorizationController?
    /// The page's one-time key for this request's PRF results (see prfReply).
    private var prfKey: P256.KeyAgreement.PublicKey?
    private var token: String?
    private var answer: (([String: Any]) -> Void)?
    private weak var anchor: NSWindow?
    /// Called off by its page before it could start.
    private var withdrawn: String?

    /// Where a request came from, as WebKit knows it rather than as the
    /// page says.
    struct Caller {
        let origin: WKSecurityOrigin
        let mainFrame: Bool
        /// The page the frame is in, as committed: never an address the tab
        /// is only on its way to, while the old page's frames still run.
        let page: URL?
        let window: NSWindow?
        /// The page's view, for a request that waits under its field.
        weak var web: WKWebView?
    }

    func cancel(token: String?) {
        guard let token else { return }
        if let (key, waiting) = conditional.first(where: { $0.value.token == token }) {
            conditional[key] = nil
            waiting.answer(Passkeys.failure("AbortError", "The operation was aborted."))
            Passkeys.changed(waiting.web)
            return
        }
        if token == self.token { controller?.cancel() } else { withdrawn = token }
    }

    // MARK: - offered under the field

    /// A passkey the Mac holds for the site whose page is waiting for one.
    struct Offered: Identifiable, Equatable {
        let id: Data
        /// The account's name, as the site made it.
        let name: String
        /// Where it is kept: iCloud Keychain, a password app.
        let provider: String?
    }

    /// A page's request for a passkey from under its field, checked and
    /// waiting: what the Mac is asked with once you have picked one.
    private struct Waiting {
        let token: String?
        let rp: String
        let origin: String
        let clientData: ASPublicKeyCredentialClientData
        let body: [String: Any]
        let answer: ([String: Any]) -> Void
        weak var web: WKWebView?
        var offered: [Offered] = []
    }

    /// One per page, by its view.
    private var conditional: [ObjectIdentifier: Waiting] = [:]

    /// Said when what a page is offered changes, with its view.
    static let offeredChanged = Notification.Name("search.passkeys.offered")

    private static func changed(_ web: WKWebView?) {
        NotificationCenter.default.post(name: offeredChanged, object: web)
    }

    /// The passkeys to offer under the fields of this page, and the site
    /// they are for; none when the page isn't waiting for one.
    func offered(in web: WKWebView?) -> [Offered] {
        guard let web, FormRelay.passkeysOffered, let waiting = conditional[ObjectIdentifier(web)], waiting.web === web,
              waiting.origin == Passkeys.origin(of: web.url)
        else { return [] }
        return waiting.offered
    }

    /// The page is gone — a new document, or the tab — and its request with
    /// it. The answer asks the page to keep waiting, which a page that is
    /// gone never hears.
    func forget(_ web: WKWebView) {
        conditional[ObjectIdentifier(web)].map { $0.answer(Passkeys.failure("Wait", "")) }
        conditional[ObjectIdentifier(web)] = nil
        for (key, waiting) in conditional where waiting.web == nil {
            waiting.answer(Passkeys.failure("Wait", ""))
            conditional[key] = nil
        }
    }

    /// "scheme://host[:port]" for an address, as `perform` writes the origin.
    private static func origin(of url: URL?) -> String? {
        guard let url, let scheme = url.scheme?.lowercased(), let host = url.host()?.lowercased() else { return nil }
        return "\(scheme)://\(host.contains(":") ? "[\(host)]" : host)" + (url.port.map { ":\($0)" } ?? "")
    }

    private func wait(_ body: [String: Any], rp: String, origin: String, clientData: ASPublicKeyCredentialClientData,
                      in web: WKWebView, answer: @escaping ([String: Any]) -> Void) {
        let key = ObjectIdentifier(web)
        // Asked again: the one before is over, as in any browser.
        conditional[key].map { $0.answer(Passkeys.failure("NotAllowedError", "A newer request took its place.")) }
        conditional[key] = Waiting(token: body["token"] as? String, rp: rp, origin: origin, clientData: clientData,
                                   body: body, answer: answer, web: web)
        let allowed = Set(Passkeys.descriptors(body["allowCredentials"]).map(\.id))
        // A test run never asks the Mac: it would list the passkeys of
        // whoever is working beside it. One made up, for the site.
        if Store.testing {
            return settle(key, token: body["token"] as? String, [Offered(id: Passkeys.rehearsalID, name: "probe@\(rp)", provider: "Test")])
        }
        // Not asked for here: a site loading is no time for macOS's question.
        // Until it has been answered, the field offers none.
        guard Passkeys.access == .authorized else { return }
        let token = body["token"] as? String
        Task { @MainActor in
            let found = await ASAuthorizationWebBrowserPublicKeyCredentialManager().platformCredentials(forRelyingParty: rp)
            let offered = found
                .filter { allowed.isEmpty || allowed.contains($0.credentialID) }
                .prefix(8)
                .map { found in
                    Offered(id: found.credentialID, name: found.name.isEmpty ? "Passkey" : String(found.name.prefix(200)),
                            provider: found.providerName.isEmpty ? nil : found.providerName)
                }
            self.settle(key, token: token, Array(offered))
        }
    }

    /// What the Mac holds, for the request that is still the page's.
    private func settle(_ key: ObjectIdentifier, token: String?, _ offered: [Offered]) {
        guard var waiting = conditional[key], waiting.token == token else { return }
        waiting.offered = offered
        conditional[key] = waiting
        Passkeys.log.notice("\(offered.count, privacy: .public) offered under the field for \(waiting.rp, privacy: .private)")
        Passkeys.changed(waiting.web)
    }

    /// One of the passkeys under the field, picked: the Mac's sheet for it
    /// alone, and the page's waiting request answered with what it gives.
    func sign(in web: WKWebView, with id: Data) {
        let key = ObjectIdentifier(web)
        guard FormRelay.passkeysOffered, let waiting = conditional[key], waiting.web === web,
              waiting.offered.contains(where: { $0.id == id }),
              waiting.origin == Passkeys.origin(of: web.url),
              Store.testing || Passkeys.isInFront(web.window)
        else { return }
        conditional[key] = nil
        Passkeys.changed(web)
        Passkeys.asked += 1
        Passkeys.last = ["kind": "get", "rp": waiting.rp, "origin": waiting.origin, "requests": 1, "conditional": true]
        Passkeys.log.notice("picked under the field for \(waiting.rp, privacy: .private)")
        if Store.testing {
            var reply = Passkeys.rehearsal("get", rp: waiting.rp, origin: waiting.origin, challenge: waiting.clientData.challenge)
            if waiting.body["prf"] is [String: Any] {
                reply["prf"] = Passkeys.prfReply(enabled: nil, first: SymmetricKey(data: SHA256.hash(data: Data("rehearsal".utf8))),
                                                 second: nil, for: Passkeys.pageKey(waiting.body))
            }
            return waiting.answer(reply)
        }
        let request = ASAuthorizationPlatformPublicKeyCredentialProvider(relyingPartyIdentifier: waiting.rp)
            .createCredentialAssertionRequest(clientData: waiting.clientData)
        request.allowedCredentials = [ASAuthorizationPlatformPublicKeyCredentialDescriptor(credentialID: id)]
        request.userVerificationPreference = Passkeys.verification(waiting.body["userVerification"])
        if #available(macOS 15.0, *) { request.prf = Passkeys.prfAssertion(waiting.body["prf"], allowed: [id]) }
        Passkeys.ensure { [weak self] in
            guard let self else { return }
            self.begin([request], token: waiting.token, in: web.window, answer: waiting.answer)
            self.prfKey = Passkeys.pageKey(waiting.body)
        }
    }

    /// `delegated`: the frame was found let ask by the page (see lineage),
    /// and the request goes through every other check again, as it was.
    func perform(_ body: [String: Any], from caller: Caller, delegated: Bool = false, answer: @escaping ([String: Any]) -> Void) {
        // Switched off in Settings: what reaches here came through an
        // extension's page script, which the patch runs ahead of whatever the
        // setting — the site hears no, as it would from a browser without them.
        //
        // Off means no passkeys from the Mac, iCloud or a phone. A security
        // key isn't one of those: a request only a key can answer (see
        // forSecurityKey) still goes ahead, offered the key alone.
        let kind = body["kind"] as? String ?? ""
        let keysOnly = !FormRelay.passkeysOffered
        if keysOnly {
            // One from under the field is never refused: it waits.
            if kind == "get", body["conditional"] as? Bool == true { return answer(Passkeys.failure("Wait", "")) }
            guard Passkeys.securityKeysPossible, Passkeys.forSecurityKey(body) else {
                return refuse(answer, "NotAllowedError", "The operation either timed out or was not allowed.")
            }
        }
        let scheme = caller.origin.protocol.lowercased()
        let host = caller.origin.host.lowercased()
        let local = host == "localhost" || host.hasSuffix(".localhost") || host == "127.0.0.1" || host == "::1"
        guard !host.isEmpty, scheme == "https" || (scheme == "http" && local) else {
            return refuse(answer, "NotAllowedError", "Passkeys need a secure page.")
        }
        // From under the field: nothing comes up until you pick, so a page
        // still loading, or behind, may ask. Its own page only — a frame's
        // request waits, offered nothing, as does any with no view to hang on.
        let underField = kind == "get" && body["conditional"] as? Bool == true
        if underField, !caller.mainFrame || caller.web == nil {
            return answer(Passkeys.failure("Wait", ""))
        }
        // The page in front of you only: a tab behind, a window behind, or
        // Search itself behind doesn't get to bring up the Mac's sheet over
        // what you're looking at. A test run is always behind.
        // An agent's page is never in front: it is laid out off every screen
        // (PageRoom). Right after the agent's own click or key in it, its
        // request comes up in the window the agent works in (see forAgent).
        let agent = underField ? nil : caller.web.flatMap { Passkeys.forAgent($0, origin: caller.origin) }
        guard underField || Store.testing || agent != nil || Passkeys.isInFront(caller.window) else {
            return refuse(answer, "NotAllowedError", "The document is not focused.")
        }
        // A frame from another site can't ask on the page's behalf. One of
        // the page's own site can, as in Safari: Apple's sign-in is a frame
        // from idmsa.apple.com in account.apple.com (or appleid.apple.com,
        // for Sign in with Apple), and it was refused here, so the page
        // said the browser needed updating (#679).
        let page = caller.page
        let pageHost = page?.host()?.lowercased()
        let suffix = Passkeys.publicSuffix.map { test in { (name: String) in test(name as CFString) } }
        let sameSite = pageHost.map { Registrable.sameSite($0, host, isSuffix: suffix) } ?? false
        let port = caller.origin.port
        let origin = "\(scheme)://\(host.contains(":") ? "[\(host)]" : host)" + (port == 0 ? "" : ":\(port)")
        guard caller.mainFrame || (sameSite && page?.scheme?.lowercased() == scheme) || delegated else {
            let refused = "Passkeys can't be asked for from another site's frame."
            // Unless the page lets that frame ask, as Safari and Chrome do:
            // Meta's sign-in is a frame from accounts.meta.com in
            // business.facebook.com, with allow="publickey-credentials-get"
            // on it (#375). Only for a request you clicked for in the frame,
            // and only once every frame between it and the page has been
            // heard to let it (see lineage); the relying party is still the
            // frame's own, checked below.
            let tab = caller.web.flatMap { PopupGestureRelay.tab(for: $0) }
            let frame = PopupGesture.originKey(scheme: caller.origin.protocol, host: caller.origin.host, port: port)
            let clicked = tab?.popupGesture.recent(in: frame) ?? false
            guard let feature = Passkeys.delegable(body, clicked: clicked), let web = caller.web,
                  let top = page.flatMap({ Passkeys.origin(text: $0.absoluteString) }),
                  let mine = Passkeys.origin(scheme: scheme, host: host, port: port)
            else { return refuse(answer, "NotAllowedError", refused) }
            // The bridge asks the frame's parent only when told to, so a
            // page whose frames never need it never hears of it.
            guard let word = body["ancestry"] as? String else { return answer(Passkeys.failure("Ancestry", "")) }
            return lineage(word, in: web) { [weak self] chain in
                guard let self else { return }
                guard Passkeys.delegated(feature, to: mine, through: chain, page: top) else {
                    return self.refuse(answer, "NotAllowedError", refused)
                }
                self.perform(body, from: caller, delegated: true, answer: answer)
            }
        }
        // The page's own request comes from the page the tab has open. The
        // frame and its origin are what the page's process says they are;
        // the committed address is this side's own.
        guard !caller.mainFrame || Passkeys.isPage(scheme: scheme, host: host, port: caller.origin.port, of: page) else {
            return refuse(answer, "NotAllowedError", "The operation either timed out or was not allowed.")
        }
        let named = kind == "create" ? (body["rp"] as? [String: Any])?["id"] as? String : body["rpId"] as? String
        let rp = (named.flatMap { $0.isEmpty ? nil : $0 } ?? host).lowercased()
        guard Passkeys.fits(rp, host) else {
            return refuse(answer, "SecurityError", "The relying party ID is not a registrable domain suffix of, nor equal to the current domain.")
        }
        guard let challenge = Passkeys.data(body["challenge"]), !challenge.isEmpty else {
            return refuse(answer, "TypeError", "A challenge is required.")
        }
        var clientData = ASPublicKeyCredentialClientData(challenge: challenge, origin: origin)
        // From a frame, the page it is in is named too, as the standard has
        // it, so the site can tell (Safari's clientDataJSON does the same).
        var top = ""
        if !caller.mainFrame, let page, let pageScheme = page.scheme?.lowercased(), let pageHost {
            top = "\(pageScheme)://\(pageHost.contains(":") ? "[\(pageHost)]" : pageHost)" + (page.port.map { ":\($0)" } ?? "")
            if top != origin {
                clientData.topOrigin = top
                clientData.crossOrigin = .crossOrigin
            }
        }

        if underField, let web = caller.web {
            return wait(body, rp: rp, origin: origin, clientData: clientData, in: web, answer: answer)
        }
        // A request of the page's own, with a sheet: the one waiting under
        // the field is over, as in any browser.
        if let web = caller.web, caller.mainFrame, let waiting = conditional.removeValue(forKey: ObjectIdentifier(web)) {
            waiting.answer(Passkeys.failure("NotAllowedError", "A newer request took its place."))
            Passkeys.changed(web)
        }

        var requests: [ASAuthorizationRequest]
        switch kind {
        case "get":
            requests = assertion(body, rp: rp, clientData: clientData)
        case "create":
            guard let made = registration(body, rp: rp, clientData: clientData) else {
                return refuse(answer, "TypeError", "The request names no user, or one too long.")
            }
            requests = made
        default:
            return refuse(answer, "NotSupportedError", "Not a passkey request.")
        }
        if keysOnly {
            requests = requests.filter {
                $0 is ASAuthorizationSecurityKeyPublicKeyCredentialAssertionRequest
                    || $0 is ASAuthorizationSecurityKeyPublicKeyCredentialRegistrationRequest
            }
        }
        guard !requests.isEmpty else {
            return refuse(answer, "NotSupportedError", "No authenticator here can make that kind of key.")
        }

        Passkeys.asked += 1
        Passkeys.last = ["kind": kind, "rp": rp, "origin": origin, "requests": requests.count, "keysOnly": keysOnly,
                         "topOrigin": clientData.topOrigin ?? "", "crossOrigin": clientData.crossOrigin == .crossOrigin]
        Passkeys.log.notice("\(kind, privacy: .public) for \(rp, privacy: .private) from \(origin, privacy: .private)")
        // A test run never shows the sheet: it would open on the screen of
        // whoever is working beside it. It gets a credential made up on the
        // spot instead, so the checks above and the page's side are still
        // what they are for real.
        if Store.testing {
            var reply = Passkeys.rehearsal(kind, rp: rp, origin: origin, challenge: challenge, key: keysOnly)
            if body["prf"] is [String: Any] {
                // Made-up output, sealed the way a real one is, so the page's
                // side of it is what it is for real.
                reply["prf"] = Passkeys.prfReply(enabled: kind == "create" ? true : nil,
                                                 first: SymmetricKey(data: SHA256.hash(data: Data("rehearsal".utf8))),
                                                 second: nil, for: Passkeys.pageKey(body))
            }
            return answer(reply)
        }

        let token = body["token"] as? String
        let start = { [weak self] in
            guard let self else { return }
            if let token, token == self.withdrawn {
                self.withdrawn = nil
                return answer(Passkeys.failure("AbortError", "The operation was aborted."))
            }
            if let agent {
                // The sheet asks you, over the agent's window, brought
                // forward so the sheet isn't left behind whatever you were in.
                NSApp.activate()
                agent.window?.makeKeyAndOrderFront(nil)
            }
            self.begin(requests, token: token, in: agent.map { $0.window } ?? caller.window, answer: answer)
            self.prfKey = Passkeys.pageKey(body)
        }
        // macOS's question is about the Mac's own passkeys, not a key's.
        if keysOnly { start() } else { Passkeys.ensure(start) }
    }

    /// A request from a page of an agent's own (headless, or live as you),
    /// let through where it is checked for being in front: only from a page
    /// of an agent still allowed, and only right after its own click or key
    /// in that very frame — a page asking on its own as it loads gets no
    /// sheet. Nothing signs in without you: the Mac's sheet asks every time,
    /// with Touch ID or your password, in the window the agent works in.
    /// `window` is nil while that window is closed; the sheet then finds one.
    struct ForAgent { let window: NSWindow? }

    static func forAgent(_ web: WKWebView, origin: WKSecurityOrigin) -> ForAgent? {
        guard let tab = PopupGestureRelay.tab(for: web), tab.agent,
              let frame = PopupGesture.originKey(scheme: origin.protocol, host: origin.host, port: origin.port),
              tab.popupGesture.recent(in: frame)
        else { return nil }
        let found = AgentControl.shared.passkeyWindow(for: tab)
        return found.allowed ? ForAgent(window: found.window) : nil
    }

    /// With passkeys off, whether a security key can still be asked for: in
    /// a build that can reach one (Apple's browser entitlement; a test run
    /// rehearses instead), on a macOS that has the key's own request for
    /// browsers (14.4).
    static var securityKeysPossible: Bool {
        guard #available(macOS 14.4, *) else { return false }
        return Store.testing || Preferences.entitledToPasskeys
    }

    /// A request only a security key answers: a sign-in whose list of keys
    /// names one over USB, NFC or Bluetooth (a second step after the
    /// password, mostly), or a key to be made on one (cross-platform). Never
    /// one from under the name field, and never a sign-in naming no key —
    /// with passkeys off, those go on to the password at once, as before.
    static func forSecurityKey(_ body: [String: Any]) -> Bool {
        switch body["kind"] as? String {
        case "get":
            guard body["conditional"] as? Bool != true else { return false }
            return (body["allowCredentials"] as? [[String: Any]] ?? []).contains { item in
                (item["transports"] as? [String] ?? []).contains { ["usb", "nfc", "ble"].contains($0) }
            }
        case "create":
            return body["authenticatorAttachment"] as? String == "cross-platform"
        default:
            return false
        }
    }

    /// The window in front of you: the one with the keys, in the app in
    /// front or in a small window over that app (StayBehind).
    private static func isInFront(_ window: NSWindow?) -> Bool {
        guard let window, window.isKeyWindow else { return false }
        return NSApp.isActive || LittleWindow.owning(window)?.staysBehind == true
    }

    private func begin(_ requests: [ASAuthorizationRequest], token: String?, in window: NSWindow?, answer: @escaping ([String: Any]) -> Void) {
        // The Mac's sheet takes keys, which it has only over the app in front.
        if let little = LittleWindow.owning(window), little.needsFront { little.takeFront() }
        if let running = controller {
            let previous = self.answer
            clear()
            running.cancel()
            previous?(Passkeys.failure("NotAllowedError", "A newer request took its place."))
        }
        let controller = ASAuthorizationController(authorizationRequests: requests)
        controller.delegate = self
        controller.presentationContextProvider = self
        self.controller = controller
        self.token = token
        self.answer = answer
        self.anchor = window
        controller.performRequests()
    }

    // MARK: - requests

    private func assertion(_ body: [String: Any], rp: String, clientData: ASPublicKeyCredentialClientData) -> [ASAuthorizationRequest] {
        let allowed = Passkeys.descriptors(body["allowCredentials"])
        let verification = Passkeys.verification(body["userVerification"])
        let platform = ASAuthorizationPlatformPublicKeyCredentialProvider(relyingPartyIdentifier: rp)
            .createCredentialAssertionRequest(clientData: clientData)
        platform.allowedCredentials = allowed.map { ASAuthorizationPlatformPublicKeyCredentialDescriptor(credentialID: $0.id) }
        platform.userVerificationPreference = verification
        if #available(macOS 15.0, *) { platform.prf = Passkeys.prfAssertion(body["prf"], allowed: Set(allowed.map(\.id))) }
        var requests: [ASAuthorizationRequest] = [platform]
        if #available(macOS 14.4, *) {
            let key = ASAuthorizationSecurityKeyPublicKeyCredentialProvider(relyingPartyIdentifier: rp)
                .createCredentialAssertionRequest(clientData: clientData)
            key.allowedCredentials = allowed.map {
                ASAuthorizationSecurityKeyPublicKeyCredentialDescriptor(credentialID: $0.id, transports: $0.transports)
            }
            key.userVerificationPreference = verification
            requests.append(key)
        }
        return requests
    }

    private func registration(_ body: [String: Any], rp: String, clientData: ASPublicKeyCredentialClientData) -> [ASAuthorizationRequest]? {
        guard let user = body["user"] as? [String: Any],
              let userID = Passkeys.data(user["id"]), (1...64).contains(userID.count),
              let name = user["name"] as? String
        else { return nil }
        let display = (user["displayName"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? name
        let verification = Passkeys.verification(body["userVerification"])
        let attestation = Passkeys.attestation(body["attestation"], platform: false)
        let excluded = Passkeys.descriptors(body["excludeCredentials"])
        let attachment = body["authenticatorAttachment"] as? String
        // No list means ES256 or RS256, as the standard has it.
        let algorithms = (body["algorithms"] as? [Int]).flatMap { $0.isEmpty ? nil : $0 } ?? [-7, -257]
        var requests: [ASAuthorizationRequest] = []

        // A passkey from the Mac is always ES256: offered only to a site that takes it.
        if attachment != "cross-platform", algorithms.contains(-7) {
            let platform = ASAuthorizationPlatformPublicKeyCredentialProvider(relyingPartyIdentifier: rp)
                .createCredentialRegistrationRequest(clientData: clientData, name: name, userID: userID)
            platform.displayName = display
            platform.userVerificationPreference = verification
            platform.attestationPreference = Passkeys.attestation(body["attestation"], platform: true)
            if #available(macOS 14.4, *) {
                platform.excludedCredentials = excluded.map { ASAuthorizationPlatformPublicKeyCredentialDescriptor(credentialID: $0.id) }
            }
            if #available(macOS 15.0, *), let prf = body["prf"] as? [String: Any] {
                platform.prf = Passkeys.prfValues(prf["eval"]).map { .inputValues($0) } ?? .checkForSupport
            }
            requests.append(platform)
        }
        if attachment != "platform", #available(macOS 14.4, *) {
            let key = ASAuthorizationSecurityKeyPublicKeyCredentialProvider(relyingPartyIdentifier: rp)
                .createCredentialRegistrationRequest(clientData: clientData, displayName: display, name: name, userID: userID)
            key.credentialParameters = algorithms.map {
                ASAuthorizationPublicKeyCredentialParameters(algorithm: ASCOSEAlgorithmIdentifier(rawValue: $0))
            }
            key.userVerificationPreference = verification
            key.attestationPreference = attestation
            switch body["residentKey"] as? String {
            case "required": key.residentKeyPreference = .required
            case "preferred": key.residentKeyPreference = .preferred
            default: key.residentKeyPreference = .discouraged
            }
            key.excludedCredentials = excluded.map {
                ASAuthorizationSecurityKeyPublicKeyCredentialDescriptor(credentialID: $0.id, transports: $0.transports)
            }
            requests.append(key)
        }
        return requests
    }

    // MARK: - keys derived from a passkey

    /// Whether this Mac can derive keys from a passkey at all: the PRF
    /// extension, which sites use to encrypt data only your passkey opens.
    static var prfAvailable: Bool {
        if #available(macOS 15.0, *) { return true }
        return false
    }

    /// The page's `prf.eval` and `prf.evalByCredential`, as AuthenticationServices
    /// takes them. The salts go through untouched: macOS hashes them as the
    /// standard says, the way it does for Safari.
    @available(macOS 15.0, *)
    private static func prfAssertion(_ value: Any?, allowed: Set<Data>) -> ASAuthorizationPublicKeyCredentialPRFAssertionInput? {
        guard let prf = value as? [String: Any] else { return nil }
        var byCredential: [Data: ASAuthorizationPublicKeyCredentialPRFAssertionInput.InputValues] = [:]
        // Salts for a passkey the request doesn't allow are for nobody: the
        // page's script refuses them, and they are left out here too.
        for (id, values) in prf["byCredential"] as? [String: Any] ?? [:] {
            if let id = data(id), allowed.contains(id), let values = prfValues(values) { byCredential[id] = values }
        }
        if let values = prfValues(prf["eval"]) {
            return .inputValues(values, perCredentialInputValues: byCredential.isEmpty ? nil : byCredential)
        }
        return byCredential.isEmpty ? nil : .perCredentialInputValues(byCredential)
    }

    @available(macOS 15.0, *)
    private static func prfValues(_ value: Any?) -> ASAuthorizationPublicKeyCredentialPRFAssertionInput.InputValues? {
        guard let values = value as? [String: Any], let first = data(values["first"]) else { return nil }
        return .saltInput1(first, saltInput2: data(values["second"]))
    }

    /// The one-time public key the page's script made for this request.
    static func pageKey(_ body: [String: Any]) -> P256.KeyAgreement.PublicKey? {
        (body["prfKey"] as? String).flatMap(data).flatMap { try? P256.KeyAgreement.PublicKey(x963Representation: $0) }
    }

    /// What the passkey derived, for the page: `enabled` only answers a
    /// registration. The results are keys only the page's own call may see,
    /// and the way back to it is an event any script on the page can listen
    /// to: so they go sealed, for the one-time key the call made and kept to
    /// itself (ECDH P-256, HKDF-SHA256, AES-GCM). Without that key, none go.
    static func prfReply(enabled: Bool?, first: SymmetricKey?, second: SymmetricKey?, for page: P256.KeyAgreement.PublicKey?) -> [String: Any] {
        var reply: [String: Any] = [:]
        if let enabled { reply["enabled"] = enabled }
        guard let first, let page else { return reply }
        var results = ["first": text(first.withUnsafeBytes { Data($0) })]
        if let second { results["second"] = text(second.withUnsafeBytes { Data($0) }) }
        let mine = P256.KeyAgreement.PrivateKey()
        guard let shared = try? mine.sharedSecretFromKeyAgreement(with: page),
              let plain = try? JSONSerialization.data(withJSONObject: results)
        else { return reply }
        let key = shared.hkdfDerivedSymmetricKey(using: SHA256.self, salt: Data(), sharedInfo: Data("search-prf".utf8), outputByteCount: 32)
        guard let box = try? AES.GCM.seal(plain, using: key).combined else { return reply }
        reply["sealed"] = ["key": text(mine.publicKey.x963Representation), "box": text(box)]
        return reply
    }

    // MARK: - answers

    private func finish(_ value: [String: Any]) {
        let answer = self.answer
        clear()
        answer?(value)
    }

    private func clear() {
        controller = nil
        token = nil
        answer = nil
        prfKey = nil
    }

    private func refuse(_ answer: ([String: Any]) -> Void, _ name: String, _ message: String) {
        Passkeys.log.notice("refused: \(message, privacy: .public)")
        answer(Passkeys.failure(name, message))
    }

    private static func failure(_ name: String, _ message: String) -> [String: Any] {
        ["error": name, "message": message]
    }

    static func assertionReply(id: Data, clientData: Data, authenticatorData: Data, signature: Data, user: Data?, attachment: String) -> [String: Any] {
        [
            "kind": "get", "id": text(id), "clientDataJSON": text(clientData),
            "authenticatorData": text(authenticatorData), "signature": text(signature),
            "userHandle": user.map(text) ?? NSNull(), "attachment": attachment,
        ]
    }

    static func registrationReply(id: Data, clientData: Data, attestation: Data, transports: [String], attachment: String) -> [String: Any] {
        var reply: [String: Any] = [
            "kind": "create", "id": text(id), "clientDataJSON": text(clientData),
            "attestationObject": text(attestation), "transports": transports, "attachment": attachment,
        ]
        if let data = authenticatorData(inAttestation: attestation) {
            reply["authenticatorData"] = text(data)
            if let key = publicKey(inAuthenticatorData: data) {
                reply["publicKeyAlgorithm"] = key.algorithm
                if let der = key.der { reply["publicKey"] = text(der) }
            }
        }
        return reply
    }

    static let rehearsalID = Data((0..<16).map { UInt8($0) })

    /// For a test run: a credential in the shape the sheet gives, made up
    /// from the request — a P-256 key and all, with nothing signed.
    private static func rehearsal(_ kind: String, rp: String, origin: String, challenge: Data, key: Bool = false) -> [String: Any] {
        let client = Data(#"{"type":"webauthn.\#(kind)","challenge":"\#(text(challenge))","origin":"\#(origin)","crossOrigin":false}"#.utf8)
        let id = rehearsalID
        // Where the relying party's hash would be, then the flags and the count.
        var auth = Data(count: 32) + Data([kind == "get" ? 0x05 : 0x45]) + Data(count: 4)
        guard kind == "create" else {
            return assertionReply(id: id, clientData: client, authenticatorData: auth, signature: Data([0x30, 0]), user: Data("user".utf8),
                                  attachment: key ? "cross-platform" : "platform")
        }
        auth += Data(count: 16) + Data([0, UInt8(id.count)]) + id
        auth += Data([0xA5, 0x01, 0x02, 0x03, 0x26, 0x20, 0x01, 0x21, 0x58, 0x20]) + Data(repeating: 1, count: 32)
        auth += Data([0x22, 0x58, 0x20]) + Data(repeating: 2, count: 32)
        var object = Data([0xA3, 0x63]) + Data("fmt".utf8) + Data([0x64]) + Data("none".utf8)
        object += Data([0x67]) + Data("attStmt".utf8) + Data([0xA0])
        object += Data([0x68]) + Data("authData".utf8) + Data([0x59, UInt8(auth.count >> 8), UInt8(auth.count & 0xFF)]) + auth
        return registrationReply(id: id, clientData: client, attestation: object, transports: key ? ["usb"] : ["hybrid", "internal"],
                                 attachment: key ? "cross-platform" : "platform")
    }

    // MARK: - checks

    /// The relying party is the page's own host, or a domain above it that is
    /// still a site of its own: never another site, never an address, and
    /// never a suffix anyone can register under — com, co.uk, github.io.
    static func fits(_ rp: String, _ host: String) -> Bool {
        if rp == host { return true }
        let address = host.contains(":") || host.allSatisfy { $0.isNumber || $0 == "." }
        guard !address, host.hasSuffix("." + rp), rp.contains("."), let suffix = publicSuffix else { return false }
        return !suffix(rp as CFString)
    }

    /// Whether an origin is the page's own: the same scheme, host and port,
    /// a port left out being the scheme's own (an origin's 0, a URL's nil).
    nonisolated static func isPage(scheme: String, host: String, port: Int, of page: URL?) -> Bool {
        guard let page, let pageScheme = page.scheme?.lowercased(), let pageHost = page.host()?.lowercased() else { return false }
        let bare = { (name: String) in name.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]")) }
        let standard = pageScheme == "https" ? 443 : pageScheme == "http" ? 80 : 0
        return pageScheme == scheme.lowercased() && bare(pageHost) == bare(host)
            && (page.port ?? standard) == (port == 0 ? standard : port)
    }

    /// The address of the page a view shows, once it is that page's: a
    /// tab's committed address. WKWebView.url moves as soon as a navigation
    /// starts, while the page before and its frames can still ask; one that
    /// belongs to no tab keeps its own url.
    @MainActor static func committed(_ web: WKWebView?) -> URL? {
        guard let web else { return nil }
        if let tab = PopupGestureRelay.tab(for: web) { return tab.committed }
        return web.url
    }

    /// WebKit's own test for a public suffix, from the list macOS keeps.
    /// Private to CFNetwork: without it, a page's own host is the only
    /// relying party it gets.
    nonisolated static let publicSuffix: (@convention(c) (CFString) -> Bool)? = {
        guard let symbol = dlsym(dlopen("/System/Library/Frameworks/CFNetwork.framework/CFNetwork", RTLD_NOW), "_CFHostIsDomainTopLevel")
        else { return nil }
        return unsafeBitCast(symbol, to: (@convention(c) (CFString) -> Bool).self)
    }()

    // MARK: - a frame the page lets ask

    // A frame of another site may ask when the page delegates the feature to
    // it, as Permissions Policy has it: allow="publickey-credentials-get" on
    // the element it sits in (publickey-credentials-create to make one), and
    // so on for every frame between it and the page.
    //
    // WebKit evaluates that policy, but tells nobody: no document.featurePolicy,
    // nothing on WKFrameInfo, and its own check runs only inside a native
    // get(), which here would go on to the platform. So the parent is asked.
    // The frame's bridge, in Search's world, posts a word only it knows to
    // window.parent; the parent's bridge finds the element whose contentWindow
    // is the message's source and says what its allow and src are. Neither
    // the source nor the origin on the message is the page's to set, so the
    // parent's own scripts can't speak for a frame other than the one asking;
    // what they can do — change the attribute, pass the word on — is the
    // parent's to decide anyway, since it alone delegates.
    //
    // What this does not read: a Permissions-Policy header, and the attribute
    // as it was when the frame loaded rather than now.

    /// What a frame's parent said of the element the frame sits in.
    struct Container: Equatable {
        /// The parent's origin, as WebKit reports the frame that said it.
        let parent: String
        /// Whether the parent is the tab's page itself.
        let parentIsPage: Bool
        /// The origin of the frame in it, as WebKit stamped its message.
        let child: String
        /// The element's allow attribute, as it reads.
        let allow: String
        /// The element's src, resolved; nil without one.
        let src: String?
        let srcdoc: Bool
        /// The word the parent sent on to its own parent, when it is a frame.
        let next: String?
    }

    /// The feature a frame of another site needs delegated to it for this
    /// request; nil when no delegation lets it ask: from under a field, with
    /// no click or key in the frame behind it (transient activation, as
    /// browsers require of a cross-origin frame), or not a passkey request.
    ///
    /// `clicked` is Search's own record of a real press in the frame, from
    /// trusted events in its world (PopupGesture), not the page's
    /// navigator.userActivation: in Search that is gone again as soon as
    /// the press has been handled, so a sign-in a script starts from the
    /// click never sees it.
    nonisolated static func delegable(_ body: [String: Any], clicked: Bool) -> String? {
        guard clicked, body["conditional"] as? Bool != true else { return nil }
        switch body["kind"] as? String {
        case "get": return "publickey-credentials-get"
        case "create": return "publickey-credentials-create"
        default: return nil
        }
    }

    /// Whether every frame from the page down to this one was let ask by its
    /// parent: each link allows the next, the last is the page's own, and
    /// none is missing.
    nonisolated static func delegated(_ feature: String, to origin: String, through chain: [Container], page: String) -> Bool {
        guard !chain.isEmpty, chain.count <= 8 else { return false }
        var child = origin
        for (index, link) in chain.enumerated() {
            let last = index == chain.count - 1
            guard link.child == child, link.parentIsPage == last, allows(feature, link) else { return false }
            if last { return link.parent == page }
            child = link.parent
        }
        return false
    }

    /// Whether an element lets `feature` reach the frame in it: its allow
    /// attribute, read as Permissions Policy reads one (the first directive
    /// naming the feature; an empty list meaning 'src'), or else the
    /// default for passkeys, the parent's own origin alone.
    nonisolated static func allows(_ feature: String, _ container: Container) -> Bool {
        let space: (Character) -> Bool = { $0 == " " || $0 == "\t" || $0 == "\n" || $0 == "\r" || $0 == "\u{0C}" }
        for directive in container.allow.split(separator: ";") {
            let tokens = directive.split(whereSeparator: space).map(String.init)
            guard tokens.first == feature else { continue }
            let list = tokens.count == 1 ? ["'src'"] : Array(tokens.dropFirst())
            return list.contains { matches($0, container) }
        }
        return container.child == container.parent
    }

    private nonisolated static func matches(_ token: String, _ container: Container) -> Bool {
        switch token.lowercased() {
        case "*": return true
        case "'none'": return false
        case "'self'": return container.child == container.parent
        case "'src'": return container.child == declared(container)
        default: return origin(text: token) == container.child
        }
    }

    /// The origin the element names for the frame in it: its src's, its
    /// parent's for srcdoc or no src at all, none for one with no host.
    private nonisolated static func declared(_ container: Container) -> String? {
        guard !container.srcdoc, let src = container.src, URL(string: src) != nil else { return container.parent }
        return origin(text: src)
    }

    /// "scheme://host[:port]", the port left out when it is the scheme's
    /// own, for http and https; nil for anything else, an opaque origin too.
    nonisolated static func origin(text: String) -> String? {
        guard let url = URL(string: text), let host = url.host(percentEncoded: false), !host.isEmpty else { return nil }
        return origin(scheme: url.scheme ?? "", host: host, port: url.port ?? 0)
    }

    nonisolated static func origin(scheme: String, host: String, port: Int) -> String? {
        let scheme = scheme.lowercased()
        let standard = scheme == "https" ? 443 : scheme == "http" ? 80 : nil
        guard let standard else { return nil }
        let bare = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        let named = bare.contains(":") ? "[\(bare)]" : bare
        return "\(scheme)://\(named)" + (port == 0 || port == standard ? "" : ":\(port)")
    }

    /// What frames' parents have said, by the word each was asked with:
    /// nil when two said it, so that neither is believed.
    private struct Heard {
        let web: ObjectIdentifier
        let link: Container?
        let at: Date
    }

    private var said: [String: Heard] = [:]
    private var listening: [(word: String, web: ObjectIdentifier, done: ([Container]) -> Void)] = []

    /// A parent's word on the element one of its frames sits in.
    func heard(_ body: [String: Any], from frame: WKFrameInfo, in web: WKWebView?) {
        let parent = frame.securityOrigin
        guard let web, let word = body["token"] as? String, Passkeys.isWord(word),
              let child = (body["child"] as? String).flatMap(Passkeys.origin(text:)),
              let origin = Passkeys.origin(scheme: parent.protocol, host: parent.host, port: parent.port)
        else { return }
        let link = Container(
            parent: origin, parentIsPage: frame.isMainFrame, child: child,
            allow: String((body["allow"] as? String ?? "").prefix(4096)),
            src: (body["src"] as? String).map { String($0.prefix(4096)) },
            srcdoc: body["srcdoc"] as? Bool == true,
            next: (body["next"] as? String).flatMap { Passkeys.isWord($0) ? $0 : nil }
        )
        let now = Date()
        said = said.filter { now.timeIntervalSince($0.value.at) < 10 }
        if said.count >= 64, let oldest = said.min(by: { $0.value.at < $1.value.at })?.key { said[oldest] = nil }
        said[word] = Heard(web: ObjectIdentifier(web), link: said[word] == nil ? link : nil, at: now)
        for listener in listening {
            guard let chain = chain(from: listener.word, in: listener.web) else { continue }
            listening.removeAll { $0.word == listener.word }
            listener.done(chain)
        }
    }

    nonisolated static func isWord(_ text: String) -> Bool {
        text.utf8.count == 32 && text.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    /// The links from a frame up to its page, as said so far: nil while one
    /// is still to come, none at all for one said twice or in another tab.
    private func chain(from word: String, in web: ObjectIdentifier) -> [Container]? {
        var links: [Container] = []
        var next: String? = word
        while let word = next, links.count <= 8 {
            guard let heard = said[word] else { return nil }
            guard heard.web == web, let link = heard.link else { return [] }
            links.append(link)
            if link.parentIsPage { return links }
            guard let up = link.next else { return [] }
            next = up
        }
        return links
    }

    /// The chain for a request, once every parent up to the page has said
    /// its part; what there is after a moment and a half if one never does.
    private func lineage(_ word: String, in web: WKWebView, _ done: @escaping ([Container]) -> Void) {
        let key = ObjectIdentifier(web)
        guard Passkeys.isWord(word) else { return done([]) }
        if let chain = chain(from: word, in: key) { return done(chain) }
        listening.append((word, key, done))
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(1500))
            guard let self, let index = self.listening.firstIndex(where: { $0.word == word }) else { return }
            self.listening.remove(at: index).done([])
        }
    }

    // MARK: - bytes

    static func data(_ value: Any?) -> Data? {
        guard var text = value as? String else { return nil }
        text = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while text.count % 4 != 0 { text += "=" }
        return Data(base64Encoded: text)
    }

    static func text(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    fileprivate static func descriptors(_ value: Any?) -> [(id: Data, transports: [ASAuthorizationSecurityKeyPublicKeyCredentialDescriptor.Transport])] {
        (value as? [[String: Any]] ?? []).compactMap { item in
            guard let id = data(item["id"]) else { return nil }
            let named = (item["transports"] as? [String] ?? []).compactMap { name -> ASAuthorizationSecurityKeyPublicKeyCredentialDescriptor.Transport? in
                switch name {
                case "usb": return .usb
                case "nfc": return .nfc
                case "ble": return .bluetooth
                default: return nil
                }
            }
            return (id, named.isEmpty ? ASAuthorizationSecurityKeyPublicKeyCredentialDescriptor.Transport.allSupported : named)
        }
    }

    fileprivate static func verification(_ value: Any?) -> ASAuthorizationPublicKeyCredentialUserVerificationPreference {
        switch value as? String {
        case "required": return .required
        case "discouraged": return .discouraged
        default: return .preferred
        }
    }

    /// The attestation a site asks for. A passkey from the Mac (`platform`)
    /// has none to give: asked for any, macOS refused the whole request
    /// ("Passkeys do not support attestation", AuthorizationError 1004)
    /// and no window came up. Asked for none instead, as Safari does; a
    /// security key is still asked for what the site wants.
    static func attestation(_ value: Any?, platform: Bool) -> ASAuthorizationPublicKeyCredentialAttestationKind {
        if platform { return .none }
        switch value as? String {
        case "direct": return .direct
        case "indirect": return .indirect
        case "enterprise": return .enterprise
        default: return .none
        }
    }

    /// The authenticator data inside an attestation object — a CBOR map with
    /// it under "authData" — for the pages that ask for it directly.
    static func authenticatorData(inAttestation object: Data) -> Data? {
        var reader = CBOR(bytes: [UInt8](object))
        guard let pairs = reader.mapCount() else { return nil }
        for _ in 0..<pairs {
            guard let key = reader.text() else { return nil }
            if key == "authData" { return reader.blob().map { Data($0) } }
            guard reader.skip() else { return nil }
        }
        return nil
    }

    /// The new credential's public key, from its authenticator data: the
    /// algorithm, and the key as getPublicKey() hands it over — DER, for the
    /// two kinds passkeys and security keys make, P-256 and Ed25519. For any
    /// other the site reads it out of the attestation object itself.
    static func publicKey(inAuthenticatorData data: Data) -> (algorithm: Int, der: Data?)? {
        let bytes = [UInt8](data)
        // The relying party's hash, the flags — with a credential in it — the
        // count, the model's ID, and the credential ID's length.
        guard bytes.count > 55, bytes[32] & 0x40 != 0 else { return nil }
        let start = 55 + (Int(bytes[53]) << 8 | Int(bytes[54]))
        guard start < bytes.count else { return nil }
        var reader = CBOR(bytes: Array(bytes[start...]))
        guard let pairs = reader.mapCount() else { return nil }
        var fields: [Int: Any] = [:]
        for _ in 0..<pairs {
            guard let key = reader.int() else { return nil }
            switch reader.major {
            case 0, 1: fields[key] = reader.int()
            case 2: fields[key] = reader.blob()
            default: guard reader.skip() else { return nil }
            }
        }
        guard let algorithm = fields[3] as? Int else { return nil }
        let x = fields[-2] as? [UInt8]
        switch (fields[1] as? Int, fields[-1] as? Int) {
        case (2, 1):
            guard let x, x.count == 32, let y = fields[-3] as? [UInt8], y.count == 32 else { return (algorithm, nil) }
            let head: [UInt8] = [
                0x30, 0x59, 0x30, 0x13, 0x06, 0x07, 0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x02, 0x01,
                0x06, 0x08, 0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x03, 0x01, 0x07, 0x03, 0x42, 0x00, 0x04,
            ]
            return (algorithm, Data(head + x + y))
        case (1, 6):
            guard let x, x.count == 32 else { return (algorithm, nil) }
            return (algorithm, Data([0x30, 0x2A, 0x30, 0x05, 0x06, 0x03, 0x2B, 0x65, 0x70, 0x03, 0x21, 0x00] + x))
        default:
            return (algorithm, nil)
        }
    }
}

extension Passkeys: ASAuthorizationControllerDelegate, ASAuthorizationControllerPresentationContextProviding {
    func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor {
        anchor ?? NSApp.keyWindow ?? NSApp.windows.first ?? NSWindow()
    }

    func authorizationController(controller: ASAuthorizationController, didCompleteWithAuthorization authorization: ASAuthorization) {
        guard controller === self.controller else { return }
        let credential = authorization.credential
        if let got = credential as? ASAuthorizationPublicKeyCredentialAssertion {
            let attachment = (credential as? ASAuthorizationPlatformPublicKeyCredentialAssertion)?.attachment
            Passkeys.log.notice("signed in")
            var reply = Passkeys.assertionReply(
                id: got.credentialID, clientData: got.rawClientDataJSON, authenticatorData: got.rawAuthenticatorData,
                signature: got.signature, user: got.userID,
                attachment: attachment == .platform ? "platform" : "cross-platform"
            )
            if #available(macOS 15.0, *), let prf = (credential as? ASAuthorizationPlatformPublicKeyCredentialAssertion)?.prf {
                reply["prf"] = Passkeys.prfReply(enabled: nil, first: prf.first, second: prf.second, for: prfKey)
            }
            finish(reply)
        } else if let made = credential as? ASAuthorizationPublicKeyCredentialRegistration {
            let platform = credential as? ASAuthorizationPlatformPublicKeyCredentialRegistration
            Passkeys.log.notice("made one")
            var reply = Passkeys.registrationReply(
                id: made.credentialID, clientData: made.rawClientDataJSON, attestation: made.rawAttestationObject ?? Data(),
                transports: platform == nil ? ["usb"] : ["hybrid", "internal"],
                attachment: platform?.attachment == .platform ? "platform" : "cross-platform"
            )
            if #available(macOS 15.0, *), let prf = platform?.prf {
                reply["prf"] = Passkeys.prfReply(enabled: prf.isSupported, first: prf.first, second: prf.second, for: prfKey)
            }
            finish(reply)
        } else {
            finish(Passkeys.failure("NotAllowedError", "The authenticator answered with something else."))
        }
    }

    func authorizationController(controller: ASAuthorizationController, didCompleteWithError error: Error) {
        guard controller === self.controller else { return }
        Passkeys.log.notice("failed: \(String(describing: error), privacy: .public)")
        // A credential it already holds is what a site is told; anything else
        // — no, the sheet closed, the time ran out — a site may not tell apart.
        if (error as NSError).domain == ASAuthorizationError.errorDomain, (error as NSError).code == 1006 {
            finish(Passkeys.failure("InvalidStateError", "The authenticator already holds a credential for this account."))
        } else {
            finish(Passkeys.failure("NotAllowedError", "The operation either timed out or was not allowed."))
        }
    }
}

/// Just enough CBOR to read an attestation object: maps, numbers, text and
/// byte strings, and a step over anything else.
private struct CBOR {
    let bytes: [UInt8]
    var at = 0

    init(bytes: [UInt8]) { self.bytes = bytes }

    var major: UInt8? { at < bytes.count ? bytes[at] >> 5 : nil }

    private mutating func head() -> (major: UInt8, value: UInt64)? {
        guard at < bytes.count else { return nil }
        let first = bytes[at]
        at += 1
        let info = first & 0x1F
        switch info {
        case 0..<24:
            return (first >> 5, UInt64(info))
        case 24...27:
            let size = 1 << Int(info - 24)
            guard at + size <= bytes.count else { return nil }
            let value = bytes[at..<(at + size)].reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
            at += size
            return (first >> 5, value)
        default:
            return nil
        }
    }

    mutating func mapCount() -> Int? {
        guard let (major, value) = head(), major == 5, value < 1024 else { return nil }
        return Int(value)
    }

    mutating func int() -> Int? {
        guard let (major, value) = head(), value < UInt64(Int.max) else { return nil }
        switch major {
        case 0: return Int(value)
        case 1: return -1 - Int(value)
        default: return nil
        }
    }

    mutating func text() -> String? {
        guard let (major, value) = head(), major == 3, value <= UInt64(bytes.count - at) else { return nil }
        defer { at += Int(value) }
        return String(bytes: bytes[at..<(at + Int(value))], encoding: .utf8)
    }

    mutating func blob() -> [UInt8]? {
        guard let (major, value) = head(), major == 2, value <= UInt64(bytes.count - at) else { return nil }
        defer { at += Int(value) }
        return Array(bytes[at..<(at + Int(value))])
    }

    mutating func skip(depth: Int = 0) -> Bool {
        guard depth < 16, let (major, value) = head() else { return false }
        switch major {
        case 0, 1, 7:
            return true
        case 2, 3:
            guard value <= UInt64(bytes.count - at) else { return false }
            at += Int(value)
            return true
        case 4:
            guard value < 1024 else { return false }
            return (0..<value).allSatisfy { _ in skip(depth: depth + 1) }
        case 5:
            guard value < 1024 else { return false }
            return (0..<value).allSatisfy { _ in skip(depth: depth + 1) && skip(depth: depth + 1) }
        case 6:
            return skip(depth: depth + 1)
        default:
            return false
        }
    }
}

/// The page's side: requests handed over, answers handed back.
final class PasskeyRelay: NSObject, WKScriptMessageHandlerWithReply {
    static let name = "officePasskeys"
    /// The page's word to Search's side, and the answer back (see `bridge`).
    static let asked = "search-passkeys-ask"
    static let answered = "search-passkeys-answer"
    /// A frame's word to its parent, asking what the element it sits in
    /// lets it do (see Passkeys.lineage).
    static let lineage = "search-passkeys-lineage"

    func userContentController(
        _ controller: WKUserContentController,
        didReceive message: WKScriptMessage,
        replyHandler: @escaping @MainActor @Sendable (Any?, String?) -> Void
    ) {
        MainActor.assumeIsolated {
            guard let body = message.body as? [String: Any] else { return replyHandler(nil, "Not a request") }
            if body["kind"] as? String == "cancel" {
                Passkeys.shared.cancel(token: body["token"] as? String)
                return replyHandler(true, nil)
            }
            if body["kind"] as? String == "ancestry" {
                Passkeys.shared.heard(body, from: message.frameInfo, in: message.webView)
                return replyHandler(true, nil)
            }
            let caller = Passkeys.Caller(
                origin: message.frameInfo.securityOrigin,
                mainFrame: message.frameInfo.isMainFrame,
                page: Passkeys.committed(message.webView),
                window: message.webView?.window,
                web: message.webView
            )
            Passkeys.shared.perform(body, from: caller) { replyHandler($0, nil) }
        }
    }

    /// In the page, before anything of the site's runs: navigator.credentials
    /// answers requests for a public key from here, and anything else it is
    /// asked — a stored password — as it always did. On the prototype: WebKit
    /// makes navigator.credentials anew whenever nothing holds it, and what
    /// was set on the old one goes with it.
    ///
    /// It has to be in the page's own world to stand in for the page's
    /// functions, and nothing of Search's is there for a page to find — no
    /// window.webkit, no global of its own. Requests go to Search's side as
    /// events on the window (see `bridge`).
    static let page = script(keysOnly: false)

    /// The same with passkeys off, in a build that can reach a security key
    /// (see Passkeys.forSecurityKey): put ahead of FormRelay.withoutPasskeys,
    /// which hands it only what a key answers. What the page is told this
    /// browser can do stays the off patch's to say.
    static let keysOnly = script(keysOnly: true)

    private static func script(keysOnly: Bool) -> String { """
    (function () {
      if (!window.PublicKeyCredential || !window.CredentialsContainer) return;
      var proto = CredentialsContainer.prototype;
      // In once, whichever copy comes first — an extension's (see
      // ExtensionShims.passkeys) or Search's own — and marked on the prototype
      // rather than on the window. The mark holds navigator.credentials too:
      // held, WebKit keeps it, and an extension's own get and create on it
      // with it.
      var mark = Symbol.for('search.passkeys');
      if (proto[mark]) return;
      try { Object.defineProperty(proto, mark, { value: navigator.credentials }); } catch (e) { return; }
      var nativeGet = proto.get, nativeCreate = proto.create;
      var refused = 'The operation either timed out or was not allowed.';
      // WebCrypto as it is now, before the site's own scripts run: the PRF
      // results come back sealed for a key made here (see Passkeys.prfReply).
      var subtle = window.crypto && crypto.subtle, sealing = null;
      if (subtle) sealing = {
        generate: subtle.generateKey.bind(subtle), exportKey: subtle.exportKey.bind(subtle),
        importKey: subtle.importKey.bind(subtle), deriveBits: subtle.deriveBits.bind(subtle),
        deriveKey: subtle.deriveKey.bind(subtle), decrypt: subtle.decrypt.bind(subtle)
      };
      var utf8 = new TextEncoder(), text = new TextDecoder();

      function bytes(source) {
        if (source instanceof ArrayBuffer) return new Uint8Array(source);
        if (ArrayBuffer.isView(source)) return new Uint8Array(source.buffer, source.byteOffset, source.byteLength);
        throw new TypeError('Expected an ArrayBuffer or a view of one.');
      }
      function encode(source) {
        var b = bytes(source), s = '';
        for (var i = 0; i < b.length; i++) s += String.fromCharCode(b[i]);
        return btoa(s).replace(/\\+/g, '-').replace(/\\//g, '_').replace(/=+$/, '');
      }
      function decode(text) {
        var s = (text || '').replace(/-/g, '+').replace(/_/g, '/');
        while (s.length % 4) s += '=';
        var raw = atob(s), out = new Uint8Array(raw.length);
        for (var i = 0; i < raw.length; i++) out[i] = raw.charCodeAt(i);
        return out.buffer;
      }
      // The PRF extension's salts, and what the passkey derived from them.
      function prfValues(v) {
        return { first: encode(v.first), second: v.second !== undefined ? encode(v.second) : null };
      }
      function prfInput(extensions, allowed) {
        var prf = extensions && extensions.prf;
        if (!prf) return null;
        var out = {};
        if (prf.eval) out.eval = prfValues(prf.eval);
        if (prf.evalByCredential) {
          // As the standard has it: salts for particular passkeys need the list
          // of them, and every one of them has to be on it.
          if (!allowed || !allowed.length) throw new DOMException('evalByCredential needs allowCredentials.', 'NotSupportedError');
          var ids = Array.prototype.map.call(allowed, function (c) { return encode(c.id); });
          out.byCredential = {};
          Object.keys(prf.evalByCredential).forEach(function (id) {
            if (!id || ids.indexOf(id) < 0) throw new DOMException('evalByCredential names a credential allowCredentials does not.', 'SyntaxError');
            out.byCredential[id] = prfValues(prf.evalByCredential[id]);
          });
        }
        return out;
      }
      function prfOutput(reply, made, binary) {
        var out = {};
        if (made) out.enabled = !!reply.enabled;
        if (reply.first) {
          var value = binary ? decode : function (s) { return s; };
          out.results = { first: value(reply.first) };
          if (reply.second) out.results.second = value(reply.second);
        }
        return out;
      }

      function descriptors(list) {
        return Array.prototype.map.call(list || [], function (c) {
          return { id: encode(c.id), transports: Array.prototype.slice.call(c.transports || []) };
        });
      }
      function aborted(signal) {
        return signal.reason !== undefined ? signal.reason : new DOMException('The operation was aborted.', 'AbortError');
      }
      // Data as read-only, as a native credential's are; methods (`hidden`)
      // writable, as a native credential's are on its prototype — libraries
      // put their own on the object: GitHub's webauthn-json sets toJSON on
      // what get() returns, which a read-only one turned into a TypeError
      // after the Mac's sheet (#407).
      function define(target, values, hidden) {
        Object.keys(values).forEach(function (k) {
          Object.defineProperty(target, k, { value: values[k], enumerable: !hidden, configurable: true, writable: !!hidden });
        });
        return target;
      }

      function credential(reply, extensions) {
        var response, made = reply.kind === 'create';
        if (made) {
          response = Object.create(AuthenticatorAttestationResponse.prototype);
          define(response, { clientDataJSON: decode(reply.clientDataJSON), attestationObject: decode(reply.attestationObject) });
          define(response, {
            getTransports: function () { return (reply.transports || []).slice(); },
            getAuthenticatorData: function () { return decode(reply.authenticatorData); },
            getPublicKey: function () { return reply.publicKey ? decode(reply.publicKey) : null; },
            getPublicKeyAlgorithm: function () { return reply.publicKeyAlgorithm != null ? reply.publicKeyAlgorithm : -7; }
          }, true);
        } else {
          response = Object.create(AuthenticatorAssertionResponse.prototype);
          define(response, {
            clientDataJSON: decode(reply.clientDataJSON),
            authenticatorData: decode(reply.authenticatorData),
            signature: decode(reply.signature),
            userHandle: reply.userHandle ? decode(reply.userHandle) : null
          });
        }
        // A passkey from the Mac is always one the site can find without
        // naming it; the site may have asked whether it is.
        var results = {};
        if (made && extensions && extensions.credProps && reply.attachment === 'platform') results.credProps = { rk: true };
        // PRF outputs are bytes: made afresh for each caller, base64url in JSON.
        var prf = extensions && extensions.prf && reply.prf ? reply.prf : null;
        var attachment = reply.attachment || null;
        var jsonResults = JSON.parse(JSON.stringify(results));
        if (prf) jsonResults.prf = prfOutput(prf, made, false);
        var json = { id: reply.id, rawId: reply.id, type: 'public-key', authenticatorAttachment: attachment, clientExtensionResults: jsonResults };
        json.response = made
          ? { clientDataJSON: reply.clientDataJSON, attestationObject: reply.attestationObject, authenticatorData: reply.authenticatorData,
              transports: (reply.transports || []).slice(), publicKeyAlgorithm: reply.publicKeyAlgorithm != null ? reply.publicKeyAlgorithm : -7 }
          : { clientDataJSON: reply.clientDataJSON, authenticatorData: reply.authenticatorData, signature: reply.signature };
        if (made && reply.publicKey) json.response.publicKey = reply.publicKey;
        if (!made && reply.userHandle) json.response.userHandle = reply.userHandle;
        var result = Object.create(PublicKeyCredential.prototype);
        define(result, { id: reply.id, rawId: decode(reply.id), type: 'public-key', authenticatorAttachment: attachment, response: response });
        return define(result, {
          getClientExtensionResults: function () {
            var copy = JSON.parse(JSON.stringify(results));
            if (prf) copy.prf = prfOutput(prf, made, true);
            return copy;
          },
          toJSON: function () { return JSON.parse(JSON.stringify(json)); }
        }, true);
      }

      var waiting = {};
      window.addEventListener('\(answered)', function (event) {
        var data;
        try { data = JSON.parse(event.detail); } catch (e) { return; }
        var done = data && waiting[data.token];
        if (!done) return;
        delete waiting[data.token];
        done(data.reply);
      });
      function ask(message) {
        return new Promise(function (resolve) {
          if (message.kind === 'cancel') resolve(true); else waiting[message.token] = resolve;
          window.dispatchEvent(new CustomEvent('\(asked)', { detail: JSON.stringify(message) }));
        });
      }

      // A one-time key pair for a request's PRF results; the private half
      // never leaves this script.
      function prfKeys() {
        if (!sealing) return Promise.resolve(null);
        return sealing.generate({ name: 'ECDH', namedCurve: 'P-256' }, false, ['deriveBits']).then(function (pair) {
          return sealing.exportKey('raw', pair.publicKey).then(function (raw) { return { pair: pair, raw: encode(raw) }; });
        }, function () { return null; });
      }
      function unseal(prf, keys) {
        if (!prf || !prf.sealed || !keys) return Promise.resolve(prf ? { enabled: prf.enabled } : null);
        var box = new Uint8Array(decode(prf.sealed.box));
        return sealing.importKey('raw', decode(prf.sealed.key), { name: 'ECDH', namedCurve: 'P-256' }, false, [])
          .then(function (theirs) { return sealing.deriveBits({ name: 'ECDH', public: theirs }, keys.pair.privateKey, 256); })
          .then(function (bits) { return sealing.importKey('raw', bits, 'HKDF', false, ['deriveKey']); })
          .then(function (base) {
            return sealing.deriveKey({ name: 'HKDF', hash: 'SHA-256', salt: new Uint8Array(0), info: utf8.encode('search-prf') },
              base, { name: 'AES-GCM', length: 256 }, false, ['decrypt']);
          })
          .then(function (key) { return sealing.decrypt({ name: 'AES-GCM', iv: box.slice(0, 12) }, key, box.slice(12)); })
          .then(function (plain) {
            var results = JSON.parse(text.decode(plain));
            return { enabled: prf.enabled, first: results.first, second: results.second };
          }, function () { return { enabled: prf.enabled }; });
      }

      function send(request, signal, extensions) {
        if (signal && signal.aborted) return Promise.reject(aborted(signal));
        request.token = Math.random().toString(36).slice(2);
        return (request.prf ? prfKeys() : Promise.resolve(null)).then(function (keys) {
          if (keys) request.prfKey = keys.raw;
          return new Promise(function (resolve, reject) {
            if (signal) signal.addEventListener('abort', function () {
              ask({ kind: 'cancel', token: request.token });
              reject(aborted(signal));
            }, { once: true });
            ask(request).then(function (reply) {
              // Nothing to offer under the field here: it waits, as it does
              // while nobody picks one, until the page lets it go.
              if (reply && reply.error === 'Wait') return;
              if (!reply || reply.error) {
                var name = (reply && reply.error) || 'NotAllowedError';
                var message = (reply && reply.message) || refused;
                return reject(name === 'TypeError' ? new TypeError(message) : new DOMException(message, name));
              }
              unseal(reply.prf, keys).then(function (prf) {
                if (prf) reply.prf = prf; else delete reply.prf;
                resolve(credential(reply, extensions));
              });
            }, function () { reject(new DOMException(refused, 'NotAllowedError')); });
          });
        });
      }

      function replace(target, name, value) {
        try { Object.defineProperty(target, name, { value: value, configurable: true, writable: true }); } catch (e) {}
      }

      replace(proto, 'get', function get(options) {
        if (!options || !options.publicKey) return nativeGet.apply(this, arguments);
        var signal = options.signal, pk = options.publicKey, request;
        // From under the name field: offered there, answered once you pick.
        var underField = options.mediation === 'conditional';
        try {
          request = {
            kind: 'get', conditional: underField, challenge: encode(pk.challenge), rpId: pk.rpId || null,
            allowCredentials: descriptors(pk.allowCredentials),
            userVerification: pk.userVerification || 'preferred',
            prf: prfInput(pk.extensions, pk.allowCredentials)
          };
        } catch (e) { return Promise.reject(e); }
        return send(request, signal, pk.extensions);
      });

      replace(proto, 'create', function create(options) {
        if (!options || !options.publicKey) return nativeCreate.apply(this, arguments);
        var pk = options.publicKey, selection = pk.authenticatorSelection || {}, request;
        // A passkey made quietly after a password sign-in: not something
        // this browser does yet, so the site hears no, as it would if you had.
        if (options.mediation === 'conditional') return Promise.reject(new DOMException(refused, 'NotAllowedError'));
        try {
          request = {
            kind: 'create', challenge: encode(pk.challenge),
            rp: { id: (pk.rp && pk.rp.id) || null },
            user: { id: encode(pk.user.id), name: String(pk.user.name), displayName: pk.user.displayName ? String(pk.user.displayName) : '' },
            algorithms: Array.prototype.map.call(pk.pubKeyCredParams || [], function (p) { return p.alg; }),
            excludeCredentials: descriptors(pk.excludeCredentials),
            authenticatorAttachment: selection.authenticatorAttachment || null,
            residentKey: selection.residentKey || (selection.requireResidentKey ? 'required' : 'discouraged'),
            userVerification: selection.userVerification || 'preferred',
            attestation: pk.attestation || 'none',
            prf: prfInput(pk.extensions, null)
          };
        } catch (e) { return Promise.reject(e); }
        return send(request, options.signal, pk.extensions);
      });

    \(keysOnly ? "" : capabilities + "\n")})();
    """ }

    /// What this browser says it can do, with passkeys on.
    private static let capabilities = """
      // What this browser can and can't do, for the pages that ask first:
      // passkeys from the Mac, a phone or a key, under the field too, and
      // none of what WebKit would have answered for itself.
      var P = PublicKeyCredential;
      replace(P, 'isUserVerifyingPlatformAuthenticatorAvailable', function () { return Promise.resolve(true); });
      replace(P, 'isConditionalMediationAvailable', function () { return Promise.resolve(true); });
      var nativeCapabilities = P.getClientCapabilities;
      if (typeof nativeCapabilities === 'function') {
        replace(P, 'getClientCapabilities', function () {
          function ours(c) {
            c = Object.assign({}, c);
            Object.keys(c).forEach(function (k) { if (k.indexOf('extension:') === 0 && k !== 'extension:credProps') c[k] = false; });
            c['extension:prf'] = \(Passkeys.prfAvailable);
            return Object.assign(c, {
              conditionalCreate: false, conditionalGet: true, conditionalMediation: true, relatedOrigins: false,
              signalAllAcceptedCredentials: false, signalCurrentUserDetails: false, signalUnknownCredential: false,
              hybridTransport: true, passkeyPlatformAuthenticator: true, userVerifyingPlatformAuthenticator: true
            });
          }
          return nativeCapabilities.call(P).then(ours, function () { return ours({}); });
        });
      }
    """

    /// Search's side of it, in Search's own world (Web.world), where the
    /// handler is and a page can't look. A request the page dispatches is
    /// handed over as it is — the frame it comes from is WebKit's to say, not
    /// the event's — and the answer dispatched back for the page to pick up.
    ///
    /// When Search asks for it, a word only this world knows goes with it,
    /// written over whatever the page put there: the one sent to the
    /// frame's parent. A parent told such a word by a frame of its own says
    /// what that frame's element allows, and asks its own parent in turn
    /// (see Passkeys.lineage).
    static let bridge = """
    (function () {
      var handler = window.webkit && webkit.messageHandlers && webkit.messageHandlers.\(name);
      if (!handler || window.__bridged) return;
      window.__bridged = true;
      var framed = window.top !== window;
      function word() {
        var bytes = crypto.getRandomValues(new Uint8Array(16)), out = '';
        for (var i = 0; i < bytes.length; i++) out += (bytes[i] + 256).toString(16).slice(1);
        return out;
      }
      function askParent() {
        var said = word(), message = {};
        message['\(lineage)'] = said;
        window.parent.postMessage(message, '*');
        return said;
      }
      window.addEventListener('\(asked)', function (event) {
        var message;
        try { message = JSON.parse(event.detail); } catch (e) { return; }
        if (!message || typeof message !== 'object' || typeof message.token !== 'string') return;
        if (message.kind !== 'get' && message.kind !== 'create' && message.kind !== 'cancel') return;
        message.ancestry = null;
        function answer(reply) {
          window.dispatchEvent(new CustomEvent('\(answered)', { detail: JSON.stringify({ token: message.token, reply: reply }) }));
        }
        function post() {
          handler.postMessage(message).then(function (reply) {
            if (message.kind === 'cancel') return;
            if (reply && reply.error === 'Ancestry') {
              if (!framed || message.ancestry) return answer(null);
              message.ancestry = askParent();
              return post();
            }
            answer(reply);
          }, function () {
            if (message.kind !== 'cancel') answer(null);
          });
        }
        post();
      });
      window.addEventListener('message', function (event) {
        var data = event.data, said = data && typeof data === 'object' ? data['\(lineage)'] : null;
        if (typeof said !== 'string' || said.length !== 32 || !event.source) return;
        var frames = document.querySelectorAll('iframe, frame'), element = null;
        for (var i = 0; i < frames.length && !element; i++) if (frames[i].contentWindow === event.source) element = frames[i];
        if (!element) return;
        handler.postMessage({
          kind: 'ancestry', token: said, child: event.origin,
          allow: element.getAttribute('allow') || '', src: element.hasAttribute('src') ? element.src : null,
          srcdoc: element.hasAttribute('srcdoc'), next: framed ? askParent() : null
        }).catch(function () {});
      }, true);
    })();
    """
}
