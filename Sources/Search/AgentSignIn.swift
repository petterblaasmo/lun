import Foundation

// A coding agent past a sign-in page, without you.
//
// It stood there and asked you, also when you were signed in one space over
// or Lun had the password. Now open_tab opens a live tab again in the next
// space that looks signed in (AgentControl.openElsewhere), and sign_in fills
// a password you saved in Lun.
//
// What an agent gets of a password is that it was filled, and for which
// account. Filled only in a live tab of its own, where it has no scripts,
// storage or requests to read it back with; only on the host the password was
// saved for, never another of the site's, and only over https; with Touch ID
// first if you have that on. The box stays one no read or picture shows
// (Forms' keepSecret), and the password is taken out of every answer the
// agent gets after it, should a page write it out (`without`). Only for an
// agent allowed by a question that said so. Pressing the page's button is the
// agent's own click, asked about first on the sites you chose (AgentAsk). A
// code or a CAPTCHA is still yours (show_tab).
enum AgentSignIn {
    enum Pick: Equatable {
        case none
        case one(Int)
        /// Several, and it didn't say which, or named one that isn't there.
        case which
    }

    /// The account to sign in with, among the ones saved for the host.
    static func pick(_ users: [String], account: String?) -> Pick {
        guard !users.isEmpty else { return .none }
        guard let account = account?.trimmingCharacters(in: .whitespaces).lowercased(), !account.isEmpty else {
            return users.count == 1 ? .one(0) : .which
        }
        if let exact = users.firstIndex(where: { $0.lowercased() == account }) { return .one(exact) }
        // "ada" for ada@example.com, if that is only one of them.
        let named = users.indices.filter { users[$0].lowercased().split(separator: "@").first.map(String.init) == account }
        return named.count == 1 ? .one(named[0]) : .which
    }

    /// Whether a saved password may go into a page here. Not over plain http.
    /// Nor on this Mac: a password is kept by host, without the port, and
    /// anything can answer on another port of localhost.
    @MainActor static func may(_ page: URL?) -> Bool {
        guard let page, let host = page.host()?.lowercased() else { return false }
        if Store.testing, host == "127.0.0.1" { return true }
        return page.scheme?.lowercased() == "https" && !DevServer.matches(page)
    }

    /// Whether an address says it is a sign-in page: by its host's first
    /// name or a part of its path, whole.
    static func named(_ url: URL?) -> Bool {
        guard let url, let host = url.host()?.lowercased() else { return false }
        if let first = host.split(separator: ".").first, hosts.contains(String(first)) { return true }
        return url.pathComponents.contains { part in
            words.contains(part.lowercased().filter { $0 != "-" && $0 != "_" }.split(separator: ".").first.map(String.init) ?? "")
        }
    }

    private static let hosts: Set<String> = ["login", "signin", "sso", "accounts", "auth", "idp"]
    private static let words: Set<String> = ["login", "signin", "logon", "sso", "authenticate", "servicelogin", "wplogin"]

    /// What the page has: a box for a password, and whether it asks for one
    /// that exists rather than a new one.
    static let look = #"""
    (function () {
      var forms = window.__officeForms, seen = [].filter.call(document.querySelectorAll('input[type="password"]'), function (b) {
        var r = b.getBoundingClientRect(); return r.width > 0 && r.height > 0;
      });
      var has = !!(forms && forms.hasPassword()) || seen.length > 0;
      var made = seen.length > 1 || seen.some(function (b) { return b.autocomplete === 'new-password'; });
      return JSON.stringify({ password: has, asks: has && !made });
    })()
    """#

    /// An answer without the passwords filled for that agent, as they are or
    /// as an address writes them. Pictures are left: the box is never in one.
    static func without(_ secrets: Set<String>, in answer: [String: Any]) -> [String: Any] {
        // A shorter one would take letters out of every word on a page.
        let hidden = secrets.filter { $0.count >= 4 }.flatMap { secret -> [String] in
            let bare = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
            let written = secret.addingPercentEncoding(withAllowedCharacters: bare) ?? secret
            return [secret, written, written.replacingOccurrences(of: "%20", with: "+")]
        }.sorted { $0.count > $1.count }
        guard !hidden.isEmpty else { return answer }
        func clean(_ value: Any) -> Any {
            switch value {
            case let text as String: return hidden.reduce(text) { $0.replacingOccurrences(of: $1, with: "••••") }
            case let list as [Any]: return list.map(clean)
            case let map as [String: Any]: return map.merging(map.filter { !pictures.contains($0.key) }.mapValues(clean)) { $1 }
            default: return value
            }
        }
        return clean(answer) as? [String: Any] ?? [:]
    }

    private static let pictures: Set<String> = ["png", "pngs", "jpeg", "pdf"]
}
