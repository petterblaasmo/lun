import AppKit
import OSLog
import WebKit

// A coding agent on this Mac — Claude Code, Codex — using the window you
// already have open, when you let it.
//
// Off unless switched on in Settings, and the switch leaves a mark in the
// keychain (SwitchMark): a setting some other program wrote is put back to
// off at launch. On, Search listens
// on a Unix socket, Agent/agent.sock in its own folder (or a short folder of
// its own when that path is too long, AgentSocketPlace): the folder 0700 and
// this user's, the socket 0600, and the other end checked for the same uid
// before a byte is read. Never on the network. `lun mcp`, the helper the
// app carries (Contents/Helpers/lun, Sources/LunAgent), is the client an
// agent runs.
//
// Each connection asks first. Its first line says who it is, and the window
// shows "<name> wants to use Search" with Allow and Don't Allow; nothing
// else it sends is looked at until you answer, and only a mouse click in
// that window answers. Allowed, it lasts as long as that connection does,
// or until Stop (in the column's foot or the strip, on the row of the tab
// it works in, and File › Stop Agent — never over the page, AgentBanner),
// or its window closes, or it asks nothing for five minutes. Allow Once is for
// that client, let back in by itself after those five minutes for as long as
// it runs (`once`). Always Allow is remembered (AgentTrust): the next
// connection is let in without asking while the program that started it is
// still the one remembered, and it gives the same name — still with Stop. An
// agent Lun can't remember has no Always Allow, and the question says so. Several agents at once (eight at most), each asked in
// turn: one question up at a time, the next once it is answered. Each has
// its own Stop in the chrome; File › Stop Agent stops every one let in. Don't Allow refuses that one alone, and the next one waiting is
// asked; it is asked again the next time it connects, with a way to turn
// coding agents off in Settings. Don't Allow All, offered with two or more
// waiting, refuses every one waiting too. After Don't Allow
// All, Stop, or a question left unanswered, nobody new connects for a few
// seconds, so a client can't bury you in questions. One agent never sees
// or touches another's tabs, not even with "Let it see my open tabs".
//
// It works in pages of its own, listed under its card and in none of your
// rows: laid out off every screen at the size it asked for, never slowed
// for being out of sight, with cookies and storage of its connection's
// own, in memory, that none of yours are in, and none of your extensions;
// each closes when the agent goes, and its store goes with it. Asked for
// (live), one is signed in as you are, in your space's store, with your
// extensions: its own script, its storage and its inspector never reach
// it, and it stays when the agent goes, under Done, until you close it
// (AgentDone). An extension's own frames there (a password manager's menu)
// and Lun's saved logins come up only while you have it taken over
// (AgentRules.offersLogins), when the agent is refused the page.
// Your own tabs it can list and read only if you ticked "Let it see my open
// tabs", and it never clicks, types or goes anywhere in them, and waits on
// nothing in them but their address and title. Private tabs it never sees.
//
// What it can do is the list of verbs below, each checked here, not in the
// client: no script or CSS of its own runs in a page, only Search's
// (PageScripts), in Search's own world, and no frame's inside is read but by
// find_in_page in a headless page of its own — but for `evaluate`, its own
// script, and only in a headless page of its own, where everything is its
// connection's: no cookie, sign-in or extension of yours is there. Values of password, card and
// one-time-code fields never leave the page — those it fills itself, and
// any box seen as a password, stay secret for good — and pictures black out
// those, every frame, and whatever can't be read. Secret-looking values are
// taken out of the addresses it is given. No cookies, no storage, nothing
// from the keychain, no camera, microphone, screen, location or
// notifications, and no offer to save a password it signed in with. A
// passkey only through the Mac's own sheet, which asks you each time
// (Passkeys.forAgent). No
// files chosen and no downloads, unless you picked a folder for it in the
// question, and then only that folder's (AgentFiles); no address but http
// and https: not
// Search's own pages, Settings, extensions or file://, and no link handed
// to another app. Keys and clicks go to its page's view, never through the
// app, so none of Search's shortcuts hears them, and ⌘ and ctrl-letters
// are refused. Requests are paced to something like a person's speed, each
// step checks it is still allowed, and each is written to the unified log,
// category "Agent", without what the page says.
//
// Out of scope: another process this user trusted with Accessibility and
// input control can make up mouse events that look like a hand's.

// MARK: - consent

/// Where one connection stands with you. Plain, so its rules can be tested
/// without a socket or a window.
struct AgentConsent: Equatable {
    enum State: Equatable {
        /// Connected, and not yet said who it is.
        case connected
        /// The question is up.
        case asking
        case allowed
        case refused
        /// Stopped, gone, or the setting turned off. Nothing comes back from here.
        case ended
    }

    enum Verdict: Equatable {
        case go
        /// Held until you answer.
        case wait
        case refuse(String)
    }

    enum Use { case read, drive }

    private(set) var state: State = .connected
    /// "Let it see my open tabs", ticked when it was allowed.
    private(set) var seesTabs = false
    /// "Use my dev servers", ticked when it was allowed: your tabs on a
    /// site on this Mac (DevServer) are read and used as its own are.
    private(set) var usesDevServers = false

    /// It said who it is: the question goes up. Once.
    @discardableResult
    mutating func hello() -> Bool {
        guard state == .connected else { return false }
        state = .asking
        return true
    }

    /// Your answer. Only to a question that is up.
    mutating func answer(allow: Bool, seesTabs: Bool, devServers: Bool = false) {
        guard state == .asking else { return }
        state = allow ? .allowed : .refused
        self.seesTabs = allow && seesTabs
        usesDevServers = allow && devServers
    }

    mutating func end() {
        state = .ended
        seesTabs = false
        usesDevServers = false
    }

    /// What a request may do now.
    func verdict(for verb: String) -> Verdict {
        switch state {
        case .connected: return verb == "hello" ? .go : .refuse("hello_first")
        case .asking: return .wait
        case .allowed: return verb == "hello" ? .refuse("said_hello") : .go
        case .refused: return .refuse("not_allowed")
        case .ended: return .refuse("stopped")
        }
    }

    /// A tab of its own it may read and drive; one of yours only read, and
    /// only if you said so; one of yours on a dev server read and driven,
    /// if you said so.
    func may(_ use: Use, own: Bool, dev: Bool = false) -> Bool {
        guard state == .allowed else { return false }
        return own || (use == .read && seesTabs) || (dev && usesDevServers)
    }
}

// MARK: - rules

/// What an agent may be given, and where it may go: plain functions, tested
/// on their own (AgentControlTests).
@MainActor
enum AgentRules {
    /// An address to open or go to: http or https, with a host, and no
    /// name or password in it. A bare host is taken as https.
    static func address(_ text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains(where: { $0.isWhitespace }) else { return nil }
        var url = Address.link(trimmed)
        if url?.scheme == nil || url?.host == nil, !trimmed.contains(":") {
            url = Address.link("https://" + trimmed)
        }
        guard let url, let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = url.host, !host.isEmpty, url.user == nil, url.password == nil else { return nil }
        return url
    }

    /// Whether a page in an agent's tab may go somewhere by itself — a link,
    /// a redirect, a script. The web, and the blank and generated pages the
    /// web makes; never Search's own pages, an extension's, a file, or a
    /// scheme some other app would be handed.
    static func mayLoad(_ url: URL) -> Bool {
        ["http", "https", "about", "blob", "data"].contains(url.scheme?.lowercased() ?? "")
    }

    /// The same, for a frame of a live page (signed in as you) while you
    /// have it taken over (AgentWatch): there an extension's own frame may
    /// load too — a password manager's menu under a sign-in box — since
    /// the agent is refused everything on that page meanwhile, and what the
    /// menu fills is your doing. Never the page itself, and never while the
    /// agent drives: 1Password's menu can't open for it to pick from.
    static func mayLoad(_ url: URL, subframe: Bool, yours: Bool) -> Bool {
        mayLoad(url) || (subframe && yours && Browser.extensionScheme(url.scheme ?? ""))
    }

    /// Whether Lun's own sign-in offers (saved logins, Apple Passwords)
    /// hang from a box in this page: an agent's live page only while you
    /// have it taken over and in front of you, never a headless one, and
    /// never while the agent drives.
    static func offersLogins(agent: Bool, asYou: Bool, heldByYou: Bool) -> Bool {
        !agent || (asYou && heldByYou)
    }

    /// How wide a picture that is only to be looked at is taken, in points:
    /// at most 1400 pixels on its longer side, or across a page taller than
    /// two of its windows, whose words would be gone at that. Nil for one
    /// that is small enough as it is.
    static func pictureWidth(_ size: NSSize, scale: CGFloat) -> Double? {
        guard size.width > 0, size.height > 0, scale > 0 else { return nil }
        let long = size.height > size.width * 2.2
        let factor = min(1400 / ((long ? size.width : max(size.width, size.height)) * scale), long ? 7900 / (size.height * scale) : 1)
        return factor < 1 ? Double((size.width * factor).rounded()) : nil
    }

    /// The verbs that do something to a site.
    static let acts: Set<String> = ["open", "go", "back", "forward", "click", "type", "press", "select", "drag", "attach", "dialog", "hover", "signin"]

    /// Whether a request keeps to a person's pace (AgentPace): something
    /// done where the site takes the agent for you.
    static func paced(_ verb: String, asYou: Bool) -> Bool { asYou && acts.contains(verb) }

    /// A key to press: "Enter", "Tab", "Escape", "Backspace", "Delete", the
    /// arrows, "Home", "End", "PageUp", "PageDown", "Space", or one
    /// character, after "shift+" or "alt+"; "ctrl+" only before a named key.
    /// Never ⌘: with it, a key is a command — copy, paste, close — and those
    /// are yours. Never ctrl and a character: Cocoa's Emacs keys (ctrl+k,
    /// ctrl+y) cut and yank text, which could carry a password's into a
    /// field that can be read.
    static func key(_ spec: String) -> (code: UInt16, characters: String, flags: NSEvent.ModifierFlags)? {
        var parts = spec.split(separator: "+", omittingEmptySubsequences: false).map(String.init)
        // "shift++" is shift and the plus key.
        if spec.hasSuffix("++") { parts = Array(parts.dropLast(2)) + ["+"] }
        guard let last = parts.popLast(), !last.isEmpty else { return nil }
        var flags: NSEvent.ModifierFlags = []
        for part in parts {
            switch part.lowercased() {
            case "shift": flags.insert(.shift)
            case "alt", "opt", "option": flags.insert(.option)
            case "ctrl", "control": flags.insert(.control)
            default: return nil
            }
        }
        func function(_ code: Int) -> String { String(Character(UnicodeScalar(UInt32(code))!)) }
        let named: [String: (UInt16, String)] = [
            "enter": (36, "\r"), "return": (36, "\r"), "tab": (48, "\t"), "escape": (53, "\u{1b}"),
            "esc": (53, "\u{1b}"), "backspace": (51, "\u{7f}"), "delete": (117, function(NSDeleteFunctionKey)),
            "arrowup": (126, function(NSUpArrowFunctionKey)), "arrowdown": (125, function(NSDownArrowFunctionKey)),
            "arrowleft": (123, function(NSLeftArrowFunctionKey)), "arrowright": (124, function(NSRightArrowFunctionKey)),
            "home": (115, function(NSHomeFunctionKey)), "end": (119, function(NSEndFunctionKey)),
            "pageup": (116, function(NSPageUpFunctionKey)), "pagedown": (121, function(NSPageDownFunctionKey)),
            "space": (49, " "),
        ]
        if let (code, characters) = named[last.lowercased()] {
            if [123, 124, 125, 126, 115, 119, 116, 121, 117].contains(code) { flags.insert(.function) }
            return (code, characters, flags)
        }
        guard last.count == 1, let character = last.first, !character.isNewline, !flags.contains(.control),
              typeable(last) else { return nil }
        return (Bench.keyCode(for: character), last, flags)
    }

    /// What wait_for waits on: text in the page, a control by role and
    /// name, the address or the title. Never a CSS selector: attribute
    /// selectors (escaped any way CSS allows), :placeholder-shown, :invalid
    /// or :autofill can each be made to answer what a field holds, a letter
    /// at a time. On one of your tabs, only its address and title. The
    /// address and title are checked here, against the address as the agent
    /// is given it (`url`, with secrets taken out of it), never in the page.
    struct Condition {
        /// For PageScripts.check: text, role, name.
        var page: [String: Any] = [:]
        var url: String?
        var title: String?
        var gone = false
        var none: Bool { page.isEmpty && url == nil && title == nil }

        func met(page ok: Bool, url address: String, title said: String) -> Bool {
            var all = ok
            if let url { all = all && AgentRules.url(address).contains(url) }
            if let title { all = all && said.contains(title) }
            return gone ? !all : all
        }
    }

    static func condition(_ request: [String: Any], own: Bool) -> Result<Condition, AgentRefusal> {
        if request["selector"] != nil {
            return .failure(AgentRefusal(code: "bad_condition", message: "wait_for takes no selector",
                                         hint: "Wait for text, a role and name, the url or the title."))
        }
        var out = Condition()
        for key in ["text", "role", "name"] {
            guard let value = request[key] as? String else { continue }
            guard own else {
                return .failure(AgentRefusal(code: "bad_condition", message: "On the person's tab, only url and title",
                                             hint: "Open the address in a tab of your own to wait on its content."))
            }
            out.page[key] = value
        }
        out.url = request["url"] as? String
        out.title = request["title"] as? String
        out.gone = request["gone"] as? Bool ?? false
        return .success(out)
    }

    /// An address as an agent is given it: the values of anything in its
    /// query or fragment named like a password, a code or a token taken out.
    /// A sign-in sent by GET, or a link back from one, carries them there.
    nonisolated static func url(_ text: String) -> String {
        guard var parts = URLComponents(string: text) else { return text }
        let named = #"pass|pwd|^pw\d*$|^p$|^pwd?\d*$|mdp|kennwort|contrase|senha|parol|wachtwoord|losen|salasana|haslo|otp|code|token|secret|auth|key|session|sig|cvc|cvv|card|pin$"#
        func hidden(_ items: [URLQueryItem]) -> [URLQueryItem] {
            items.map { item in
                guard item.value?.isEmpty == false,
                      item.name.range(of: named, options: [.regularExpression, .caseInsensitive]) != nil else { return item }
                return URLQueryItem(name: item.name, value: "redacted")
            }
        }
        var changed = false
        if let items = parts.queryItems {
            let kept = hidden(items)
            if kept != items { parts.queryItems = kept; changed = true }
        }
        // access_token=… after the #, as OAuth hands it back.
        if let fragment = parts.fragment, fragment.contains("=") {
            var inner = URLComponents()
            inner.query = fragment
            if let items = inner.queryItems {
                let kept = hidden(items)
                if kept != items, let query = { var c = URLComponents(); c.queryItems = kept; return c.query }() {
                    parts.fragment = query
                    changed = true
                }
            }
        }
        return changed ? (parts.string ?? text) : text
    }

    /// A click on Allow, Don't Allow or Stop that came from a person: the
    /// mouse, in that window. A press through Accessibility arrives with no
    /// mouse event at all, and is refused. Events made up by another trusted
    /// process (CGEventPost, a tool with Accessibility and input access) look
    /// like a hand's, and are out of what this can tell.
    ///
    /// `NSApp.currentEvent` can be an earlier click still current when a
    /// press through Accessibility comes, so the click must also be newer
    /// than `after` (the question's first half second past), and land on
    /// the very control pressed (`on`), in the window it is in.
    static func isClick(_ event: NSEvent?, on view: NSView?, in window: NSWindow?, after: TimeInterval) -> Bool {
        guard let event, let view, let window, view.window === window,
              [.leftMouseDown, .leftMouseUp].contains(event.type),
              event.windowNumber == window.windowNumber, event.timestamp > after else { return false }
        return view.bounds.contains(view.convert(event.locationInWindow, from: nil))
    }

    /// Text an agent may type: no control characters but tab and newline.
    /// ctrl+k is "\u{0b}" and ctrl+y "\u{19}" by another name.
    static func typeable(_ text: String) -> Bool {
        !text.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) && !"\t\n\r".unicodeScalars.contains($0) }
    }

    /// Secret-looking values taken out of every address in a piece of text,
    /// as a page's failure says where it failed.
    nonisolated static func scrubbed(_ text: String) -> String {
        guard let found = try? NSRegularExpression(pattern: #"[a-zA-Z][a-zA-Z0-9+.\-]*://[^\s"'<>]+"#) else { return text }
        var out = text
        for match in found.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed() {
            guard var range = Range(match.range, in: out) else { continue }
            // Not the sentence's own full stop or colon after it.
            while range.lowerBound < range.upperBound, ".,;:!?)".contains(out[out.index(before: range.upperBound)]) {
                range = range.lowerBound..<out.index(before: range.upperBound)
            }
            out.replaceSubrange(range, with: url(String(out[range])))
        }
        return out
    }

    /// Why an agent can't use a tab this way, or nil if it can. A private
    /// tab is never there at all: not listed, not found, not said to exist.
    static func refusal(for tab: Tab, own: Bool, consent: AgentConsent, use: AgentConsent.Use) -> String? {
        if tab.shy { return "stale_page" }
        return consent.may(use, own: own, dev: isDevTab(tab)) ? nil : "not_yours"
    }

    /// A tab of yours on a dev server on this Mac: never a private tab, nor
    /// a tab of an agent's (the bench's), whoever's it is.
    static func isDevTab(_ tab: Tab) -> Bool {
        !tab.shy && !tab.bench && DevServer.matches(tab.pageAddress)
    }

    /// The same dev server: the same scheme and port, and the same host,
    /// this Mac's own names for itself (localhost, 127.0.0.1, ::1) one.
    static func sameServer(_ a: URL?, _ b: URL?) -> Bool {
        func server(_ url: URL?) -> (String, String, Int)? {
            guard let url, let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
                  var host = url.host?.lowercased(), !host.isEmpty else { return nil }
            host = host.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
            if ["localhost", "127.0.0.1", "::1"].contains(host) { host = "localhost" }
            return (scheme, host, url.port ?? (scheme == "https" ? 443 : 80))
        }
        guard let a = server(a), let b = server(b) else { return false }
        return a == b
    }

    /// One page: the same address but for its fragment.
    static func samePage(_ a: URL?, _ b: URL?) -> Bool {
        func page(_ url: URL?) -> String? {
            guard let url, var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
            parts.fragment = nil
            if parts.path.isEmpty { parts.path = "/" }
            return parts.string
        }
        return sameServer(a, b) && page(a) != nil && page(a) == page(b)
    }

    /// Headers whose values are your sign-ins, hidden in what a dev tab of
    /// yours sent and was sent: the rest, and the bodies, are the dev
    /// server's own.
    static let signInHeaders: Set<String> = ["cookie", "set-cookie", "authorization", "proxy-authorization",
                                             "x-csrf-token", "x-xsrf-token", "x-api-key"]

    static func hidingSignIns(_ headers: Any?) -> Any? {
        guard let headers = headers as? [String: Any] else { return headers }
        var out = headers
        for key in headers.keys where signInHeaders.contains(key.lowercased()) { out[key] = "(hidden)" }
        return out
    }

    /// The size a headless page is laid out at, in points: as asked, within
    /// a phone's width and a large screen's, or a laptop's by default.
    static func viewport(width: Any?, height: Any?) -> NSSize {
        func number(_ value: Any?) -> Double? {
            // true and false arrive as numbers too, and are neither size.
            if let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() { return number.doubleValue }
            return (value as? String).flatMap(Double.init)
        }
        let wide = number(width).map { min(max($0.rounded(), 320), 3840) } ?? 1280
        let high = number(height).map { min(max($0.rounded(), 240), 2160) } ?? 800
        return NSSize(width: wide, height: high)
    }

    /// A whole number an agent gave, within `range`, or `fallback` when it
    /// gave none: a number or one written as text, never true or false.
    static func count(_ value: Any?, _ fallback: Int, _ range: ClosedRange<Int>) -> Int {
        var given: Double?
        if let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() { given = number.doubleValue }
        if let text = value as? String { given = Double(text) }
        guard let given, given.isFinite else { return fallback }
        return Int(min(max(given.rounded(.down), Double(range.lowerBound)), Double(range.upperBound)))
    }

    /// Whether text has a control character in it: none belongs in a header
    /// or a user agent. Scalars, not characters: "\r\n" is one character,
    /// and neither "\r" nor "\n".
    static func controlled(_ text: String) -> Bool {
        text.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) }
    }

    /// A mock as an agent asked for it, checked, as the inspector's script
    /// takes it: an address (a part of it, or /a pattern/), and a status,
    /// headers and body to answer with, or a failure; a delay, a method and
    /// a number of uses if it gives them.
    static func mock(_ request: [String: Any]) throws -> [String: Any] {
        guard let url = request["url"] as? String, !url.isEmpty, url.count <= 2000 else {
            throw AgentRefusal(code: "bad_request", message: "mock_request needs url: part of an address, or /a pattern/")
        }
        if url.count > 2, url.hasPrefix("/"), let end = url.lastIndex(of: "/"), end != url.startIndex {
            let body = String(url[url.index(after: url.startIndex)..<end])
            guard (try? NSRegularExpression(pattern: body)) != nil else {
                throw AgentRefusal(code: "bad_request", message: "That pattern isn't a regular expression")
            }
        }
        var spec: [String: Any] = ["url": url, "status": count(request["status"], 200, 100...599),
                                   "delay": count(request["delay"], 0, 0...60000)]
        if let method = request["method"] as? String {
            guard method.range(of: "^[A-Za-z]{1,16}$", options: .regularExpression) != nil else {
                throw AgentRefusal(code: "bad_request", message: "method is a word, such as GET or POST")
            }
            spec["method"] = method.uppercased()
        }
        if request["times"] != nil { spec["times"] = count(request["times"], 1, 1...10000) }
        if let fail = request["fail"] {
            let kinds = ["General", "AccessControl", "Cancellation", "Timeout"]
            if fail as? Bool == true {
                spec["fail"] = "General"
            } else if let kind = fail as? String, let found = kinds.first(where: { $0.lowercased() == kind.lowercased() }) {
                spec["fail"] = found
            } else if fail as? Bool != false {
                throw AgentRefusal(code: "bad_request", message: "fail is true, or General, AccessControl, Cancellation or Timeout")
            }
        }
        var headers: [String: String] = [:]
        if let given = request["headers"] {
            guard let given = given as? [String: Any], given.count <= 100 else {
                throw AgentRefusal(code: "bad_request", message: "headers is an object of names and values")
            }
            for (name, value) in given {
                let text = (value as? String) ?? (value as? NSNumber)?.stringValue ?? ""
                guard name.range(of: "^[!#$%&'*+.^_`|~0-9A-Za-z-]{1,100}$", options: .regularExpression) != nil,
                      !AgentRules.controlled(text), text.count <= 8000 else {
                    throw AgentRefusal(code: "bad_request", message: "A header \(name.prefix(100)) that can't be sent")
                }
                headers[name] = text
            }
        }
        let typed = headers.first { $0.key.lowercased() == "content-type" }?.value
        if let json = request["json"] {
            guard JSONSerialization.isValidJSONObject(["v": json]),
                  let data = try? JSONSerialization.data(withJSONObject: json, options: [.fragmentsAllowed, .withoutEscapingSlashes]) else {
                throw AgentRefusal(code: "bad_request", message: "json couldn't be written as JSON")
            }
            spec["body"] = String(decoding: data, as: UTF8.self)
            spec["mimeType"] = typed ?? "application/json"
        } else if let body = request["body"] {
            guard let text = body as? String else { throw AgentRefusal(code: "bad_request", message: "body is text; json takes anything else") }
            spec["body"] = text
            spec["base64"] = request["base64"] as? Bool == true
            spec["mimeType"] = typed ?? "text/plain"
        } else {
            spec["mimeType"] = typed ?? "text/plain"
        }
        guard ((spec["body"] as? String)?.utf8.count ?? 0) <= 10 << 20 else {
            throw AgentRefusal(code: "bad_request", message: "A mock's body is 10 MB at most")
        }
        if let type = spec["mimeType"] as? String {
            spec["mimeType"] = type.split(separator: ";").first.map { String($0).trimmingCharacters(in: .whitespaces) } ?? type
        }
        spec["headers"] = headers
        return spec
    }

    /// The name a client gives itself, as it may be shown: printable, short,
    /// and never empty. It is the client's word, and the question says whose
    /// program asked beside it.
    static func clientName(_ raw: Any?) -> String {
        let text = (raw as? String ?? "").unicodeScalars
            .filter { !CharacterSet.controlCharacters.contains($0) && !"“”\"".unicodeScalars.contains($0) }
        let name = String(String.UnicodeScalarView(text)).trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? "A coding agent" : String(name.prefix(40))
    }
}

extension AgentRules {
    /// An agent's name as the window says it: a number after it for any but
    /// the first of that name, as a copied file has.
    nonisolated static func called(_ client: String, _ number: Int) -> String {
        number > 1 ? "\(client) \(number)" : client
    }

    /// The number for an agent come while those in `taken` are there, by the
    /// names the window calls them: the lowest that makes a name none of them
    /// has. Names, not clients: an agent may call itself "Claude Code 2".
    nonisolated static func number(for client: String, among taken: [String]) -> Int {
        let taken = Set(taken.map { $0.lowercased() })
        var number = 1
        while taken.contains(called(client, number).lowercased()) { number += 1 }
        return number
    }
}

/// How fast an agent acts where it is signed in as you, or in a tab of
/// yours: a few steps at once, then about five a second — a quick person's
/// speed. Too fast and they wait their turn. Reading, and pages with
/// nothing of yours in them, aren't held back (AgentRules.paced).
struct AgentPace {
    var burst = 8.0
    var perSecond = 5.0
    private var tokens: Double?
    private var last: TimeInterval?

    /// How long the next request waits, asked at `now`.
    mutating func delay(at now: TimeInterval) -> TimeInterval {
        var have = tokens ?? burst
        if let last { have = min(burst, have + max(0, now - last) * perSecond) }
        last = now
        have -= 1
        tokens = have
        return have >= 0 ? 0 : -have / perSecond
    }
}

/// A refusal: a code an agent can branch on, what happened, what to do.
struct AgentRefusal: Error {
    let code: String
    let message: String
    var hint = ""

    var said: [String: Any] {
        var out: [String: Any] = ["code": code, "message": message]
        let hint = hint.isEmpty ? Self.next[code] ?? "" : hint
        if !hint.isEmpty { out["hint"] = hint }
        return ["error": out]
    }

    /// What to try next where the refusal says nothing closer: an agent told
    /// only what went wrong turned to the person for it.
    private static let next = [
        "no_answer": "The page may be busy: outline_page shows what is there now, and a longer timeout gives it more time.",
        "timeout": "outline_page shows what is there now. Wait for something else, or longer.",
        "obscured": "Close what covers it: outline_page shows that banner, menu or dialog. Then try again.",
        "not_visible": "Open what it is in first (a menu, a tab, a section), or use what is shown instead: outline_page lists that.",
        "disabled": "Something before it is missing: outline_page shows which field or choice is empty or refused.",
        "file_input": "attach_file gives it files from your folder.",
        "no_option": "outline_page shows the options it has.",
        "out_of_view": "scroll the part of the page it is in, then outline_page again.",
        "not_editable": "Look for an Edit button, or another field: outline_page shows both.",
        "not_clicked": "scroll to it, or outline_page and use the element inside it.",
        "asleep": "Open its address in a tab of your own with open_tab.",
        "page": "Try once more; if it says the same, navigate to the address again.",
        "busy": "Wait for that answer, then call this again.",
        "no_picture": "Try once more, or read the page with outline_page.",
        "no_pdf": "read_page gives the page's text, and screenshot its picture.",
        "inspector": "navigate to the address again, which starts it afresh.",
    ]
}

// MARK: - one connection

