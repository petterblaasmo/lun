import AppKit

// What you type has to be a place. There is no search here, so this either
// hands back a URL or hands back nothing — and nothing is worth saying out
// loud, because the alternative is a browser that silently does something else
// with your keystrokes.
enum Address {
    /// Schemes the window can show itself. Anything else typed with a scheme —
    /// mailto:, a custom app link — is somebody else's job and gets refused
    /// here rather than opening a blank tab.
    private static let ours: Set<String> = ["http", "https", "file", "about", "data", InternalPage.scheme]

    /// An address typed for another app, as Safari takes vnc://, ssh:// or
    /// slack:// from its field: written with a scheme the window can't show,
    /// that some app on this Mac other than Search opens. Typed by hand, so
    /// it goes to that app without a question; nothing a page asks for
    /// comes this way (see Browser.handOff). Nil for anything else, which
    /// then goes on as before: a search for what was typed.
    static func otherApp(from typed: String, opener: (URL) -> URL? = { NSWorkspace.shared.urlForApplication(toOpen: $0) }) -> URL? {
        let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains(" "), let split = text.range(of: "://") else { return nil }
        let scheme = text[..<split.lowerBound].lowercased()
        guard !ours.contains(scheme), !["javascript", "blob", "search"].contains(scheme),
              scheme.first?.isLetter == true,
              scheme.allSatisfy({ $0.isLetter || $0.isNumber || "+-.".contains($0) }),
              let url = link(text), url.scheme?.lowercased() == scheme,
              let app = opener(url),
              Bundle(url: app)?.bundleIdentifier != Bundle.main.bundleIdentifier
        else { return nil }
        return url
    }