@MainActor
final class AgentSession: ObservableObject, Identifiable {
    let id = UUID()
    fileprivate let fd: Int32
    /// Which program connected, as macOS says: "python3, started by claude".
    let program: String
    /// The folder its project is in, as its helper says: agents of one
    /// project start in the space the last one used (SpaceChoice).
    fileprivate(set) var project = ""
    /// The space of yours it works in now: its live tab's, or the one you
    /// were on as it came. Its card is there, and a line in the others.
    @Published fileprivate(set) var space: UUID?
    /// That space, with more than one in its window to tell apart.
    var place: Space? {
        guard let spaces = browser?.agentSpaces, spaces.count > 1 else { return nil }
        return spaces.first { $0.id == space }
    }
    /// That space, if it isn't the one on screen.
    var away: Space? { place.flatMap { $0.id == browser?.washSpace.id ? nil : $0 } }
    /// The same, with no page of its own here either: a line, not its card.
    var elsewhere: Space? { pagesHere.isEmpty ? away : nil }
    /// What it calls itself: what AgentTrust remembers it by, and what its
    /// pages left and its profiles are kept under. Never shown on its own:
    /// see `name`.
    @Published fileprivate(set) var client = ""
    /// Which of the agents there now that call themselves that it is, from 1
    /// (AgentRules.number), the same for as long as it is connected.
    @Published fileprivate(set) var number = 1
    /// What the window calls it: "Claude Code", and "Claude Code 2" for
    /// another that came while the first was there.
    var name: String { AgentRules.called(client, number) }
    @Published fileprivate(set) var consent = AgentConsent()
    /// The window it asked in, and works in.
    weak var browser: Browser?
    /// When the question went up: a click in its first half second is taken
    /// as one meant for whatever was there before.
    fileprivate(set) var asked = Date()
    /// The same moment on the clock events are stamped with.
    fileprivate(set) var askedUptime: TimeInterval = 0
    /// "Let it see my open tabs", as ticked in the question so far.
    @Published fileprivate(set) var wantsTabs = false
    /// The question's ticks shown, under its More… (AgentQuestion): the
    /// folder's panel is made then, before its box can be clicked.
    @Published var showsMore = false {
        didSet { if showsMore { AgentControl.shared.readyFolderPanel() } }
    }
    /// Only looking (`lun context`): answered with your dev tabs, if it is
    /// remembered with them, and gone; never a question, a card or a tab.
    fileprivate(set) var peek = false
    /// "Use my dev servers", as ticked in the question so far: off until
    /// you tick it, as your own tabs are.
    @Published fileprivate(set) var wantsDevServers = false
    /// The folder picked in the question so far for its files, and why the
    /// one picked last couldn't be.
    @Published fileprivate(set) var wantsFolder: URL?
    /// The folder's panel is up, or about to be: its box shows ticked
    /// from the click on.
    @Published fileprivate(set) var choosingFolder = false
    @Published fileprivate(set) var folderRefused: String?
    /// The folder you picked for it when it was allowed: downloads go there,
    /// and a file chooser is answered only from there (AgentFiles). Nil, its
    /// own in your downloads (`files(make:)`).
    fileprivate(set) var folder: URL?
    /// It may have your saved passwords filled (AgentSignIn): allowed by a
    /// question that said so.
    fileprivate var passwords = false
    /// The ones filled for it, taken out of what it is answered.
    fileprivate var filled: Set<String> = []
    /// What it saved there, oldest first, as the column names it.
    @Published fileprivate(set) var files: [AgentFile] = []
    fileprivate var downloads: [AgentDownload] = []
    /// The files attach holds for the chooser its click is about to open,
    /// in that tab only; taken by the chooser, or dropped once the click
    /// has answered.
    fileprivate var attaching: (tab: Tab.ID, files: [URL])?
    fileprivate var attached: [String]?
    /// Let in without asking: remembered (AgentTrust).
    @Published fileprivate(set) var auto = false
    /// Just let in without asking: the column's line says so out loud for a
    /// few seconds.
    @Published fileprivate(set) var justAdmitted = false
    /// The program that started it, as its signature says, once checked at
    /// hello; nil if it couldn't be.
    @Published fileprivate(set) var launcher: AgentLauncher?
    /// The process that connected, as the kernel names it.
    fileprivate var token: audit_token_t?
    /// It said hello: no longer a silent connection.
    fileprivate var greeted = false
    /// Working now: a request in hand, or one a moment ago. Connected and
    /// quiet, the line says so (an agent that finished its turn without
    /// disconnecting keeps its connection until it goes idle for good).
    @Published fileprivate(set) var busy = true
    /// When it last asked for something, or was last answered.
    fileprivate var stirred = Date()
    /// The tab it is working in now, wearing the dot (Tab.agentWorking).
    fileprivate weak var workingOn: Tab?
    /// Its Stop, as drawn: in the column's foot or the strip.
    weak var stopButton: NSView?
    /// The Agent Lab's row for the request in hand.
    fileprivate var step: Int?
    /// What it did: the bar over a page of its own you watch lists it
    /// (AgentWatchBar), and its summary once it is done (AgentDone).
    @Published fileprivate(set) var steps = LabSteps()
    /// Its own row for the request in hand.
    fileprivate var trail: Int?
    /// The tabs of yours it worked in (a dev server's), in the order it
    /// came to them: listed under its card, a click away.
    @Published fileprivate(set) var yours: [Tab.ID] = []
    /// Those still open, as its card lists them.
    var yourTabs: [Tab] {
        guard let browser else { return [] }
        return yours.compactMap { id in browser.tabs.first { $0.id == id } }
    }

    /// Why Allow can't be remembered, or nil when it is: for the log and
    /// the bench. The question says it plainly (AgentQuestion).
    var notRemembered: String? {
        guard AgentTrust.shared.usable || drawn else { return "this copy of Lun has nowhere safe to keep it" }
        guard let launcher else { return "Lun couldn't tell which program started it" }
        return launcher.unrememberable
    }

    /// Always Allow would know it only by where it is (AgentLauncher.byPlace).
    var knownByPlace: Bool { notRemembered == nil && launcher?.byPlace == true }

    /// Only drawn (showForTest): as a copy that can keep an agent draws it.
    fileprivate var drawn = false

    fileprivate var source: DispatchSourceRead?
    /// What is still to be sent, and the source that sends it once the
    /// client reads again: a client that stops reading never holds the app.
    fileprivate var outbox = Data()
    fileprivate var writer: DispatchSourceWrite?
    /// Its window closing ends it, asked or allowed.
    fileprivate var closing: NSObjectProtocol?
    fileprivate var bytes = Data()
    fileprivate var inbox: [[String: Any]] = []
    fileprivate var working = false
    /// The request in hand, by the number its client gave it, and what calls
    /// it off.
    fileprivate var current: Int?
    fileprivate var cancel: (() -> Void)?
    /// How many requests it has made: what still waits for one that has been
    /// answered stops once another has begun.
    fileprivate var turn = 0
    fileprivate var hello: (([String: Any]) -> Void)?
    fileprivate var pace = AgentPace()

    /// p1 → the tab it names. Its own tabs, and yours once listed.
    fileprivate(set) var pages: [String: Tab.ID] = [:]
    /// The tabs it opened, and the ones those opened.
    @Published fileprivate(set) var own: Set<Tab.ID> = [] {
        didSet {
            // Its card lists its pages, and the column makes room for them.
            AgentControl.shared.objectWillChange.send()
        }
    }
    /// Its pages of its own, as its card lists them: in the order it opened them.
    var ownPages: [Tab] { browser?.agentPages.filter { own.contains($0.id) } ?? [] }
    /// The ones its card lists in the space on screen: another space's are
    /// on its card there.
    var pagesHere: [Tab] { browser?.agentPagesHere(ownPages, home: space) ?? [] }
    /// Its card lists every page, not only the first five.
    @Published fileprivate(set) var showsAllPages = false
    /// p1 → the number of its last read.
    fileprivate var snaps: [String: Int] = [:]
    /// Its headless pages' cookies and storage: a store of its own, in
    /// memory, made with its first headless page and gone with it.
    fileprivate var store: WKWebsiteDataStore?
    private var counter = 0

    fileprivate init(fd: Int32, program: String) {
        self.fd = fd
        self.program = program
    }

    fileprivate func handle(for tab: Tab) -> String {
        if let found = pages.first(where: { $0.value == tab.id }) { return found.key }
        counter += 1
        let handle = "p\(counter)"
        pages[handle] = tab.id
        return handle
    }

    fileprivate func forget(_ handle: String) {
        pages[handle] = nil
        snaps[handle] = nil
    }
}

// MARK: - the listener

@MainActor
final class AgentControl: ObservableObject {
    static let shared = AgentControl()
    static let log = Logger(subsystem: "com.lunbrowser.lun", category: "Agent")

    /// In a folder of its own beside the session file, 0700 and this
    /// user's: a test world's is its own. A Lun folder too deep for a
    /// socket's path has it in a short folder instead (AgentSocketPlace).
    static var folder: URL { URL(fileURLWithPath: AgentSocketPlace.folder(for: Store.folder.path), isDirectory: true) }
    static var socket: URL { folder.appendingPathComponent(AgentSocketPlace.name) }
    /// Past this much unsent, a client isn't reading, and is let go.
    static let most = 64 << 20
    /// The largest PDF handed over, which is sent as text a third longer:
    /// under `most`, or the agent would be let go for asking.
    static let largestPDF = 45 << 20
    /// After Don't Allow or Stop, no new question for this long.
    static let quiet: TimeInterval = 10
    /// Asked nothing for this long, an allowed agent is shown as idle, and
    /// its tab's dot goes…
    static let idle: TimeInterval = 8
    /// …and for this long, let go: a client still running asks again (or is
    /// let in again, if remembered) on its next request.
    static let letGo: TimeInterval = 300
    /// Where the element lists live in each page, apart from the bench's.
    static let key = "__searchAgent"

    /// Every connection there is: saying hello, asking, or allowed. Several
    /// agents at once, each in pages of its own, listed under its card.
    @Published private(set) var sessions: [AgentSession] = []
    /// The one the column, the strip and File › Stop Agent name: the first
    /// allowed, or the first there is.
    @Published private(set) var session: AgentSession?
    /// The one whose question is up. One at a time: the next comes up once
    /// it is answered, and waits until then.
    @Published private(set) var asking: AgentSession?
    /// The agents waiting to be answered, the one asked now among them:
    /// with two or more, the question offers Don't Allow All.
    var waiting: Int { sessions.filter { $0.consent.state == .asking }.count }
    /// Whether an agent holds a handle to this tab: its page stays in the
    /// window the agent found it in (PageHandover.swift), so the handle still
    /// answers there.
    func knows(_ id: Tab.ID) -> Bool { sessions.contains { $0.pages.values.contains(id) } }
    /// Whether a page of an allowed agent's own asks a passkey here, and the
    /// window it works in, where the Mac's sheet comes up (Passkeys.forAgent).
    func passkeyWindow(for tab: Tab) -> (allowed: Bool, window: NSWindow?) {
        guard tab.agent, let session = sessions.first(where: { $0.consent.state == .allowed && $0.own.contains(tab.id) })
        else { return (false, nil) }
        return (true, session.browser?.window)
    }
    /// No more than this many at once.
    static let crowd = 8
    /// The allowed agents working in a window, each with its card, pill or
    /// icon and its own Stop there.
    func shown(in browser: Browser) -> [AgentSession] {
        sessions.filter { $0.consent.state == .allowed && $0.browser === browser }
    }
    /// A question a headless page asked — alert, confirm, prompt — held for
    /// its agent to answer (handle_dialog): nobody else can see the page.
    struct HeldDialog {
        let id = UUID()
        let kind: String
        let message: String
        let initial: String?
        let answer: (Bool, String?) -> Void
    }
    private var dialogs: [Tab.ID: HeldDialog] = [:]
    /// What each agent did in each tab of its own, for export_test
    /// (AgentRecorder).
    private var trails: [Tab.ID: [[String: Any]]] = [:]
    /// The device each headless page is shown as (AgentDevices), for
    /// list_tabs.
    private var devices: [Tab.ID: String] = [:]

    private func note(_ tab: Tab, _ step: [String: Any]) {
        var trail = trails[tab.id, default: []]
        guard trail.count < AgentRecorder.most else { return }
        trail.append(step)
        trails[tab.id] = trail
    }

    /// An element's box as the page's script says it.
    private static func box(_ page: [String: Any]) -> [Double]? {
        (page["box"] as? [Any])?.compactMap { ($0 as? NSNumber)?.doubleValue }
    }

    /// An element's verb, with the element described just before it acts
    /// and the step kept once it has worked.
    private func recorded(_ verb: String, _ request: [String: Any], _ session: AgentSession, _ browser: Browser,
                          _ answer: @escaping ([String: Any]) -> Void,
                          _ act: @escaping (@escaping ([String: Any]) -> Void) throws -> Void) throws {
        let (tab, _, snap, index) = try element(request, session, browser)
        page(tab, session, PageScripts.locate(key: Self.key, snap: snap, index: index)) { [weak self] found in
            let at = (try? found.get()) ?? [:]
            self?.located(session, at, typed: verb == "type" ? request["text"] as? String : nil,
                          appended: verb == "type" && request["replace"] as? Bool == false,
                          chose: verb == "select" ? request["value"] as? String : nil)
            let box = Self.box(at)
            let yours = browser.tabs.contains { $0 === tab }
            let go: () -> Void = {
                // Marked where it acts, in a tab of yours.
                if yours { AgentMarks.shared.mark(tab, verb: AgentPhrases.mark(verb), box: box) }
                // What the field held, and where, are for the line only, never a test's.
                var bare = at
                bare["before"] = nil
                bare["box"] = nil
                let kept: ([String: Any]) -> Void = { [bare] out in
                    if out["error"] == nil { self?.note(tab, AgentRecorder.step(verb, request, at: bare)) }
                    answer(out)
                }
                do {
                    try act(kept)
                } catch let refusal as AgentRefusal {
                    answer(refusal.said)
                } catch {
                    answer(AgentRefusal(code: "internal", message: error.localizedDescription).said)
                }
            }
            // On a site you chose, a step that sends a form waits for you,
            // the button it would press marked on the page while it asks, and
            // what the form would send read as it asks and after.
            let types = verb == "type"
            let submits = verb == "click" ? at["submits"] as? Bool == true : types && request["submit"] as? Bool == true
            guard submits, let self, AgentAsk.shared.asks(tab.address) else { return go() }
            let typing = types ? (text: request["text"] as? String ?? "", replace: request["replace"] as? Bool ?? true) : nil
            let look = PageScripts.asked(key: Self.key, snap: snap, index: index)
            page(tab, session, look) { [weak self] found in
                let now = (try? found.get()) ?? [:]
                let name = at["name"] as? String ?? ""
                let element = LabSteps.element(role: at["role"] as? String ?? "", name: name)
                let clear = AgentAsk.shared.clear(tab, client: session.name, session: session.id, what: types ? "Enter in \(element)" : element,
                                                  submits: true, press: types ? "Enter" : name.isEmpty ? element : "“\(name)”",
                                                  form: AgentAskForm(now, typing: typing),
                                                  resume: { [weak self] in self?.run(verb, request, in: session, answer) },
                                                  refuse: { answer($0.said) })
                guard !clear else { return go() }
                guard AgentAsk.shared.question(for: tab) != nil else { return }
                AgentMarks.shared.hold(tab, verb: AgentMarks.asking, box: Self.box(now) ?? box) { [weak self, weak tab, weak session] place in
                    guard let self, let tab, let session else { return place(nil) }
                    self.page(tab, session, look) { found in
                        guard let now = try? found.get(), now["gone"] == nil else { return place(nil) }
                        AgentAsk.shared.tell(tab, form: AgentAskForm(now, typing: typing))
                        place(Self.box(now))
                    }
                }
            }
        }
    }
    /// Each headless page's inspector (AgentInspector), recording its
    /// console and network from before its first load.
    private var inspectors: [Tab.ID: AgentInspector] = [:]
    /// How long a page's question waits for its agent before it is
    /// dismissed, so a page left asking holds nothing for ever.
    static let dialogPatience: TimeInterval = 120
    /// The tallest whole-page picture, in points: a longer page is cut.
    static let tallest: CGFloat = 8000
    private(set) var running = false
    private var listener: Int32 = -1
    private var accepting: DispatchSourceRead?
    private var quietUntil = Date.distantPast
    /// Looks at an allowed agent every few seconds: busy, idle, gone idle.
    private var watch: Timer?
    /// The window showing the first allowed agent's Stop.
    @Published private(set) var shownIn: ObjectIdentifier?
    /// The tabs of yours an allowed agent worked in (a dev server's): each
    /// has the agent's line under its page (AgentYourLine), and the stage
    /// makes room for it.
    @Published private(set) var lined: Set<Tab.ID> = []

    // MARK: starting and stopping

    /// Listening with the setting off: an agent may connect and say hello,
    /// and nothing else, and the question it gets says that allowing it
    /// turns the setting on. Without this a new agent was told to find the
    /// setting, after half a minute's wait, and the person told nothing.
    var dormant: Bool { !Shared.prefs.agents }