    /// Only committed navigation checks the disk; suggestions and dropped text never do.
    static func file(from typed: String) -> URL? {
        let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (text.hasPrefix("/") && !text.hasPrefix("//")) || text.hasPrefix("~/") else { return nil }
        let path = (text as NSString).expandingTildeInPath
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: path),
              attributes[.type] as? FileAttributeType == .typeRegular else { return nil }
        return URL(fileURLWithPath: path)
    }

    /// A link's text as it was written: one from another app, a page, a
    /// bookmarks file. URL(string:) alone takes a part with a character it
    /// doesn't allow (a | or a [ in the query, a space at the end) and
    /// escapes all of it again, the %40 already there included: the site
    /// was sent %2540, and answered with an error. Only what isn't allowed
    /// is escaped here, as WebKit does with the same link.
    static func link(_ text: String) -> URL? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines).filter { !$0.isNewline && $0 != "\t" }
        guard let split = text.range(of: "://"),
              let end = text[split.upperBound...].firstIndex(where: { "/?#".contains($0) })
        else { return URL(string: text) }
        var escaped = String(text[..<end])
        let bytes = Array(text[end...].utf8)
        var fragment = false
        for (n, byte) in bytes.enumerated() {
            let character = Character(UnicodeScalar(byte))
            let allowed = switch character {
            case "%": bytes[(n + 1)...].prefix(2).filter { Character(UnicodeScalar($0)).isHexDigit && $0 < 128 }.count == 2
            case "#": !fragment
            default: byte < 128 && (character.isLetter || character.isNumber || "-._~!$&'()*+,;=:@/?".contains(character))
            }
            if character == "#" { fragment = true }
            escaped += allowed ? String(character) : String(format: "%%%02X", byte)
        }
        return URL(string: escaped)
    }

    static func url(from typed: String) -> URL? {
        let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains(" ") else { return nil }

        // Written with a scheme, it is taken at its word.
        if let split = text.range(of: "://") {
            let scheme = text[..<split.lowerBound].lowercased()
            guard ours.contains(scheme) else { return nil }
            return link(text)
        }
        if text.lowercased().hasPrefix("about:") || text.lowercased().hasPrefix("data:") {
            return URL(string: text)
        }

        // Everything else has to look like a host before it gets a scheme put
        // in front of it. "hello world" is not a website, and neither is "todo".
        let head = text.prefix { $0 != "/" && $0 != "?" && $0 != "#" }
        guard !head.contains("@") else { return nil }   // an email address
        // This Mac by its IPv6 address, [::1]:3000, is a place too.
        if head.hasPrefix("[::1]") { return link("http://" + text) }
        let host = (head.split(separator: ":").first ?? head).lowercased()
        guard looksLikeHost(host) else { return nil }

        // A local server almost never has a certificate, so https there is a
        // connection failure rather than a page. The same goes for a device
        // on the network by its name, printer.local or homeassistant.local.
        let local = host == "localhost"
            || host.hasSuffix(".localhost")
            || host.hasSuffix(".local")
            || host == "127.0.0.1"
            || host == "0.0.0.0"
            || privateRange(host)
        return link((local ? "http://" : "https://") + text)
    }

    /// The private ranges, where Docker and many offices put their machines.
    /// Four numbers and nothing more, as Dialogs.isLoopback has it: 10.io is
    /// a website, not 10.0.0.0/8.
    private static func privateRange(_ host: String) -> Bool {
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        let octets = parts.compactMap { UInt8($0) }
        guard parts.count == 4, octets.count == 4 else { return false }
        return octets[0] == 10
            || (octets[0] == 192 && octets[1] == 168)
            || (octets[0] == 172 && (16...31).contains(octets[1]))
    }

    /// Dev servers say they are listening on 0.0.0.0 — every address this
    /// Mac has — and print that as the address to open. WebKit refuses to go
    /// there and shows nothing at all, where Chrome opens this Mac, so it is
    /// opened as localhost, the same server.
    static func reachable(_ url: URL) -> URL? {
        guard url.host() == "0.0.0.0", ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              var parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
        else { return nil }
        parts.host = "localhost"
        return parts.url
    }

    private static func looksLikeHost(_ host: String) -> Bool {
        if host == "localhost" { return true }

        // Four numbers is an address on the local network as often as not.
        let numbers = host.split(separator: ".", omittingEmptySubsequences: false)
        if numbers.count == 4, numbers.allSatisfy({ UInt8($0) != nil }) { return true }

        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2 else { return false }
        guard labels.allSatisfy({ label in
            !label.isEmpty
                && !label.hasPrefix("-")
                && !label.hasSuffix("-")
                && label.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" }
        }) else { return false }

        // The last label carries the weight: a dotted thing ending in letters is
        // a domain, a dotted thing ending in digits is a version number.
        let tld = labels[labels.count - 1]
        return tld.count >= 2 && tld.allSatisfy { $0.isLetter }
    }

    /// A page's address with its host in its own letters, blåbær.no rather
    /// than xn--blbr-roah.no, where that can't pass for another name
    /// (Hosts.display). Only the host's spelling changes, and only when the
    /// address as shown, sent from the field, is that very address again.
    static func displayed(_ page: URL) -> String {
        let full = page.absoluteString
        guard full.range(of: "xn--", options: .caseInsensitive) != nil,
              let scheme = page.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let parts = URLComponents(url: page, resolvingAgainstBaseURL: true), parts.string == full,
              let range = parts.rangeOfHost
        else { return full }
        let host = full[range].lowercased(), name = Hosts.display(host)
        guard name != host else { return full }
        let shown = full.replacingCharacters(in: range, with: name)
        return link(shown)?.absoluteString == full ? shown : full
    }

    /// A page's address as the field shows it for editing: something that,
    /// sent as it is, goes back to the same page. The scheme is left off only
    /// when the field would put that very scheme back, and a bare "/" only
    /// when nothing follows it — a port, a query, a fragment, plain http to
    /// somewhere that isn't this Mac or the local network, all stay.
    static func editable(_ page: URL) -> String {
        let full = page.absoluteString
        guard let scheme = page.scheme, full.lowercased().hasPrefix(scheme.lowercased() + "://") else { return full }
        let shown = displayed(page)
        let short = String(shown.dropFirst(scheme.count + 3))
        var candidates = [short]
        if page.path() == "/", page.query() == nil, page.fragment() == nil, short.hasSuffix("/") {
            candidates.insert(String(short.dropLast()), at: 0)
        }
        for candidate in candidates {
            guard let back = url(from: candidate) else { continue }
            if back.absoluteString == full || back.absoluteString + "/" == full { return candidate }
        }
        return shown
    }

    /// The full address when the whole field shows its shortened form. A
    /// partial selection, or text the person has changed, keeps native copy.
    static func copied(_ text: String, selection: NSRange, from page: URL?) -> String? {
        guard let page, text == editable(page), selection.location == 0,
              selection.length == (text as NSString).length else { return nil }
        return page.absoluteString
    }

    /// An address as a row shows it: without a leading www.
    static func withoutWWW(_ address: String) -> String {
        address.lowercased().hasPrefix("www.") ? String(address.dropFirst(4)) : address
    }

    /// What the tab says before the page has told us its title: the address,
    /// with the parts nobody reads taken off.
    static func pretty(_ url: URL) -> String {
        guard let host = url.host() else { return url.absoluteString }
        // Typed in its own letters, a host is all %C3%A5 until the page is there.
        let name = host.contains("%") || host.contains("xn--")
            ? Hosts.display(Hosts.ascii(url.host(percentEncoded: false) ?? host)) : host
        let bare = name.hasPrefix("www.") ? String(name.dropFirst(4)) : name
        let path = url.path()
        return path.isEmpty || path == "/" ? bare : bare + path
    }
}