    func start() {
        // Your dev tabs are recorded only with the setting on, not while
        // it is off and only listening.
        DevTabRecorder.shared.set(!dormant)
        guard !running, let fd = Self.listen() else { return }
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
        source.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.accept() } }
        source.resume()
        accepting = source
        listener = fd
        running = true
        Self.log.notice("\(self.dormant ? "listening, to ask" : "listening", privacy: .public)")
    }

    /// The listening socket, made where nobody else can reach it: in a
    /// folder this user owns, 0700, that is no link to somewhere else. The
    /// process's umask is left alone; the folder is what keeps others out
    /// between the socket being made and its mode set, and the mode is set
    /// on the socket itself, never through a link.
    static func listen(at place: URL? = nil) -> Int32? {
        let socket = place ?? socket, folder = socket.deletingLastPathComponent()
        let dir = folder.path, name = socket.lastPathComponent, path = socket.path
        try? FileManager.default.createDirectory(at: folder.deletingLastPathComponent(), withIntermediateDirectories: true)
        if mkdir(dir, 0o700) != 0, errno != EEXIST { return nil }
        // The folder opened once, never through a link, and checked as
        // opened; what can be is done relative to it. bind itself can't be:
        // macOS's bindat isn't in the SDK, and changing directory is the
        // whole process's, as the umask is. So the socket is bound by its
        // path, and the folder at that path checked afterwards to be the
        // very one opened — still this user's, 0700, never a link.
        let folderFD = open(dir, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        guard folderFD >= 0 else {
            log.error("the agent folder isn't a folder of this user's; not listening")
            return nil
        }
        defer { close(folderFD) }
        var info = stat()
        guard fstat(folderFD, &info) == 0, info.st_mode & S_IFMT == S_IFDIR, info.st_uid == getuid(),
              fchmod(folderFD, 0o700) == 0 else {
            log.error("the agent folder isn't a folder of this user's; not listening")
            return nil
        }
        unlinkat(folderFD, name, 0)
        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let room = MemoryLayout.size(ofValue: address.sun_path)
        guard path.utf8.count < room else { close(fd); return nil }
        withUnsafeMutablePointer(to: &address.sun_path) { sun in
            sun.withMemoryRebound(to: CChar.self, capacity: room) { _ = strlcpy($0, path, room) }
        }
        let size = socklen_t(MemoryLayout<sockaddr_un>.size)
        let bound = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, size) }
        }
        var there = stat()
        guard bound == 0, lstat(dir, &there) == 0, there.st_dev == info.st_dev, there.st_ino == info.st_ino,
              fchmodat(folderFD, name, 0o600, AT_SYMLINK_NOFOLLOW) == 0, Darwin.listen(fd, 4) == 0 else {
            close(fd)
            unlinkat(folderFD, name, 0)
            return nil
        }
        fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
        return fd
    }

    func stop() {
        for each in sessions { end(each, "the setting was turned off") }
        once = [:]
        DevTabRecorder.shared.set(false)
        guard running else { return }
        accepting?.cancel()
        accepting = nil
        close(listener)
        listener = -1
        unlink(Self.socket.path)
        running = false
        Self.log.notice("closed")
    }

    private func accept() {
        let fd = Darwin.accept(listener, nil, nil)
        guard fd >= 0 else { return }
        // Only this user. The file's mode already says so; this says it
        // again, for the day the folder's permissions are not what they were.
        var uid = uid_t(0)
        var gid = gid_t(0)
        guard getpeereid(fd, &uid, &gid) == 0, uid == getuid() else {
            close(fd)
            Self.log.notice("refused a connection from another user")
            return
        }
        var quietly = Int32(1)
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &quietly, socklen_t(MemoryLayout<Int32>.size))
        fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
        if sessions.count >= Self.crowd || Date() < quietUntil {
            let busy = sessions.count >= Self.crowd
            let refusal = AgentRefusal(
                code: busy ? "busy" : "not_now",
                message: busy ? "\(Self.crowd) agents are using Lun already" : "Lun was just told no, or stopped",
                hint: busy ? "Wait for one to finish." : "Ask again in a few seconds, once."
            )
            Self.write(refusal.said, to: fd)
            close(fd)
            Self.log.notice("refused a connection: \(busy ? "busy" : "too soon", privacy: .public)")
            return
        }
        let session = AgentSession(fd: fd, program: Self.program(of: fd))
        session.token = AgentIdentity.token(of: fd)
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
        source.setEventHandler { [weak self, weak session] in
            MainActor.assumeIsolated { if let self, let session { self.read(session) } }
        }
        // The socket goes with the source, and only then: nothing reads or
        // writes a number that may already be someone else's.
        source.setCancelHandler { close(fd) }
        session.source = source
        sessions.append(session)
        show()
        source.resume()
        // A client that connects and says nothing doesn't keep the only
        // place: hello within a few seconds, or it is let go.
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self, weak session] in
            guard let self, let session, has(session), !session.greeted else { return }
            end(session, "it said nothing")
        }
        Self.log.notice("connected: \(session.program, privacy: .public)")
    }

    /// The program at the other end, and the one that started it — what the
    /// question says beside the name the client gives itself.
    static func program(of fd: Int32) -> String {
        var pid = pid_t(0)
        var size = socklen_t(MemoryLayout<pid_t>.size)
        // SOL_LOCAL, LOCAL_PEERPID.
        guard getsockopt(fd, 0, 0x002, &pid, &size) == 0, pid > 0 else { return "" }
        let (name, parent) = process(pid)
        let parentName = parent > 1 ? process(parent).name : ""
        return parentName.isEmpty || parentName == name ? name : "\(name), started by \(parentName)"
    }

    /// Named from its executable's path where it can be read (the kernel's
    /// own name is the file's, cut to 16 characters: Claude Code's reads
    /// "2.1.332"), as AgentLauncher.called names it.
    private static func process(_ pid: pid_t) -> (name: String, parent: pid_t) {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { return ("", 0) }
        var name = withUnsafeBytes(of: info.kp_proc.p_comm) { raw in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
        var path = [UInt8](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let length = proc_pidpath(pid, &path, UInt32(path.count))
        if length > 0 {
            let called = AgentLauncher.called(String(decoding: path.prefix(Int(length)), as: UTF8.self))
            if !called.isEmpty { name = called }
        }
        return (name, info.kp_eproc.e_ppid)
    }

    // MARK: reading and writing

    private func read(_ session: AgentSession) {
        var chunk = [UInt8](repeating: 0, count: 65536)
        let count = Darwin.read(session.fd, &chunk, chunk.count)
        if count <= 0 {
            if count == 0 || errno != EAGAIN { end(session, "the connection closed") }
            return
        }
        session.bytes.append(contentsOf: chunk[0..<count])
        // A line that never ends is not a request, and a pile of them is
        // not something a person's pace explains.
        if session.bytes.count > 1_000_000 || session.inbox.count > 32 {
            say(AgentRefusal(code: "too_much", message: "Too much at once").said, to: session)
            end(session, "it sent too much")
            return
        }
        while let newline = session.bytes.firstIndex(of: 0x0A) {
            let line = session.bytes[session.bytes.startIndex..<newline]
            session.bytes = Data(session.bytes[session.bytes.index(after: newline)...])
            guard !line.isEmpty else { continue }
            guard let request = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else {
                say(AgentRefusal(code: "bad_request", message: "Not a JSON object").said, to: session)
                continue
            }
            // Out of turn, or it would wait for what it is there to end.
            if request["do"] as? String == "cancel" {
                if let n = request["of"] as? Int { cancel(n, session) }
                continue
            }
            session.inbox.append(request)
        }
        pump(session)
    }

    private func say(_ answer: [String: Any], to session: AgentSession) {
        guard has(session) else { return }
        var out = (try? JSONSerialization.data(withJSONObject: answer)) ?? Data(#"{"error":{"code":"internal","message":"unwritable answer"}}"#.utf8)
        out.append(0x0A)
        session.outbox.append(out)
        guard session.outbox.count <= Self.most else {
            session.outbox = Data()
            end(session, "it stopped reading")
            return
        }
        flush(session)
    }

    /// As much as the socket takes now; the rest when it takes more.
    private func flush(_ session: AgentSession) {
        while !session.outbox.isEmpty {
            let sent = session.outbox.withUnsafeBytes { Darwin.write(session.fd, $0.baseAddress!, $0.count) }
            if sent > 0 { session.outbox.removeFirst(sent); continue }
            if sent < 0, errno == EAGAIN { break }
            session.outbox = Data()
            if has(session), session.consent.state != .ended { end(session, "the connection closed") }
            return
        }
        if session.outbox.isEmpty {
            session.writer?.cancel()
            session.writer = nil
        } else if session.writer == nil {
            let writer = DispatchSource.makeWriteSource(fileDescriptor: session.fd, queue: .main)
            writer.setEventHandler { [weak self, weak session] in
                MainActor.assumeIsolated { if let self, let session { self.flush(session) } }
            }
            session.writer = writer
            writer.resume()
        }
    }

    /// One small answer to a connection that never becomes a session.
    private static func write(_ answer: [String: Any], to fd: Int32) {
        guard var out = try? JSONSerialization.data(withJSONObject: answer) else { return }
        out.append(0x0A)
        _ = out.withUnsafeBytes { Darwin.write(fd, $0.baseAddress!, $0.count) }
    }

    /// The next request, once the one before has its answer, at the pace.
    private func pump(_ session: AgentSession) {
        guard has(session), !session.working, let request = session.inbox.first else { return }
        let verb = request["do"] as? String ?? ""
        switch session.consent.verdict(for: verb) {
        case .wait:
            return
        case .refuse(let code):
            session.inbox.removeFirst()
            say(reply(AgentRefusal(code: code, message: refusalText(code)).said, to: request), to: session)
            Self.log.notice("\(verb, privacy: .public) refused: \(code, privacy: .public)")
            pump(session)
            return
        case .go:
            break
        }
        session.inbox.removeFirst()
        session.working = true
        session.current = request["n"] as? Int
        if verb != "hello" {
            session.stirred = Date()
            if !session.busy { session.busy = true }
        }
        let delay = paced(verb, request, session) ? session.pace.delay(at: ProcessInfo.processInfo.systemUptime) : 0
        session.turn += 1
        let turn = session.turn
        // Called off before it began (cancel): nothing is done.
        session.cancel = { [weak self, weak session] in
            guard let session else { return }
            session.cancel = nil
            session.working = false
            self?.pump(session)
        }
        let begin: () -> Void = { [weak self, weak session] in
            guard let self, let session, has(session), session.turn == turn, session.working else { return }
            var answered = false
            // A row in the Lab's steps, for everything but hello.
            let handle = request["page"] as? String ?? (request["element"] as? String).map { String($0.split(separator: ".").first ?? "") }
            let step = verb == "hello" ? nil : AgentLab.shared.began(verb, request, tab: handle.flatMap { session.pages[$0] })
            session.step = step
            let trail = verb == "hello" ? nil : session.steps.begin(verb, target: LabSteps.target(verb, request),
                                                                    tab: handle.flatMap { session.pages[$0] },
                                                                    at: ProcessInfo.processInfo.systemUptime)
            session.trail = trail
            let answer: ([String: Any]) -> Void = { [weak self, weak session] out in
                guard !answered, let self, let session else { return }
                answered = true
                session.cancel = nil
                let code = ((out["error"] as? [String: Any])?["code"] as? String) ?? "ok"
                AgentLab.shared.ended(step, error: code == "ok" ? nil : code)
                if session.step == step { session.step = nil }
                if let trail {
                    session.steps.end(trail, error: code == "ok" ? nil : code, at: ProcessInfo.processInfo.systemUptime)
                    if session.trail == trail { session.trail = nil }
                }
                var out = out
                if code == "ok", Self.carriesNotes.contains(verb) {
                    let notes = AgentNotes.shared.takeForStep(session)
                    if !notes.isEmpty { out["person_notes"] = AgentNotes.handed(notes) }
                }
                Self.log.notice("\(verb, privacy: .public) \(request["page"] as? String ?? request["element"] as? String ?? "", privacy: .public) \(code, privacy: .public)")
                if !session.filled.isEmpty { out = AgentSignIn.without(session.filled, in: out) }
                self.say(self.reply(out, to: request), to: session)
                session.working = false
                session.stirred = Date()
                self.pump(session)
            }
            // One answer, always: a page that never replies doesn't hold the
            // agent, or the next request, for ever. You, answering the
            // question, are not on a clock; nor is a request that waits on
            // you (get_selection's wait, its picker's 60 s unless it says),
            // for as long as it asked to wait.
            session.cancel = {
                answer(AgentRefusal(code: "cancelled", message: "The agent stopped waiting for this").said)
            }
            if verb != "hello" {
                let waiting = min(max(request["wait"] as? Double ?? (request["pick"] as? Bool == true ? 60 : 0), 0), 600)
                let patience = max(min(60, (request["timeout"] as? Double ?? 20) + 15), waiting + 15)
                DispatchQueue.main.asyncAfter(deadline: .now() + patience) {
                    answer(AgentRefusal(code: "no_answer", message: "No answer within \(Int(patience)) s").said)
                }
            }
            self.run(verb, request, in: session, answer)
        }
        if delay > 0 { DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: begin) } else { begin() }
    }

    /// Whether a request is held to a person's pace.
    private func paced(_ verb: String, _ request: [String: Any], _ session: AgentSession) -> Bool {
        let handle = request["page"] as? String ?? (request["element"] as? String).map { String($0.split(separator: ".").first ?? "") }
        let id = handle.flatMap { session.pages[$0] }
        let asYou = id.map { id in !session.own.contains(id) || session.ownPages.first { $0.id == id }?.asYou != false } ?? (request["live"] as? Bool == true)
        return AgentRules.paced(verb, asYou: asYou)
    }

    /// The agent's client called off a request ("the person pressed Esc
    /// there"): not begun, it never is; begun, what it waits for or asks of
    /// you is taken down, and the next request comes straight on.
    private func cancel(_ n: Int, _ session: AgentSession) {
        if let waiting = session.inbox.firstIndex(where: { $0["n"] as? Int == n }) {
            session.inbox.remove(at: waiting)
            return
        }
        guard session.working, session.current == n else { return }
        AgentAsk.shared.withdraw(session: session.id)
        AgentArrange.shared.withdraw(session: session.id)
        AgentPicks.shared.abandon(session.id)
        session.cancel?()
    }

    private func reply(_ out: [String: Any], to request: [String: Any]) -> [String: Any] {
        var out = out
        if let n = request["n"] { out["n"] = n }
        return out
    }

    private func refusalText(_ code: String) -> String {
        switch code {
        case "hello_first": return "Say hello first"
        case "said_hello": return "Already said"
        case "not_allowed": return "You were not allowed to use Lun"
        default: return "Stopped in Lun"
        }
    }

    // MARK: ending

    /// File › Stop Agent: every agent let in. A question still up stays,
    /// for Don't Allow or Don't Allow All; with nobody let in, its key does
    /// nothing, as the item it stands for isn't there.
    func stopSession() {
        for each in sessions where each.consent.state == .allowed { end(each, "stopped from the window") }
    }

    /// Stop on an agent's card, pill, icon or line: that agent alone.
    func stop(_ session: AgentSession) {
        guard has(session) else { return }
        end(session, "stopped from the window")
    }

    /// "Show all" on its card, or "Show fewer".
    func showAllPages(_ session: AgentSession, _ on: Bool) {
        guard has(session) else { return }
        objectWillChange.send()
        session.showsAllPages = on
    }

    /// A page of an agent's own, picked on its card, its icon or its pill,
    /// or in its notification: in the stage of the window it works in.
    func look(at tab: Tab, of session: AgentSession) {
        guard has(session), session.own.contains(tab.id), let browser = session.browser,
              browser.agentPages.contains(where: { $0 === tab }) else { return }
        AgentLab.shared.watch(tab, client: session.name, in: browser)
    }

    /// A tab of yours it worked in, picked under its card: your window on
    /// that tab, as a click on its row would have it.
    func go(to tab: Tab, of session: AgentSession) {
        guard let browser = session.browser, browser.tabs.contains(where: { $0 === tab }) else { return }
        browser.select(tab)
    }

    /// A page picked under its card by its handle, for the bench.
    func lookForTest(_ handle: String, client: String? = nil) -> Bool {
        guard Store.testing, let session = sessions.first(where: {
                  $0.pages[handle] != nil && $0.consent.state == .allowed && (client == nil || $0.name == client) }),
              let tab = session.ownPages.first(where: { $0.id == session.pages[handle] }) else { return false }
        look(at: tab, of: session)
        return AgentLab.shared.hosted === tab
    }

    /// A scroll or key of yours in a tab: a mark held over the page would
    /// be left where the element was (AgentMarks.hold).
    func touched(_ tab: Tab, scrolled: Bool = false) {
        if scrolled { AgentMarks.shared.moved(tab.id) }
    }

    /// Its number among the agents there, once it has said its name. One that
    /// only looks (`peek`) is never shown, and takes nobody's.
    private func number(_ session: AgentSession) {
        guard !session.peek else { return }
        // Greeted is enough: two may say hello before either's question is
        // up, as what started each is looked up first.
        let others = sessions.filter { $0 !== session && !$0.peek && $0.greeted && ![.refused, .ended].contains($0.consent.state) }
        session.number = AgentRules.number(for: session.client, among: others.map(\.name))
    }

    /// Whether a connection is still one of them.
    private func has(_ session: AgentSession) -> Bool { sessions.contains { $0 === session } }

    /// The allowed agent that worked in a tab of yours, for its line.
    func lineSession(for tab: Tab) -> AgentSession? {
        guard lined.contains(tab.id) else { return nil }
        let here = sessions.filter { $0.consent.state == .allowed && $0.yours.contains(tab.id) }
        // Two in one tab: the one whose step is held there, as the line's
        // Submit is an answer to it; else one working there now.
        let asks = AgentAsk.shared.question(for: tab)?.session
        return here.first { $0.id == asks } ?? here.first { $0.workingOn === tab } ?? here.first
    }

    /// Whose a tab wearing the dot or the ring is (AgentMark): the agent
    /// working there, or the one whose own page it is.
    func name(on tab: Tab) -> String? {
        let allowed = sessions.filter { $0.consent.state == .allowed }
        return (allowed.first { $0.workingOn === tab } ?? allowed.first { $0.own.contains(tab.id) })?.name
    }

    /// Which of your tabs have the line, after an agent came to one, was
    /// let in, or went.
    private func reline() {
        let now = Set(sessions.filter { $0.consent.state == .allowed }.flatMap(\.yours))
        if now != lined { lined = now }
    }

    /// What the window shows, after anything changed: the first question
    /// waiting, and the first agent allowed. A question come up after
    /// another was answered starts its half second afresh, so the click
    /// that answered the one before can't answer it too.
    private func show() {
        reline()
        // Each question waiting is a need of yours (AgentNeeds), said if you
        // are away; answered or gone, taken back.
        let needs = AgentNeeds.shared
        for each in sessions where !each.peek {
            if each.consent.state == .asking {
                needs.raise(each.id, client: each.name, .consent, text: "Answer it in Lun’s window.")
            } else {
                needs.resolve(each.id, .consent)
            }
        }
        let next = sessions.first { $0.consent.state == .asking }
        if next !== asking {
            if let next {
                next.asked = Date()
                next.askedUptime = ProcessInfo.processInfo.systemUptime
            }
            asking = next
        }
        let allowed = sessions.first { $0.consent.state == .allowed }
        let shown = allowed ?? sessions.first { !$0.peek }
        if shown !== session { session = shown }
        let room = allowed?.browser.map(ObjectIdentifier.init)
        if room != shownIn { shownIn = room }
        // Another agent here: the last one's Done goes, unless it left
        // pages of yours to close (AgentDone).
        if let browser = allowed?.browser { AgentDone.shared.arrived(in: browser) }
    }

    private func end(_ session: AgentSession, _ why: String) {
        guard has(session) else { return }
        let was = session.consent.state
        // A question still waiting its turn was never put to you.
        let seen = was != .asking || asking === session
        // Stopped: disconnected, and nothing more. Remembered, it stays
        // so (AgentTrust); Settings forgets it.
        session.hello?(AgentRefusal(code: "stopped", message: "Stopped in Lun").said)
        session.hello = nil
        session.consent.end()
        // What was said last goes if the socket takes it now; nothing waits.
        flush(session)
        if why.hasPrefix("stopped") || was == .refused, let key = session.token.map(Client.init) { once[key] = nil }
        if let closing = session.closing { NotificationCenter.default.removeObserver(closing) }
        session.closing = nil
        session.writer?.cancel()
        session.writer = nil
        session.inbox = []
        session.source?.cancel()
        session.source = nil
        work(on: nil, session)
        AgentAsk.shared.forget(session.own)
        AgentAsk.shared.forget(session: session.id)
        AgentArrange.shared.forget(session: session.id)
        AgentMarks.shared.forget(session.own)
        // Nothing it asked is waiting any more. Done says nothing: its chat
        // does (AgentNeeds).
        AgentNeeds.shared.resolve(session.id)
        // Its pages signed in as you stay, as a page you might still want:
        // listed under Done where its card was, with its summary, closed
        // in one go from there (AgentDone).
        let headless = session.browser?.agentPages.filter { session.own.contains($0.id) } ?? []
        let asYou = headless.filter(\.asYou)
        // Left from now: the clock they sleep by starts here (Sleep).
        for tab in asYou { tab.touch(looked: false) }
        if was == .allowed, let browser = session.browser {
            // Where each tab it worked in is, for a step with no address.
            let host: (Tab.ID) -> String? = { id in
                (browser.tabs + browser.agentPages).first { $0.id == id }?.pageAddress
                    .map { LabSteps.host(LabSteps.address($0.absoluteString)) }
            }
            AgentDone.shared.finished(client: session.client, name: session.name, pages: asYou, in: browser, space: session.space,
                                      summary: AgentSummary(session.steps, host: host), stopped: why.hasPrefix("stopped"))
        }
        // A download still coming stops, and what came of it goes; what
        // finished stays in its folder.
        for each in session.downloads where !each.file.done && !each.file.failed { each.cancel() }
        session.downloads = []
        session.attaching = nil
        // Its other pages go with it, and their store: nobody else can
        // see them, and nothing of them is kept.
        let staying = Set(asYou.map(\.id))
        for tab in session.own {
            dismissDialog(tab)
            trails[tab] = nil
            devices[tab] = nil
            AgentWatch.shared.close(tab)
        }
        AgentPicks.shared.forget(session.id)
        if let browser = session.browser {
            for tab in browser.agentPages where session.own.contains(tab.id) && !staying.contains(tab.id) {
                forgetInspector(tab.id)
                browser.closeAgentPage(tab)
            }
        }
        session.store = nil
        sessions.removeAll { $0 === session }
        if !sessions.contains(where: { $0.consent.state == .allowed }) {
            watch?.invalidate()
            watch = nil
            if was == .allowed { AgentLab.shared.sessionsEnded() }
        }
        show()
        // A question walked away from, or an agent you stopped, doesn't come
        // straight back, nor does anyone new (Don't Allow All, decide). Don't
        // Allow alone holds nobody back: the next one waiting is asked.
        if (was == .asking && seen) || (was == .allowed && why.hasPrefix("stopped")) {
            quietUntil = Date().addingTimeInterval(Self.quiet)
        }
        Self.log.notice("ended: \(why, privacy: .public)")
    }

    /// Whether a session may still act: the one there is, and allowed.
    /// Asked again before every step that touches a page, so nothing it
    /// asked for runs after Stop.
    private func live(_ session: AgentSession) -> Bool {
        has(session) && session.consent.state == .allowed
    }

    // MARK: answering the question

    /// The question's controls as drawn (AgentBanner), so a click can be
    /// told to have landed on the one it presses.
    weak var allowButton: NSView?
    weak var alwaysButton: NSView?
    weak var refuseButton: NSView?
    weak var refuseAllButton: NSView?
    weak var tabsBox: NSView?
    weak var devBox: NSView?
    weak var folderBox: NSView?
    /// Turn Off Coding Agents…, on a question after a Don't Allow.
    weak var turnOffLink: NSView?

    /// Stop Asking, on a question while the setting is off, after a Don't
    /// Allow: every agent waiting is refused, and Lun stops listening until
    /// the setting is turned on in Settings.
    func stopAsking() {
        guard dormant else { return }
        Shared.prefs.stopAgentsAsking()
        for each in sessions where each.consent.state != .allowed {
            each.hello?(AgentRefusal(code: "not_allowed", message: "You were not allowed to use Lun",
                                     hint: "The person turned off asking. They can turn on Settings › General › Coding agents › “Let coding agents use Lun”.").said)
            each.hello = nil
        }
        stop()
        Self.log.notice("stopped asking")
    }

    private func clicked(_ event: NSEvent?, on view: NSView?, _ session: AgentSession) -> Bool {
        let ok = AgentRules.isClick(event, on: view, in: session.browser?.window, after: session.askedUptime + 0.5)
        if !ok { Self.log.notice("a press that was no fresh click on the question was ignored") }
        return ok
    }

    /// Allow Once, Always Allow (`always`), Don't Allow or Don't Allow All (`all`), from the question in
    /// the window: only a fresh mouse click on that button (AgentRules.isClick).
    func answer(allow: Bool, always: Bool = false, all: Bool = false, event: NSEvent?) {
        let button = all ? refuseAllButton : allow ? (always ? alwaysButton : allowButton) : refuseButton
        guard let session = asking, session.consent.state == .asking, clicked(event, on: button, session) else { return }
        decide(allow: allow && !all, always: always, seesTabs: session.wantsTabs, devServers: session.wantsDevServers, now: Date(), all: all)
    }

    /// "Let it see my open tabs", ticked or unticked: the same click, on
    /// the box.
    func toggleTabs(event: NSEvent?) {
        guard let session = asking, session.consent.state == .asking, clicked(event, on: tabsBox, session) else { return }
        session.wantsTabs.toggle()
    }

    /// "Use my dev servers", ticked or unticked: the same click, on the box.
    func toggleDevServers(event: NSEvent?) {
        guard let session = asking, session.consent.state == .asking, clicked(event, on: devBox, session) else { return }
        session.wantsDevServers.toggle()
    }

    /// "Save and attach files in a folder": a fresh click on the box picks
    /// one, in a sheet over the window, or takes the one picked back. A
    /// folder that holds what Lun or the Mac keeps for you is refused
    /// (AgentFiles.refusal).
    ///
    /// The box ticks at once, and the sheet begins a turn later, so the
    /// click is seen before the panel's own work. That work was the delay:
    /// a first NSOpenPanel takes most of a second to make, and its sheet a
    /// third more to begin, all on the main thread inside the click. The
    /// panel is made when More… shows the box (readyFolderPanel), so only
    /// the sheet is left for the click.
    func toggleFolder(event: NSEvent?) {
        guard let session = asking, session.consent.state == .asking, !session.choosingFolder,
              clicked(event, on: folderBox, session) else { return }
        if session.wantsFolder != nil {
            session.wantsFolder = nil
            return
        }
        // A test run never shows a panel; the bench gives the folder.
        guard !Store.testing, let window = session.browser?.window else { return }
        session.choosingFolder = true
        DispatchQueue.main.async { [weak self, weak session] in
            guard let self, let session, session === self.asking, session.consent.state == .asking else {
                session?.choosingFolder = false
                return
            }
            let panel = self.folderPanel ?? Self.makeFolderPanel()
            self.folderPanel = nil
            panel.message = "The folder \(session.name) may save downloads in and attach files from"
            panel.beginSheetModal(for: window) { [weak self, weak session] response in
                session?.choosingFolder = false
                guard response == .OK, let url = panel.url, let self, let session, session === self.asking,
                      session.consent.state == .asking else { return }
                self.give(url, to: session)
            }
        }
    }

    /// The folder's panel, made before it is asked for: kept until a click
    /// on the box takes it, for whichever question that is.
    private var folderPanel: NSOpenPanel?

    /// Made a moment after More… opens, once its ticks have come down, so
    /// the making doesn't hold them up. Never in a test run.
    func readyFolderPanel() {
        guard !Store.testing, folderPanel == nil else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard let self, self.folderPanel == nil, self.asking?.showsMore == true else { return }
            self.folderPanel = Self.makeFolderPanel()
        }
    }

    private static func makeFolderPanel() -> NSOpenPanel {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        panel.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        return panel
    }

    private func give(_ folder: URL, to session: AgentSession) {
        if let why = AgentFiles.refusal(folder) {
            session.folderRefused = why
            session.wantsFolder = nil
        } else {
            session.folderRefused = nil
            session.wantsFolder = folder.resolvingSymlinksInPath()
        }
    }

    /// The bench's folder for the question that is up, in a test run: the
    /// same checks, against a home it names.
    func folderForTest(_ folder: URL?, home: URL? = nil) {
        guard Store.testing, let session = asking else { return }
        guard let folder else { session.wantsFolder = nil; return }
        if let why = AgentFiles.refusal(folder, home: home ?? FileManager.default.homeDirectoryForCurrentUser) {
            session.folderRefused = why
            session.wantsFolder = nil
        } else {
            session.folderRefused = nil
            session.wantsFolder = folder.resolvingSymlinksInPath()
        }
    }

    /// For the bench's `agents click`: a mouse-up made as a hand's would
    /// be, on one of the question's controls or beside it, now or before
    /// the question was up.
    func madeClick(on which: String, inside: Bool, stale: Bool) -> NSEvent? {
        let view: NSView? = switch which {
        case "allow": allowButton
        case "always": alwaysButton
        case "tabs": tabsBox
        case "dev": devBox
        case "folder": folderBox
        case "denyAll": refuseAllButton
        default: refuseButton
        }
        guard let session = asking, let view, let window = view.window else { return nil }
        let middle = view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
        let spot = inside ? middle : NSPoint(x: middle.x, y: middle.y + view.bounds.height + 40)
        let when = stale ? session.askedUptime + 0.2 : ProcessInfo.processInfo.systemUptime
        return NSEvent.mouseEvent(with: .leftMouseUp, location: spot, modifierFlags: [], timestamp: when,
                                  windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 0)
    }

    /// An allowed agent drawn in a window with nothing connected, for the
    /// offscreen pictures (AgentCardTests); nil puts it away. `asking`: its
    /// question still up, unanswered. `also`: more agents allowed after it,
    /// in the same window. `pages`: pages of its own, by title, unloaded.
    /// `refusedBefore`: told Don't Allow before, as its question then says.
    /// Test runs only.
    func showForTest(_ client: String?, in browser: Browser? = nil, busy: Bool = true,
                     auto: Bool = false, justAdmitted: Bool = false, asking: Bool = false,
                     folder: URL? = nil, files: [AgentFile] = [], also: [String] = [], pages: [String] = [],
                     waitingToo: [String] = [], refusedBefore: Bool = false,
                     yours: [Tab] = [], steps: LabSteps? = nil, launcher: AgentLauncher? = nil) {
        guard Store.testing else { return }
        refused = refusedBefore ? [client ?? ""] : []
        for each in sessions {
            AgentNeeds.shared.resolve(each.id)
            for tab in each.browser?.agentPages ?? [] where each.own.contains(tab.id) { each.browser?.closeAgentPage(tab) }
        }
        guard let client, let browser else { sessions = []; show(); return }
        let session = AgentSession(fd: -1, program: "test")
        session.client = client
        session.browser = browser
        session.launcher = launcher
        session.drawn = launcher != nil
        session.consent.hello()
        if !asking { session.consent.answer(allow: true, seesTabs: false) }
        session.busy = busy
        session.auto = auto
        session.justAdmitted = justAdmitted
        session.wantsFolder = folder
        if !asking { session.folder = folder }
        session.files = files
        session.yours = yours.map(\.id)
        if let steps { session.steps = steps }
        for (index, title) in pages.enumerated() {
            let tab = browser.openAgentPage(URL(string: "https://example.com/\(index)")!, store: .nonPersistent(), load: false)
            tab.restore(url: URL(string: "https://example.com/\(index)")!, title: title)
            session.own.insert(tab.id)
        }
        sessions = [session] + also.map { name in
            let more = AgentSession(fd: -1, program: "test")
            more.client = name
            more.browser = browser
            more.consent.hello()
            more.consent.answer(allow: true, seesTabs: false)
            return more
        } + waitingToo.map { name in
            let more = AgentSession(fd: -1, program: "test")
            more.client = name
            more.browser = browser
            more.consent.hello()
            return more
        }
        for (index, each) in sessions.enumerated() {
            each.number = AgentRules.number(for: each.client, among: sessions[..<index].map(\.name))
        }
        show()
        shownIn = ObjectIdentifier(browser)
    }

    /// The bench's answer, in a test run (Bench `agents`).
    func answerForTest(allow: Bool, seesTabs: Bool, devServers: Bool = false, always: Bool = false,
                       all: Bool = false) {
        guard Store.testing else { return }
        decide(allow: allow && !all, always: always, seesTabs: seesTabs, devServers: devServers, now: .distantFuture, all: all)
    }

    private func decide(allow: Bool, always: Bool, seesTabs: Bool, devServers: Bool, now: Date, all: Bool = false) {
        guard let session = asking, session.consent.state == .asking, now.timeIntervalSince(session.asked) > 0.5 else { return }
        session.consent.answer(allow: allow, seesTabs: seesTabs, devServers: devServers)
        // Asked while off: Allow is your click on the setting too, made in
        // Lun's own window as the switch is, and leaves the same mark.
        if allow, dormant {
            Shared.prefs.agents = true
            Self.log.notice("coding agents turned on, by allowing \(session.client, privacy: .public)")
        }
        Self.log.notice("\(allow ? "allowed" : "not allowed", privacy: .public)\(allow && seesTabs ? ", with your tabs" : "", privacy: .public)\(allow && devServers ? ", with your dev servers" : "", privacy: .public)")
        // Always Allow is remembered, for a program that can be. Allow Once is
        // for this client, for as long as it runs.
        var kept = false
        if allow, always, session.notRemembered == nil, let launcher = session.launcher,
           AgentTrust.shared.remember(client: session.client, launcher: launcher, devServers: devServers) {
            kept = true
            Self.log.notice("allowed from now on: \(session.client, privacy: .public), started by \(launcher.identifier, privacy: .public) of team \(launcher.team, privacy: .public)")
        } else if allow {
            Self.log.notice("allowed this once\(always ? ": it couldn't be kept" : "", privacy: .public)")
        }
        // Don't Allow: asked again next time it connects, with a way to
        // turn coding agents off (AgentQuestion). Allow takes that back.
        if allow { refused.remove(session.client) } else { refused.insert(session.client) }
        // The folder only as picked, and only with Allow.
        session.folder = allow ? session.wantsFolder : nil
        // The question says it may (AgentQuestion.detail).
        session.passwords = allow
        if session.folder != nil { Self.log.notice("given a folder for its files") }
        if allow, let key = session.token.map(Client.init) {
            once = once.filter { AgentIdentity.code(token: $0.key.token) != nil }
            once[key] = Once(client: session.client, seesTabs: seesTabs, devServers: devServers, folder: session.folder)
        }
        let hello = session.hello
        session.hello = nil
        if allow {
            hello?(["allowed": true, "seesTabs": session.consent.seesTabs, "devServers": session.consent.usesDevServers,
                    "files": files(for: session, make: false) != nil])
            began(session)
            pump(session)
            // The same agent asking from another chat is allowed by it too.
            if kept { admitWaiting() }
        } else {
            hello?(AgentRefusal(code: "not_allowed", message: "You were not allowed to use Lun").said)
            // Don't Allow All: every one waiting its turn refused too, and
            // nobody new for a few seconds. Don't Allow alone lets the next
            // one waiting be asked.
            if all {
                quietUntil = Date().addingTimeInterval(Self.quiet)
                for other in sessions where other !== session && !other.peek && other.consent.state != .allowed {
                    other.hello?(AgentRefusal(code: "not_allowed", message: "You were not allowed to use Lun").said)
                    other.hello = nil
                    end(other, "not allowed, with the rest")
                }
            }
            // Said, then gone.
            DispatchQueue.main.async { [weak self, weak session] in
                if let self, let session { self.end(session, "not allowed") }
            }
        }
    }

    /// After hello, once the program that started it is known: let in at
    /// once if you allowed it before and it still is what you allowed (AgentTrust.match, checked afresh on every connection), or
    /// the question goes up.
    private func greet(_ session: AgentSession, passed: Set<String>) {
        let trust = AgentTrust.shared
        if session.peek { return peeked(session, passed: passed) }
        session.consent.hello()
        session.asked = Date()
        session.askedUptime = ProcessInfo.processInfo.systemUptime
        // Off, nobody is let in without asking: allowing is what turns it on.
        guard !dormant, let entry = AgentTrust.match(client: session.client, launcher: session.launcher, passed: passed,
                                                     among: trust.remembered) else {
            // Allowed once and back after its idle minutes: the same client,
            // still running.
            if !dormant, let key = session.token.map(Client.init), let was = once[key], was.client == session.client {
                session.consent.answer(allow: true, seesTabs: was.seesTabs, devServers: was.devServers)
                session.folder = was.folder
                session.passwords = true
                Self.log.notice("allowed again: the same client as before")
                return letIn(session, remembered: false)
            }
            if !dormant, !trust.requirements(for: session.client).isEmpty {
                Self.log.notice("\(session.client, privacy: .public) is remembered, but what started it didn't pass: asking")
            }
            show()
            return
        }
        guard !entry.asksAnew else {
            // Your dev servers stay ticked, as you ticked them for it then.
            session.wantsDevServers = entry.devServers == true
            Self.log.notice("\(session.client, privacy: .public) was allowed before it could use saved passwords: asking once more")
            show()
            return
        }
        admit(session, entry)
    }

    /// Let in as remembered, with what was remembered.
    private func admit(_ session: AgentSession, _ entry: RememberedAgent) {
        session.auto = true
        // Your tabs never without a click of yours in the question; your dev
        // servers as that click said, when you allowed it.
        session.consent.answer(allow: true, seesTabs: false, devServers: entry.devServers == true)
        session.passwords = entry.passwords == true
        var seen = entry
        seen.path = session.launcher?.path ?? entry.path
        AgentTrust.shared.used(seen)
        Self.log.notice("allowed automatically: \(session.client, privacy: .public), started by \(session.launcher?.identifier ?? "", privacy: .public) of team \(session.launcher?.team ?? "", privacy: .public)")
        admitted(session)
        letIn(session, remembered: true)
    }

    /// Its hello answered with what it may use, and what it asked meanwhile.
    private func letIn(_ session: AgentSession, remembered: Bool) {
        let hello = session.hello
        session.hello = nil
        hello?(["allowed": true, "seesTabs": session.consent.seesTabs, "devServers": session.consent.usesDevServers,
                "files": files(for: session, make: false) != nil, "remembered": remembered])
        began(session)
        pump(session)
    }

    /// Always Allow on one chat's question answers the others of that agent
    /// waiting behind it: each already examined, and started by what was
    /// just remembered.
    private func admitWaiting() {
        for other in sessions where !other.peek && other.consent.state == .asking {
            guard let by = other.launcher?.rememberedBy,
                  let entry = AgentTrust.match(client: other.client, launcher: other.launcher, passed: [by],
                                               among: AgentTrust.shared.remembered) else { continue }
            admit(other, entry)
        }
    }

    /// A client's process, as the kernel names it: its pid and that pid's
    /// version, which no later process shares.
    private struct Client: Hashable {
        let token: audit_token_t
        static func == (a: Client, b: Client) -> Bool { a.token.val.5 == b.token.val.5 && a.token.val.7 == b.token.val.7 }
        func hash(into hasher: inout Hasher) {
            hasher.combine(token.val.5)
            hasher.combine(token.val.7)
        }
    }

    /// What a client was allowed, for as long as it runs: let go of after
    /// its idle minutes, it isn't asked about again. Stop, Don't Allow and
    /// turning the setting off take it back. In memory only.
    private struct Once {
        let client: String
        let seesTabs: Bool
        let devServers: Bool
        let folder: URL?
    }
    private var once: [Client: Once] = [:]

    /// `lun context`, run by an agent's hook before each prompt: your dev
    /// tabs and what went wrong in them, answered at once to a program you
    /// allowed with your dev servers (AgentTrust.match, as any
    /// connection is checked), and to anything else nothing — no question,
    /// no card, nothing to wait for. Read only, and gone once answered: no
    /// handles, no tab of its own, nothing it can do next.
    private func peeked(_ session: AgentSession, passed: Set<String>) {
        let hello = session.hello
        session.hello = nil
        // Your notes to it are your own words, so any you remembered has them;
        // your dev tabs only with your dev servers.
        guard !dormant, let entry = AgentTrust.match(client: session.client, launcher: session.launcher, passed: passed,
                                                     among: AgentTrust.shared.remembered),
              entry.devServers == true || !AgentNotes.shared.notes.isEmpty else {
            hello?(AgentRefusal(code: "not_remembered", message: "Not let in without asking with the person's dev servers",
                                hint: "Use Lun's tools once, and ask the person to tick Use my dev servers under More… before they allow it.").said)
            DispatchQueue.main.async { [weak self, weak session] in
                if let self, let session { self.end(session, "looked, not remembered") }
            }
            return
        }
        var seen = entry
        seen.path = session.launcher?.path ?? entry.path
        AgentTrust.shared.used(seen)
        AgentNotes.shared.hooked = session.client
        let say: ([String: Any]) -> Void = { [weak self, weak session] out in
            var out = out
            out["peeked"] = true
            let notes = AgentNotes.shared.take(session?.client ?? entry.client)
            if !notes.isEmpty { out["notes"] = AgentNotes.told(notes) }
            hello?(out)
            DispatchQueue.main.async {
                if let self, let session { self.end(session, "looked") }
            }
        }
        if entry.devServers == true {
            BeforeAfter.shared.sent()
            devContext(nil, say)
        } else {
            say([:])
        }
    }

    /// The verbs whose answers an agent has as they are: your notes go with
    /// the next of them (AgentNotes.takeForStep).
    private static let carriesNotes: Set<String> = ["read", "outline", "click", "type", "press", "scroll", "wait_for", "go", "back", "forward",
                                                    "tabs", "open", "console", "network", "evaluate", "dev_context", "view_state", "hover",
                                                    "select", "drag", "fill"]

    /// Your dev tabs, the one you are looking at first, each with what its
    /// recording says went wrong since its last load: console errors and
    /// failed requests, the newest few. With a session, each has a page
    /// handle it may use (dev_context); without, none (`lun context`).
    func devContext(_ session: AgentSession?, _ done: @escaping ([String: Any]) -> Void) {
        let front = Self.window(in: Browsers.all, front: Browsers.front)?.active
        let tabs = Browsers.all.filter { !$0.isPrivate }.flatMap(\.tabs).filter(AgentRules.isDevTab)
            .sorted { a, _ in a === front }
        func ask(_ inspector: AgentInspector, _ body: String, _ arguments: [String: Any] = [:]) async -> [String: Any]? {
            await withCheckedContinuation { done in
                inspector.call(body, arguments) { done.resume(returning: (try? $0.get()) as? [String: Any]) }
            }
        }
        Task { @MainActor in
            var rows: [[String: Any]] = []
            for tab in tabs.prefix(Self.mostDevTabs) {
                var row: [String: Any] = ["url": AgentRules.url(tab.pageAddress?.absoluteString ?? ""), "title": tab.title]
                if let session { row["page"] = session.handle(for: tab) }
                if tab === front { row["looking"] = true }
                if tab.loading { row["loading"] = true }
                if tab.asleep { row["asleep"] = true }
                if let failure = tab.failure { row["failure"] = AgentRules.scrubbed(failure) }
                if let inspector = DevTabRecorder.shared.inspector(for: tab),
                   let mark = await ask(inspector, "return await lunAgent.mark();"), let since = mark["load"] as? Int {
                    let console = await ask(inspector, "return await lunAgent.consoleMessages(options);",
                                            ["options": ["since": since, "level": "error", "max": 5, "budget": 6000]])
                    let network = await ask(inspector, "return await lunAgent.networkRequests(options);",
                                            ["options": ["since": since, "failed": true, "max": 5, "budget": 6000]])
                    row["errors"] = (console?["messages"] as? [[String: Any]] ?? []).map { message in
                        message.filter { ["text", "url", "line", "column"].contains($0.key) }
                    }
                    row["moreErrors"] = console?["omitted"] as? Int ?? 0
                    row["failed"] = (network?["requests"] as? [[String: Any]] ?? []).map { request in
                        request.filter { ["method", "url", "status", "error"].contains($0.key) }
                    }
                    row["moreFailed"] = network?["omitted"] as? Int ?? 0
                } else {
                    row["recorded"] = false
                }
                rows.append(row)
            }
            done(["devTabs": rows, "more": max(0, tabs.count - Self.mostDevTabs)])
        }
    }

    /// The dev tabs dev_context and `lun context` name at most.
    static let mostDevTabs = 8

    /// Let in without asking, said where you'll see it: the column's line
    /// (or the strip's) says so for a few seconds; with neither there — the
    /// column folded away, a page full screen — a line at the window's foot,
    /// gone in a moment.
    private func admitted(_ session: AgentSession) {
        admissions += 1
        session.justAdmitted = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak session] in session?.justAdmitted = false }
        guard let browser = session.browser else { return }
        // Folded away, icons only (no room for the line), or a page full screen.
        let bare = browser.tabsAway || browser.layout.iconColumn || browser.active.map { browser.fillsHere($0) } == true
        if bare {
            browser.announce(Self.admittedLine(session.name, stop: ShortcutStore.shared.display("file.stopAgent")))
        }
    }

    /// Said at the window's foot when an agent you allowed before is let in
    /// again: Stop's key as it is bound now, or none if it has none.
    static func admittedLine(_ client: String, stop key: String?) -> String {
        "\(client) is allowed. Stop it in File › Stop Agent" + (key.map { " (\($0))" } ?? "") + "."
    }

    /// The agents you said Don't Allow to, by name, since Lun opened: their
    /// next question offers to turn coding agents off.
    @Published private(set) var refused: Set<String> = []

    /// How many agents were let in without asking: for the bench.
    private(set) var admissions = 0

    /// Allowed: Stop goes up in its window's chrome, kept honest about
    /// whether it is working.
    private func began(_ session: AgentSession) {
        session.stirred = Date()
        session.busy = true
        if let browser = session.browser {
            // Where this project's agent was last, or where you are.
            let last = AgentSpaces.memory.space(project: session.project, site: nil)
            session.space = browser.agentSpaces.first { $0.id == last }?.id ?? browser.spaceID
        }
        show()
        // Its pages are listed under its card; nothing comes up for it.
        guard watch == nil else { return }
        let every: TimeInterval = Store.testing ? 0.5 : 2
        watch = Timer.scheduledTimer(withTimeInterval: every, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                for each in self.sessions where each.consent.state == .allowed { self.look(at: each, now: Date()) }
            }
        }
        // Slack, so macOS can wake for this and others at once: it runs for
        // as long as an agent is connected, to see it idle after `idle`.
        watch?.tolerance = every / 10
    }

    private func look(at session: AgentSession, now: Date) {
        let quiet = session.working ? 0 : now.timeIntervalSince(session.stirred)
        let busy = quiet < (idleForTest ?? Self.idle)
        if session.busy != busy { session.busy = busy }
        if !busy { work(on: nil, session) }
        if quiet >= (letGoForTest ?? Self.letGo) {
            // Said first, so the client knows to ask again when it next
            // needs Search, rather than taking it for Stop.
            say(["error": ["code": "idle", "message": "Let go after a while with nothing asked",
                           "hint": "Connect again when you next need Lun."]], to: session)
            end(session, "idle")
        }
    }

    /// The element the request in hand acts on, for the Lab's steps and
    /// the agent's own.
    private func located(_ session: AgentSession, _ element: [String: Any], typed: String?,
                         appended: Bool = false, chose: String? = nil) {
        AgentLab.shared.located(session.step, element, typed: typed)
        guard let trail = session.trail, element["role"] != nil else { return }
        session.steps.located(trail, role: element["role"] as? String ?? "", name: element["name"] as? String ?? "",
                              secret: element["secret"] as? Bool == true, typed: typed,
                              before: element["before"] as? String, appended: appended, chose: chose)
    }

    /// The dot goes to the tab it is working in now, and off the one before.
    private func work(on tab: Tab?, _ session: AgentSession) {
        let before = session.workingOn
        // The dot stays where another agent still works: a dev tab of yours
        // may have two in it.
        if let before, before !== tab, !sessions.contains(where: { $0 !== session && $0.workingOn === before }) {
            before.agentWorking = false
        }
        session.workingOn = tab
        // The space that tab is in: a live one's, or for a tab of yours the
        // one on screen. A headless tab is in none, and leaves it be.
        if let tab, let at = tab.asYou ? tab.agentSpace : tab.agent ? nil : session.browser?.spaceID, at != session.space {
            session.space = at
            objectWillChange.send()
            reline()
        }
        // Which of two a shared tab's line names may have changed (lineSession).
        if before !== tab, sessions.count > 1 { objectWillChange.send() }
        if let tab, !tab.agentWorking { tab.agentWorking = true }
        // A tab of yours (a dev server's): listed under its card from now on.
        if let tab, !session.yours.contains(tab.id), session.browser?.tabs.contains(where: { $0 === tab }) == true {
            session.yours.append(tab.id)
            reline()
        }
        // Watching it in your window: the stage follows it from page to page
        // of its own, unless you picked one.
        if let tab, session.browser?.agentPages.contains(where: { $0 === tab }) == true {
            AgentLab.shared.working(on: tab, client: session.name)
        }
    }

    /// The bench's, in a test run: shorter waits for idle and letting go.
    var idleForTest: TimeInterval?
    var letGoForTest: TimeInterval?

    /// Whether an agent's drawn Stop sits over the page you are looking at:
    /// never.
    private func stopOverPage(_ session: AgentSession) -> Bool {
        guard let stop = session.stopButton, let window = stop.window,
              let page = session.browser?.active?.built, page.window === window else { return false }
        let spot = stop.convert(stop.bounds, to: nil)
        return page.convert(page.bounds, to: nil).intersects(spot)
    }

    /// A connection's standing, as the bench says it.
    private static func word(_ state: AgentConsent.State) -> String {
        switch state {
        case .connected: "connected"
        case .asking: "asking"
        case .allowed: "allowed"
        case .refused: "refused"
        case .ended: "ended"
        }
    }

    /// For the bench's `agents`.
    var state: [String: Any] {
        // Every tab wearing the dot, in every window, and every page of an
        // agent's own (its row under the card wears it).
        let marked = Browsers.all.flatMap { $0.tabs + $0.agentPages }.filter(\.agentWorking).map { Bench.short($0) }
        // Every headless page there is, whoever's.
        let pages = Browsers.all.reduce(0) { $0 + $1.agentPages.count }
        // How tall each tab's page in your windows is laid out, in points.
        let heights = Dictionary(Browsers.all.flatMap(\.tabs).map { (Bench.short($0), Int($0.web.frame.height)) },
                                 uniquingKeysWith: { first, _ in first })
        guard let session else {
            return ["running": running, "connected": false, "pillDrawn": false, "marked": marked, "pages": pages,
                    "sessions": 0, "heights": heights,
                    "done": AgentDone.shared.state, "ask": AgentAsk.shared.state, "arrange": AgentArrange.shared.state,
                    "needs": AgentNeeds.shared.state,
                    "active": Browsers.all.first?.active.map { Bench.short($0) } ?? "",
                    "visible": Browsers.all.first.map { browser in browser.visibleTabIDs.map { String($0.uuidString.prefix(8)).lowercased() }.sorted() } ?? []]
        }
        return ["running": running, "connected": true, "state": Self.word(session.consent.state), "client": session.client,
                "program": session.program, "seesTabs": session.consent.seesTabs, "wantsTabs": session.wantsTabs,
                "devServers": session.consent.usesDevServers, "wantsDevServers": session.wantsDevServers,
                "drawn": allowButton?.window != nil, "alwaysDrawn": alwaysButton?.window != nil, "moreShown": session.showsMore,
                "tabsDrawn": tabsBox?.window != nil, "denyAllDrawn": refuseAllButton?.window != nil, "waiting": waiting,
                "own": session.own.count, "pages": pages, "sessions": sessions.count,
                "allowedCount": sessions.filter { $0.consent.state == .allowed }.count,
                "window": session.browser.flatMap { browser in Browsers.all.firstIndex { $0 === browser }.map { $0 + 1 } } ?? 0,
                "asking": asking?.client ?? "", "stopTitle": AgentWords.stop, "headless": session.ownPages.filter { !$0.asYou }.count,
                "auto": session.auto, "justAdmitted": session.justAdmitted, "admissions": admissions,
                "remembers": session.notRemembered == nil, "notRemembered": session.notRemembered ?? "",
                "refusedBefore": refused.contains(session.client), "turnOffDrawn": turnOffLink?.window != nil, "busy": session.busy,
                "folder": session.folder?.path ?? "", "wantsFolder": session.wantsFolder?.path ?? "",
                "folderRefused": session.folderRefused ?? "", "folderDrawn": folderBox?.window != nil,
                "choosingFolder": session.choosingFolder,
                "files": session.files.map { ["name": $0.name, "bytes": $0.bytes, "done": $0.done, "failed": $0.failed] },
                "pillDrawn": session.stopButton?.window != nil, "overPage": stopOverPage(session),
                // Each connection, in the order they came, with its own Stop.
                "each": sessions.map { ["client": $0.client, "name": $0.name, "state": Self.word($0.consent.state), "own": $0.own.count,
                                        "space": $0.place?.name ?? "", "elsewhere": $0.elsewhere != nil,
                                        "here": $0.pagesHere.map { Bench.short($0) },
                                        "pillDrawn": $0.stopButton?.window != nil] },
                "workingOn": session.workingOn.map { Bench.short($0) } ?? "", "marked": marked,
                // Its own steps; its pages under its card, signed in as you
                // or not; and the tabs of yours it worked in, listed there too.
                "steps": session.steps.all.count, "stepsText": session.steps.text,
                "lined": (session.browser?.tabs ?? []).filter { lined.contains($0.id) }.map { Bench.short($0) },
                "listed": session.ownPages.map { ["id": Bench.short($0), "asYou": $0.asYou] },
                "yours": session.yourTabs.map { Bench.short($0) },
                "done": AgentDone.shared.state, "ask": AgentAsk.shared.state, "arrange": AgentArrange.shared.state, "marks": AgentMarks.shared.state,
                "needs": AgentNeeds.shared.state,
                "active": session.browser?.active.map { Bench.short($0) } ?? "",
                "visible": session.browser.map { browser in browser.visibleTabIDs.map { String($0.uuidString.prefix(8)).lowercased() }.sorted() } ?? [],
                "heights": heights,
                "launcher": session.launcher.map { ["path": $0.path, "identifier": $0.identifier, "team": $0.team,
                                                     "adhoc": $0.adhoc, "signed": $0.signed] } ?? [:]]
    }

    /// A headless page's question, from its window (Dialogs): held for the
    /// agent whose page it is, or answered as dismissed when there is none.
    func hold(_ tab: Tab, kind: String, message: String, initial: String? = nil, answer: @escaping (Bool, String?) -> Void) {
        guard sessions.contains(where: { $0.own.contains(tab.id) && $0.consent.state == .allowed }), dialogs[tab.id] == nil else {
            return answer(false, nil)
        }
        let held = HeldDialog(kind: kind, message: String(message.prefix(2000)), initial: initial.map { String($0.prefix(2000)) },
                              answer: answer)
        dialogs[tab.id] = held
        Self.log.notice("a headless page asked: \(kind, privacy: .public)")
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.dialogPatience) { [weak self] in
            guard let self, dialogs[tab.id]?.id == held.id else { return }
            dismissDialog(tab.id)
        }
    }

    /// A page's question answered as dismissed: it was closed, or its agent went.
    private func dismissDialog(_ tab: Tab.ID) {
        dialogs.removeValue(forKey: tab)?.answer(false, nil)
    }

    /// A tab an agent's tab opened (Browser's createWebViewWith): its own too.
    func adopted(_ tab: Tab, from opener: Tab) {
        guard let session = sessions.first(where: { $0.own.contains(opener.id) }) else { return }
        session.own.insert(tab.id)
        // A headless page's popup is headless, and recorded too: from just
        // after WebKit has made its page, as connecting before would start
        // a process of its own for it, apart from its opener's.
        guard inspectors[opener.id] != nil else { return }
        DispatchQueue.main.async { [weak self, weak tab] in
            guard let self, let tab, self.live(session), session.own.contains(tab.id) else { return }
            self.inspect(tab) {}
        }
    }

    /// A navigation out of an agent's page, before WebKit is told whether it
    /// may go (Browser.decide): whether it is a form held for your answer
    /// (AgentAsk.hold), `answer` then called once with it. Going anywhere
    /// else, the page leaves behind a form it still had waiting.
    func holds(_ action: WKNavigationAction, in tab: Tab, _ answer: @escaping (Bool) -> Void) -> Bool {
        let ask = AgentAsk.shared
        if action.targetFrame?.isMainFrame == true { ask.dropForm(in: tab.id) }
        guard let session = owner(of: tab) else { return false }
        // The page's own site, or the frame's the form is in.
        let source: WKFrameInfo? = action.sourceFrame
        let host = [AgentAsk.site(tab.address), source.flatMap { AgentAsk.site(host: $0.securityOrigin.host) }]
            .compactMap { $0 }.first(where: ask.sites.contains)
        // WebKit's own word for a redirect, with no public name; without it
        // every one is asked about.
        let redirect = action.responds(to: NSSelectorFromString("_isRedirect")) && action.value(forKey: "_isRedirect") as? Bool == true
        let form = AgentAsk.holds(action.navigationType, redirect: redirect, chose: host != nil,
                                  yours: AgentWatch.shared.held(tab.id))
        guard form, let host, !ask.pass(tab, session.id) else { return false }
        let to = AgentAsk.site(action.request.url)
        let question = ask.hold(tab, client: session.name, session: session.id, host: host, to: to == host ? nil : to, answer: answer)
        // What it would send, as the page has it, for the question's card.
        guard source?.isMainFrame == true else { return true }
        page(tab, session, PageScripts.sending) { found in
            guard ask.question(for: tab) === question, let now = try? found.get() else { return }
            ask.tell(tab, form: AgentAskForm(now))
        }
        return true
    }

    /// A headless page's inspector, connected; `done` once it records, or
    /// once it is clear it won't.
    private func inspect(_ tab: Tab, _ done: @escaping () -> Void) {
        guard let inspector = AgentInspector(tab.web) else { return done() }
        inspectors[tab.id] = inspector
        inspector.connect { [weak self] ok in
            if !ok {
                Self.log.notice("a headless page's inspector didn't answer")
                if self?.inspectors[tab.id] === inspector { self?.forgetInspector(tab.id) }
            }
            done()
        }
    }

    /// What a headless page's inspector counted since its last load, for
    /// the Lab's status line; nil for a page with no inspector.
    func tally(_ tab: Tab, _ done: @escaping (LabTally?) -> Void) {
        guard let inspector = inspectors[tab.id], inspector.ready else { return done(nil) }
        inspector.tally(done)
    }

    private func forgetInspector(_ id: Tab.ID) {
        inspectors.removeValue(forKey: id)?.close()
    }

    /// The tab a request names, and its inspector: only a headless page of
    /// the agent's own has one.
    private func inspected(_ request: [String: Any], _ session: AgentSession, _ browser: Browser, _ tool: String) throws -> (Tab, AgentInspector) {
        let tab = try self.tab(request, session, browser, .drive)
        // A dev server's tab of yours: what it recorded (DevTabRecorder),
        // read, never changed — no mocks, conditions or preferences of its.
        if !session.own.contains(tab.id), AgentRules.isDevTab(tab) {
            guard Self.readsYourDevTab.contains(tool) else {
                throw AgentRefusal(code: "not_headless", message: "\(tool) works only in a headless tab of your own",
                                   hint: "Open the address with open_tab and new: true: the person's dev tab is read, never changed.")
            }
            guard let inspector = DevTabRecorder.shared.inspector(for: tab) else {
                throw AgentRefusal(code: "no_inspector", message: "This tab of the person's isn't recorded",
                                   hint: "It records from its next load; Web Inspector open on it keeps it from recording.")
            }
            guard live(session) else { throw AgentRefusal(code: "stopped", message: "Stopped in Lun") }
            return (tab, inspector)
        }
        guard browser.agentPages.contains(where: { $0 === tab }), !tab.asYou else {
            throw AgentRefusal(code: "not_headless", message: "\(tool) works only in a headless tab of your own",
                               hint: "Open the address with open_tab, without live.")
        }
        // Pages gone some other way (a page closing itself) let theirs go.
        let open = Set(Browsers.all.flatMap(\.agentPages).map(\.id))
        for id in inspectors.keys where !open.contains(id) { forgetInspector(id) }
        guard let inspector = inspectors[tab.id], inspector.ready else {
            throw AgentRefusal(code: "no_inspector", message: "This page has no inspector: this macOS's WebKit doesn't give Lun one")
        }
        guard live(session) else { throw AgentRefusal(code: "stopped", message: "Stopped in Lun") }
        return (tab, inspector)
    }

    /// A tab it may use as its own: one of its own, or a dev server's tab
    /// of yours when you let it use your dev servers. Its controls get
    /// handles; your other tabs are read, never touched.
    private func usable(_ tab: Tab, _ session: AgentSession) -> Bool {
        session.own.contains(tab.id) || (session.consent.usesDevServers && AgentRules.isDevTab(tab))
    }

    /// The dev tab of yours an agent's open_tab means, when you let it use
    /// your dev servers: one on the same server, so it works in the page
    /// you see, signed in as you are, rather than a copy of its own. The one
    /// already on that page first, then the one you are looking at, then
    /// the one you were on last. None when it asks for a tab of its own:
    /// new, or a headless tab's size, device or kept profile.
    private func yourDevTab(for url: URL, _ request: [String: Any], _ session: AgentSession, _ browser: Browser) -> Tab? {
        guard session.consent.usesDevServers, request["new"] as? Bool != true,
              ["width", "height", "device", "profile"].allSatisfy({ request[$0] == nil }) else { return nil }
        let tabs = browser.tabs.filter {
            AgentRules.isDevTab($0) && !$0.asleep && !AgentWatch.shared.held($0.id)
                && AgentRules.sameServer($0.pageAddress, url)
        }
        return tabs.first { AgentRules.samePage($0.pageAddress, url) }
            ?? tabs.first { $0 === browser.active }
            ?? tabs.max { $0.touched < $1.touched }
    }

    /// A tab signed in as you, in the space it is for: the one the agent
    /// named, or the likeliest by what is known of the address (SpaceChoice).
    private func openLive(_ url: URL, _ request: [String: Any], _ session: AgentSession, _ browser: Browser,
                          _ answer: @escaping ([String: Any]) -> Void) {
        let site = SpaceRoutes.site(of: url)
        if let name = request["space"] as? String {
            guard let space = AgentSpaces.named(name, in: browser) else {
                let names = browser.agentSpaces.map(\.name)
                return answer(AgentRefusal(code: "no_space", message: "No space called “\(name.prefix(80))”",
                                           hint: names.isEmpty ? "The person has no spaces: leave out space."
                                               : "The spaces are \(names.joined(separator: ", ")). Leave out space and Lun picks the likeliest.").said)
            }
            AgentSpaces.memory.keep(space.id, project: session.project, site: site)
            return openLive(url, in: space.id, said: ["space": space.name], request, session, browser, answer)
        }
        guard browser.agentSpaces.count > 1 else {
            return openLive(url, in: browser.spaceID, said: [:], request, session, browser, answer)
        }
        let account = request["account"] as? String
        Task { @MainActor [weak self, weak browser] in
            guard let browser else { return answer(AgentRefusal(code: "stopped", message: "Its window was closed").said) }
            let signs = await AgentSpaces.signs(for: url, account: account, project: session.project, in: browser)
            let choice = SpaceChoice.pick(signs)
            guard let self, self.live(session) else { return answer(AgentRefusal(code: "stopped", message: "Stopped in Lun").said) }
            let others = choice.map { SpaceChoice.next(after: $0.space.id, among: signs) } ?? []
            let began = Date()
            self.openLive(url, in: choice?.space.id ?? browser.spaceID, said: choice?.said ?? [:], request, session, browser) { [weak self] out in
                guard let self, let choice, !AgentSignIn.named(url), out["note"] == nil else { return answer(out) }
                self.openElsewhere(out, url, from: choice.space, among: Array(others.prefix(2)), began: began, request, session, browser, answer)
            }
        }
    }

    /// A live tab that came to a sign-in page, opened in the next space that
    /// looks signed in instead; there too, the one after that. None of them
    /// signed in: the first tab, as it was. One space the agent named is
    /// never left for another.
    private func openElsewhere(_ first: [String: Any], _ url: URL, from space: SpaceSigns, among others: [SpaceSigns], began: Date,
                               _ request: [String: Any], _ session: AgentSession, _ browser: Browser,
                               _ answer: @escaping ([String: Any]) -> Void) {
        func page(_ out: [String: Any]) -> Tab? {
            guard out["error"] == nil, let id = (out["page"] as? String).flatMap({ session.pages[$0] }) else { return nil }
            return browser.agentPages.first { $0.id == id }
        }
        // Within the time the agent waits for an answer.
        guard let next = others.first, Date().timeIntervalSince(began) < 15, let tab = page(first) else { return answer(first) }
        atSignIn(tab, session) { [weak self] asks in
            guard let self, asks, self.live(session), !AgentWatch.shared.held(tab.id) else { return answer(first) }
            let again = request.merging(["new": true, "timeout": 10]) { $1 }
            self.openLive(url, in: next.id, said: ["space": next.name], again, session, browser) { [weak self] second in
                guard let self, self.live(session), let other = page(second) else { return answer(first) }
                self.atSignIn(other, session) { [weak self] asks in
                    guard let self, self.live(session) else { return answer(first) }
                    guard asks else {
                        self.shut(tab, session, browser)
                        AgentSpaces.memory.keep(next.id, project: session.project, site: SpaceRoutes.site(of: url))
                        var out = second
                        out["spaceWhy"] = "“\(space.name)” showed a sign-in page, so it was opened here, where the person is signed in"
                        return answer(out)
                    }
                    self.shut(other, session, browser)
                    AgentSpaces.memory.keep(space.id, project: session.project, site: nil)
                    self.openElsewhere(first, url, from: space, among: Array(others.dropFirst()), began: began, request, session, browser, answer)
                }
            }
        }
    }

    /// Whether the page in a tab of its own asks it to sign in: a box for a
    /// password there is, or an address that says so.
    private func atSignIn(_ tab: Tab, _ session: AgentSession, _ done: @escaping (Bool) -> Void) {
        if AgentSignIn.named(tab.address) { return done(true) }
        page(tab, session, AgentSignIn.look) { done((try? $0.get())?["asks"] as? Bool == true) }
    }

    /// What to try at a sign-in page, before asking you.
    private func signInSaid(_ tab: Tab, _ session: AgentSession) -> [String: Any] {
        let hint: String
        if !tab.asYou {
            hint = "This page asks for a sign-in, and a headless tab has none of the person's. open_tab with live: true opens the address where they are signed in. "
                + "With a test account of the project's own, sign in here."
        } else if session.passwords, AgentSignIn.may(tab.pageAddress), let host = session.browser?.curtain.host(of: tab.pageAddress),
                  Vault.kept(for: host).contains(where: { !$0.clear && $0.http == nil }) {
            hint = "Lun has a password saved for this site: sign_in with this page fills it, then press the page's sign-in button."
        } else {
            hint = "Lun has no password it can fill here. Try list_spaces with this address and open_tab with another space, or another way in. "
                + "Only if neither works: show_tab with take_over: true, ask and wait."
        }
        return ["signIn": true, "signInHint": hint]
    }

    /// sign_in: a password you saved in Lun, into the sign-in page in a live
    /// tab of its own (AgentSignIn). The answer says which account, never
    /// the password.
    private func signIn(_ request: [String: Any], _ session: AgentSession, _ browser: Browser,
                        _ answer: @escaping ([String: Any]) -> Void) throws {
        let tab = try self.tab(request, session, browser, .drive)
        let handle = session.handle(for: tab)
        let person = "Otherwise show_tab with take_over: true asks the person to sign in."
        guard session.passwords else {
            throw AgentRefusal(code: "not_allowed", message: "You weren't allowed to use saved passwords", hint: person)
        }
        guard session.own.contains(tab.id), tab.asYou, !tab.shy else {
            throw AgentRefusal(code: "not_live", message: "Saved passwords are only filled in a live tab of your own",
                               hint: "open_tab the address with live: true, and new: true if the person has it open.")
        }
        guard AgentSignIn.may(tab.pageAddress), let host = browser.curtain.host(of: tab.pageAddress) else {
            throw AgentRefusal(code: "no_password", message: "Saved passwords are only filled over https, and never on this Mac's own addresses",
                               hint: "Use the project's own test account. " + person)
        }
        let kept = Vault.kept(for: host).filter { !$0.clear && $0.http == nil }.sorted { ($0.used ?? .distantPast) > ($1.used ?? .distantPast) }
        let login: Kept
        switch AgentSignIn.pick(kept.map(\.user), account: request["account"] as? String) {
        case .none:
            throw AgentRefusal(code: "no_password", message: "Lun has no password saved for \(host)",
                               hint: "Another space may be signed in: list_spaces with this address. " + person)
        case .which:
            throw AgentRefusal(code: "which_account", message: "Lun has these accounts for \(host): \(kept.map(\.user).joined(separator: ", "))",
                               hint: "Call sign_in again with account set to one of them.")
        case .one(let index):
            login = kept[index]
        }
        page(tab, session, AgentSignIn.look) { [weak self] seen in
            guard let self else { return }
            guard (try? seen.get())?["password"] as? Bool == true else {
                // A first step that asks for the name alone.
                var worked = false
                return self.after(.act, on: tab, session, timeout: 5, tells: true, do: { tab.fillName(login.user) { worked = $0 } }) { out in
                    guard worked else {
                        return answer(AgentRefusal(code: "no_sign_in", message: "No sign-in boxes on that page",
                                                   hint: "Go to the site's sign-in page first, then call sign_in again.").said)
                    }
                    answer(out.merging(["filled": "name", "account": login.user,
                                        "next": "Press the page's Next button, then sign_in again once it asks for the password."]) { $1 })
                }
            }
            let fill: (Bool) -> Void = { [weak self] yes in
                guard let self else { return }
                guard yes else {
                    return answer(AgentRefusal(code: "declined", message: "The person didn't confirm it with Touch ID", hint: "Don't ask again unless they tell you to.").said)
                }
                // The page may have moved, or been taken over, while you were asked.
                guard self.live(session), session.pages[handle] == tab.id, !AgentWatch.shared.held(tab.id),
                      AgentSignIn.may(tab.pageAddress), browser.curtain.host(of: tab.pageAddress) == host else {
                    return answer(AgentRefusal(code: "stale_page", message: "The page moved on before the password was filled", hint: "Call sign_in again.").said)
                }
                guard let secret = Vault.login(login) else {
                    return answer(AgentRefusal(code: "no_password", message: "The keychain didn't hand the password over", hint: person).said)
                }
                session.filled.insert(secret.password)
                var worked = false
                self.after(.act, on: tab, session, timeout: 5, tells: true, do: {
                    tab.fill(user: secret.user, password: secret.password, onlyOn: tab.pageAddress) { worked = $0 }
                }) { [weak self] out in
                    guard worked else {
                        return answer(AgentRefusal(code: "no_sign_in", message: "The page's sign-in boxes were gone", hint: "Call sign_in again.").said)
                    }
                    Vault.touch(login)
                    self?.note(tab, ["do": "note", "text": "Signed in here with a password saved in Lun."])
                    Self.log.notice("a saved password was filled for \(session.client, privacy: .public)")
                    answer(out.merging(["filled": "name and password", "account": login.user,
                                        "next": "Press the page's sign-in button. A code or a CAPTCHA after it is the person's: show_tab with take_over: true."]) { $1 })
                }
            }
            guard browser.prefs.asksBeforeFilling else { return fill(true) }
            Vault.FillProof.ask(host, shy: false, fill)
        }
    }

    private func openLive(_ url: URL, in space: UUID, said: [String: Any], _ request: [String: Any], _ session: AgentSession,
                          _ browser: Browser, _ answer: @escaping ([String: Any]) -> Void) {
        let size = AgentRules.viewport(width: nil, height: nil)
        AgentSpaces.memory.keep(space, project: session.project, site: nil)
        // The page it left here on this address before it was let go
        // (AgentDone): that one again, as it was, rather than the page a
        // second time beside it. Only in the same space: another has other
        // sign-ins.
        let left = request["new"] as? Bool == true
            ? nil : AgentDone.shared.left(by: session.client, on: url, in: browser, space: space)
        let tab: Tab
        if let left {
            tab = left.tab
            AgentDone.shared.takeBack(tab, from: left.done)
            // One that slept since has its page again.
            tab.wake()
        } else {
            // A page of its own like the rest, under its card, but in that
            // space's store: signed in as you are there. Your extensions
            // too, as in your own tabs (AgentRules.mayLoad keeps their
            // frames for while you have it taken over).
            tab = browser.openAgentPage(url, store: Spaces.store(for: space), load: false, extensions: true)
            tab.asYou = true
            tab.agentSpace = space
        }
        let taken = left != nil
        session.own.insert(tab.id)
        note(tab, ["do": "viewport", "width": Int(size.width), "height": Int(size.height)])
        note(tab, ["do": "goto", "url": url.absoluteString])
        PageRoom.headless.house(tab, size: size)
        work(on: tab, session)
        after(.load, on: tab, session, timeout: request["timeout"] as? Double ?? 20, tells: true, do: {
            if !taken { tab.go(to: Browser.page(url)) }
        }) { out in
            var out = out
            if out["error"] == nil { out.merge(said) { mine, _ in mine } }
            if taken { out["note"] = "The tab you left on this address, as it was. open_tab with new: true opens another." }
            answer(out)
        }
    }

    /// A tab of its own closed, and everything kept for it.
    private func shut(_ tab: Tab, _ session: AgentSession, _ browser: Browser) {
        let handle = session.handle(for: tab)
        dismissDialog(tab.id)
        forgetInspector(tab.id)
        trails[tab.id] = nil
        devices[tab.id] = nil
        AgentWatch.shared.close(tab.id)
        if browser.agentPages.contains(where: { $0 === tab }) { browser.closeAgentPage(tab) } else { browser.close(tab) }
        session.own.remove(tab.id)
        session.forget(handle)
    }

    /// list_spaces: your spaces by name, and with an address what Lun knows
    /// of it in each, the one open_tab would pick marked.
    private func spaces(_ request: [String: Any], _ session: AgentSession, _ browser: Browser, _ answer: @escaping ([String: Any]) -> Void) {
        let url = (request["url"] as? String).flatMap(AgentRules.address)
        if url == nil, request["url"] != nil { return answer(Self.badAddress.said) }
        let account = request["account"] as? String
        Task { @MainActor [weak self, weak browser] in
            guard let browser else { return answer(AgentRefusal(code: "stopped", message: "Its window was closed").said) }
            let signs = await AgentSpaces.signs(for: url, account: account, project: session.project, in: browser)
            guard let self, self.live(session) else { return answer(AgentRefusal(code: "stopped", message: "Stopped in Lun").said) }
            let picked = url == nil ? nil : SpaceChoice.pick(signs)?.space.id
            answer(["spaces": signs.map { each -> [String: Any] in
                var out: [String: Any] = ["space": each.name, "why": each.why]
                if each.id == picked { out["likeliest"] = true }
                return out
            }])
        }
    }

    /// Your dev tab, for an agent's open_tab: taken to the page it asked
    /// for if it is on another (on your own host name for this Mac, so you
    /// stay signed in), and said to be yours.
    private func openYours(_ tab: Tab, _ url: URL, _ request: [String: Any], _ session: AgentSession,
                           _ answer: @escaping ([String: Any]) -> Void) {
        work(on: tab, session)
        func said(_ out: [String: Any]) {
            var out = out
            out["note"] = "The person's own tab on this dev server, as they see it. open_tab with new: true opens one of your own."
            answer(out)
        }
        let timeout = request["timeout"] as? Double ?? 20
        guard !AgentRules.samePage(tab.pageAddress, url) else { return after(.load, on: tab, session, timeout: timeout, tells: true, do: {}, said) }
        var parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
        parts?.host = tab.pageAddress?.host
        let there = parts?.url ?? url
        note(tab, ["do": "goto", "url": there.absoluteString])
        after(.act, on: tab, session, timeout: timeout, tells: true, do: { tab.go(to: there) }, said)
    }

    /// The inspector's tools that read a dev server's tab of yours.
    static let readsYourDevTab: Set<String> = ["console_messages", "network_requests", "network_request", "check"]

    /// What the inspector's script said, as an answer for the page.
    private func said(_ result: Result<Any?, AgentRefusal>, _ tab: Tab, _ session: AgentSession,
                      missing: AgentRefusal? = nil, _ answer: @escaping ([String: Any]) -> Void) {
        guard live(session) else { return answer(AgentRefusal(code: "stopped", message: "Stopped in Lun").said) }
        switch result {
        case .failure(let refusal):
            answer(refusal.said)
        case .success(let value):
            guard var out = value as? [String: Any] else {
                return answer((missing ?? AgentRefusal(code: "inspector", message: "The inspector gave nothing back")).said)
            }
            out["page"] = session.handle(for: tab)
            answer(out)
        }
    }

    // MARK: - the verbs

    /// The window an agent works in: the one you are in. With Lun not in
    /// front no window is key, which left the first profile's window rather
    /// than yours for an agent started from a terminal, or one let back in
    /// after it went idle (#713): then the one you were last in, never a
    /// popup's or a private one's.
    static func window(in all: [Browser], front: Browser?) -> Browser? {
        if let key = all.first(where: { $0.window?.isKeyWindow == true }) { return key }
        if let front, all.contains(where: { $0 === front }), front.isOpen, !front.isPopup, !front.isPrivate { return front }
        return all.first { !$0.isPrivate }
    }

    private func run(_ verb: String, _ request: [String: Any], in session: AgentSession, _ answer: @escaping ([String: Any]) -> Void) {
        func refuse(_ refusal: AgentRefusal) { answer(refusal.said) }
        if verb == "hello" {
            session.greeted = true
            session.client = AgentRules.clientName(request["client"])
            session.peek = request["peek"] as? Bool == true
            session.project = String((request["project"] as? String ?? "").prefix(1000))
            number(session)
            session.browser = Self.window(in: Browsers.all, front: Browsers.front)
            guard session.browser != nil else {
                refuse(AgentRefusal(code: "no_window", message: "Lun has no window open"))
                end(session, "no window")
                return
            }
            session.closing = NotificationCenter.default.addObserver(
                forName: NSWindow.willCloseNotification, object: session.browser?.window, queue: .main
            ) { [weak self, weak session] _ in
                MainActor.assumeIsolated { if let self, let session { self.end(session, "the window closed") } }
            }
            // Answered when you answer, or when it is found remembered.
            session.hello = answer
            // Who started it, by its signature, away from the main thread
            // (the signature is checked on disk); then let in if remembered,
            // or asked.
            let token = session.token
            let requirements = AgentTrust.shared.requirements(for: session.client)
            DispatchQueue.global(qos: .userInitiated).async { [weak self, weak session] in
                let seen = token.flatMap { AgentIdentity.examine($0, against: requirements) }
                DispatchQueue.main.async {
                    guard let self, let session, self.has(session), session.consent.state == .connected else { return }
                    session.launcher = seen?.launcher
                    self.greet(session, passed: seen?.passed ?? [])
                }
            }
            return
        }
        guard let browser = session.browser, Browsers.all.contains(where: { $0 === browser }) else {
            refuse(AgentRefusal(code: "stopped", message: "Its window was closed"))
            end(session, "the window closed")
            return
        }
        AgentAsk.shared.stepped(session.id)
        do {
            switch verb {
            case "status":
                answer(["allowed": true, "seesTabs": session.consent.seesTabs, "devServers": session.consent.usesDevServers,
                        "client": session.client])
            case "tabs":
                tabs(session, browser, answer)
            case "arrange":
                try AgentArrange.shared.ask(request, session, browser, answer)
            case "context":
                guard session.consent.usesDevServers else {
                    throw AgentRefusal(code: "not_yours", message: "You weren't let use the person's dev servers",
                                       hint: "They tick Use my dev servers when they allow you.")
                }
                devContext(session) { [weak self] out in
                    guard let self, self.live(session) else { return answer(AgentRefusal(code: "stopped", message: "Stopped in Lun").said) }
                    answer(out)
                }
            case "open":
                guard let url = AgentRules.address(request["url"] as? String ?? "") else { throw Self.badAddress }
                if let yours = yourDevTab(for: url, request, session, browser) {
                    openYours(yours, url, request, session, answer)
                } else if request["live"] as? Bool == true || request["space"] != nil {
                    if request["device"] != nil {
                        throw AgentRefusal(code: "bad_request", message: "device is for a headless tab of your own",
                                           hint: "Leave out live, or leave out device.")
                    }
                    openLive(url, request, session, browser, answer)
                } else {
                    var store = headlessStore(session)
                    var named: String?
                    if let profile = request["profile"] as? String {
                        let (kept, made) = try AgentProfiles.shared.store(named: profile, client: session.client)
                        store = kept
                        named = made.name
                    }
                    let laptop = AgentRules.viewport(width: nil, height: nil)
                    let shown = try AgentDevices.shown(request, now: laptop)
                    let tab = browser.openAgentPage(url, store: store, load: false)
                    session.own.insert(tab.id)
                    let size = shown.size ?? laptop
                    // Before its first load, so the first request sends it.
                    if let agent = shown.userAgent { tab.web.customUserAgent = agent }
                    if let device = shown.device { devices[tab.id] = device }
                    note(tab, ["do": "viewport", "width": Int(size.width), "height": Int(size.height)])
                    if let agent = shown.userAgent ?? nil { note(tab, ["do": "media", "user_agent": agent]) }
                    note(tab, ["do": "goto", "url": url.absoluteString])
                    // Laid out at its size first, so the Lab takes it at that size.
                    PageRoom.headless.house(tab, size: size)
                    work(on: tab, session)
                    // Its inspector before its first request, so all of
                    // them are recorded; a WebKit without one loads it all
                    // the same.
                    inspect(tab) { [weak self] in
                        guard let self, self.live(session) else {
                            return answer(AgentRefusal(code: "stopped", message: "Stopped in Lun").said)
                        }
                        self.after(.load, on: tab, session, timeout: request["timeout"] as? Double ?? 20, tells: true, do: {
                            tab.go(to: Browser.page(url))
                        }) { out in
                            var out = out
                            if let named { out["profile"] = named }
                            answer(out)
                        }
                    }
                }
            case "go":
                let tab = try self.tab(request, session, browser, .drive)
                guard let url = AgentRules.address(request["url"] as? String ?? "") else { throw Self.badAddress }
                if !session.own.contains(tab.id), !DevServer.matches(url) {
                    throw AgentRefusal(code: "refused_address", message: "A dev tab of the person's goes only to sites on this Mac",
                                       hint: "Open other sites with open_tab.")
                }
                note(tab, ["do": "goto", "url": url.absoluteString])
                after(.act, on: tab, session, timeout: request["timeout"] as? Double ?? 20, tells: true, do: { tab.go(to: url) }, answer)
            case "back", "forward":
                let tab = try self.tab(request, session, browser, .drive)
                PageRoom.headless.house(tab)
                note(tab, ["do": verb])
                after(.act, on: tab, session, timeout: request["timeout"] as? Double ?? 20, tells: true, do: {
                    if verb == "back" { tab.web.goBack() } else { tab.web.goForward() }
                }, answer)
            case "close":
                let tab = try self.tab(request, session, browser, .drive)
                guard session.own.contains(tab.id) else {
                    throw AgentRefusal(code: "not_yours", message: "That tab is the person's own: it is used, never closed")
                }
                let handle = request["page"] as? String ?? ""
                shut(tab, session, browser)
                answer(["closed": handle])
            case "signin":
                try signIn(request, session, browser, answer)
            case "read":
                try read(request, session, browser, answer)
            case "outline":
                try outline(request, session, browser, answer)
            case "evaluate":
                try evaluate(request, session, browser, answer)
            case "files":
                guard let folder = files(for: session, make: true) else { throw Self.noFolder }
                answer(["folder": session.folder == nil ? folder.path : folder.lastPathComponent, "files": AgentFiles.list(folder),
                        "saved": session.files.map { ["name": $0.name, "bytes": $0.bytes, "done": $0.done, "failed": $0.failed] }])
            case "attach":
                try attach(request, session, browser, answer)
            case "console":
                let (tab, inspector) = try inspected(request, session, browser, "console_messages")
                var options: [String: Any] = ["since": AgentRules.count(request["since"], 0, 0...1_000_000_000),
                                              "max": AgentRules.count(request["max"], 100, 1...1000)]
                if let level = request["level"] as? String {
                    guard ["debug", "log", "info", "warning", "error"].contains(level) else {
                        throw AgentRefusal(code: "bad_request", message: "level is debug, log, info, warning or error")
                    }
                    options["level"] = level
                }
                if let text = request["text"] as? String { options["text"] = String(text.prefix(500)) }
                inspector.call("return await lunAgent.consoleMessages(options);", ["options": options]) { [weak self] in
                    self?.said($0, tab, session, answer)
                }
            case "network":
                let (tab, inspector) = try inspected(request, session, browser, "network_requests")
                var options: [String: Any] = ["since": AgentRules.count(request["since"], 0, 0...1_000_000_000),
                                              "max": AgentRules.count(request["max"], 100, 1...1000),
                                              "failed": request["failed"] as? Bool == true]
                if let text = request["text"] as? String { options["text"] = String(text.prefix(500)) }
                if let type = request["type"] as? String { options["type"] = String(type.prefix(40)) }
                inspector.call("return await lunAgent.networkRequests(options);", ["options": options]) { [weak self] in
                    self?.said($0, tab, session, answer)
                }
            case "request":
                let (tab, inspector) = try inspected(request, session, browser, "network_request")
                let id = request["request"] as? String ?? ""
                guard id.range(of: #"^r?[0-9]{1,10}$"#, options: .regularExpression) != nil else {
                    throw AgentRefusal(code: "bad_request", message: "A request looks like r12, from network_requests")
                }
                let missing = AgentRefusal(code: "stale_request", message: "No request \(id) is kept for that page",
                                           hint: "Call network_requests again: only the last thousand are kept.")
                let yours = !session.own.contains(tab.id)
                inspector.call("return await lunAgent.networkRequest(id, body);", ["id": id, "body": request["body"] as? Bool ?? true]) { [weak self] result in
                    guard yours else { self?.said(result, tab, session, missing: missing, answer); return }
                    self?.said(result.map { value in
                        guard var out = value as? [String: Any] else { return value }
                        for key in ["requestHeaders", "responseHeaders"] where out[key] != nil { out[key] = AgentRules.hidingSignIns(out[key]) }
                        return out
                    }, tab, session, missing: missing, answer)
                }
            case "storage":
                try storage(request, session, browser, answer)
            case "mock":
                let (tab, inspector) = try inspected(request, session, browser, "mock_request")
                let spec = try AgentRules.mock(request)
                inspector.call("return await lunAgent.addMock(spec);", ["spec": spec]) { [weak self] result in
                    if case .success = result { self?.note(tab, ["do": "route", "spec": spec]) }
                    self?.said(result, tab, session, answer)
                }
            case "unmock":
                let (tab, inspector) = try inspected(request, session, browser, "clear_mocks")
                let id = request["mock"] as? String
                inspector.call("return await lunAgent.clearMocks(id);", ["id": id.map { $0 as Any } ?? NSNull()]) { [weak self] result in
                    if case .success = result { self?.note(tab, ["do": "unroute", "mock": id.map { $0 as Any } ?? NSNull()]) }
                    self?.said(result, tab, session, answer)
                }
            case "throttle":
                let (tab, inspector) = try inspected(request, session, browser, "throttle")
                let conditions: [String: Any] = ["latency": AgentRules.count(request["latency"], 0, 0...30000),
                                                 "offline": request["offline"] as? Bool == true]
                inspector.call("return await lunAgent.setConditions(conditions);", ["conditions": conditions]) { [weak self] result in
                    if case .success = result {
                        if request["offline"] != nil { self?.note(tab, ["do": "offline", "offline": conditions["offline"] as? Bool == true]) }
                        if let latency = conditions["latency"] as? Int, latency > 0 {
                            self?.note(tab, ["do": "note", "text": "The agent added \(latency) ms to every request here; Playwright has no such setting."])
                        }
                    }
                    self?.said(result, tab, session, answer)
                }
            case "emulate":
                try emulate(request, session, browser, answer)
            case "trace":
                try trace(request, session, browser, answer)
            case "coverage":
                try coverage(request, session, browser, answer)
            case "lighthouse":
                try lighthouse(request, session, browser, answer)
            case "check":
                try check(request, session, browser, answer)
            case "profiles":
                answer(["profiles": AgentProfiles.shared.listed])
            case "spaces":
                spaces(request, session, browser, answer)
            case "show", "hide":
                try show(verb, request, session, browser, answer)
            case "selection":
                if request["pick"] as? Bool == true {
                    try picking(request, session, browser, answer)
                } else {
                    selection(request, session, answer)
                }
            case "export":
                let tab = try self.tab(request, session, browser, .drive)
                guard let trail = trails[tab.id], !trail.isEmpty else {
                    throw AgentRefusal(code: "nothing_recorded", message: "Nothing has been done in that tab yet",
                                       hint: "Steps are kept from open_tab on, in a tab of your own.")
                }
                let host = tab.address?.host ?? "a page"
                let given = (request["name"] as? String).map { String($0.prefix(200)) }
                let name = given?.isEmpty == false ? given! : "what \(session.client) did on \(host)"
                answer(["page": session.handle(for: tab), "steps": trail.count,
                        "code": AgentRecorder.playwright(trail, name: name)])
            case "hover":
                try recorded(verb, request, session, browser, answer) { try self.hover(request, session, browser, $0) }
            case "drag":
                try drag(request, session, browser, answer)
            case "pdf":
                let tab = try self.tab(request, session, browser, .drive)
                guard live(session) else { throw AgentRefusal(code: "stopped", message: "Stopped in Lun") }
                let give: (Result<Data, Error>) -> Void = { [weak self] result in
                    MainActor.assumeIsolated {
                        guard let self, self.live(session) else { return answer(AgentRefusal(code: "stopped", message: "Stopped in Lun").said) }
                        switch result {
                        case .success(let data) where data.count > Self.largestPDF:
                            answer(AgentRefusal(code: "no_pdf", message: "This PDF is \(data.count >> 20) MB, and \(Self.largestPDF >> 20) MB is the most Lun hands over").said)
                        case .success(let data):
                            answer(["page": session.handle(for: tab), "pdf": data.base64EncodedString(), "bytes": data.count])
                        case .failure(let refusal as AgentRefusal):
                            answer(refusal.said)
                        case .failure(let error):
                            answer(AgentRefusal(code: "no_pdf", message: error.localizedDescription).said)
                        }
                    }
                }
                // A PDF open in the tab is given as it came, every page, as
                // Export as PDF… saves it (#1414).
                guard tab.showsPDF else { return PDFUnclip.pdf(of: tab.web) { give($0) } }
                if let missing = Browser.missing(ofPDFIn: tab) {
                    throw AgentRefusal(code: "no_pdf", message: missing)
                }
                Browser.shownPDF(in: tab) { data in
                    give(data.map { .success($0) } ?? .failure(AgentRefusal(code: "no_pdf", message: "Couldn't get this PDF")))
                }
            case "select":
                try recorded(verb, request, session, browser, answer) { try self.select(request, session, browser, $0) }
            case "dialog":
                let tab = try self.tab(request, session, browser, .drive)
                guard let held = dialogs[tab.id] else {
                    throw AgentRefusal(code: "no_dialog", message: "That page isn't asking anything")
                }
                let text = (request["text"] as? String).map { String($0.prefix(10000)) }
                if let text, !AgentRules.typeable(text) {
                    throw AgentRefusal(code: "bad_text", message: "No control characters but tab and newline")
                }
                dialogs[tab.id] = nil
                let accept = request["accept"] as? Bool ?? true
                var answered: [String: Any] = ["do": "dialog", "accept": accept]
                if held.kind == "prompt", let typed = text ?? held.initial { answered["text"] = typed }
                note(tab, answered)
                // The page stands still until it has its answer, and can't be
                // asked to be watched before it.
                held.answer(accept, text ?? held.initial)
                after(.act, on: tab, session, timeout: request["timeout"] as? Double ?? 10, tells: true, do: {}) { out in
                    var out = out
                    out["answered"] = held.kind
                    answer(out)
                }
            case "fill":
                try fill(request, session, browser, answer)
            case "tick":
                try recorded(verb, request, session, browser, answer) { try self.tick(request, session, browser, $0) }
            case "click":
                try recorded(verb, request, session, browser, answer) { try self.click(request, session, browser, $0) }
            case "type":
                try recorded(verb, request, session, browser, answer) { try self.type(request, session, browser, $0) }
            case "press":
                let tab = try self.tab(request, session, browser, .drive)
                guard let key = AgentRules.key(request["key"] as? String ?? "") else {
                    throw AgentRefusal(code: "bad_key", message: "Not a key this can press",
                                       hint: "Enter, Tab, Escape, Backspace, an arrow, or one character, after shift+, alt+ or ctrl+. Never cmd.")
                }
                guard live(session) else { throw AgentRefusal(code: "stopped", message: "Stopped in Lun") }
                // Enter sends a form: on a site you chose, asked first.
                let enter = ["enter", "return"].contains((request["key"] as? String ?? "").lowercased())
                guard AgentAsk.shared.clear(tab, client: session.name, session: session.id, what: "Enter", submits: enter,
                                            resume: { [weak self] in self?.run(verb, request, in: session, answer) },
                                            refuse: { answer($0.said) }) else { return }
                PageRoom.headless.house(tab)
                AgentLab.shared.mark(.press, on: tab, keys: LabKeys.glyphs(request["key"] as? String ?? ""), step: session.step)
                note(tab, ["do": "press", "key": request["key"] as? String ?? ""])
                after(.act, on: tab, session, timeout: 10, tells: true, do: {
                    PageHands.key(tab.web, code: key.code, characters: key.characters, flags: key.flags)
                }, answer)
            case "scroll":
                try scroll(request, session, browser, answer)
            case "wait_for":
                let tab = try self.tab(request, session, browser, .read)
                try waitFor(request, session, browser) { [weak self] out in
                    if out["met"] as? Bool == true, session.own.contains(tab.id) {
                        var step: [String: Any] = ["do": "expect", "gone": request["gone"] as? Bool == true]
                        for key in ["text", "role", "name", "url", "title"] { if let value = request[key] as? String { step[key] = value } }
                        self?.note(tab, step)
                    }
                    answer(out)
                }
            case "shot":
                try shot(request, session, browser, answer)
            case "view_state":
                try viewState(request, session, browser, answer)
            case "bye":
                answer(["bye": true])
                DispatchQueue.main.async { [weak self] in self?.end(session, "it said goodbye") }
            default:
                throw AgentRefusal(code: "no_verb", message: "Lun doesn't do “\(verb)” for an agent")
            }
        } catch let refusal as AgentRefusal {
            refuse(refusal)
        } catch {
            refuse(AgentRefusal(code: "internal", message: error.localizedDescription))
        }
    }

    /// Its connection's store for headless pages, made at the first: in
    /// memory, through your proxy if you have one, and nobody else's.
    private func headlessStore(_ session: AgentSession) -> WKWebsiteDataStore {
        if let store = session.store { return store }
        let store = WKWebsiteDataStore.nonPersistent()
        BrowserProxy.shared.attach(store)
        session.store = store
        return store
    }

    private static let badAddress = AgentRefusal(
        code: "refused_address", message: "Only http and https addresses",
        hint: "Lun's own pages, Settings, extensions and files are not for agents."
    )

    /// The tab a request's page handle names, if it may be used that way.
    /// A private tab is never found, and a tab of yours is read at most.
    private func tab(_ request: [String: Any], _ session: AgentSession, _ browser: Browser, _ use: AgentConsent.Use) throws -> Tab {
        let handle = request["page"] as? String ?? ""
        let found = session.pages[handle].flatMap { id in
            browser.tabs.first { $0.id == id } ?? browser.agentPages.first { $0.id == id }
        }.flatMap { theirs($0, session) ? nil : $0 }
        let refusal = found.map { AgentRules.refusal(for: $0, own: session.own.contains($0.id), consent: session.consent, use: use) }
            ?? "stale_page"
        switch refusal {
        case nil where use == .drive && !session.own.contains(found!.id) && found!.asleep:
            throw AgentRefusal(code: "asleep", message: "That tab is asleep, and isn't woken for an agent")
        case nil:
            // Taken over as they watch it: the person's until handed back.
            if AgentWatch.shared.held(found!.id) {
                throw AgentRefusal(code: "person_has_it", message: "The person has taken this tab over",
                                   hint: "Wait for them to hand it back: show_tab with wait.")
            }
            work(on: found, session)
            return found!
        case "not_yours":
            throw AgentRefusal(code: "not_yours", message: "That tab is the person's own: it can be read, never used",
                               hint: found.map(AgentRules.isDevTab) == true
                                   ? "It is on a dev server, but you weren't let use the person's dev servers. Open the address with open_tab."
                                   : "Open the address in a tab of your own with open_tab.")
        default:
            if session.pages[handle] != nil { session.forget(handle) }
            throw AgentRefusal(code: "stale_page", message: "No page \(handle.isEmpty ? "given" : "“\(handle)”")", hint: "Use list_tabs or open_tab.")
        }
    }

    /// Another agent's tab: never there for this one, not listed, found or
    /// read, whatever it was let see.
    private func theirs(_ tab: Tab, _ session: AgentSession) -> Bool {
        sessions.contains { $0 !== session && $0.own.contains(tab.id) }
    }

    private func element(_ request: [String: Any], _ session: AgentSession, _ browser: Browser) throws -> (Tab, String, Int, Int) {
        let text = request["element"] as? String ?? ""
        let parts = text.split(separator: ".")
        guard parts.count == 3, parts[1].hasPrefix("s"), parts[2].hasPrefix("e"),
              let snap = Int(parts[1].dropFirst()), let index = Int(parts[2].dropFirst()) else {
            throw AgentRefusal(code: "bad_handle", message: "An element handle looks like p1.s3.e12, from read_page")
        }
        let page = String(parts[0])
        let tab = try self.tab(["page": page], session, browser, .drive)
        guard let last = session.snaps[page], (last - PageScripts.reads + 1...last).contains(snap) else {
            throw AgentRefusal(code: "stale_element", message: "That handle is from too long ago", hint: "Call outline_page or read_page again.")
        }
        return (tab, page, snap, index)
    }

    /// A script of Search's, in Search's world, on the tab's page: its own
    /// tab housed off screen first; one of yours read as it is, and never
    /// woken for it.
    private func page(_ tab: Tab, _ session: AgentSession, _ script: String, in frame: WKFrameInfo? = nil,
                      _ done: @escaping (Result<[String: Any], AgentRefusal>) -> Void) {
        guard live(session) else {
            done(.failure(AgentRefusal(code: "stopped", message: "Stopped in Lun")))
            return
        }
        let web: WKWebView
        if tab.bench {
            // A script's tab of yours stays in the bench's room.
            (tab.agent ? PageRoom.headless : PageRoom.shared).house(tab)
            web = tab.web
        } else if let built = tab.built, !tab.asleep {
            web = built
        } else {
            done(.failure(AgentRefusal(code: "asleep", message: "That tab is asleep, and isn't woken for an agent")))
            return
        }
        web.evaluateJavaScript(script, in: frame, in: Web.world) { [weak self] result in
            guard let self, live(session) else {
                done(.failure(AgentRefusal(code: "stopped", message: "Stopped in Lun")))
                return
            }
            switch result {
            case .failure(let error):
                done(.failure(AgentRefusal(code: "page", message: error.localizedDescription)))
            case .success(let value):
                guard let text = value as? String, let data = text.data(using: .utf8),
                      let out = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                    done(.failure(AgentRefusal(code: "page", message: "The page gave nothing back")))
                    return
                }
                if let code = out["error"] as? String {
                    let stale = ["stale_element", "changed_element", "detached"].contains(code)
                    done(.failure(AgentRefusal(code: code, message: out["message"] as? String ?? "",
                                               hint: stale ? "Call read_page again." : "")))
                } else {
                    done(.success(out))
                }
            }
        }
    }

    private func describe(_ tab: Tab, _ session: AgentSession) -> [String: Any] {
        var out: [String: Any] = ["page": session.handle(for: tab), "url": AgentRules.url(tab.address?.absoluteString ?? ""),
                                  "title": tab.title, "loading": tab.loading]
        if session.browser?.agentPages.contains(where: { $0 === tab }) == true, !tab.asYou {
            out["headless"] = true
            if AgentHardening.on(tab) == true { out["hardened"] = true }
        }
        if !session.own.contains(tab.id), session.consent.usesDevServers, AgentRules.isDevTab(tab) {
            out["dev"] = true
            if tab === session.browser?.active { out["looking"] = true }
        }
        if let device = devices[tab.id] { out["device"] = device }
        if let held = dialogs[tab.id] {
            var said: [String: Any] = ["kind": held.kind, "message": AgentRules.scrubbed(held.message)]
            if let initial = held.initial { said["default"] = initial }
            out["dialog"] = said
        }
        if let failure = tab.failure { out["failure"] = AgentRules.scrubbed(failure) }
        if AgentAsk.shared.held(tab.id) != nil { out["waiting_for_person"] = "a form, before it is sent" }
        return out
    }

    /// Something done in the page, and the answer once the page is done with
    /// it (PageQuiet): watched from just before, so nothing it does is
    /// missed and a page it leads to is told from this one.
    private func after(_ after: PageQuiet.After, on tab: Tab, _ session: AgentSession, timeout: Double,
                       tells: Bool = false, do act: @escaping () -> Void, _ answer: @escaping ([String: Any]) -> Void) {
        watch(tab, session, notes: tells) { [weak self] since in
            act()
            self?.settle(tab, session, timeout: timeout, after: after, heeds: tells, since: since) { [weak self] out in
                guard tells, let self else { return answer(out) }
                tell(tab, session, out, answer)
            }
        }
    }

    /// An answer with what the step did to the page: what changed on it
    /// (AgentChanges), or the outline of the page it led to. A page that is
    /// asking something, or too busy to say, goes without.
    private func tell(_ tab: Tab, _ session: AgentSession, _ out: [String: Any], _ answer: @escaping ([String: Any]) -> Void) {
        guard dialogs[tab.id] == nil, tab.failure == nil, out["error"] == nil, live(session) else { return answer(out) }
        var told = false
        let say: ([String: Any]) -> Void = { more in
            guard !told else { return }
            told = true
            answer(out.merging(more) { mine, _ in mine })
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { say([:]) }
        let handle = session.handle(for: tab)
        let snap = (session.snaps[handle] ?? 0) + 1
        let mark = Self.mark()
        page(tab, session, PageScripts.changes(key: Self.key, snap: snap, mark: mark)) { [weak self] result in
            guard let self, case .success(let seen) = result else { return say([:]) }
            guard seen["gone"] == nil, seen["much"] == nil else {
                return outlined(tab, session, ["most": 40]) { [weak self] in
                    let seen: [String: Any] = (try? $0.get()).map { ["outline": $0["outline"] ?? ""] } ?? [:]
                    guard let self, session.own.contains(tab.id) else { return say(seen) }
                    atSignIn(tab, session) { [weak self] asks in
                        say(asks ? seen.merging(self?.signInSaid(tab, session) ?? [:]) { mine, _ in mine } : seen)
                    }
                }
            }
            let text = seen["text"] as? String ?? ""
            if seen["elements"] as? Int ?? 0 > 0 { session.snaps[handle] = snap }
            say(["changed": text.isEmpty ? "Nothing on the page changed" : handles(text, mark: mark, handle: handle, snap: snap, own: usable(tab, session))])
        }
    }

    /// What brackets an element's number in a page's text, made afresh so
    /// the page can't write a handle of its own into what it says.
    private static func mark() -> String { UUID().uuidString.prefix(8).lowercased() + ":" }

    /// The text with those numbers as handles. Your tabs are read, never
    /// touched: no handles to touch them by.
    private func handles(_ text: String, mark: String, handle: String, snap: Int, own: Bool) -> String {
        guard let marked = try? NSRegularExpression(pattern: "\u{1}" + NSRegularExpression.escapedPattern(for: mark) + "(\\d+)\u{2}") else { return "" }
        return AgentRules.scrubbed(marked.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text),
                                                                   withTemplate: own ? "\(handle).s\(snap).e$1" : ""))
    }

    /// The page watched from now on, and how many requests it had made. A
    /// page that doesn't answer is gone on without.
    private func watch(_ tab: Tab, _ session: AgentSession, notes: Bool = false, _ then: @escaping (Int) -> Void) {
        var went = false
        let go: (Int) -> Void = { since in
            guard !went else { return }
            went = true
            then(since)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { go(0) }
        page(tab, session, PageScripts.watch(key: Self.key, notes: notes)) { [weak self] _ in
            guard let inspector = self?.recorder(of: tab) else { return go(0) }
            inspector.call("return lunAgent.count();") { go((try? $0.get()) as? Int ?? 0) }
        }
    }

    /// The inspector that knows what the page is fetching: a headless page's
    /// own, or your dev tab's.
    private func recorder(of tab: Tab) -> AgentInspector? {
        if let own = inspectors[tab.id] { return own.ready ? own : nil }
        return AgentRules.isDevTab(tab) ? DevTabRecorder.shared.inspector(for: tab) : nil
    }

    /// Once the page is done with what was asked of it (PageQuiet), or the
    /// time is up. `whole`: once everything on it has loaded, its pictures
    /// too. `heeds`: a form it sent and you are asked about is waited for,
    /// and what you said is the answer.
    private func settle(_ tab: Tab, _ session: AgentSession, timeout: Double, after: PageQuiet.After = .load,
                        whole: Bool = false, heeds: Bool = false, since: Int = 0, _ answer: @escaping ([String: Any]) -> Void) {
        var limit = Date().addingTimeInterval(min(max(timeout, 0), 30))
        let turn = session.turn
        var began = Date()
        var loaded = false
        // A form it sent, held for your answer (AgentAsk.hold).
        var held: AgentAsk.Question?
        // It went to another page: waited for as a load is.
        var went = after == .load
        var seen: PageQuiet?
        var pending: Int?
        // One question at a time: a page too busy to answer is judged by
        // what it last said, and by the clock.
        var asking = false
        func ask() {
            guard !asking else { return }
            asking = true
            page(tab, session, PageScripts.watched(key: Self.key)) { [weak self] result in
                seen = (try? result.get()).map(PageQuiet.init)
                guard let self, let inspector = recorder(of: tab) else {
                    pending = nil
                    asking = false
                    return
                }
                inspector.call("return lunAgent.pending(options);", ["options": [
                    "since": since, "host": tab.address?.host ?? "", "documents": !went, "pictures": whole,
                ]]) {
                    pending = (try? $0.get()) as? Int
                    asking = false
                }
            }
        }
        func look() {
            guard session.turn == turn else { return }
            // A page asking something waits on the answer: said now.
            if dialogs[tab.id] != nil { return answer(describe(tab, session)) }
            // So does a form waiting for yours, and that time isn't the page's.
            if heeds, let form = AgentAsk.shared.held(tab.id) {
                guard AgentAsk.shared.waits(for: form) else { return answer(AgentAsk.waitingToSend(form.host).said) }
                held = form
                began = Date()
                seen = nil
                limit += 0.1
                return DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { look() }
            }
            if let held, held.answered == false { return answer(AgentAsk.declined(held.host).said) }
            let loading = tab.loading || tab.address == nil
            if loading || seen?.arrived == true { went = true }
            // The wait after a load is counted from its end, and what the
            // page said while it loaded doesn't count.
            if !loading, !loaded, went {
                began = Date()
                seen = nil
            }
            loaded = !loading
            if !(loading && whole),
               PageQuiet.over(seen, after: went ? .load : .act, loading: loading, pending: pending,
                              waited: Date().timeIntervalSince(began)) {
                return answer(describe(tab, session))
            }
            guard Date() < limit else {
                var out = describe(tab, session)
                out["timeout"] = true
                answer(out)
                return
            }
            ask()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { look() }
        }
        look()
    }

    private func tabs(_ session: AgentSession, _ browser: Browser, _ answer: @escaping ([String: Any]) -> Void) {
        let all = browser.tabs + browser.agentPages
        let live = Set(all.map(\.id))
        for (handle, id) in session.pages where !live.contains(id) { session.forget(handle) }
        session.own.formIntersection(live)
        let shown = all.filter { tab in
            !theirs(tab, session)
                && AgentRules.refusal(for: tab, own: session.own.contains(tab.id), consent: session.consent, use: .read) == nil
        }
        let listed = shown.map { tab -> [String: Any] in
            var out = describe(tab, session)
            out["mine"] = session.own.contains(tab.id)
            return out
        }
        // What a plan for them needs (arrange_tabs): yours alone, and only
        // for one let see them.
        AgentArrange.shared.places(shown, session, browser) { places in
            answer(["tabs": zip(shown, listed).map { tab, out in out.merging(places[tab.id] ?? [:]) { mine, _ in mine } }])
        }
    }

    private func read(_ request: [String: Any], _ session: AgentSession, _ browser: Browser, _ answer: @escaping ([String: Any]) -> Void) throws {
        let tab = try self.tab(request, session, browser, .read)
        let handle = session.handle(for: tab)
        let snap = (session.snaps[handle] ?? 0) + 1
        let most = min(max(request["max_nodes"] as? Int ?? 300, 1), 2000)
        let longest = min(max(request["max_text"] as? Int ?? 20000, 0), 200_000)
        page(tab, session, PageScripts.read(key: Self.key, snap: snap, most: most, longest: longest, text: request["text"] as? Bool ?? true, keeps: PageScripts.reads)) { result in
            switch result {
            case .failure(let refusal): answer(refusal.said)
            case .success(var out):
                session.snaps[handle] = snap
                let own = self.usable(tab, session)
                out["nodes"] = (out["nodes"] as? [[String: Any]] ?? []).map { node in
                    var node = node
                    let index = node.removeValue(forKey: "e") as? Int ?? -1
                    // Your tabs are read, never touched: no handles to touch them by.
                    if own { node["element"] = "\(handle).s\(snap).e\(index)" }
                    if let href = node["href"] as? String { node["href"] = AgentRules.url(href) }
                    // A frame named by its address, when it has no title.
                    if node["role"] as? String == "iframe", let named = node["name"] as? String { node["name"] = AgentRules.scrubbed(named) }
                    return node
                }
                out["page"] = handle
                out["url"] = AgentRules.url(out["url"] as? String ?? "")
                answer(out)
            }
        }
    }

    /// The page as an outline (PageOutline): "see" is outline_page, "read"
    /// read_section, "seek" find_in_page. A see or a seek is a read, as
    /// read_page is: its controls get handles on its own tabs, none on
    /// yours, and it ends the handles of the read before.
    private func outline(_ request: [String: Any], _ session: AgentSession, _ browser: Browser, _ answer: @escaping ([String: Any]) -> Void) throws {
        let tab = try self.tab(request, session, browser, .read)
        let handle = session.handle(for: tab)
        let mode = request["mode"] as? String ?? "see"
        guard ["see", "read", "seek"].contains(mode) else { throw AgentRefusal(code: "bad_request", message: "No such reading") }
        let words = String((request["words"] as? String ?? "").prefix(200))
        if mode == "seek", words.trimmingCharacters(in: .whitespaces).isEmpty {
            throw AgentRefusal(code: "bad_request", message: "find_in_page needs words")
        }
        func number(_ key: String, _ fallback: Int, _ range: ClosedRange<Int>) -> Int {
            min(max((request[key] as? NSNumber)?.intValue ?? fallback, range.lowerBound), range.upperBound)
        }
        var given: [String: Any] = ["mode": mode, "want": words, "most": number("max_lines", 60, 1...400), "depth": number("depth", 1, 1...6),
                                    "chars": number("max_chars", 4000, 100...50000), "exact": request["depth"] != nil]
        let named = (request["section"] as? String).map { [$0] } ?? (request["section"] as? [String] ?? [])
        given["open"] = named.prefix(20).map { String($0.prefix(80)) }
        guard mode == "seek" else {
            return outlined(tab, session, given) { answer(Self.said($0)) }
        }
        Task { @MainActor [given] in
            let framed = await soughtInFrames(tab, session, given)
            outlined(tab, session, given.merging(["elsewhere": !framed.isEmpty]) { $1 }) { result in
                var out = Self.said(result)
                if let found = out["found"] as? String, !framed.isEmpty { out["found"] = found + "\n" + framed.joined(separator: "\n") }
                answer(out)
            }
        }
    }

    private static func said(_ result: Result<[String: Any], AgentRefusal>) -> [String: Any] {
        switch result {
        case .failure(let refusal): refusal.said
        case .success(let out): out
        }
    }

    /// find_in_page in the page's frames, each asked for itself: a Claude
    /// artifact is a frame the page can't read, and the words in it were
    /// said to be nowhere. A line for each place, without handles, which
    /// reach no frame. Only in a headless page of its own, where nothing is
    /// yours: signed in as you, in a live tab or one of yours, a frame is
    /// named and never read, as a picture there blacks it out.
    private func soughtInFrames(_ tab: Tab, _ session: AgentSession, _ asked: [String: Any]) async -> [String] {
        let headless = { session.own.contains(tab.id) && !tab.asYou }
        guard headless(), let web = tab.built else { return [] }
        let most = asked["most"] as? Int ?? 60
        var lines: [String] = []
        for frame in await PageFind.frames(of: web) {
            guard lines.count < most, live(session), headless() else { break }
            let options = asked.merging(["framed": true, "most": most - lines.count]) { $1 }
            let said = await withCheckedContinuation { (continuation: CheckedContinuation<String, Never>) in
                page(tab, session, PageScripts.outline(key: Self.key, snap: 0, options: options), in: frame.info) { result in
                    continuation.resume(returning: (try? result.get())?["text"] as? String ?? "")
                }
            }
            lines += AgentRules.scrubbed(said).split(separator: "\n").map(String.init)
        }
        return lines
    }

    /// The outline as asked for (PageOutline's options), its controls with
    /// handles.
    private func outlined(_ tab: Tab, _ session: AgentSession, _ asked: [String: Any],
                          _ done: @escaping (Result<[String: Any], AgentRefusal>) -> Void) {
        let handle = session.handle(for: tab)
        let mode = asked["mode"] as? String ?? "see"
        let numbered = mode != "read"
        let snap = numbered ? (session.snaps[handle] ?? 0) + 1 : (session.snaps[handle] ?? 0)
        let mark = Self.mark()
        let options = asked.merging(["mode": mode, "mark": mark, "keeps": PageScripts.reads]) { $1 }
        page(tab, session, PageScripts.outline(key: Self.key, snap: snap, options: options)) { [weak self] result in
            guard let self else { return }
            done(result.map { out in
                let own = self.usable(tab, session)
                var said: [String: Any] = ["page": handle]
                if numbered {
                    session.snaps[handle] = snap
                    said["elements"] = own ? (out["elements"] ?? 0) : 0
                }
                said[mode == "see" ? "outline" : mode == "read" ? "text" : "found"] =
                    self.handles(out["text"] as? String ?? "", mark: mark, handle: handle, snap: snap, own: own)
                return said
            })
        }
    }

    /// The agent's own script, in the page's own world, its promise
    /// awaited: only in a headless page of its own, whose cookies and
    /// storage are its connection's and nobody else's. Never in your tabs,
    /// nor a live tab of its own, which is signed in as you are.
    private func evaluate(_ request: [String: Any], _ session: AgentSession, _ browser: Browser, _ answer: @escaping ([String: Any]) -> Void) throws {
        let tab = try self.tab(request, session, browser, .drive)
        guard browser.agentPages.contains(where: { $0 === tab }), !tab.asYou else {
            throw AgentRefusal(code: "not_headless", message: "evaluate runs only in a headless tab of your own",
                               hint: "Open the address with open_tab, without live.")
        }
        let js = request["js"] as? String ?? ""
        guard !js.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, js.utf8.count <= 200_000 else {
            throw AgentRefusal(code: "bad_request", message: "evaluate needs js, up to 200 KB")
        }
        guard live(session) else { throw AgentRefusal(code: "stopped", message: "Stopped in Lun") }
        // An expression first, as a console takes one; statements if it isn't.
        func run(_ body: String, _ done: @escaping (Result<Any, Error>) -> Void) {
            tab.web.callAsyncJavaScript(body, arguments: [:], in: nil, in: .page) { done($0) }
        }
        func said(_ result: Result<Any, Error>) {
            guard live(session) else { return answer(AgentRefusal(code: "stopped", message: "Stopped in Lun").said) }
            switch result {
            case .success(let value):
                answer(["page": session.handle(for: tab), "value": Self.plain(value)])
            case .failure(let error):
                let info = (error as NSError).userInfo
                let message = info["WKJavaScriptExceptionMessage"] as? String ?? error.localizedDescription
                answer(AgentRefusal(code: "js_error", message: String(message.prefix(2000))).said)
            }
        }
        run("return (\n" + js + "\n);") { result in
            if case .failure(let error) = result,
               ((error as NSError).userInfo["WKJavaScriptExceptionMessage"] as? String ?? "").contains("SyntaxError") {
                run(js, said)
            } else {
                said(result)
            }
        }
    }

    /// A script's answer as JSON can hold it: what can't be (a node, a
    /// function) as its description, and nothing past 100 KB.
    static func plain(_ value: Any?) -> Any {
        guard let value, !(value is NSNull) else { return NSNull() }
        let kept: Any = JSONSerialization.isValidJSONObject(["v": value]) ? value : String(describing: value)
        guard let data = try? JSONSerialization.data(withJSONObject: ["v": kept]), data.count > 100_000 else { return kept }
        return ["truncated": true, "json": String(decoding: data.prefix(100_000), as: UTF8.self)]
    }

    /// How a headless page of its own is shown: its media type, user agent
    /// and size, kept by the view itself; its colour scheme, reduced motion
    /// and more contrast through its inspector, kept on each page WebKit
    /// makes for it. A value left out stays as it is; "none" or "" puts one
    /// back. A device is a size and user agent at once (AgentDevices).
    private func emulate(_ request: [String: Any], _ session: AgentSession, _ browser: Browser, _ answer: @escaping ([String: Any]) -> Void) throws {
        let (tab, inspector) = try inspected(request, session, browser, "emulate")
        let web = tab.web
        func choice(_ key: String, _ allowed: [String]) throws -> String? {
            guard let value = request[key] else { return nil }
            guard let text = value as? String, allowed.contains(text) else {
                throw AgentRefusal(code: "bad_request", message: "\(key) is \(allowed.joined(separator: ", "))")
            }
            return text
        }
        let scheme = try choice("color_scheme", ["light", "dark", "none"])
        let motion = try choice("reduced_motion", ["reduce", "none"])
        let contrast = try choice("contrast", ["more", "none"])
        let media = try choice("media", ["screen", "print", "none"])
        let shown = try AgentDevices.shown(request, now: web.frame.size)
        if let media { web.mediaType = media == "none" ? nil : media }
        if let agent = shown.userAgent { web.customUserAgent = agent }
        if let size = shown.size { web.setFrameSize(size) }
        if let device = shown.device { devices[tab.id] = device }
        // Page.UserPreferenceValue's names; null puts the page's own back.
        func value(_ chosen: String?) -> Any { chosen.map { $0 as Any } ?? NSNull() }
        var changes: [String: Any] = [:]
        if let scheme { changes["PrefersColorScheme"] = value(scheme == "none" ? nil : scheme.capitalized) }
        if let motion { changes["PrefersReducedMotion"] = value(motion == "reduce" ? "Reduce" : nil) }
        if let contrast { changes["PrefersContrast"] = value(contrast == "more" ? "More" : nil) }
        inspector.call("return await lunAgent.setPreferences(changes);", ["changes": changes]) { [weak self] result in
            guard let self else { return }
            let preferences = (try? result.get()) as? [String: Any]
            if case .failure(let refusal) = result { return answer(refusal.said) }
            var out: [String: Any] = [
                "page": session.handle(for: tab),
                "color_scheme": (preferences?["PrefersColorScheme"] as? String)?.lowercased() ?? "none",
                "media": web.mediaType ?? "none",
                "width": Int(web.frame.width), "height": Int(web.frame.height),
                "reduced_motion": preferences?["PrefersReducedMotion"] != nil ? "reduce" : "none",
                "contrast": preferences?["PrefersContrast"] != nil ? "more" : "none",
            ]
            if let agent = web.customUserAgent, !agent.isEmpty { out["user_agent"] = agent }
            if let device = self.devices[tab.id] { out["device"] = device }
            guard self.live(session) else { return answer(AgentRefusal(code: "stopped", message: "Stopped in Lun").said) }
            var step: [String: Any] = ["do": "media"]
            for key in ["color_scheme", "reduced_motion", "contrast", "media"] where request[key] != nil { step[key] = request[key] }
            if let agent = request["user_agent"] as? String {
                step["user_agent"] = agent
            } else if request["device"] != nil, let agent = shown.userAgent ?? nil {
                step["user_agent"] = agent
            }
            if shown.size != nil {
                step["width"] = Int(web.frame.width)
                step["height"] = Int(web.frame.height)
            }
            // The helper's own, around a picture (screenshots), aren't the agent's steps.
            if step.count > 1, request["record"] as? Bool != false { self.note(tab, step) }
            answer(out)
        }
    }

    /// Headless pages being measured: one measurement a page at a time.
    private var measuring = Set<Tab.ID>()

    private func measure(_ tab: Tab, _ tool: String) throws {
        guard !measuring.contains(tab.id) else {
            throw AgentRefusal(code: "busy", message: "\(tool) waits for the measurement already running on that page")
        }
        measuring.insert(tab.id)
    }

    /// A performance trace of a headless page of its own: WebKit's timeline
    /// and script profiler, while the page loads again (unless reload is
    /// false: then for `seconds`), summed up as time spent scripting, on
    /// style, layout and paint, the long tasks, and the functions and
    /// scripts that took the most; and the load's own timing.
    private func trace(_ request: [String: Any], _ session: AgentSession, _ browser: Browser, _ answer: @escaping ([String: Any]) -> Void) throws {
        let (tab, inspector) = try inspected(request, session, browser, "performance_trace")
        let reload = request["reload"] as? Bool ?? true
        let extra = Double(AgentRules.count(request["seconds"], reload ? 1 : 3, 0...30))
        try measure(tab, "performance_trace")
        let done: ([String: Any]) -> Void = { [weak self] out in
            self?.measuring.remove(tab.id)
            AgentHardening.over(tab)
            answer(AgentHardening.said(out, tab))
        }
        // Loading again, it is timed as in a tab of yours: not hardened.
        AgentHardening.record(tab, loading: reload, by: inspector, "return await lunAgent.startTrace();") { [weak self] started in
            guard let self else { return }
            if case .failure(let refusal) = started { return done(refusal.said) }
            Task { @MainActor in
                if reload {
                    tab.web.reload()
                    self.note(tab, ["do": "reload"])
                    await AgentAudits.settle(tab.web, timeout: 30, quiet: extra)
                } else {
                    try? await Task.sleep(nanoseconds: UInt64(extra * 1_000_000_000))
                }
                inspector.call("return await lunAgent.stopTrace();") { stopped in
                    Task { @MainActor in
                        let timing = reload ? await AgentAudits.call(tab.web, AgentAudits.pageMetrics) : nil
                        self.said(stopped.map { value in
                            guard var out = value as? [String: Any] else { return value }
                            if let timing { out["load"] = timing }
                            out["reloaded"] = reload
                            return out
                        }, tab, session, done)
                    }
                }
            }
        }
    }

    /// What of a headless page's scripts and stylesheets it used, loading
    /// again: JavaScriptCore's control flow profiler for scripts (it only
    /// instruments code compiled after it starts, so the page is reloaded),
    /// and selectors that match something now for CSS. Each address with
    /// its size and unused part, in characters, the most unused first.
    private func coverage(_ request: [String: Any], _ session: AgentSession, _ browser: Browser, _ answer: @escaping ([String: Any]) -> Void) throws {
        let (tab, inspector) = try inspected(request, session, browser, "coverage")
        let extra = Double(AgentRules.count(request["seconds"], 1, 0...30))
        try measure(tab, "coverage")
        let done: ([String: Any]) -> Void = { [weak self] out in
            self?.measuring.remove(tab.id)
            answer(out)
        }
        inspector.call("return await lunAgent.startCoverage();") { [weak self] started in
            guard let self else { return }
            guard case .success(let value) = started, let since = (value as? [String: Any])?["since"] as? Int else {
                if case .failure(let refusal) = started { return done(refusal.said) }
                return done(AgentRefusal(code: "inspector", message: "Coverage couldn't start").said)
            }
            Task { @MainActor in
                tab.web.reload()
                self.note(tab, ["do": "reload"])
                await AgentAudits.settle(tab.web, timeout: 30, quiet: extra)
                inspector.call("return await lunAgent.stopCoverage(since);", ["since": since]) { scripts in
                    Task { @MainActor in
                        let css = await AgentAudits.call(tab.web, AgentAudits.cssCoverage) as? [[String: Any]] ?? []
                        guard self.live(session) else { return done(AgentRefusal(code: "stopped", message: "Stopped in Lun").said) }
                        if case .failure(let refusal) = scripts { return done(refusal.said) }
                        let rows = ((try? scripts.get()) as? [[String: Any]] ?? []) + css
                        done(["page": session.handle(for: tab)].merging(Self.covered(rows)) { $1 })
                    }
                }
            }
        }
    }

    /// Coverage's rows, the most unused first, with totals for each kind.
    static func covered(_ rows: [[String: Any]]) -> [String: Any] {
        var totals: [String: [String: Int]] = [:]
        var shown: [[String: Any]] = []
        for row in rows {
            guard let kind = row["type"] as? String else { continue }
            var row = row
            if let total = row["total"] as? Int, let unused = row["unused"] as? Int {
                totals[kind, default: ["total": 0, "unused": 0]]["total"]! += total
                totals[kind, default: ["total": 0, "unused": 0]]["unused"]! += unused
                row["unusedPercent"] = total > 0 ? Int((Double(unused) / Double(total) * 100).rounded()) : 0
            }
            shown.append(row)
        }
        shown.sort { ($0["unused"] as? Int ?? -1) > ($1["unused"] as? Int ?? -1) }
        var out: [String: Any] = ["files": Array(shown.prefix(50)), "totals": totals]
        if shown.count > 50 { out["more"] = shown.count - 50 }
        return out
    }

    /// Lighthouse on a headless page of its own (AgentAudits): its scores,
    /// load metrics and every audit that didn't pass, and the whole report
    /// as Lighthouse's JSON.
    private func lighthouse(_ request: [String: Any], _ session: AgentSession, _ browser: Browser, _ answer: @escaping ([String: Any]) -> Void) throws {
        let (tab, inspector) = try inspected(request, session, browser, "lighthouse")
        let named = (request["categories"] as? [String]) ?? (request["categories"] as? String).map { [$0] } ?? []
        var categories: [LighthouseCategory] = []
        for name in named {
            guard let category = LighthouseCategory(rawValue: name.lowercased().replacingOccurrences(of: "_", with: "-")) else {
                throw AgentRefusal(code: "bad_request", message: "categories are performance, accessibility, best-practices and seo")
            }
            if !categories.contains(category) { categories.append(category) }
        }
        if categories.isEmpty { categories = LighthouseCategory.allCases }
        guard let mode = LighthouseMode(rawValue: request["mode"] as? String ?? "navigation"),
              let form = LighthouseFormFactor(rawValue: request["form_factor"] as? String ?? "desktop") else {
            throw AgentRefusal(code: "bad_request", message: "mode is navigation or snapshot; form_factor is desktop or mobile")
        }
        guard let url = tab.web.url, ["http", "https"].contains(url.scheme ?? "") else {
            throw AgentRefusal(code: "bad_request", message: "Lighthouse audits an http or https page")
        }
        try measure(tab, "lighthouse")
        if mode == .navigation {
            note(tab, ["do": "reload"])
            AgentHardening.lift(tab, asking: inspector)
        }
        Task { @MainActor [weak self] in
            let report = await AgentAudits.lighthouse(tab, categories: categories, mode: mode, form: form) { url in
                await withCheckedContinuation { (done: CheckedContinuation<HTTPURLResponse?, Never>) in
                    inspector.call("return lunAgent.documentResponse(url);", ["url": url.absoluteString]) { result in
                        guard case .success(let value) = result, let found = value as? [String: Any],
                              let status = found["status"] as? Int else { return done.resume(returning: nil) }
                        done.resume(returning: HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1",
                                                               headerFields: found["headers"] as? [String: String] ?? [:]))
                    }
                }
            }
            AgentHardening.over(tab)
            guard let self else { return }
            self.measuring.remove(tab.id)
            guard self.live(session) else { return answer(AgentRefusal(code: "stopped", message: "Stopped in Lun").said) }
            guard let report else {
                return answer(AgentRefusal(code: "lighthouse", message: "The page couldn't be audited").said)
            }
            var out = AgentAudits.summary(report)
            out["page"] = session.handle(for: tab)
            if let data = LighthouseJSON.data(report) { out["report"] = String(decoding: data, as: UTF8.self) }
            answer(AgentHardening.said(out, tab))
        }
    }

    /// What is wrong with a headless page of its own, in one look: it loads
    /// again (reload: false: as it is, since its last load), then its
    /// console errors, the requests that failed, images that didn't load,
    /// what reaches past its right side, and the accessibility audits
    /// that didn't pass (Lighthouse's, on the page as it is).
    private func check(_ request: [String: Any], _ session: AgentSession, _ browser: Browser, _ answer: @escaping ([String: Any]) -> Void) throws {
        let (tab, inspector) = try inspected(request, session, browser, "check")
        let reload = request["reload"] as? Bool ?? true
        let extra = Double(AgentRules.count(request["seconds"], 1, 0...30))
        // Lighthouse runs in an agent's own page only.
        let audit = (request["accessibility"] as? Bool ?? true) && session.own.contains(tab.id)
        if reload, !["http", "https"].contains(tab.web.url?.scheme ?? "") {
            throw AgentRefusal(code: "bad_request", message: "check loads an http or https page again")
        }
        try measure(tab, "check")
        func ask(_ body: String, _ arguments: [String: Any] = [:]) async -> Result<Any?, AgentRefusal> {
            await withCheckedContinuation { done in inspector.call(body, arguments) { done.resume(returning: $0) } }
        }
        Task { @MainActor [weak self] in
            let marked = await ask("return await lunAgent.mark();")
            guard let self else { return }
            let finish: ([String: Any]) -> Void = { out in
                self.measuring.remove(tab.id)
                answer(self.live(session) ? out : AgentRefusal(code: "stopped", message: "Stopped in Lun").said)
            }
            guard case .success(let value) = marked, let mark = value as? [String: Any],
                  let since = mark[reload ? "now" : "load"] as? Int else {
                if case .failure(let refusal) = marked { return finish(refusal.said) }
                return finish(AgentRefusal(code: "inspector", message: "The inspector gave nothing back").said)
            }
            if reload {
                tab.web.reload()
                self.note(tab, ["do": "reload"])
                if request["seconds"] != nil {
                    await AgentAudits.settle(tab.web, timeout: 30, quiet: extra)
                } else {
                    // Everything on it loaded, then until it is quiet.
                    await withCheckedContinuation { done in
                        self.settle(tab, session, timeout: 30, whole: true, since: since) { _ in done.resume() }
                    }
                }
            }
            guard self.live(session) else { return finish([:]) }
            let console = await ask("return await lunAgent.consoleMessages(options);",
                                    ["options": ["since": since, "level": "error", "max": 30, "budget": 20000]])
            let network = await ask("return await lunAgent.networkRequests(options);",
                                    ["options": ["since": since, "failed": true, "max": 30, "budget": 20000]])
            let page = await AgentAudits.call(tab.web, AgentAudits.pageProblems) as? [String: Any]
            var accessibility: [String: Any]?
            if audit, ["http", "https"].contains(tab.web.url?.scheme ?? ""),
               let report = await AgentAudits.lighthouse(tab, categories: [.accessibility], mode: .snapshot, form: .desktop, response: { _ in nil }) {
                accessibility = AgentAudits.summary(report)
            }
            var out = Self.checked(console: (try? console.get()) as? [String: Any], network: (try? network.get()) as? [String: Any],
                                   page: page, accessibility: accessibility)
            out["page"] = session.handle(for: tab)
            out["url"] = AgentRules.url(tab.address?.absoluteString ?? "")
            out["reloaded"] = reload
            finish(out)
        }
    }

    /// check's answer from what each look found: the problems, how many,
    /// and ok when there are none. A failed request WebKit also logged
    /// ("Failed to load resource") is said once, as the request. What
    /// couldn't be read says so.
    static func checked(console: [String: Any]?, network: [String: Any]?, page: [String: Any]?,
                        accessibility: [String: Any]?) -> [String: Any] {
        var out: [String: Any] = [:]
        var problems = 0
        var unread: [String] = []
        let failedURLs = Set((network?["requests"] as? [[String: Any]] ?? []).compactMap { $0["url"] as? String })
        if let console {
            let errors = (console["messages"] as? [[String: Any]] ?? []).filter { message in
                !(message["source"] as? String == "network" && failedURLs.contains(message["url"] as? String ?? ""))
            }
            out["consoleErrors"] = errors
            let omitted = console["omitted"] as? Int ?? 0
            if omitted > 0 { out["consoleErrorsOmitted"] = omitted }
            problems += errors.count + omitted
        } else { unread.append("console") }
        if let network {
            let failed = network["requests"] as? [[String: Any]] ?? []
            out["failedRequests"] = failed
            let omitted = network["omitted"] as? Int ?? 0
            if omitted > 0 { out["failedRequestsOmitted"] = omitted }
            problems += failed.count + omitted
        } else { unread.append("network") }
        if let page {
            let broken = page["brokenImages"] as? [[String: Any]] ?? []
            out["brokenImages"] = broken
            problems += broken.count
            if let overflow = page["overflow"] as? [String: Any] {
                out["overflow"] = overflow
                if overflow["hidden"] as? Bool != true { problems += 1 }
            }
        } else { unread.append("page") }
        if let accessibility {
            let failing = (accessibility["failing"] as? [[String: Any]] ?? []).map { audit in
                audit.filter { $0.key != "category" }
            }
            var shown: [String: Any] = ["failing": failing]
            if let score = (accessibility["scores"] as? [String: Any])?["accessibility"] { shown["score"] = score }
            out["accessibility"] = shown
            problems += failing.count
        }
        if !unread.isEmpty { out["unread"] = unread }
        out["problems"] = problems
        out["ok"] = problems == 0 && unread.isEmpty
        return out
    }

    /// A tab of its own put to the person (AgentWatch), to watch and take
    /// over: marked under its card and said if they are away (AgentNeeds),
    /// shown in their window once they pick it, never picked for them. With `wait`,
    /// answered once they hand it back, it closes, or the wait is over;
    /// the ask stays up either way. "hide": no longer watched, unless the
    /// person has it.
    private func show(_ verb: String, _ request: [String: Any], _ session: AgentSession, _ browser: Browser,
                      _ answer: @escaping ([String: Any]) -> Void) throws {
        let handle = request["page"] as? String ?? ""
        guard let id = session.pages[handle], session.own.contains(id),
              let tab = browser.agentPages.first(where: { $0.id == id }) else {
            throw AgentRefusal(code: "stale_page", message: "No page “\(handle)” of yours", hint: "show_tab shows a tab you opened.")
        }
        let watch = AgentWatch.shared
        if verb == "hide" {
            guard !watch.held(tab.id) else {
                throw AgentRefusal(code: "person_has_it", message: "The person has taken this tab over")
            }
            watch.hide(tab.id)
            return answer(["page": handle, "shown": false])
        }
        guard live(session) else { throw AgentRefusal(code: "stopped", message: "Stopped in Lun") }
        let ask = (request["ask"] as? String).map { words in
            String(String.UnicodeScalarView(words.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) || $0 == "\n" })).prefix(300)
        }.map(String.init)
        let before = watch.handedBack(tab.id)
        watch.show(tab, client: session.name, ask: ask, offer: request["take_over"] as? Bool == true)
        // A need of yours until it is handed back or hidden, however many
        // times the agent asks (AgentNeeds): marked under its card, and said
        // if you are away.
        if ask != nil || request["take_over"] as? Bool == true {
            AgentNeeds.shared.raise(session.id, client: session.name, tab: tab.id, .page,
                                    text: ask ?? "It asks you to take over a page")
        }
        let wait = min(max(request["wait"] as? Double ?? 0, 0), 600)
        let started = Date()
        func look() {
            guard live(session) else { return answer(AgentRefusal(code: "stopped", message: "Stopped in Lun").said) }
            var out: [String: Any] = ["page": handle]
            out.merge(watch.state(tab.id)) { $1 }
            out["inWindow"] = AgentLab.shared.hosted === tab
            if wait == 0 { return answer(out) }
            if !watch.shown(tab.id) {
                out["closed"] = true
                return answer(out)
            }
            if watch.handedBack(tab.id) > before, !watch.held(tab.id) {
                out["handedBack"] = true
                return answer(out)
            }
            guard Date().timeIntervalSince(started) < wait else {
                out["timeout"] = true
                return answer(out)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { look() }
        }
        look()
    }

    /// Where a tab is and where you are in it: its address and title, its
    /// size and device, how far it is scrolled, your last click, what you
    /// have selected and what has the keys; and the profile its cookies
    /// are in.
    private func viewState(_ request: [String: Any], _ session: AgentSession, _ browser: Browser, _ answer: @escaping ([String: Any]) -> Void) throws {
        let tab = try self.tab(request, session, browser, .read)
        page(tab, session, PageScripts.viewState()) { result in
            switch result {
            case .failure(let refusal):
                answer(refusal.said)
            case .success(let seen):
                answer(Self.viewState(seen, handle: session.handle(for: tab), url: tab.address, title: tab.title,
                                      profile: Self.profile(of: tab)))
            }
        }
    }

    /// view_state's answer, from what the page said. `pinned` stays, always
    /// false, for clients that read it: Keep Open is gone (#1171).
    static func viewState(_ seen: [String: Any], handle: String, url: URL?, title: String, profile: String?) -> [String: Any] {
        var viewport = seen["viewport"] as? [String: Any] ?? [:]
        let size = CGSize(width: viewport["width"] as? Double ?? 0, height: viewport["height"] as? Double ?? 0)
        viewport["device"] = LabDevices.name(for: size) ?? NSNull()
        return ["tab": handle, "url": AgentRules.url(url?.absoluteString ?? ""), "title": title, "viewport": viewport,
                "scroll": seen["scroll"] ?? [String: Any](), "you": seen["you"] ?? [String: Any](),
                "pinned": false, "profile": profile ?? NSNull()]
    }

    /// The profile a tab's cookies are kept in: one of the named ones, or none.
    static func profile(of tab: Tab) -> String? {
        AgentProfiles.shared.profile(of: tab.web.configuration.websiteDataStore)?.name
    }

    /// Every agent page `which` names closed, as close_tab closes one: a
    /// profile's, before the profile is deleted.
    func closePages(_ which: (Tab) -> Bool) {
        for browser in Browsers.all {
            for tab in browser.agentPages where which(tab) {
                dismissDialog(tab.id)
                forgetInspector(tab.id)
                trails[tab.id] = nil
                devices[tab.id] = nil
                AgentWatch.shared.close(tab.id)
                browser.closeAgentPage(tab)
                for session in sessions where session.own.contains(tab.id) { session.own.remove(tab.id) }
            }
        }
    }

    /// One element of the last read dragged onto another, or by dx and dy
    /// (AgentDrag): a pointer's drag, or the page's HTML drag events for
    /// one that drags that way.
    private func drag(_ request: [String: Any], _ session: AgentSession, _ browser: Browser, _ answer: @escaping ([String: Any]) -> Void) throws {
        let (tab, page, snap, from) = try element(request, session, browser)
        var to = -1, toSnap = snap
        if request["to"] != nil {
            let (other, _, otherSnap, index) = try element(["element": request["to"] ?? ""], session, browser)
            guard other === tab else {
                throw AgentRefusal(code: "bad_request", message: "to is an element of the same page")
            }
            to = index
            toSnap = otherSnap
        }
        let dx = request["dx"] as? Double ?? 0, dy = request["dy"] as? Double ?? 0
        guard to >= 0 || dx != 0 || dy != 0 else {
            throw AgentRefusal(code: "bad_request", message: "drag needs to (an element) or dx and dy (CSS pixels)")
        }
        // Both ends described before the drag, for export_test.
        var step: [String: Any] = ["do": "drag", "dx": dx, "dy": dy]
        self.page(tab, session, PageScripts.locate(key: Self.key, snap: snap, index: from)) { [weak self] found in
            step["at"] = (try? found.get()) ?? [:]
            self?.located(session, (try? found.get()) ?? [:], typed: nil)
            guard to >= 0 else { self?.dragged(tab, session, page, snap, from, toSnap, to, dx, dy, step, answer); return }
            self?.page(tab, session, PageScripts.locate(key: Self.key, snap: toSnap, index: to)) { target in
                step["toAt"] = (try? target.get()) ?? [:]
                self?.dragged(tab, session, page, snap, from, toSnap, to, dx, dy, step, answer)
            }
        }
    }

    private func dragged(_ tab: Tab, _ session: AgentSession, _ page: String, _ snap: Int, _ from: Int, _ toSnap: Int, _ to: Int,
                         _ dx: Double, _ dy: Double, _ step: [String: Any], _ answer: @escaping ([String: Any]) -> Void) {
        self.page(tab, session, PageScripts.dragEnds(key: Self.key, snap: snap, from: from, toSnap: toSnap, to: to, dx: dx, dy: dy)) { [weak self] result in
            guard let self else { return }
            switch result {
            case .failure(let refusal):
                answer(refusal.said)
            case .success(let ends):
                guard self.live(session) else { return answer(AgentRefusal(code: "stopped", message: "Stopped in Lun").said) }
                AgentLab.shared.mark(.drag, on: tab, at: LabGeometry.point(ends["from"]), to: LabGeometry.point(ends["to"]))
                if ends["html"] as? Bool == true {
                    self.page(tab, session, PageScripts.htmlDrag(key: Self.key, snap: snap, from: from, toSnap: toSnap, to: to, dx: dx, dy: dy)) { dropped in
                        switch dropped {
                        case .failure(let refusal): answer(refusal.said)
                        case .success(let out):
                            self.note(tab, step)
                            answer(["page": page, "how": "html", "dropped": out["dropped"] as? Bool ?? false])
                        }
                    }
                    return
                }
                guard let start = ends["from"] as? [Double], let end = ends["to"] as? [Double] else {
                    return answer(AgentRefusal(code: "not_dragged", message: "The page had nowhere to drag").said)
                }
                var dragged = false
                self.after(.act, on: tab, session, timeout: 10, tells: true, do: {
                    dragged = PageHands.drag(tab.web, from: start, to: end)
                    if dragged { self.note(tab, step) }
                }) { out in
                    guard dragged else {
                        return answer(AgentRefusal(code: "not_dragged", message: "The page had nowhere to drag").said)
                    }
                    var out = out
                    out["page"] = page
                    out["how"] = "pointer"
                    if ends["inView"] as? Bool == false { out["endOutOfView"] = true }
                    answer(out)
                }
            }
        }
    }

    /// What the person sent this agent (AgentPicks) that it hasn't had
    /// yet; with nothing new, the next thing they send within `wait`
    /// seconds, or without `wait` the last again (seenBefore).
    private func selection(_ request: [String: Any], _ session: AgentSession, _ answer: @escaping ([String: Any]) -> Void) {
        let picks = AgentPicks.shared
        let wait = min(max(request["wait"] as? Double ?? 0, 0), 120)
        let after = request["after"] as? Int ?? picks.given[session.id] ?? 0
        // Your notes before anything: new ones, or the last given again for
        // their pictures, when nothing was sent since.
        func noted(_ notes: [AgentNotes.Note], again: Bool) {
            var out = AgentNotes.handed(notes)
            out["pngs"] = notes.map { $0.pick.png?.base64EncodedString() ?? "" }
            if again { out["seenBefore"] = true }
            answer(out)
        }
        let notes = AgentNotes.shared.takeForStep(session)
        if !notes.isEmpty { return noted(notes, again: false) }
        if wait == 0, request["after"] == nil, case let given = AgentNotes.shared.again(session), let last = given.last,
           last.pick.at > picks.sent[session.id]?.at ?? .distantPast {
            return noted(given, again: true)
        }
        if wait == 0, request["after"] == nil, let pick = picks.sent[session.id], pick.id <= after {
            var out = selected(pick, session)
            out["seenBefore"] = true
            return answer(out)
        }
        let started = Date()
        // Waiting, what you send now reaches it at once, and the outline
        // says so (AgentPicks.sentLabel).
        if wait > 0 { picks.listen(session.id) }
        let id = session.id
        let turn = session.turn
        func done(_ out: [String: Any]) {
            if wait > 0 { picks.stopListening(id) }
            answer(out)
        }
        func look() {
            guard live(session) else { return done(AgentRefusal(code: "stopped", message: "Stopped in Lun").said) }
            // Called off (cancel): what you send now is kept for the next.
            guard session.turn == turn, session.working else { return done([:]) }
            if let pick = picks.sent[session.id], pick.id > after {
                picks.given[session.id] = max(picks.given[session.id] ?? 0, pick.id)
                return done(selected(pick, session))
            }
            let notes = AgentNotes.shared.takeForStep(session)
            if !notes.isEmpty {
                if wait > 0 { picks.stopListening(id) }
                return noted(notes, again: false)
            }
            guard Date().timeIntervalSince(started) < wait else {
                let said = wait > 0 ? "Nothing was sent to you within \(Int(wait)) s" : "Nothing has been sent to you yet"
                return done(AgentRefusal(code: "nothing_sent", message: said,
                                         hint: "Ask the person to right-click the element in Lun and choose Send to \(session.name).").said)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { look() }
        }
        look()
    }

    /// The picker on a page the person can see — the tab named, or the
    /// window's front one — until they pick something (then it is theirs to
    /// have sent), stop, or `wait` seconds (60) run out.
    private func picking(_ request: [String: Any], _ session: AgentSession, _ browser: Browser,
                         _ answer: @escaping ([String: Any]) -> Void) throws {
        let tab: Tab
        if request["page"] != nil {
            tab = try self.tab(request, session, browser, .read)
        } else if let front = browser.activeID.flatMap({ id in browser.tabs.first { $0.id == id } }) {
            tab = front
        } else {
            throw AgentRefusal(code: "no_tab", message: "Lun's window has no tab in front")
        }
        guard !browser.agentPages.contains(where: { $0 === tab }) else {
            throw AgentRefusal(code: "not_shown", message: "Nobody can see a headless tab to pick in it",
                               hint: "Ask the person to pick in a tab of theirs.")
        }
        guard tab.web.configuration.websiteDataStore.isPersistent || session.own.contains(tab.id) else {
            throw AgentRefusal(code: "private", message: "That is a private tab")
        }
        let wait = min(max(request["wait"] as? Double ?? 60, 1), 120)
        Task { @MainActor [weak self] in
            // It is waiting for this pick: what's picked reaches it at once.
            AgentPicks.shared.listen(session.id)
            let picked = await AgentPicks.shared.pick(tab, for: session, timeout: wait)
            AgentPicks.shared.stopListening(session.id)
            guard let self else { return }
            guard self.live(session) else { return answer(AgentRefusal(code: "stopped", message: "Stopped in Lun").said) }
            switch picked {
            case .picked(let pick):
                AgentPicks.shared.given[session.id] = max(AgentPicks.shared.given[session.id] ?? 0, pick.id)
                answer(self.selected(pick, session))
            case .cancelled:
                answer(AgentRefusal(code: "cancelled", message: "The person stopped picking").said)
            case .timedOut:
                answer(AgentRefusal(code: "nothing_sent", message: "Nothing was picked within \(Int(wait)) s").said)
            case .failed:
                answer(AgentRefusal(code: "no_picker", message: "The picker couldn't start on that page").said)
            }
        }
    }

    private func selected(_ pick: AgentPicks.Pick, _ session: AgentSession) -> [String: Any] {
        var out = pick.details
        out["viewBox"] = nil
        if let url = out["url"] as? String { out["url"] = AgentRules.url(url) }
        out["secondsAgo"] = Int(Date().timeIntervalSince(pick.at))
        if let tab = Browsers.all.flatMap({ $0.tabs + $0.agentPages }).first(where: { $0.id == pick.tab }) {
            if usable(tab, session) || session.consent.seesTabs {
                let handle = session.handle(for: tab)
                out["page"] = handle
                if usable(tab, session), let snap = pick.snap, let index = pick.index, let last = session.snaps[handle],
                   (last - PageScripts.reads + 1...last).contains(snap) {
                    out["element"] = "\(handle).s\(snap).e\(index)"
                }
            }
        } else {
            out["closed"] = true
        }
        if let png = pick.png { out["png"] = png.base64EncodedString() }
        return out
    }

    /// The kinds of stored data `storage` can clear, as WebKit names them.
    static let storedKinds: [String: Set<String>] = [
        "cookies": [WKWebsiteDataTypeCookies],
        "local": [WKWebsiteDataTypeLocalStorage],
        "session": [WKWebsiteDataTypeSessionStorage],
        "indexeddb": [WKWebsiteDataTypeIndexedDBDatabases],
        "cache": [WKWebsiteDataTypeDiskCache, WKWebsiteDataTypeMemoryCache, WKWebsiteDataTypeFetchCache],
        "all": WKWebsiteDataStore.allWebsiteDataTypes(),
    ]

    /// What a headless page of its own keeps: the cookies of its store,
    /// which is its connection's and nobody else's, and the page's local
    /// and session storage and IndexedDB databases. `clear` empties the
    /// kinds named, in every site of that store, first; `cookie` then sets
    /// one.
    private func storage(_ request: [String: Any], _ session: AgentSession, _ browser: Browser, _ answer: @escaping ([String: Any]) -> Void) throws {
        let tab = try self.tab(request, session, browser, .drive)
        let store = tab.web.configuration.websiteDataStore
        guard browser.agentPages.contains(where: { $0 === tab }), !tab.asYou,
              !store.isPersistent || AgentProfiles.shared.holds(store) else {
            throw AgentRefusal(code: "not_headless", message: "storage works only in a headless tab of your own",
                               hint: "Open the address with open_tab, without live.")
        }
        let clear = (request["clear"] as? [String]) ?? (request["clear"] as? String).map { [$0] } ?? []
        var kinds = Set<String>()
        for name in clear {
            guard let named = Self.storedKinds[name.lowercased()] else {
                throw AgentRefusal(code: "bad_request", message: "clear takes cookies, local, session, indexeddb, cache or all")
            }
            kinds.formUnion(named)
        }
        var cookie: HTTPCookie?
        if let given = request["cookie"] as? [String: Any] {
            cookie = try Self.cookie(given, on: tab.address)
        }
        guard live(session) else { throw AgentRefusal(code: "stopped", message: "Stopped in Lun") }
        let read = """
            const kept = (place) => {
                const out = {};
                for (let index = 0; place && index < place.length && index < 500; index++) {
                    const key = place.key(index);
                    out[key] = String(place.getItem(key)).slice(0, 4000);
                }
                return out;
            };
            let local = {}, session = {}, databases = [];
            try { local = kept(localStorage); } catch {}
            try { session = kept(sessionStorage); } catch {}
            try { databases = (await indexedDB.databases()).map((item) => item.name); } catch {}
            return {origin: location.origin, local, session, indexedDB: databases};
            """
        func look() {
            store.httpCookieStore.getAllCookies { [weak self] cookies in
                guard let self else { return }
                tab.web.callAsyncJavaScript(read, arguments: [:], in: nil, in: Web.world) { [weak self] result in
                    guard let self, self.live(session) else { return answer(AgentRefusal(code: "stopped", message: "Stopped in Lun").said) }
                    var out = (try? result.get()) as? [String: Any] ?? [:]
                    out["page"] = session.handle(for: tab)
                    out["cookies"] = cookies.prefix(500).map(Self.described)
                    if !clear.isEmpty { out["cleared"] = clear }
                    answer(out)
                }
            }
        }
        func set() {
            guard let cookie else { return look() }
            store.httpCookieStore.setCookie(cookie) { look() }
        }
        if kinds.isEmpty { set() } else { store.removeData(ofTypes: kinds, modifiedSince: .distantPast) { set() } }
    }

    /// A cookie as an agent gave it: name and value, and the page's site
    /// unless it gives a domain.
    static func cookie(_ given: [String: Any], on page: URL?) throws -> HTTPCookie {
        guard let name = given["name"] as? String, !name.isEmpty, let value = given["value"] as? String,
              name.count <= 4096, value.count <= 4096 else {
            throw AgentRefusal(code: "bad_request", message: "A cookie needs a name and a value")
        }
        guard let domain = (given["domain"] as? String) ?? page?.host(), !domain.isEmpty else {
            throw AgentRefusal(code: "bad_request", message: "A cookie needs a domain on a page with no site")
        }
        var properties: [HTTPCookiePropertyKey: Any] = [.name: name, .value: value, .domain: domain,
                                                        .path: given["path"] as? String ?? "/"]
        if let seconds = (given["expires"] as? NSNumber)?.doubleValue { properties[.expires] = Date(timeIntervalSince1970: seconds) }
        if given["secure"] as? Bool == true { properties[.secure] = "TRUE" }
        if given["httpOnly"] as? Bool == true { properties[HTTPCookiePropertyKey("HttpOnly")] = "TRUE" }
        if let policy = given["sameSite"] as? String {
            switch policy.lowercased() {
            case "lax": properties[.sameSitePolicy] = HTTPCookieStringPolicy.sameSiteLax
            case "strict": properties[.sameSitePolicy] = HTTPCookieStringPolicy.sameSiteStrict
            case "none": break
            default: throw AgentRefusal(code: "bad_request", message: "sameSite is lax, strict or none")
            }
        }
        guard let cookie = HTTPCookie(properties: properties) else {
            throw AgentRefusal(code: "bad_request", message: "That cookie couldn't be made")
        }
        return cookie
    }

    static func described(_ cookie: HTTPCookie) -> [String: Any] {
        var out: [String: Any] = ["name": cookie.name, "value": String(cookie.value.prefix(4000)), "domain": cookie.domain,
                                  "path": cookie.path, "secure": cookie.isSecure, "httpOnly": cookie.isHTTPOnly]
        if let date = cookie.expiresDate { out["expires"] = Int(date.timeIntervalSince1970) }
        if let policy = cookie.sameSitePolicy { out["sameSite"] = policy.rawValue.lowercased() }
        return out
    }

    /// The pointer over an element, as over a menu that opens under it:
    /// the events a pointer moving onto its middle fires, after the same
    /// checks a click makes (attached, visible, not covered).
    private func hover(_ request: [String: Any], _ session: AgentSession, _ browser: Browser, _ answer: @escaping ([String: Any]) -> Void) throws {
        let (tab, page, snap, index) = try element(request, session, browser)
        self.page(tab, session, PageScripts.touch(key: Self.key, snap: snap, index: index, how: "hover", text: nil, replace: true, strict: true)) { [weak self] result in
            guard let self else { return }
            switch result {
            case .failure(let refusal): answer(refusal.said)
            case .success(let seen):
                AgentLab.shared.mark(.hover, on: tab, at: LabGeometry.point(seen["at"]), box: LabGeometry.box(seen["box"]))
                self.settle(tab, session, timeout: 2, after: .act) { _ in answer(["page": page, "hovered": true]) }
            }
        }
    }

    /// A whole form in one call: each field as it is, written in, chosen
    /// from or ticked, one after the other through the same steps as type
    /// and select_option, and the first that can't be is where it stops.
    /// Submitted at the end, asked about first where you want that
    /// (AgentAsk), as type's own submit.
    private func fill(_ request: [String: Any], _ session: AgentSession, _ browser: Browser, _ answer: @escaping ([String: Any]) -> Void) throws {
        let fields = (request["fields"] as? [Any] ?? []).compactMap { $0 as? [String: Any] }
        guard (1...50).contains(fields.count), fields.count == (request["fields"] as? [Any])?.count else {
            throw AgentRefusal(code: "bad_request", message: "fields is a list of one to fifty {element, value}")
        }
        // All in one page, and every handle good, before any is touched.
        let places = try fields.map { try element($0, session, browser) }
        let tab = places[0].0
        guard places.allSatisfy({ $0.0 === tab }) else {
            throw AgentRefusal(code: "bad_request", message: "The fields are in more than one page")
        }
        for field in fields where !(field["value"] is String || field["value"] is NSNumber) {
            throw AgentRefusal(code: "bad_request", message: "Each value is text, a number, or true or false",
                               hint: "\(field["element"] as? String ?? "") has none.")
        }
        let turn = session.turn
        func kinds(_ done: [String], _ then: @escaping ([String]) -> Void) {
            guard done.count < places.count else { return then(done) }
            let place = places[done.count]
            page(tab, session, PageScripts.fieldKind(key: Self.key, snap: place.2, index: place.3)) { result in
                switch result {
                case .failure(let refusal): answer(refusal.said)
                case .success(let out): kinds(done + [out["kind"] as? String ?? "none"], then)
                }
            }
        }
        kinds([]) { [weak self] kinds in
            guard let self else { return }
            if let odd = kinds.firstIndex(of: "none") {
                return answer(AgentRefusal(code: "not_editable", message: "\(fields[odd]["element"] as? String ?? "") can't be filled in",
                                           hint: "Fields are text fields, lists, checkboxes, radio buttons and switches. Click the rest.").said)
            }
            let submits = request["submit"] as? Bool == true
            let last = submits ? kinds.lastIndex(of: "text") : nil
            guard !submits || last != nil else {
                return answer(AgentRefusal(code: "no_form", message: "None of these is a text field to submit from",
                                           hint: "Fill the fields without submit, then click its button.").said)
            }
            // The one it is submitted from goes last.
            let order = fields.indices.filter { $0 != last } + (last.map { [$0] } ?? [])
            var unlike: [[String: Any]] = []
            @MainActor func step(_ n: Int, _ end: @escaping ([String: Any]) -> Void) {
                guard session.turn == turn, session.working else { return }
                guard n < order.count else { return end([:]) }
                let field = fields[order[n]], handle = field["element"] as? String ?? ""
                let value = field["value"]
                let truth = (value as? NSNumber).map { CFGetTypeID($0) == CFBooleanGetTypeID() } == true ? value as? Bool : nil
                let text = truth.map { $0 ? "true" : "false" } ?? value as? String ?? (value as? NSNumber)?.stringValue ?? ""
                var one: [String: Any] = ["element": handle]
                let verb: String
                switch kinds[order[n]] {
                case "select":
                    verb = "select"
                    one["value"] = text
                case "check":
                    verb = "tick"
                    one["on"] = truth ?? ["true", "on", "yes", "1"].contains(text.lowercased())
                default:
                    verb = "type"
                    one["text"] = text
                    if order[n] == last {
                        one["submit"] = true
                        one["timeout"] = request["timeout"]
                    }
                }
                self.run(verb, one, in: session) { out in
                    if var error = out["error"] as? [String: Any] {
                        error["message"] = "\(error["message"] as? String ?? "") (\(handle), after \(n) of \(order.count) fields)"
                        return answer(["error": error])
                    }
                    if out["verified"] as? Bool == false {
                        unlike.append(["element": handle, "holds": out["holds"] ?? NSNull()])
                    }
                    if n == order.count - 1, order[n] == last { end(out) } else { step(n + 1, end) }
                }
            }
            @MainActor func done(_ out: [String: Any]) {
                var out = out
                for key in ["ok", "verified", "holds"] { out[key] = nil }
                out["filled"] = fields.count
                if !unlike.isEmpty { out["notAsAsked"] = unlike }
                answer(out)
            }
            if submits { return step(0, done) }
            var over: (([String: Any]) -> Void)?
            watch(tab, session, notes: true) { since in
                over = { [weak self] _ in
                    self?.settle(tab, session, timeout: 5, after: .act, heeds: true, since: since) { self?.tell(tab, session, $0, done) }
                }
                step(0) { over?($0) }
            }
        }
    }

    /// A checkbox, a radio button or a switch, ticked or not (fill_form's).
    private func tick(_ request: [String: Any], _ session: AgentSession, _ browser: Browser, _ answer: @escaping ([String: Any]) -> Void) throws {
        let (tab, page, snap, index) = try element(request, session, browser)
        let on = request["on"] as? Bool == true
        self.page(tab, session, PageScripts.touch(key: Self.key, snap: snap, index: index, how: "check", text: on ? "true" : "false",
                                                  replace: true, strict: true)) { result in
            switch result {
            case .failure(let refusal): answer(refusal.said)
            case .success(let out):
                AgentLab.shared.mark(.select, on: tab, box: LabGeometry.box(out["box"]))
                answer(["page": page, "checked": out["checked"] ?? on])
            }
        }
    }

    /// One option of a list chosen, by its value or the words it shows.
    private func select(_ request: [String: Any], _ session: AgentSession, _ browser: Browser, _ answer: @escaping ([String: Any]) -> Void) throws {
        let (tab, page, snap, index) = try element(request, session, browser)
        let value = String((request["value"] as? String ?? "").prefix(1000))
        self.page(tab, session, PageScripts.touch(key: Self.key, snap: snap, index: index, how: "select", text: value, replace: true, strict: true)) { result in
            switch result {
            case .failure(let refusal): answer(refusal.said)
            case .success(var out):
                AgentLab.shared.mark(.select, on: tab, box: LabGeometry.box(out.removeValue(forKey: "box")))
                out["page"] = page
                out.removeValue(forKey: "ok")
                answer(out)
            }
        }
    }

    /// `how`: "attach" lets the click land on a file field (attach).
    private func click(_ request: [String: Any], _ session: AgentSession, _ browser: Browser, how: String = "click",
                       _ answer: @escaping ([String: Any]) -> Void) throws {
        let (tab, page, snap, index) = try element(request, session, browser)
        let before = tab.address
        self.page(tab, session, PageScripts.touch(key: Self.key, snap: snap, index: index, how: how, text: nil, replace: true, strict: true)) { [weak self] result in
            guard let self else { return }
            switch result {
            case .failure(let refusal): answer(refusal.said)
            case .success(let seen):
                guard self.live(session) else { return answer(AgentRefusal(code: "stopped", message: "Stopped in Lun").said) }
                AgentLab.shared.mark(.click, on: tab, at: LabGeometry.point(seen["at"]), box: LabGeometry.box(seen["box"]))
                var clicked = false
                self.after(.act, on: tab, session, timeout: request["timeout"] as? Double ?? 10, tells: true, do: {
                    clicked = (seen["at"] as? [Double]).map { PageHands.click(tab.web, at: $0) } ?? false
                }) { out in
                    guard clicked else {
                        return answer(AgentRefusal(code: "not_clicked", message: "The page had nowhere to click").said)
                    }
                    var out = out
                    out["page"] = page
                    out["navigated"] = tab.address != before
                    answer(out)
                }
            }
        }
    }

    static let noFolder = AgentRefusal(code: "no_folder", message: "Lun couldn't make a folder for your files",
                                       hint: "The person can pick one in Lun's question, under More, the next time you are asked about.")

    /// Where its files go: the folder you picked, or its own in your
    /// downloads, made when it is first needed.
    private func files(for session: AgentSession, make: Bool) -> URL? {
        if let picked = session.folder { return picked }
        guard let browser = session.browser else { return nil }
        return AgentFiles.own(session.client, in: browser.prefs.downloads, make: make)
    }

    /// Files from its folder, given to the chooser its click on the element
    /// opens: the click is a real one, as click's, and the chooser it
    /// opens in that tab is answered with them instead of a panel.
    private func attach(_ request: [String: Any], _ session: AgentSession, _ browser: Browser, _ answer: @escaping ([String: Any]) -> Void) throws {
        guard let folder = files(for: session, make: true) else { throw Self.noFolder }
        let names = request["files"] as? [String] ?? []
        let files = try AgentFiles.pick(names, in: folder)
        let (tab, _, _, _) = try element(request, session, browser)
        session.attaching = (tab.id, files)
        session.attached = nil
        try click(request, session, browser, how: "attach") { [weak session] out in
            guard let session else { return answer(out) }
            // The page can be done with the click before macOS has asked for
            // the chooser it opened.
            let until = Date().addingTimeInterval(out["error"] == nil ? 0.7 : 0)
            @MainActor func look() {
                if session.attached == nil, Date() < until {
                    return DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { look() }
                }
                let given = session.attached
                session.attaching = nil
                session.attached = nil
                if out["error"] != nil { return answer(out) }
                guard let given else {
                    return answer(AgentRefusal(code: "no_chooser", message: "The click opened no file chooser",
                                               hint: "Name the file input, or the button or label that opens it.").said)
                }
                var out = out
                out["attached"] = given
                answer(out)
            }
            look()
        }
    }

    /// A file chooser in an agent's tab: the files attach holds for that
    /// tab, or nil (refused, as every other chooser there is). One when the
    /// field takes one.
    func filesForChooser(in tab: Tab, multiple: Bool) -> [URL]? {
        guard let session = owner(of: tab), let held = session.attaching, held.tab == tab.id else { return nil }
        session.attaching = nil
        let given = multiple ? held.files : Array(held.files.prefix(1))
        session.attached = given.map(\.lastPathComponent)
        Self.log.notice("a file chooser in an agent's tab was given \(given.count) file(s) from its folder")
        return given
    }

    /// Whether a download in this agent's tab would be saved (keep).
    func savesDownloads(in tab: Tab) -> Bool {
        guard let session = owner(of: tab) else { return false }
        return files(for: session, make: false) != nil && session.downloads.count < AgentFiles.most
    }

    /// A download in an agent's tab: saved into the folder of the agent
    /// whose tab it is, if it has downloads left. False: refused.
    func keep(_ download: WKDownload, in tab: Tab) -> Bool {
        guard savesDownloads(in: tab), let session = owner(of: tab), let folder = files(for: session, make: true) else { return false }
        let fetch = AgentDownload(download, into: folder, page: tab.web.url) { [weak self, weak session] file in
            guard let session else { return }
            // The column makes room for the card's line.
            self?.objectWillChange.send()
            if let index = session.files.firstIndex(where: { $0.id == file.id }) {
                session.files[index] = file
            } else {
                session.files.append(file)
            }
        }
        session.downloads.append(fetch)
        return true
    }

    /// The allowed agent a tab belongs to.
    private func owner(of tab: Tab) -> AgentSession? {
        sessions.first { $0.own.contains(tab.id) && live($0) }
    }

    private func type(_ request: [String: Any], _ session: AgentSession, _ browser: Browser, _ answer: @escaping ([String: Any]) -> Void) throws {
        let (tab, _, snap, index) = try element(request, session, browser)
        let text = String((request["text"] as? String ?? "").prefix(10000))
        guard AgentRules.typeable(text) else {
            throw AgentRefusal(code: "bad_text", message: "No control characters but tab and newline",
                               hint: "Use press for Enter, Tab or Escape.")
        }
        let replace = request["replace"] as? Bool ?? true
        func touch(_ how: String, _ text: String?, _ then: @escaping ([String: Any]) -> Void) {
            page(tab, session, PageScripts.touch(key: Self.key, snap: snap, index: index, how: how, text: text, replace: replace, strict: true)) { result in
                switch result {
                case .failure(let refusal): answer(refusal.said)
                case .success(var out):
                    // The field lit and what is typed shown, masked if secret;
                    // the box is the Lab's, not the agent's.
                    if let box = LabGeometry.box(out.removeValue(forKey: "box")) {
                        AgentLab.shared.mark(.type, on: tab, box: box, step: session.step)
                    }
                    then(out)
                }
            }
        }
        func finish(_ out: [String: Any]) {
            guard request["submit"] as? Bool == true else { return answer(out) }
            after(.act, on: tab, session, timeout: request["timeout"] as? Double ?? 10, tells: true, do: { touch("submit", "") { _ in } }) { state in
                answer(out.merging(state) { mine, _ in mine })
            }
        }
        if request["keys"] as? Bool == true {
            // Real key events, into the field once focused. A field in the
            // room off screen may take the focus; one in your window you
            // are looking at never takes it from you.
            touch("focus", text) { focused in
                let web = tab.web
                // Either room off every screen, the agents' headless one or
                // the bench's, or your stage while you watch it there,
                // covered (AgentLab).
                let room = PageRoom.holds(web.window) || AgentLab.shared.stages(web)
                if room { web.window?.makeFirstResponder(web) }
                // The keys given back once typed: a password field left
                // with them in the room kept the Mac's password lock on,
                // and every hot key app stopped working (#693).
                @MainActor func giveBack() {
                    guard room else { return }
                    SecureInput.resign(web)
                    SecureInput.scheduleRelease()
                }
                guard self.live(session) else {
                    giveBack()
                    return answer(AgentRefusal(code: "stopped", message: "Stopped in Lun").said)
                }
                self.after(.act, on: tab, session, timeout: 10, do: { PageHands.type(text, into: web) }) { _ in
                    giveBack()
                    touch("verify", focused["want"] as? String) { finish($0) }
                }
            }
        } else {
            touch("set", text) { finish($0) }
        }
    }

    private func scroll(_ request: [String: Any], _ session: AgentSession, _ browser: Browser, _ answer: @escaping ([String: Any]) -> Void) throws {
        if request["element"] != nil {
            let (tab, _, snap, index) = try element(request, session, browser)
            page(tab, session, PageScripts.touch(key: Self.key, snap: snap, index: index, how: "scroll", text: nil, replace: true, strict: true)) { result in
                switch result {
                case .failure(let refusal): answer(refusal.said)
                case .success(let out): answer(out)
                }
            }
            return
        }
        let tab = try self.tab(request, session, browser, .drive)
        let dy = request["dy"] as? Double ?? 0
        let dx = request["dx"] as? Double ?? 0
        page(tab, session, PageScripts.scroll(dx: dx, dy: dy, to: request["to"] as? String)) { result in
            switch result {
            case .failure(let refusal): answer(refusal.said)
            case .success(let out): answer(out)
            }
        }
    }

    private func waitFor(_ request: [String: Any], _ session: AgentSession, _ browser: Browser, _ answer: @escaping ([String: Any]) -> Void) throws {
        let tab = try self.tab(request, session, browser, .read)
        let timeout = min(max(request["timeout"] as? Double ?? 10, 0), 30)
        let condition: AgentRules.Condition
        switch AgentRules.condition(request, own: usable(tab, session)) {
        case .failure(let refusal): throw refusal
        case .success(let made): condition = made
        }
        if condition.none {
            settle(tab, session, timeout: timeout, whole: true) { out in
                if out["timeout"] as? Bool == true {
                    answer(AgentRefusal(code: "timeout", message: "Still loading after \(Int(timeout)) s").said)
                } else {
                    answer(out)
                }
            }
            return
        }
        let began = Date()
        let turn = session.turn
        func look() {
            guard live(session), session.turn == turn, session.working else { return }
            // On your tab nothing is asked of the page: its address and title
            // are Search's to know.
            let asked: (@escaping (Result<[String: Any], AgentRefusal>) -> Void) -> Void = condition.page.isEmpty
                ? { done in done(.success(["met": true, "url": tab.address?.absoluteString ?? "", "title": tab.title])) }
                : { done in self.page(tab, session, PageScripts.check(condition.page), done) }
            asked { result in
                if case .success(let out) = result,
                   condition.met(page: out["met"] as? Bool == true, url: out["url"] as? String ?? "", title: out["title"] as? String ?? "") {
                    answer(["met": true, "page": session.handle(for: tab), "url": AgentRules.url(out["url"] as? String ?? ""),
                            "title": out["title"] ?? "", "waitedMs": Int(Date().timeIntervalSince(began) * 1000)])
                    return
                }
                if case .failure(let refusal) = result, ["bad_condition", "stopped"].contains(refusal.code) {
                    answer(refusal.said)
                    return
                }
                guard Date().timeIntervalSince(began) < timeout else {
                    answer(AgentRefusal(code: "timeout", message: "Not met within \(Int(timeout)) s",
                                        hint: "Nothing was repeated. read_page to see where the page is.").said)
                    return
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { look() }
            }
        }
        look()
    }

    /// A picture of its own tab only, with every secret field and card
    /// form blacked out before it leaves.
    private func shot(_ request: [String: Any], _ session: AgentSession, _ browser: Browser, _ answer: @escaping ([String: Any]) -> Void) throws {
        let tab = try self.tab(request, session, browser, .drive)
        let still = request["still"] as? Bool == true
        // A page still loading is waited for, its pictures and all; after a
        // change of width or colours (still), what moves for it too.
        guard still || tab.loading else { return try taken(tab, request, session, browser, answer) }
        watch(tab, session) { [weak self] since in
            self?.settle(tab, session, timeout: 10, whole: true, since: since) { [weak self] _ in
                guard let self else { return }
                do {
                    try taken(tab, request, session, browser, answer)
                } catch {
                    answer((error as? AgentRefusal ?? AgentRefusal(code: "internal", message: error.localizedDescription)).said)
                }
            }
        }
    }

    private func taken(_ tab: Tab, _ request: [String: Any], _ session: AgentSession, _ browser: Browser,
                       _ answer: @escaping ([String: Any]) -> Void) throws {
        let whole = request["full"] as? Bool == true
        let width = (request["width"] as? Double).map { min(max($0, 200), 2560) }
        // To be looked at rather than measured: no bigger than an agent
        // sees anyway, and light (AgentRules.pictureWidth).
        let light = request["format"] as? String == "jpeg"
        guard whole else { return picture(tab, session, width, light: light, answer) }
        // The whole page: a headless page laid out as tall as its document
        // for the picture, then put back. Nobody sees it in between.
        guard browser.agentPages.contains(where: { $0 === tab }), !tab.asYou else {
            throw AgentRefusal(code: "not_headless", message: "A whole-page picture is of a headless tab of your own",
                               hint: "Leave out full for this tab.")
        }
        page(tab, session, PageScripts.measured) { [weak self] result in
            guard let self else { return }
            guard case .success(let size) = result else {
                if case .failure(let refusal) = result { answer(refusal.said) }
                return
            }
            let before = tab.web.frame
            let tall = (size["height"] as? Double).map { CGFloat($0) } ?? before.height
            tab.web.frame = NSRect(origin: before.origin, size: NSSize(width: before.width, height: min(max(tall, before.height), Self.tallest)))
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                self.picture(tab, session, width, light: light) { out in
                    tab.web.frame = before
                    var out = out
                    if out["error"] == nil {
                        out["full"] = true
                        if tall > Self.tallest { out["cut"] = true }
                    }
                    answer(out)
                }
            }
        }
    }

    /// A picture of the tab as it is laid out, every secret field and card
    /// form blacked out before it leaves.
    private func picture(_ tab: Tab, _ session: AgentSession, _ width: Double?, light: Bool = false,
                         _ answer: @escaping ([String: Any]) -> Void) {
        let key = Self.key + "Hidden"
        // Put back whatever happens, alive or not: the page is yours too.
        func putBack() {
            tab.web.evaluateJavaScript(PageScripts.shown(key: key), in: nil, in: Web.world) { _ in }
        }
        // Hidden in the page for the time of the picture, so a scroll
        // between measuring and taking it can't uncover anything; the
        // boxes are painted over as well.
        page(tab, session, PageScripts.hidden(key: key)) { result in
            guard case .success(let found) = result else {
                putBack()
                if case .failure(let refusal) = result { answer(refusal.said) }
                return
            }
            guard self.live(session) else {
                putBack()
                return answer(AgentRefusal(code: "stopped", message: "Stopped in Lun").said)
            }
            let size = tab.web.bounds.size
            let sized = light && width == nil ? AgentRules.pictureWidth(size, scale: tab.web.window?.backingScaleFactor ?? 2) : width
            PageHands.snapshot(tab.web, width: sized) { taken in
                putBack()
                switch taken {
                case .failure(let error):
                    answer(AgentRefusal(code: "no_picture", message: error.localizedDescription).said)
                case .success(let rep):
                    let across = found["width"] as? Double ?? Double(rep.pixelsWide)
                    let scale = across > 0 ? Double(rep.pixelsWide) / across : 1
                    let boxes = (found["boxes"] as? [[Double]] ?? []).filter { $0.count == 4 }
                    // Written away from the main thread: half a second for a
                    // large PNG, in which Lun stood still.
                    let handle = session.handle(for: tab)
                    DispatchQueue.global(qos: .userInitiated).async {
                        let data = Self.blackedOut(rep, boxes: boxes, scale: scale, light: light)?.base64EncodedString()
                        DispatchQueue.main.async {
                            guard let data else {
                                return answer(AgentRefusal(code: "no_picture", message: "No picture").said)
                            }
                            answer([light ? "jpeg" : "png": data, "width": rep.pixelsWide, "height": rep.pixelsHigh,
                                    "blackedOut": boxes.count, "page": handle])
                        }
                    }
                }
            }
        }
    }

    /// The picture as a PNG, or as a JPEG when it is only to be looked at,
    /// with each box (top-left CSS pixels) painted over.
    nonisolated static func blackedOut(_ rep: NSBitmapImageRep, boxes: [[Double]], scale: Double, light: Bool = false) -> Data? {
        func written() -> Data? {
            light ? rep.representation(using: .jpeg, properties: [.compressionFactor: 0.82]) : rep.representation(using: .png, properties: [:])
        }
        guard !boxes.isEmpty else { return written() }
        guard let context = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        NSColor.black.setFill()
        let height = Double(rep.pixelsHigh)
        // The context draws in points of the image's size; the boxes are in
        // pixels of the page.
        let points = rep.size.width > 0 ? rep.size.width / CGFloat(rep.pixelsWide) : 1
        for box in boxes {
            let x = box[0] * scale, y = box[1] * scale, w = box[2] * scale, h = box[3] * scale
            NSRect(x: x * points, y: (height - y - h) * points, width: w * points, height: h * points).fill()
        }
        NSGraphicsContext.restoreGraphicsState()
        return written()
    }
}
